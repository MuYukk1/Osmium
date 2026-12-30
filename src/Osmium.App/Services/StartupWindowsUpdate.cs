using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Core.Services;
using Osmium.Update;

namespace Osmium.App.Services;

internal enum StartupUpdateResult { Legacy, Checked, HandedOff, RecoveryFailed }

internal static partial class StartupWindowsUpdate
{
    private static readonly string Root = Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
    private static readonly string Updater = Path.Combine(Root, "updater", "Osmium.Updater.exe");
    private static string ArchitectureName => RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "arm64" : "x64";

    public static string? StartupFailure { get; private set; }
    public static WindowsUpdatePlan? StartupOffer { get; private set; }
    public static bool RetryRequired { get; private set; }

    public static bool HasSignedUpdater
    {
        get
        {
            try
            {
                if (!ReleaseIndex.IsConfigured || !HasConsoleUpdater()) return false;
                return WindowsUpdateLocation.IsProtectedInstall(Root) || !WindowsUpdateLocation.OwnsSystemService(Root);
            }
            catch (Exception error)
            {
                StartupFailure = $"{error.GetType().Name} (0x{error.HResult:X8})";
                return false;
            }
        }
    }

    public static StartupUpdateResult Check(bool launchAtStartup, bool skipUpdate, bool retryRequired)
    {
        if (WindowsUpdateLocation.IsInstalling(Root)) return StartupUpdateResult.HandedOff;

        try
        {
            if (WindowsUpdateLocation.RequiresRecovery(Root))
            {
                StartUpdaterAsync("--launch", launchAtStartup, CancellationToken.None).GetAwaiter().GetResult();
                return StartupUpdateResult.HandedOff;
            }

            // OsmiumX distributes independently via GitHub Releases; never auto-overwrite with upstream packages.
            return StartupUpdateResult.Legacy;
        }
        catch (Exception error)
        {
            StartupFailure = $"{error.GetType().Name} (0x{error.HResult:X8})";
            if (WindowsUpdateLocation.IsInstalling(Root)) return StartupUpdateResult.HandedOff;
            return WindowsUpdateLocation.RequiresRecovery(Root)
                ? StartupUpdateResult.RecoveryFailed
                : StartupUpdateResult.Legacy;
        }
    }

    private static StartupUpdateResult CheckForRelease(bool launchAtStartup, bool skipUpdate, bool retryRequired)
    {
        string state = ReleaseIndex.StateDirectory(Root);
        if (WindowsUpdateLocation.IsLocked(UpdateHandoff.LockPath(state))) return StartupUpdateResult.HandedOff;
        if (skipUpdate && !retryRequired) return StartupUpdateResult.Checked;
        var origin = AccountService.ResolveServiceBaseUri(ReadSignalingServer(Root));
        if (origin.Scheme != Uri.UriSchemeHttps) return StartupUpdateResult.Legacy;
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(6));
        var result = GetOfferAsync(origin, null, deadline.Token).GetAwaiter().GetResult();
        if (result.Plan == null)
            return result.Manual == null ? StartupUpdateResult.Checked : StartupUpdateResult.Legacy;
        if (launchAtStartup && ServiceAutoStartHelper.IsServiceHostStreaming()) return StartupUpdateResult.Legacy;
        if (launchAtStartup && result.Plan.Chunks is { } package && !retryRequired)
        {
            UpdateHandoff.SaveAsync(state, package, CancellationToken.None).GetAwaiter().GetResult();
            StartUpdaterAsync("--update", true, CancellationToken.None).GetAwaiter().GetResult();
            return StartupUpdateResult.HandedOff;
        }
        StartupOffer = result.Plan;
        RetryRequired = retryRequired && result.Plan.Chunks != null;
        return StartupUpdateResult.Checked;
    }

    internal static async Task<(WindowsUpdatePlan? Plan, UpdateRelease? Manual)> GetOfferAsync(
        Uri origin, string? language, CancellationToken token, bool inspectOnly = false)
    {
        if (origin.Scheme != Uri.UriSchemeHttps || origin.UserInfo.Length != 0) throw new NotSupportedException();
        string arch = ArchitectureName;
        string locale = Uri.EscapeDataString(language ?? System.Globalization.CultureInfo.CurrentUICulture.Name);
        var endpoint = new Uri(origin, $"/api/update?platform=windows&arch={arch}&lang={locale}");
        var release = await UpdateService.ReadAsync(endpoint, AppVersionInfo.Current, token).ConfigureAwait(false);
        if (release == null) return default;
        if (release.ChunkUpdates && HasSignedUpdater)
        {
            try
            {
                var envelope = await CheckSignedReleaseAsync(origin, arch, token).ConfigureAwait(false);
                if (envelope != null && IsNewerRelease(envelope, arch))
                {
                    var package = new PendingUpdate(origin.GetLeftPart(UriPartial.Authority), envelope);
                    return (new WindowsUpdatePlan(ReleaseIndex.Verify(envelope, arch).Version, package, null), null);
                }
            }
            catch (NotSupportedException) { }
            catch (Exception error) when (error is HttpRequestException or IOException or CryptographicException
                or JsonException or FormatException or InvalidDataException) { }
        }
        else if (!inspectOnly && !release.ChunkUpdates && ReleaseIndex.IsConfigured)
        {
            await DiscardPendingOfferAsync(origin, arch).ConfigureAwait(false);
        }
        if (AppVersionInfo.ParseFourPart(release.Version) <= AppVersionInfo.ParseFourPart(AppVersionInfo.Current))
            return default;
        if (release.InstallerOffer == null) return (null, release);
        var installer = VerifyInstaller(release, release.InstallerOffer);
        return (new WindowsUpdatePlan(installer.Version, null, installer), null);
    }

    internal static async Task<RemoteUpdateStatus> HandoffAsync(WindowsUpdatePlan plan, bool atStartup,
        Func<bool, RemoteUpdateStatus?>? getBlockedStatus, IProgress<UpdateProgress>? progress, CancellationToken token,
        Func<Task<bool>>? beginRemoteDownload = null)
    {
        if (plan.Installer is { } installer)
            return await LaunchInstallerAsync(installer, getBlockedStatus, progress, token, beginRemoteDownload);
        var offer = plan.Chunks ?? throw new InvalidDataException();
        var release = ReleaseIndex.Verify(offer.Envelope, ArchitectureName);
        if (WindowsUpdateLocation.IsInstalling(Root)) return RemoteUpdateStatus.Busy;
        string state = ReleaseIndex.StateDirectory(Root);
        string gate = UpdateHandoff.LockPath(state);
        ReleaseIndex.RequirePlainPath(gate);
        Directory.CreateDirectory(state);
        FileStream lease;
        try { lease = File.Open(gate, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
        catch (IOException) { return RemoteUpdateStatus.Busy; }
        using (lease)
        {
            if (getBlockedStatus?.Invoke(false) is { } blocked) return blocked;
            if (progress != null)
            {
                using var client = new HttpClient(new HttpClientHandler
                {
                    AllowAutoRedirect = false,
                    Proxy = LocalProxyPolicy.Instance
                }) { Timeout = Timeout.InfiniteTimeSpan };
                await new UpdateDownloadClient(client).PrepareAsync(release, Root,
                    UpdateHandoff.PackageDirectory(state, release), progress, token);
                progress.Report(new(UpdateStage.Installing, 0, 0));
            }

            token.ThrowIfCancellationRequested();
            if (getBlockedStatus?.Invoke(false) is { } beforeSave) return beforeSave;
            if (WindowsUpdateLocation.IsInstalling(Root)) return RemoteUpdateStatus.Busy;
            var previous = ReadPending(state, ArchitectureName, new Uri(offer.Origin));
            await UpdateHandoff.SaveAsync(state, offer, token);
            bool started = false;
            try
            {
                var result = await StartUpdaterAsync(progress == null ? "--update" : "--apply",
                    atStartup, token, () => getBlockedStatus?.Invoke(true));
                started = result == RemoteUpdateStatus.Started;
                return result;
            }
            finally
            {
                if (!started)
                {
                    if (previous == null) File.Delete(UpdateHandoff.PendingPath(state));
                    else await UpdateHandoff.SaveAsync(state, offer with { Envelope = previous }, CancellationToken.None);
                }
            }
        }
    }

    private static async Task<UpdateEnvelope?> CheckSignedReleaseAsync(Uri origin, string arch, CancellationToken token)
    {
        using var client = new HttpClient(new HttpClientHandler
        {
            AllowAutoRedirect = false,
            Proxy = LocalProxyPolicy.Instance
        });
        try
        {
            return await new UpdateDownloadClient(client).CheckAsync(origin, arch, AppVersionInfo.Current, token)
                .ConfigureAwait(false);
        }
        catch (HttpRequestException error) when (error.StatusCode == System.Net.HttpStatusCode.UpgradeRequired)
        {
            await DiscardPendingOfferAsync(origin, arch).ConfigureAwait(false);
            throw new NotSupportedException("A full Windows package is required.", error);
        }
    }

    private static byte[] OfferIdentity(string state, Uri origin, string arch, UpdateEnvelope? offer)
    {
        // An exclusive reader can also prevent checking the signature. Bind that
        // rejection to the current cache file, never to future downloads.
        var file = new FileInfo(UpdateHandoff.PendingPath(state));
        var id = offer?.Signature ?? $"{file.CreationTimeUtc.Ticks}:{file.LastWriteTimeUtc.Ticks}:{file.Length}";
        return SHA256.HashData(System.Text.Encoding.UTF8.GetBytes($"{origin.GetLeftPart(UriPartial.Authority)}|{arch}|{id}"));
    }

    private static async Task DiscardPendingOfferAsync(Uri origin, string arch)
    {
        string state = ReleaseIndex.StateDirectory(Root);
        string pending = UpdateHandoff.PendingPath(state);
        if (!File.Exists(pending)) return;
        try
        {
            string gate = UpdateHandoff.LockPath(state);
            ReleaseIndex.RequirePlainPath(gate);
            using var lease = File.Open(gate, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            if (WindowsUpdateLocation.IsInstalling(Root) || WindowsUpdateLocation.RequiresRecovery(Root)) return;
            UpdateEnvelope? offer = null;
            try
            {
                offer = ReadPending(state, arch, origin, propagateIo: true);
                if (offer == null) return;
                File.Delete(pending);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                await ReleaseIndex.WriteAtomicAsync(pending + ".rejected", OfferIdentity(state, origin, arch, offer),
                    CancellationToken.None).ConfigureAwait(false);
            }
        }
        // A busy updater or failed cleanup must not turn a 426 into an offline retry.
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }

    private static bool IsNewerRelease(UpdateEnvelope envelope, string arch)
    {
        var release = ReleaseIndex.Verify(envelope, arch);
        return AppVersionInfo.ParseFourPart(AppVersionInfo.Current) is { } installed &&
            Version.Parse(release.Version) > installed;
    }

    private static UpdateEnvelope? ReadPending(string state, string arch, Uri origin, bool propagateIo = false)
    {
        try
        {
            var pending = UpdateHandoff.ReadAsync(state, CancellationToken.None).GetAwaiter().GetResult();
            if (pending?.Envelope == null || !string.Equals(pending.Origin, origin.GetLeftPart(UriPartial.Authority),
                StringComparison.OrdinalIgnoreCase)) return null;
            _ = ReleaseIndex.Verify(pending.Envelope, arch);
            var rejected = UpdateHandoff.PendingPath(state) + ".rejected";
            if (File.Exists(rejected))
            {
                ReleaseIndex.RequirePlainPath(rejected);
                using var input = File.OpenRead(rejected);
                Span<byte> digest = stackalloc byte[SHA256.HashSizeInBytes];
                input.ReadExactly(digest);
                if (digest.SequenceEqual(OfferIdentity(state, origin, arch, pending.Envelope)) ||
                    digest.SequenceEqual(OfferIdentity(state, origin, arch, null))) return null;
            }
            return pending.Envelope;
        }
        catch (Exception error) when (error is CryptographicException or JsonException or FormatException or InvalidDataException ||
            (!propagateIo && error is IOException or UnauthorizedAccessException)) { return null; }
    }

    private static string ReadSignalingServer(string root)
    {
        string data = File.Exists(Path.Combine(root, "portable.dat")) ? Path.Combine(root, "OsmiumData") :
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Osmium");
        string file = Path.Combine(data, "settings.json");
        try
        {
            if (File.Exists(file) && new FileInfo(file).Length <= 4 * 1024 * 1024)
            {
                using var input = File.OpenRead(file);
                using var settings = JsonDocument.Parse(input);
                if (settings.RootElement.TryGetProperty("signalingServerOverride", out var value) &&
                    value.ValueKind == JsonValueKind.String && value.GetString() is { Length: > 0 } url)
                    return url;
            }
        }
        catch (Exception error) when (error is IOException or JsonException or InvalidOperationException) { }
        return OsmiumSettings.FixedSignalingServerUrl;
    }
}

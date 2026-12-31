using System.Diagnostics;
using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Update;

namespace Osmium.App.Services;

internal sealed record WindowsUpdatePlan(string Version, PendingUpdate? Chunks, InnoPackage? Installer);

internal sealed record InnoPackage(int Format, string Product, string Type, string Arch, string Version, string Url,
    string Sha256, long Size, long Issued, long Expires);

internal static partial class StartupWindowsUpdate
{
    private const long InstallerLimit = 400_000_000;

    private static InnoPackage VerifyInstaller(UpdateRelease release, InstallerSignature signed)
    {
        var payload = ReleaseIndex.VerifyInstallerPayload(
            new UpdateEnvelope(signed.KeyId, signed.Payload, signed.Signature), signed.PublicKey);
        var installer = JsonSerializer.Deserialize<InnoPackage>(payload, JsonSerializerOptions.Web)
            ?? throw new InvalidDataException();
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var uri = release.GetDownloadUri("installer");
        if (installer is not { Format: 1, Product: "Osmium", Type: "inno" } ||
            installer.Arch != ArchitectureName || installer.Version != release.Version || uri == null ||
            uri.OriginalString != installer.Url || !ValidInstallerUri(uri) ||
            !uri.AbsolutePath.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ||
            !ReleaseIndex.IsHash(installer.Sha256) || installer.Size is < 0 or > InstallerLimit ||
            installer.Issued <= 0 || installer.Issued > now + 600 || installer.Expires <= now ||
            installer.Expires <= installer.Issued || installer.Expires - installer.Issued > 86400)
            throw new InvalidDataException();
        return installer;
    }

    private static bool ValidInstallerUri(Uri uri) =>
        uri.IsAbsoluteUri && uri.Scheme == Uri.UriSchemeHttps && uri.Host.Length > 0 &&
        uri.UserInfo.Length == 0 && uri.Fragment.Length == 0 && !uri.IsLoopback;

    private static async Task DownloadInstallerAsync(InnoPackage package, string path,
        IProgress<UpdateProgress>? progress, CancellationToken token)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromMinutes(30));
        token = deadline.Token;
        using var client = new HttpClient(new HttpClientHandler
        {
            AllowAutoRedirect = false,
            UseCookies = false,
            Proxy = LocalProxyPolicy.Instance
        }) { Timeout = Timeout.InfiniteTimeSpan };
        var uri = new Uri(package.Url);
        progress?.Report(new(UpdateStage.DownloadInstaller, 0, package.Size));
        for (int hop = 0; hop <= 4; hop++)
        {
            if (!ValidInstallerUri(uri)) throw new InvalidDataException();
            using var response = await client.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, token).ConfigureAwait(false);
            if (response.StatusCode is HttpStatusCode.MovedPermanently or HttpStatusCode.Found or HttpStatusCode.SeeOther
                or HttpStatusCode.TemporaryRedirect or HttpStatusCode.PermanentRedirect)
            {
                uri = new Uri(uri, response.Headers.Location ?? throw new InvalidDataException());
                continue;
            }
            response.EnsureSuccessStatusCode();
            var length = response.Content.Headers.ContentLength;
            if (response.StatusCode != HttpStatusCode.OK || length is <= 0 or > InstallerLimit ||
                length.HasValue && package.Size != 0 && package.Size != length.Value) throw new InvalidDataException();
            long total = length ?? package.Size;
            await using var input = await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false);
            await using var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None,
                131072, FileOptions.Asynchronous | FileOptions.SequentialScan);
            var buffer = new byte[131072];
            long received = 0;
            int count;
            while ((count = await input.ReadAsync(buffer, token).ConfigureAwait(false)) > 0)
            {
                received += count;
                if (received > InstallerLimit || total > 0 && received > total) throw new InvalidDataException();
                await output.WriteAsync(buffer.AsMemory(0, count), token).ConfigureAwait(false);
                progress?.Report(new(UpdateStage.DownloadInstaller, received, total));
            }
            if (received == 0 || total > 0 && received != total) throw new InvalidDataException();
            return;
        }
        throw new HttpRequestException();
    }

    private static async Task<FileStream> OpenVerifiedInstallerAsync(InnoPackage package, string path,
        CancellationToken token)
    {
        ReleaseIndex.RequirePlainPath(path);
        var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 131072,
            FileOptions.Asynchronous | FileOptions.SequentialScan);
        try
        {
            if (file.Length is <= 0 or > InstallerLimit || package.Size > 0 && file.Length != package.Size)
                throw new InvalidDataException();
            var hash = await SHA256.HashDataAsync(file, token).ConfigureAwait(false);
            if (Convert.ToHexStringLower(hash) != package.Sha256) throw new InvalidDataException();
            var info = FileVersionInfo.GetVersionInfo(path);
            var fileVersion = new Version(info.FileMajorPart, info.FileMinorPart, info.FileBuildPart, info.FilePrivatePart);
            if (info.FileDescription != "Osmium Installer" || AppVersionInfo.ParseFourPart(package.Version) != fileVersion ||
                fileVersion <= AppVersionInfo.ParseFourPart(AppVersionInfo.Current))
                throw new InvalidDataException();
            return file;
        }
        catch
        {
            await file.DisposeAsync().ConfigureAwait(false);
            throw;
        }
    }

    private static void CleanOldInstallers(string directory)
    {
        try
        {
            foreach (var file in Directory.EnumerateFiles(directory, "Osmium_Setup_*.exe").Take(64))
            {
                if (!Guid.TryParseExact(Path.GetFileNameWithoutExtension(file)["Osmium_Setup_".Length..], "N", out _) ||
                    File.GetLastWriteTimeUtc(file) > DateTime.UtcNow.AddDays(-1)) continue;
                ReleaseIndex.RequirePlainPath(file);
                File.Delete(file);
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }

    private static async Task<RemoteUpdateStatus> LaunchInstallerAsync(InnoPackage package,
        Func<bool, RemoteUpdateStatus?>? blocked, IProgress<UpdateProgress>? progress, CancellationToken token,
        Func<Task<bool>>? beginRemoteDownload)
    {
        if (WindowsUpdateLocation.IsInstalling(Root) || WindowsUpdateLocation.RequiresRecovery(Root))
            return RemoteUpdateStatus.Busy;
        if (blocked?.Invoke(false) is { } initial) return initial;
        string state = ReleaseIndex.StateDirectory(Root);
        string directory = Path.Combine(state, "installers");
        string gate = UpdateHandoff.LockPath(state);
        ReleaseIndex.RequirePlainPath(gate);
        ReleaseIndex.RequirePlainPath(directory);
        Directory.CreateDirectory(directory);
        FileStream lease;
        try { lease = File.Open(gate, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
        catch (IOException) { return RemoteUpdateStatus.Busy; }
        using (lease)
        {
            if (beginRemoteDownload != null && !await beginRemoteDownload()) return RemoteUpdateStatus.Unavailable;
            CleanOldInstallers(directory);
            string path = Path.Combine(directory, $"Osmium_Setup_{Guid.NewGuid():N}.exe");
            bool launched = false;
            try
            {
                await DownloadInstallerAsync(package, path, progress, token);
                progress?.Report(new(UpdateStage.CheckInstaller, 0, 0));
                await using var verified = await OpenVerifiedInstallerAsync(package, path, token);
                token.ThrowIfCancellationRequested();
                if (package.Expires <= DateTimeOffset.UtcNow.ToUnixTimeSeconds()) throw new InvalidDataException();
                if (WindowsUpdateLocation.IsInstalling(Root) || WindowsUpdateLocation.RequiresRecovery(Root))
                    return RemoteUpdateStatus.Busy;
                if (blocked?.Invoke(true) is { } final) return final;
                token.ThrowIfCancellationRequested();
                progress?.Report(new(UpdateStage.LaunchInstaller, 0, 0));
                using var setup = Process.Start(new ProcessStartInfo(path)
                {
                    WorkingDirectory = Environment.SystemDirectory,
                    Arguments = beginRemoteDownload == null ? string.Empty : "/SP- /SILENT /NORESTART /OSMIUMREMOTEUPDATE=1",
                    UseShellExecute = true
                }) ?? throw new IOException();
                launched = true;
                return RemoteUpdateStatus.Started;
            }
            finally
            {
                if (!launched)
                {
                    try { File.Delete(path); }
                    catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
                }
            }
        }
    }

    private static async Task<string> DownloadGitHubChecksumAsync(
        string checksumsUrl, string assetName, CancellationToken token)
    {
        if (!Uri.TryCreate(checksumsUrl, UriKind.Absolute, out var uri) || !ValidInstallerUri(uri))
            throw new InvalidDataException();

        using var client = new HttpClient(new HttpClientHandler
        {
            AllowAutoRedirect = false,
            UseCookies = false,
            Proxy = LocalProxyPolicy.Instance
        }) { Timeout = TimeSpan.FromSeconds(30) };

        const int maxChecksumBytes = 65536;
        for (int hop = 0; hop <= 4; hop++)
        {
            if (!ValidInstallerUri(uri)) throw new InvalidDataException();
            using var response = await client.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, token).ConfigureAwait(false);
            if (response.StatusCode is HttpStatusCode.MovedPermanently or HttpStatusCode.Found or HttpStatusCode.SeeOther
                or HttpStatusCode.TemporaryRedirect or HttpStatusCode.PermanentRedirect)
            {
                uri = new Uri(uri, response.Headers.Location ?? throw new InvalidDataException());
                continue;
            }
            response.EnsureSuccessStatusCode();
            if (response.StatusCode != HttpStatusCode.OK ||
                response.Content.Headers.ContentLength is > maxChecksumBytes)
                throw new InvalidDataException();

            await using var stream = await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false);
            using var ms = new MemoryStream();
            var buf = new byte[4096];
            int read;
            while ((read = await stream.ReadAsync(buf, token).ConfigureAwait(false)) > 0)
            {
                if (ms.Length + read > maxChecksumBytes) throw new InvalidDataException();
                ms.Write(buf, 0, read);
            }

            string text = System.Text.Encoding.UTF8.GetString(ms.ToArray());
            foreach (string rawLine in text.Split('\n'))
            {
                string line = rawLine.Trim();
                if (line.Length == 0) continue;
                string[] parts = line.Split([' ', '\t'], StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 2) continue;
                string hash = parts[0].ToLowerInvariant();
                string fileName = parts[1].TrimStart('*');
                if (string.Equals(fileName, assetName, StringComparison.OrdinalIgnoreCase) &&
                    ReleaseIndex.IsHash(hash))
                {
                    return hash;
                }
            }
            throw new InvalidDataException("Missing SHA-256 entry for GitHub installer asset.");
        }
        throw new HttpRequestException();
    }

    private static async Task<FileStream> OpenVerifiedGitHubInstallerAsync(
        string expectedSha256, long expectedSize, string path, CancellationToken token)
    {
        ReleaseIndex.RequirePlainPath(path);
        var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 131072,
            FileOptions.Asynchronous | FileOptions.SequentialScan);
        try
        {
            if (file.Length is <= 0 or > InstallerLimit || (expectedSize > 0 && file.Length != expectedSize))
                throw new InvalidDataException();
            var hash = await SHA256.HashDataAsync(file, token).ConfigureAwait(false);
            if (Convert.ToHexStringLower(hash) != expectedSha256) throw new InvalidDataException();
            var info = FileVersionInfo.GetVersionInfo(path);
            if (info.FileDescription != "Osmium Installer")
                throw new InvalidDataException();
            return file;
        }
        catch
        {
            await file.DisposeAsync().ConfigureAwait(false);
            throw;
        }
    }

    internal static async Task<RemoteUpdateStatus> LaunchGitHubInstallerAsync(
        GitHubInstallerOffer offer,
        Func<bool, RemoteUpdateStatus?>? blocked,
        IProgress<UpdateProgress>? progress,
        CancellationToken token)
    {
        if (WindowsUpdateLocation.IsInstalling(Root) || WindowsUpdateLocation.RequiresRecovery(Root))
            return RemoteUpdateStatus.Busy;
        if (blocked?.Invoke(false) is { } initial) return initial;

        string state = ReleaseIndex.StateDirectory(Root);
        string directory = Path.Combine(state, "installers");
        string gate = UpdateHandoff.LockPath(state);
        ReleaseIndex.RequirePlainPath(gate);
        ReleaseIndex.RequirePlainPath(directory);
        Directory.CreateDirectory(directory);
        FileStream lease;
        try { lease = File.Open(gate, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
        catch (IOException) { return RemoteUpdateStatus.Busy; }
        using (lease)
        {
            CleanOldInstallers(directory);
            string path = Path.Combine(directory, $"Osmium_Setup_{Guid.NewGuid():N}.exe");
            bool launched = false;
            try
            {
                if (string.IsNullOrWhiteSpace(offer.ChecksumsUrl) ||
                    !Uri.TryCreate(offer.Url, UriKind.Absolute, out var installerUri) ||
                    !ValidInstallerUri(installerUri))
                    throw new InvalidDataException();

                progress?.Report(new(UpdateStage.DownloadInstaller, 0, offer.Size));
                string expectedSha256 = await DownloadGitHubChecksumAsync(
                    offer.ChecksumsUrl, offer.AssetName, token).ConfigureAwait(false);
                var pkg = new InnoPackage(1, "OsmiumX", "inno", ArchitectureName, offer.Version,
                    offer.Url, expectedSha256, offer.Size, 0, 0);
                await DownloadInstallerAsync(pkg, path, progress, token).ConfigureAwait(false);
                progress?.Report(new(UpdateStage.CheckInstaller, 0, 0));
                await using var verified = await OpenVerifiedGitHubInstallerAsync(
                    expectedSha256, offer.Size, path, token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested();
                if (WindowsUpdateLocation.IsInstalling(Root) || WindowsUpdateLocation.RequiresRecovery(Root))
                    return RemoteUpdateStatus.Busy;
                if (blocked?.Invoke(true) is { } final) return final;
                token.ThrowIfCancellationRequested();
                progress?.Report(new(UpdateStage.LaunchInstaller, 0, 0));
                using var setup = Process.Start(new ProcessStartInfo(path)
                {
                    WorkingDirectory = Environment.SystemDirectory,
                    Arguments = "/SP- /SILENT /NORESTART /OSMIUMREMOTEUPDATE=1",
                    UseShellExecute = true
                }) ?? throw new IOException();
                launched = true;
                return RemoteUpdateStatus.Started;
            }
            finally
            {
                if (!launched)
                {
                    try { File.Delete(path); }
                    catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
                }
            }
        }
    }
}

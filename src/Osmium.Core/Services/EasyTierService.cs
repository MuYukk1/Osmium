using System.Diagnostics;
using System.Globalization;
using System.IO.Compression;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Osmium.Core.Models;

namespace Osmium.Core.Services;

public enum EasyTierRoomState
{
    Stopped = 0,
    Downloading = 1,
    Starting = 2,
    Running = 3,
    Error = 4
}

public sealed record VirtualLanPeerInfo(
    string Hostname,
    string Ipv4,
    string Cidr,
    string Cost,
    bool IsLocal,
    bool IsDirectP2p,
    double? LatencyMs,
    string LossRate,
    string NatType,
    string TunnelProto,
    string Version);

public sealed record BootstrapNodeProbeResult(
    string Uri,
    bool Reachable,
    int? LatencyMs,
    string Protocol,
    string Error);

public sealed record VirtualLanSnapshot(
    EasyTierRoomState State,
    string RoomCode,
    string LocalIpv4,
    string LocalHostname,
    bool P2pOnly,
    bool UdpBroadcastEnabled,
    bool HasBinaries,
    string StatusMessage,
    string ErrorMessage,
    IReadOnlyList<VirtualLanPeerInfo> Peers);

public sealed class EasyTierService : IDisposable
{
    public const string BundledEasyTierVersion = "v2.7.2";
    private const string ActiveSessionFileName = "active_room_session.json";
    private const string RoomConfigFileName = "active_room.toml";

    public static readonly string[] DefaultPublicBootstrapNodes =
    [
        "tcp://public.easytier.cn:11010",
        "tcp://public.easytier.top:11010",
        "tcp://public2.easytier.cn:54321"
    ];

    private static readonly char[] RoomCodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".ToCharArray();

    private readonly SettingsService _settings;
    private readonly LoggingService _log;
    private readonly Osmium.Core.Network.LanRemoteService? _lanRemote;
    private readonly object _gate = new();
    private readonly SemaphoreSlim _opLock = new(1, 1);

    private EasyTierRoomState _state = EasyTierRoomState.Stopped;
    private string _roomCode = string.Empty;
    private string _localIpv4 = string.Empty;
    private string _localHostname = string.Empty;
    private string _statusMessage = string.Empty;
    private string _errorMessage = string.Empty;
    private bool _activeP2pOnly = true;
    private bool _activeUdpBroadcast = true;
    private bool _tempLanHosting;
    private int _rpcPort;
    private string _stopEventName = string.Empty;
    private Process? _ownedProcess;
    private IReadOnlyList<VirtualLanPeerInfo> _peers = [];
    private CancellationTokenSource? _pollCts;
    private Task? _pollTask;
    private bool _detachedForHandoff;
    private bool _disposed;

    public event Action<VirtualLanSnapshot>? StateChanged;

    public EasyTierService(SettingsService settings, LoggingService log, Osmium.Core.Network.LanRemoteService? lanRemote = null)
    {
        _settings = settings;
        _log = log;
        _lanRemote = lanRemote;
        TryAttachExistingSession();
    }

    public bool IsActive
    {
        get
        {
            lock (_gate)
            {
                return _state is EasyTierRoomState.Starting or EasyTierRoomState.Running or EasyTierRoomState.Downloading;
            }
        }
    }

    public VirtualLanSnapshot GetSnapshot()
    {
        lock (_gate)
        {
            return new VirtualLanSnapshot(
                _state,
                _roomCode,
                _localIpv4,
                _localHostname,
                _activeP2pOnly,
                _activeUdpBroadcast,
                TryResolveBinaries(out _, out _),
                _statusMessage,
                _errorMessage,
                _peers);
        }
    }

    public static string GenerateRoomCode()
    {
        Span<byte> bytes = stackalloc byte[8];
        RandomNumberGenerator.Fill(bytes);
        var sb = new StringBuilder(14);
        sb.Append("OSMX-");
        for (int i = 0; i < 8; i++)
        {
            if (i == 4) sb.Append('-');
            sb.Append(RoomCodeAlphabet[bytes[i] % RoomCodeAlphabet.Length]);
        }
        return sb.ToString();
    }

    public static string NormalizeRoomCode(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return string.Empty;
        string cleaned = Regex.Replace(raw.Trim().ToUpperInvariant(), @"[^A-Z0-9\-_]", string.Empty);
        return cleaned.Length > 48 ? cleaned[..48] : cleaned;
    }

    public static (string NetworkName, string NetworkSecret) DeriveNetworkIdentity(string normalizedRoomCode)
    {
        string lower = normalizedRoomCode.ToLowerInvariant();
        string networkName = $"osmx-{lower}";
        byte[] hash = SHA256.HashData(Encoding.UTF8.GetBytes($"OsmiumX.EasyTier.Room.v1:{lower}"));
        string secret = Convert.ToHexString(hash)[..32].ToLowerInvariant();
        return (networkName, secret);
    }

    public static IReadOnlyList<string> ParseBootstrapNodes(string? configuredText)
    {
        if (string.IsNullOrWhiteSpace(configuredText)) return DefaultPublicBootstrapNodes;
        var list = configuredText
            .Split(['\r', '\n', ',', ';'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Where(uri => uri.Contains("://", StringComparison.Ordinal))
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .Take(8)
            .ToArray();
        return list.Length > 0 ? list : DefaultPublicBootstrapNodes;
    }

    public static async Task<IReadOnlyList<BootstrapNodeProbeResult>> ProbeBootstrapNodesAsync(
        IEnumerable<string> uris,
        CancellationToken ct = default)
    {
        var unique = uris
            .Select(u => u?.Trim() ?? string.Empty)
            .Where(u => u.Contains("://", StringComparison.Ordinal))
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .Take(12)
            .ToArray();

        if (unique.Length == 0) unique = DefaultPublicBootstrapNodes;

        var tasks = unique.Select(uri => ProbeSingleNodeAsync(uri, ct));
        var results = await Task.WhenAll(tasks).ConfigureAwait(false);
        return results
            .OrderByDescending(r => r.Reachable)
            .ThenBy(r => r.LatencyMs ?? int.MaxValue)
            .ToArray();
    }

    private static async Task<BootstrapNodeProbeResult> ProbeSingleNodeAsync(string rawUri, CancellationToken ct)
    {
        if (!Uri.TryCreate(rawUri, UriKind.Absolute, out var parsed) || string.IsNullOrWhiteSpace(parsed.Host))
        {
            return new BootstrapNodeProbeResult(rawUri, false, null, string.Empty, "Invalid URI");
        }

        string scheme = parsed.Scheme.ToLowerInvariant();
        int port = parsed.Port > 0 ? parsed.Port : scheme switch
        {
            "wss" or "https" => 443,
            "ws" or "http" => 80,
            _ => 11010
        };

        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeoutCts.CancelAfter(2500);

        if (scheme is "tcp" or "tls" or "ws" or "wss")
        {
            try
            {
                using var tcp = new TcpClient();
                var sw = Stopwatch.StartNew();
                await tcp.ConnectAsync(parsed.Host, port, timeoutCts.Token).ConfigureAwait(false);
                sw.Stop();
                int rtt = Math.Max(1, (int)Math.Round(sw.Elapsed.TotalMilliseconds));
                return new BootstrapNodeProbeResult(rawUri, true, rtt, scheme.ToUpperInvariant(), string.Empty);
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            {
                return new BootstrapNodeProbeResult(rawUri, false, null, scheme.ToUpperInvariant(), "Timeout");
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                return new BootstrapNodeProbeResult(rawUri, false, null, scheme.ToUpperInvariant(), ex.GetType().Name);
            }
        }

        // For udp://, wg://, quic:// etc., use ICMP ping to measure host reachability & RTT.
        try
        {
            using var ping = new Ping();
            var reply = await ping.SendPingAsync(parsed.Host, 2500).WaitAsync(timeoutCts.Token).ConfigureAwait(false);
            if (reply.Status == IPStatus.Success)
            {
                int rtt = Math.Max(1, (int)reply.RoundtripTime);
                return new BootstrapNodeProbeResult(rawUri, true, rtt, scheme.ToUpperInvariant(), string.Empty);
            }
            return new BootstrapNodeProbeResult(rawUri, false, null, scheme.ToUpperInvariant(), reply.Status.ToString());
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            return new BootstrapNodeProbeResult(rawUri, false, null, scheme.ToUpperInvariant(), "Timeout");
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            return new BootstrapNodeProbeResult(rawUri, false, null, scheme.ToUpperInvariant(), ex.GetType().Name);
        }
    }

    public bool TryResolveBinaries(out string corePath, out string cliPath)
    {
        string bundledDir = Path.Combine(AppContext.BaseDirectory, "easytier");
        if (HasBinariesInDir(bundledDir, out corePath, out cliPath)) return true;

        string dataDir = GetEasyTierDataDir();
        if (HasBinariesInDir(dataDir, out corePath, out cliPath)) return true;

        corePath = string.Empty;
        cliPath = string.Empty;
        return false;
    }

    private static bool HasBinariesInDir(string dir, out string corePath, out string cliPath)
    {
        corePath = Path.Combine(dir, "easytier-core.exe");
        cliPath = Path.Combine(dir, "easytier-cli.exe");
        return File.Exists(corePath) && File.Exists(cliPath);
    }

    private string GetEasyTierDataDir() => Path.Combine(_settings.DataDirectory, "easytier");
    private string GetActiveSessionFilePath() => Path.Combine(GetEasyTierDataDir(), ActiveSessionFileName);

    public async Task<(bool Ok, string Error)> EnsureBinariesAsync(CancellationToken ct = default)
    {
        if (TryResolveBinaries(out _, out _)) return (true, string.Empty);

        string arch = RuntimeInformation.OSArchitecture == Architecture.Arm64 ? "arm64" : "x86_64";
        string asset = $"easytier-windows-{arch}-{BundledEasyTierVersion}.zip";
        string officialUrl = $"https://github.com/EasyTier/EasyTier/releases/download/{BundledEasyTierVersion}/{asset}";
        string mirrorUrl = $"https://cdn.gh-proxy.org/{officialUrl}";

        string targetDir = GetEasyTierDataDir();
        Directory.CreateDirectory(targetDir);
        string stageDir = Path.Combine(targetDir, $".dl-{Guid.NewGuid():N}");
        Directory.CreateDirectory(stageDir);

        UpdateState(EasyTierRoomState.Downloading, status: $"Downloading EasyTier {BundledEasyTierVersion}...", error: string.Empty);

        try
        {
            string archivePath = Path.Combine(stageDir, asset);
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(120) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("OsmiumX/1.4");

            Exception? lastEx = null;
            bool downloaded = false;
            foreach (string url in new[] { officialUrl, mirrorUrl })
            {
                try
                {
                    _log.Info($"Downloading EasyTier runtime from {url}");
                    using var resp = await http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
                    resp.EnsureSuccessStatusCode();
                    await using var fs = File.Create(archivePath);
                    await resp.Content.CopyToAsync(fs, ct).ConfigureAwait(false);
                    downloaded = true;
                    break;
                }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    lastEx = ex;
                    _log.Warn($"EasyTier download attempt failed ({url}): {ex.Message}");
                }
            }

            if (!downloaded)
            {
                string msg = $"Failed to download EasyTier: {lastEx?.Message}";
                UpdateState(EasyTierRoomState.Error, status: string.Empty, error: msg);
                return (false, msg);
            }

            string extractDir = Path.Combine(stageDir, "unpacked");
            ZipFile.ExtractToDirectory(archivePath, extractDir, overwriteFiles: true);
            string? coreFound = Directory.EnumerateFiles(extractDir, "easytier-core.exe", SearchOption.AllDirectories).FirstOrDefault();
            if (string.IsNullOrEmpty(coreFound))
            {
                const string msg = "Downloaded archive does not contain easytier-core.exe";
                UpdateState(EasyTierRoomState.Error, status: string.Empty, error: msg);
                return (false, msg);
            }

            string srcFolder = Path.GetDirectoryName(coreFound)!;
            foreach (string file in Directory.EnumerateFiles(srcFolder))
            {
                string dst = Path.Combine(targetDir, Path.GetFileName(file));
                File.Copy(file, dst, overwrite: true);
            }

            return TryResolveBinaries(out _, out _)
                ? (true, string.Empty)
                : (false, "EasyTier binaries missing after extraction");
        }
        catch (OperationCanceledException)
        {
            UpdateState(EasyTierRoomState.Stopped, status: string.Empty, error: string.Empty);
            return (false, "Cancelled");
        }
        catch (Exception ex)
        {
            string msg = $"EasyTier installation failed: {ex.Message}";
            UpdateState(EasyTierRoomState.Error, status: string.Empty, error: msg);
            return (false, msg);
        }
        finally
        {
            try { Directory.Delete(stageDir, recursive: true); } catch { }
        }
    }

    public async Task<(bool Ok, string Error)> JoinRoomAsync(
        string rawRoomCode,
        bool? p2pOnlyOverride = null,
        bool? udpBroadcastOverride = null,
        string? customNodesOverride = null,
        CancellationToken ct = default)
    {
        string code = NormalizeRoomCode(rawRoomCode);
        if (code.Length < 4)
        {
            return (false, "Room code must be at least 4 characters.");
        }

        await _opLock.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            await StopInternalAsync().ConfigureAwait(false);

            var (binOk, binErr) = await EnsureBinariesAsync(ct).ConfigureAwait(false);
            if (!binOk || !TryResolveBinaries(out string corePath, out string cliPath))
            {
                return (false, string.IsNullOrEmpty(binErr) ? "EasyTier runtime unavailable." : binErr);
            }

            var s = _settings.Settings;
            bool p2pOnly = p2pOnlyOverride ?? s.VirtualLanP2pOnly;
            bool udpBroadcast = udpBroadcastOverride ?? s.VirtualLanUdpBroadcast;
            var nodes = ParseBootstrapNodes(customNodesOverride ?? s.VirtualLanBootstrapNodes);
            string hostname = SanitizeHostname(_settings.Identity.DeviceName);
            int rpcPort = AllocateLoopbackPort();
            var (netName, netSecret) = DeriveNetworkIdentity(code);

            string dataDir = GetEasyTierDataDir();
            Directory.CreateDirectory(dataDir);
            string configPath = Path.Combine(dataDir, RoomConfigFileName);
            string toml = BuildRoomToml(hostname, netName, netSecret, rpcPort, p2pOnly, udpBroadcast, nodes);
            File.WriteAllText(configPath, toml, new UTF8Encoding(false));

            string stopEventName = $@"Global\OsmiumEasyTierStop_{Guid.NewGuid():N}";
            lock (_gate)
            {
                _roomCode = code;
                _localHostname = hostname;
                _localIpv4 = string.Empty;
                _activeP2pOnly = p2pOnly;
                _activeUdpBroadcast = udpBroadcast;
                _rpcPort = rpcPort;
                _stopEventName = stopEventName;
                _peers = [];
            }
            UpdateState(EasyTierRoomState.Starting, status: "Starting EasyTier virtual network...", error: string.Empty);

            var (launched, launchErr) = StartEasyTierHostProcess(corePath, configPath, stopEventName,
                elevate: !IsCurrentProcessElevated());

            if (!launched)
            {
                UpdateState(EasyTierRoomState.Error, status: string.Empty, error: launchErr);
                return (false, launchErr);
            }

            PersistActiveSession(new ActiveRoomSession(code, hostname, rpcPort, stopEventName, p2pOnly, udpBroadcast, false));
            RecordRecentRoom(code);

            // Wait up to 8 seconds for RPC portal to respond.
            bool rpcReady = false;
            for (int i = 0; i < 20 && !ct.IsCancellationRequested; i++)
            {
                await Task.Delay(350, ct).ConfigureAwait(false);
                if (IsOwnedProcessExited())
                {
                    const string exitErr = "EasyTier exited unexpectedly during startup.";
                    await StopInternalAsync().ConfigureAwait(false);
                    UpdateState(EasyTierRoomState.Error, status: string.Empty, error: exitErr);
                    return (false, exitErr);
                }

                var polled = await QueryPeersAsync(cliPath, rpcPort, ct).ConfigureAwait(false);
                if (polled != null)
                {
                    rpcReady = true;
                    ApplyPolledPeers(polled);
                    break;
                }
            }

            if (!rpcReady)
            {
                const string timeoutErr = "EasyTier RPC portal did not respond in time. Please check firewall/UAC or try different nodes.";
                _log.Warn($"EasyTier RPC portal 127.0.0.1:{rpcPort} did not respond within startup timeout; cleaning up.");
                await StopInternalAsync().ConfigureAwait(false);
                UpdateState(EasyTierRoomState.Error, status: string.Empty, error: timeoutErr);
                return (false, timeoutErr);
            }

            bool tempLanHosting = EnsureTemporaryLanHosting();
            lock (_gate) _tempLanHosting = tempLanHosting;
            PersistActiveSession(new ActiveRoomSession(code, hostname, rpcPort, stopEventName, p2pOnly, udpBroadcast, tempLanHosting));

            StartPollingLoop(cliPath, rpcPort);
            return (true, string.Empty);
        }
        catch (OperationCanceledException)
        {
            await StopInternalAsync().ConfigureAwait(false);
            return (false, "Cancelled");
        }
        catch (Exception ex)
        {
            _log.Error($"EasyTier join failed: {ex}");
            UpdateState(EasyTierRoomState.Error, status: string.Empty, error: ex.Message);
            return (false, ex.Message);
        }
        finally
        {
            _opLock.Release();
        }
    }

    public async Task LeaveRoomAsync()
    {
        await _opLock.WaitAsync().ConfigureAwait(false);
        try
        {
            await StopInternalAsync().ConfigureAwait(false);
        }
        finally
        {
            _opLock.Release();
        }
    }

    // Invoked by Program.cs when launched with `--easytier-host`.
    public static int RunElevatedEasyTierHost(string corePath, string configPath, string stopEventName)
    {
        if (string.IsNullOrWhiteSpace(corePath) || !File.Exists(corePath) ||
            string.IsNullOrWhiteSpace(configPath) || !File.Exists(configPath) ||
            string.IsNullOrWhiteSpace(stopEventName))
        {
            return 2;
        }

        EnsureFirewallAllowRule(corePath);

        IntPtr stopEvt = ServiceAutoStartHelper.CreateSharedEvent(stopEventName, manualReset: true, initialState: false);
        Microsoft.Win32.SafeHandles.SafeFileHandle? job = null;
        try
        {
            string workDir = Path.GetDirectoryName(corePath) ?? AppContext.BaseDirectory;
            var cmd = new StringBuilder($"\"{corePath}\" -c \"{configPath}\" --console-log-level warn");
            job = WindowsProcessJob.Start(corePath, cmd, workDir);

            while (true)
            {
                if (ServiceAutoStartHelper.IsNativeEventSignaled(stopEvt))
                {
                    return 0;
                }
                if (WindowsProcessJob.ProcessIds(job).Count == 0)
                {
                    return 0;
                }
                Thread.Sleep(200);
            }
        }
        catch
        {
            return 1;
        }
        finally
        {
            job?.Dispose();
            ServiceAutoStartHelper.CloseNativeHandle(stopEvt);
        }
    }

    public static void EnsureFirewallAllowRule(string corePath)
    {
        try
        {
            string ruleName = "OsmiumX EasyTier P2P";
            var check = Process.Start(new ProcessStartInfo
            {
                FileName = "netsh",
                Arguments = $"advfirewall firewall show rule name=\"{ruleName}\" verbose",
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true
            });
            if (check != null)
            {
                string ruleOut = check.StandardOutput.ReadToEnd();
                check.WaitForExit(3000);
                if (check.ExitCode == 0)
                {
                    if (ruleOut.Contains(corePath, StringComparison.OrdinalIgnoreCase)) return;
                    // Stale rule pointing to an older build/path: replace it so EasyTier is not blocked.
                    var del = Process.Start(new ProcessStartInfo
                    {
                        FileName = "netsh",
                        Arguments = $"advfirewall firewall delete rule name=\"{ruleName}\"",
                        UseShellExecute = false,
                        CreateNoWindow = true
                    });
                    del?.WaitForExit(3000);
                }
            }

            var add = Process.Start(new ProcessStartInfo
            {
                FileName = "netsh",
                Arguments = $"advfirewall firewall add rule name=\"{ruleName}\" dir=in action=allow program=\"{corePath}\" enable=yes profile=any",
                UseShellExecute = false,
                CreateNoWindow = true
            });
            add?.WaitForExit(4000);
        }
        catch
        {
        }
    }

    private (bool Ok, string Error) StartEasyTierHostProcess(string corePath, string configPath, string stopEventName, bool elevate)
    {
        try
        {
            string? exePath = Environment.ProcessPath;
            if (string.IsNullOrWhiteSpace(exePath))
                return (false, "Unable to locate Osmium.exe for virtual LAN host.");

            var psi = new ProcessStartInfo
            {
                FileName = exePath,
                Arguments = $"--easytier-host --et-core \"{corePath}\" --et-config \"{configPath}\" --et-stop-event \"{stopEventName}\"",
                UseShellExecute = elevate,
                CreateNoWindow = !elevate,
                WindowStyle = ProcessWindowStyle.Hidden
            };
            if (elevate)
            {
                psi.Verb = "runas";
            }
            var proc = Process.Start(psi);
            if (proc == null) return (false, "EasyTier host process did not start.");
            lock (_gate)
            {
                _ownedProcess = proc;
            }
            return (true, string.Empty);
        }
        catch (System.ComponentModel.Win32Exception ex) when (ex.NativeErrorCode == 1223)
        {
            return (false, "Administrator permission (UAC) is required to create the virtual LAN adapter.");
        }
        catch (Exception ex)
        {
            return (false, $"Failed to start EasyTier host: {ex.Message}");
        }
    }

    private void StartPollingLoop(string cliPath, int rpcPort)
    {
        StopPollingLoop();
        var cts = new CancellationTokenSource();
        _pollCts = cts;
        _pollTask = Task.Run(async () =>
        {
            int consecutiveFailures = 0;
            while (!cts.IsCancellationRequested)
            {
                try
                {
                    var polled = await QueryPeersAsync(cliPath, rpcPort, cts.Token).ConfigureAwait(false);
                    if (polled != null)
                    {
                        consecutiveFailures = 0;
                        ApplyPolledPeers(polled);
                    }
                    else
                    {
                        consecutiveFailures++;
                        if (IsOwnedProcessExited())
                        {
                            bool restoreTempHosting;
                            lock (_gate)
                            {
                                restoreTempHosting = _tempLanHosting;
                                _tempLanHosting = false;
                                _roomCode = string.Empty;
                                _localIpv4 = string.Empty;
                                _rpcPort = 0;
                                _stopEventName = string.Empty;
                                _peers = [];
                            }
                            if (restoreTempHosting) RestoreTemporaryLanHosting();
                            ClearActiveSessionFile();
                            UpdateState(EasyTierRoomState.Stopped, status: string.Empty,
                                error: "EasyTier process exited.");
                            break;
                        }
                        if (consecutiveFailures >= 5)
                        {
                            // Keep active_room_session.json intact when core exit is unconfirmed so
                            // the user can still leave/clean up the room cleanly instead of orphaning it.
                            UpdateState(EasyTierRoomState.Error, status: string.Empty,
                                error: "Lost contact with EasyTier RPC portal.");
                        }
                    }
                }
                catch (OperationCanceledException)
                {
                    break;
                }
                catch
                {
                }

                try { await Task.Delay(2000, cts.Token).ConfigureAwait(false); }
                catch (OperationCanceledException) { break; }
            }
        });
    }

    private void StopPollingLoop()
    {
        var cts = Interlocked.Exchange(ref _pollCts, null);
        if (cts != null)
        {
            try { cts.Cancel(); } catch { }
            cts.Dispose();
        }
        _pollTask = null;
    }

    private async Task StopInternalAsync()
    {
        StopPollingLoop();

        string stopEvt;
        Process? proc;
        bool restoreTempHosting;
        lock (_gate)
        {
            stopEvt = _stopEventName;
            _stopEventName = string.Empty;
            proc = _ownedProcess;
            _ownedProcess = null;
            restoreTempHosting = _tempLanHosting;
            _tempLanHosting = false;
            _roomCode = string.Empty;
            _localIpv4 = string.Empty;
            _rpcPort = 0;
            _peers = [];
        }

        if (restoreTempHosting) RestoreTemporaryLanHosting();

        if (!string.IsNullOrEmpty(stopEvt))
        {
            ServiceAutoStartHelper.SignalEventByName(stopEvt);
        }

        if (proc != null)
        {
            try
            {
                if (!proc.HasExited)
                {
                    await Task.Run(() =>
                    {
                        if (!proc.WaitForExit(1800))
                        {
                            try { proc.Kill(entireProcessTree: true); } catch { }
                            proc.WaitForExit(1500);
                        }
                    }).ConfigureAwait(false);
                }
            }
            catch { }
            finally
            {
                proc.Dispose();
            }
        }

        ClearActiveSessionFile();
        UpdateState(EasyTierRoomState.Stopped, status: string.Empty, error: string.Empty);
    }

    private bool IsOwnedProcessExited()
    {
        lock (_gate)
        {
            if (_ownedProcess == null) return false;
            try { return _ownedProcess.HasExited; }
            catch { return false; }
        }
    }

    private void ApplyPolledPeers(IReadOnlyList<VirtualLanPeerInfo> peers)
    {
        string localIp = peers.FirstOrDefault(p => p.IsLocal)?.Ipv4 ?? string.Empty;
        lock (_gate)
        {
            if (!string.IsNullOrEmpty(localIp)) _localIpv4 = localIp;
            _peers = peers;
            _state = EasyTierRoomState.Running;
            _errorMessage = string.Empty;
            int remoteCount = peers.Count(p => !p.IsLocal);
            _statusMessage = remoteCount > 0 ? $"P2P room active ({remoteCount} peers)" : "Room active (waiting for peers)";
        }
        NotifyStateChanged();
    }

    private async Task<IReadOnlyList<VirtualLanPeerInfo>?> QueryPeersAsync(string cliPath, int rpcPort, CancellationToken ct)
    {
        Process? proc = null;
        try
        {
            var psi = new ProcessStartInfo
            {
                FileName = cliPath,
                Arguments = $"-p 127.0.0.1:{rpcPort} -o json peer list",
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8
            };
            proc = Process.Start(psi);
            if (proc == null) return null;

            using var waitCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            waitCts.CancelAfter(3000);

            string output = await proc.StandardOutput.ReadToEndAsync(waitCts.Token).ConfigureAwait(false);
            await proc.WaitForExitAsync(waitCts.Token).ConfigureAwait(false);
            if (proc.ExitCode != 0 || string.IsNullOrWhiteSpace(output)) return null;

            return ParsePeerListJson(output);
        }
        catch
        {
            if (proc != null)
            {
                try { if (!proc.HasExited) proc.Kill(entireProcessTree: true); } catch { }
            }
            return null;
        }
        finally
        {
            proc?.Dispose();
        }
    }

    internal static IReadOnlyList<VirtualLanPeerInfo> ParsePeerListJson(string json)
    {
        var result = new List<VirtualLanPeerInfo>();
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.ValueKind != JsonValueKind.Array) return result;

        foreach (var elem in doc.RootElement.EnumerateArray())
        {
            string cidr = GetJsonString(elem, "cidr");
            string ipv4 = GetJsonString(elem, "ipv4");
            if (string.IsNullOrEmpty(ipv4) && !string.IsNullOrEmpty(cidr))
            {
                int slash = cidr.IndexOf('/');
                ipv4 = slash > 0 ? cidr[..slash] : cidr;
            }
            string hostname = GetJsonString(elem, "hostname");
            string cost = GetJsonString(elem, "cost");
            string latStr = GetJsonString(elem, "lat_ms");
            string loss = GetJsonString(elem, "loss_rate");
            string nat = GetJsonString(elem, "nat_type");
            string proto = GetJsonString(elem, "tunnel_proto");
            string ver = GetJsonString(elem, "version");

            bool isLocal = string.Equals(cost, "Local", StringComparison.OrdinalIgnoreCase);
            bool isDirect = string.Equals(cost, "p2p", StringComparison.OrdinalIgnoreCase) ||
                            string.Equals(cost, "ring", StringComparison.OrdinalIgnoreCase);
            double? latMs = double.TryParse(latStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double parsedLat) && parsedLat >= 0
                ? parsedLat
                : null;

            // Skip public bootstrap relay server entries that have no virtual IP in our room subnet.
            if (!isLocal && string.IsNullOrWhiteSpace(ipv4) && hostname.StartsWith("PublicServer_", StringComparison.OrdinalIgnoreCase))
                continue;

            result.Add(new VirtualLanPeerInfo(
                Hostname: string.IsNullOrWhiteSpace(hostname) ? ipv4 : hostname,
                Ipv4: ipv4,
                Cidr: cidr,
                Cost: cost,
                IsLocal: isLocal,
                IsDirectP2p: isDirect,
                LatencyMs: latMs,
                LossRate: string.IsNullOrWhiteSpace(loss) ? "0%" : loss,
                NatType: nat,
                TunnelProto: proto,
                Version: ver));
        }

        return result
            .OrderByDescending(p => p.IsLocal)
            .ThenByDescending(p => p.IsDirectP2p)
            .ThenBy(p => p.Hostname, StringComparer.CurrentCultureIgnoreCase)
            .ToArray();
    }

    private static string GetJsonString(JsonElement elem, string prop)
    {
        if (!elem.TryGetProperty(prop, out var val)) return string.Empty;
        return val.ValueKind switch
        {
            JsonValueKind.String => val.GetString() ?? string.Empty,
            JsonValueKind.Number => val.GetRawText(),
            _ => string.Empty
        };
    }

    private void TryAttachExistingSession()
    {
        try
        {
            string path = GetActiveSessionFilePath();
            if (!File.Exists(path) || !TryResolveBinaries(out _, out string cliPath)) return;
            var saved = JsonSerializer.Deserialize<ActiveRoomSession>(File.ReadAllText(path));
            if (saved == null || saved.RpcPort <= 0 || string.IsNullOrWhiteSpace(saved.RoomCode)) return;

            lock (_gate)
            {
                _roomCode = saved.RoomCode;
                _localHostname = saved.Hostname;
                _rpcPort = saved.RpcPort;
                _stopEventName = saved.StopEventName;
                _activeP2pOnly = saved.P2pOnly;
                _activeUdpBroadcast = saved.UdpBroadcast;
                _tempLanHosting = saved.TempLanHosting;
                _state = EasyTierRoomState.Starting;
            }
            if (saved.TempLanHosting) EnsureTemporaryLanHosting();
            StartPollingLoop(cliPath, saved.RpcPort);
        }
        catch
        {
        }
    }

    private bool EnsureTemporaryLanHosting()
    {
        if (_lanRemote == null) return false;
        if (_lanRemote.IsHosting) return !_settings.Settings.AllowLanRemoteControl;
        try
        {
            _lanRemote.SetHosting(true, _settings.Settings.LanListenPort);
            return !_settings.Settings.AllowLanRemoteControl;
        }
        catch (Exception ex)
        {
            _log.Warn($"Temporary LAN hosting for Virtual LAN failed: {ex.Message}");
            return false;
        }
    }

    private void RestoreTemporaryLanHosting()
    {
        if (_lanRemote == null || _settings.Settings.AllowLanRemoteControl) return;
        try
        {
            _lanRemote.SetHosting(false, _settings.Settings.LanListenPort);
        }
        catch (Exception ex)
        {
            _log.Warn($"Restoring LAN hosting state after leaving Virtual LAN failed: {ex.Message}");
        }
    }

    private void PersistActiveSession(ActiveRoomSession session)
    {
        try
        {
            Directory.CreateDirectory(GetEasyTierDataDir());
            File.WriteAllText(GetActiveSessionFilePath(), JsonSerializer.Serialize(session));
        }
        catch { }
    }

    private void ClearActiveSessionFile()
    {
        try
        {
            string path = GetActiveSessionFilePath();
            if (File.Exists(path)) File.Delete(path);
        }
        catch { }
    }

    private void RecordRecentRoom(string roomCode)
    {
        try
        {
            var list = _settings.Settings.RecentVirtualLanRooms ??= [];
            var existing = list.FirstOrDefault(r => string.Equals(r.RoomCode, roomCode, StringComparison.OrdinalIgnoreCase));
            list.RemoveAll(r => string.Equals(r.RoomCode, roomCode, StringComparison.OrdinalIgnoreCase));
            list.Insert(0, new VirtualLanRoomRecord
            {
                RoomCode = roomCode,
                Label = existing?.Label ?? string.Empty,
                LastJoinedAt = DateTimeOffset.UtcNow
            });
            if (list.Count > 8) list.RemoveRange(8, list.Count - 8);
            _settings.SaveSettings();
        }
        catch { }
    }

    private static string BuildRoomToml(
        string hostname,
        string networkName,
        string networkSecret,
        int rpcPort,
        bool p2pOnly,
        bool udpBroadcast,
        IReadOnlyList<string> bootstrapNodes)
    {
        var sb = new StringBuilder();
        sb.AppendLine("instance_name = \"osmiumx\"");
        sb.AppendLine($"hostname = \"{EscapeToml(hostname)}\"");
        sb.AppendLine("dhcp = true");
        sb.AppendLine($"rpc_portal = \"127.0.0.1:{rpcPort}\"");
        sb.AppendLine();
        sb.AppendLine("[network_identity]");
        sb.AppendLine($"network_name = \"{EscapeToml(networkName)}\"");
        sb.AppendLine($"network_secret = \"{EscapeToml(networkSecret)}\"");
        sb.AppendLine();
        foreach (string uri in bootstrapNodes)
        {
            sb.AppendLine("[[peer]]");
            sb.AppendLine($"uri = \"{EscapeToml(uri)}\"");
            sb.AppendLine();
        }
        sb.AppendLine("[flags]");
        sb.AppendLine("dev_name = \"OsmiumLAN\"");
        sb.AppendLine("enable_encryption = true");
        sb.AppendLine("enable_ipv6 = true");
        sb.AppendLine("latency_first = true");
        sb.AppendLine($"p2p_only = {(p2pOnly ? "true" : "false")}");
        sb.AppendLine($"enable_udp_broadcast_relay = {(udpBroadcast ? "true" : "false")}");
        sb.AppendLine("enable_kcp_proxy = false");
        sb.AppendLine("disable_kcp_input = true");
        sb.AppendLine("enable_quic_proxy = false");
        sb.AppendLine("disable_quic_input = true");
        sb.AppendLine("multi_thread_count = 2");
        return sb.ToString();
    }

    private static string EscapeToml(string value) =>
        value.Replace("\\", "\\\\", StringComparison.Ordinal).Replace("\"", "\\\"", StringComparison.Ordinal);

    private static string SanitizeHostname(string? raw)
    {
        string cleaned = Regex.Replace((raw ?? Environment.MachineName).Trim(), @"[^a-zA-Z0-9\-_]", "-");
        cleaned = cleaned.Trim('-');
        if (string.IsNullOrEmpty(cleaned)) cleaned = "osmium-node";
        return cleaned.Length > 32 ? cleaned[..32] : cleaned;
    }

    private static int AllocateLoopbackPort()
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        return ((IPEndPoint)listener.LocalEndpoint).Port;
    }

    private static bool IsCurrentProcessElevated()
    {
        try
        {
            using var identity = WindowsIdentity.GetCurrent();
            return new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator);
        }
        catch
        {
            return false;
        }
    }

    private void UpdateState(EasyTierRoomState state, string status, string error)
    {
        lock (_gate)
        {
            _state = state;
            _statusMessage = status;
            _errorMessage = error;
        }
        NotifyStateChanged();
    }

    private void NotifyStateChanged()
    {
        try
        {
            StateChanged?.Invoke(GetSnapshot());
        }
        catch { }
    }

    // Call before handing off UI process to --tray-host (or vice versa) so an active
    // EasyTier room and active_room_session.json survive uninterrupted for the new owner.
    public void DetachForHandoff()
    {
        StopPollingLoop();
        lock (_gate)
        {
            _detachedForHandoff = true;
            _stopEventName = string.Empty;
            _ownedProcess?.Dispose();
            _ownedProcess = null;
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        bool detached;
        lock (_gate) detached = _detachedForHandoff;
        if (detached)
        {
            StopPollingLoop();
            _opLock.Dispose();
            return;
        }
        try
        {
            StopInternalAsync().GetAwaiter().GetResult();
        }
        catch { }
        _opLock.Dispose();
    }

    private sealed record ActiveRoomSession(
        string RoomCode,
        string Hostname,
        int RpcPort,
        string StopEventName,
        bool P2pOnly,
        bool UdpBroadcast,
        bool TempLanHosting = false);
}

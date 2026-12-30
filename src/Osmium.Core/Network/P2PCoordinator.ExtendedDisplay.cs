using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed class ExtendedDisplaySessionInfo
{
    public required string SessionId { get; init; }
    public required string ClientDeviceId { get; init; }
    public required string ClientDeviceName { get; init; }
    public uint SlotId { get; init; }
    public int DisplayIndex { get; init; }
    public string DeviceName { get; init; } = string.Empty;
    public int Width { get; init; }
    public int Height { get; init; }
    public int RefreshRate { get; init; }
    public int TransportRoute { get; init; }
    public DateTime StartedAtUtc { get; init; }
}

public sealed partial class P2PCoordinator : IDisposable
{
    private const int MaxConcurrentExtendedDisplays = 8;

    private sealed class ExtendedDisplayRuntime
    {
        public required ExtendedDisplaySessionInfo Info;
        public OsmiumVirtualDisplayPlacement? InitialPlacement;
        public IntPtr HostHandle;
        public IntPtr Transport;
        public CloudRelayTransport? Relay;
        public DirectRelayRecovery? RelayRecovery;
        public OsmiumHostStatsDelegate? StatsCb;
        public OsmiumHostEndedDelegate? EndedCb;
        public OsmiumLogDelegate? LogCb;
        public int CleanedUp;
    }

    private readonly ConcurrentDictionary<string, ExtendedDisplayRuntime> _extendedDisplays =
        new(StringComparer.OrdinalIgnoreCase);

    private readonly SemaphoreSlim _vddInstallGate = new(1, 1);

    public event Action? ExtendedDisplaysChanged;

    public IReadOnlyList<ExtendedDisplaySessionInfo> GetActiveExtendedDisplays()
    {
        return _extendedDisplays.Values
            .Select(r => r.Info)
            .OrderBy(i => i.StartedAtUtc)
            .ToList();
    }

    public bool IsDeviceExtendedDisplayActive(string deviceId)
    {
        string norm = DeviceIdentity.NormalizeDeviceId(deviceId);
        if (string.IsNullOrEmpty(norm)) return false;
        return _extendedDisplays.Values.Any(r =>
            string.Equals(r.Info.ClientDeviceId, norm, StringComparison.OrdinalIgnoreCase));
    }

    public ExtendedDisplaySessionInfo? FindExtendedDisplayByDevice(string deviceId)
    {
        string norm = DeviceIdentity.NormalizeDeviceId(deviceId);
        if (string.IsNullOrEmpty(norm)) return null;
        return _extendedDisplays.Values
            .FirstOrDefault(r => string.Equals(r.Info.ClientDeviceId, norm, StringComparison.OrdinalIgnoreCase))
            ?.Info;
    }

    public bool IsVirtualDisplayDriverReady(out bool installed, out int activeCount)
    {
        installed = false;
        activeCount = 0;
        try
        {
            if (NativeMethods.Osmium_GetVirtualDisplayDriverStatus(out int inst, out int ready, out int count) != 0)
            {
                installed = inst != 0;
                if (WindowsCompatibility.SupportsVirtualDisplay)
                {
                    activeCount = count;
                    return ready != 0;
                }
            }
        }
        catch
        {
        }

        return false;
    }

    public async Task<bool> EnsureVirtualDisplayDriverInstalledAsync()
    {
        if (!WindowsCompatibility.SupportsVirtualDisplay) return false;
        if (IsVirtualDisplayDriverReady(out _, out _)) return true;

        await _vddInstallGate.WaitAsync().ConfigureAwait(false);
        try
        {
            if (IsVirtualDisplayDriverReady(out _, out _)) return true;
            return await Task.Run(() => NativeMethods.Osmium_InstallVirtualDisplayDriver() != 0).ConfigureAwait(false);
        }
        finally
        {
            _vddInstallGate.Release();
        }
    }

    public static bool CanInviteAsExtendedDisplay(AccountDeviceDto peer) =>
        WindowsCompatibility.SupportsVirtualDisplay && !peer.IsComputerDevice;

    public async Task<(bool Ok, string Code, string Message)> InviteDeviceAsExtendedDisplayAsync(
        string targetDeviceId,
        CancellationToken ct = default)
    {
        string normTarget = DeviceIdentity.NormalizeDeviceId(targetDeviceId);
        if (string.IsNullOrEmpty(normTarget))
        {
            return (false, "INVALID_DEVICE_ID", "Invalid target device ID");
        }

        if (!_account.IsLoggedIn || !_signaling.IsAccountAuthenticated)
        {
            return (false, "ACCOUNT_AUTH_REQUIRED", "Same-account login is required");
        }

        var peer = _account.FindPeerDevice(normTarget);
        if (peer == null || !peer.IsOnline)
        {
            return (false, "DEVICE_OFFLINE", "Target device is offline");
        }

        if (!CanInviteAsExtendedDisplay(peer))
        {
            return (false, "UNSUPPORTED_TARGET_PLATFORM", "Only same-account phones and tablets can act as wireless extended displays");
        }

        if (IsDeviceExtendedDisplayActive(normTarget))
        {
            return (true, "ALREADY_CONNECTED", "Device is already connected as an extended display");
        }

        if (_extendedDisplays.Count >= MaxConcurrentExtendedDisplays)
        {
            return (false, "LIMIT_REACHED", "Maximum number of concurrent wireless extended displays reached");
        }

        if (!await EnsureVirtualDisplayDriverInstalledAsync().ConfigureAwait(false))
        {
            return (false, "DRIVER_UNAVAILABLE", "Virtual display driver is not installed or failed to start");
        }

        string inviteId = Guid.NewGuid().ToString("N");
        var replyTcs = new TaskCompletionSource<ExtendedDisplayInviteReplyEventArgs>(
            TaskCreationOptions.RunContinuationsAsynchronously);

        void OnReply(ExtendedDisplayInviteReplyEventArgs r)
        {
            if (string.Equals(r.InviteId, inviteId, StringComparison.OrdinalIgnoreCase))
            {
                replyTcs.TrySetResult(r);
            }
        }

        _signaling.ExtendedDisplayInviteReplyReceived += OnReply;
        try
        {
            string localName = _account.ResolveAccountDeviceName(_settings.Identity.DeviceId, _settings.Identity.DeviceName);
            bool sent = await _signaling.SendExtendedDisplayInviteAsync(inviteId, normTarget, localName, ct)
                .ConfigureAwait(false);
            if (!sent)
            {
                return (false, "SIGNALING_OFFLINE", "Failed to send extended display invite");
            }

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(45));
            using var reg = timeoutCts.Token.Register(() => replyTcs.TrySetCanceled());

            ExtendedDisplayInviteReplyEventArgs reply;
            try
            {
                reply = await replyTcs.Task.ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                return ct.IsCancellationRequested
                    ? (false, "CANCELLED", "Invite cancelled")
                    : (false, "TIMEOUT", "Timed out waiting for confirmation on target device");
            }

            if (!reply.Accepted)
            {
                if (IsVersionCompatibilityError(reply.Code, reply.Reason))
                    return (false, "VERSION_INCOMPATIBLE", GetVersionCompatibilityMessage());

                string reasonCode = !string.IsNullOrWhiteSpace(reply.Reason)
                    ? reply.Reason
                    : (!string.IsNullOrWhiteSpace(reply.Code) ? reply.Code : "DECLINED");
                return (false, reasonCode, reasonCode);
            }

            return (true, "ACCEPTED", string.Empty);
        }
        finally
        {
            _signaling.ExtendedDisplayInviteReplyReceived -= OnReply;
        }
    }

    public void DisconnectExtendedDisplay(string sessionId, bool notifyPeer = true, string reason = "Host disconnected extended display")
    {
        if (string.IsNullOrWhiteSpace(sessionId)) return;
        if (_extendedDisplays.TryRemove(sessionId, out var rt))
        {
            CleanupExtendedDisplayRuntime(rt, notifyPeer, reason);
        }
    }

    public void DisconnectExtendedDisplayByDevice(string deviceId, bool notifyPeer = true)
    {
        string norm = DeviceIdentity.NormalizeDeviceId(deviceId);
        if (string.IsNullOrEmpty(norm)) return;
        foreach (var kv in _extendedDisplays)
        {
            if (string.Equals(kv.Value.Info.ClientDeviceId, norm, StringComparison.OrdinalIgnoreCase))
            {
                DisconnectExtendedDisplay(kv.Key, notifyPeer);
            }
        }
    }

    public void DisconnectAllExtendedDisplays(bool notifyPeers = true)
    {
        var runtimes = new List<ExtendedDisplayRuntime>();
        foreach (string key in _extendedDisplays.Keys)
        {
            if (_extendedDisplays.TryRemove(key, out var runtime)) runtimes.Add(runtime);
        }

        foreach (var runtime in runtimes) RememberExtendedDisplayPlacement(runtime);
        foreach (var runtime in runtimes)
        {
            CleanupExtendedDisplayRuntime(runtime, notifyPeers, "Host closed", rememberPlacement: false);
        }
    }

    private void RememberExtendedDisplayPlacement(ExtendedDisplayRuntime runtime)
    {
        try
        {
            if (NativeMethods.Osmium_GetVirtualDisplayPlacement(runtime.Info.SlotId, out var position) == 0) return;
            string deviceId = runtime.Info.ClientDeviceId;
            if (runtime.InitialPlacement != position || _settings.GetExtendedDisplayPlacement(deviceId) == null)
                _settings.SaveExtendedDisplayPlacement(deviceId, position);
        }
        catch (EntryPointNotFoundException)
        {
        }
        catch (Exception ex)
        {
            _log.Warn($"Could not save extended display position for {runtime.Info.ClientDeviceId}: {ex.Message}");
        }
    }

    private OsmiumVirtualDisplayPlacement? RestoreExtendedDisplayPlacement(string deviceId, uint slotId)
    {
        try
        {
            if (_settings.GetExtendedDisplayPlacement(deviceId) is { } saved)
                NativeMethods.Osmium_RestoreVirtualDisplayPlacement(slotId, in saved);
            return NativeMethods.Osmium_GetVirtualDisplayPlacement(slotId, out var current) != 0 ? current : null;
        }
        catch (EntryPointNotFoundException)
        {
            return null;
        }
    }

    private void CleanupExtendedDisplayRuntime(
        ExtendedDisplayRuntime rt, bool notifyPeer, string reason, bool rememberPlacement = true)
    {
        if (Interlocked.Exchange(ref rt.CleanedUp, 1) != 0) return;
        _signaling.ForgetLiveSession(rt.Info.SessionId);
        if (rememberPlacement) RememberExtendedDisplayPlacement(rt);

        TryFinishHostCleanup(rt.Info.SessionId, () => ReleaseExtendedDisplayResources(rt));
        if (notifyPeer && !string.IsNullOrEmpty(rt.Info.SessionId) && !string.IsNullOrEmpty(rt.Info.ClientDeviceId))
        {
            _ = _signaling.SendSessionEndAsync(rt.Info.SessionId, rt.Info.ClientDeviceId, reason, role: "host", failed: false);
        }

        ExtendedDisplaysChanged?.Invoke();
    }

    private void ReleaseExtendedDisplayResources(ExtendedDisplayRuntime rt)
    {
        if (rt.HostHandle != IntPtr.Zero)
        {
            try
            {
                NativeMethods.Osmium_StopHostSession(rt.HostHandle);
            }
            catch (Exception ex)
            {
                _log.Error($"Extended display Osmium_StopHostSession failed: {ex.Message}");
            }

            rt.HostHandle = IntPtr.Zero;
        }

        try
        {
            rt.RelayRecovery?.Dispose();
            rt.Relay?.Dispose();
            rt.Relay = null;
        }
        catch
        {
        }

        if (rt.Transport != IntPtr.Zero)
        {
            try
            {
                NativeMethods.Osmium_DestroyTransport(rt.Transport);
            }
            catch
            {
            }

            rt.Transport = IntPtr.Zero;
        }

        try
        {
            NativeMethods.Osmium_UnplugVirtualDisplay(rt.Info.SlotId);
        }
        catch (Exception ex)
        {
            _log.Error($"Osmium_UnplugVirtualDisplay(slot={rt.Info.SlotId}) failed: {ex.Message}");
        }

        _log.Info($"Extended display session ended and virtual monitor unplugged: {rt.Info.ClientDeviceName} ({rt.Info.DeviceName}, slot={rt.Info.SlotId})");
    }

    private bool HandleExtendedDisplaySignalingSessionEnded(string sessionId, string reason)
    {
        if (string.IsNullOrWhiteSpace(sessionId)) return false;
        if (!_extendedDisplays.TryGetValue(sessionId, out var rt)) return false;

        bool peerSignalingOffline = string.Equals(reason, SignalingClient.PeerOfflineReason, StringComparison.Ordinal);
        if (peerSignalingOffline && rt.Relay == null)
        {
            return true;
        }

        _ = Task.Run(() => DisconnectExtendedDisplay(sessionId, notifyPeer: false, reason: reason));
        return true;
    }

    private async Task HandleIncomingExtendedDisplayConnectAsync(IncomingConnectEventArgs args)
    {
        try
        {
            if (!args.SameAccountVerified || string.IsNullOrWhiteSpace(args.SameAccountAuthSecret))
            {
                await _signaling.SendConnectRejectAsync(
                    args.SessionId, args.ClientDeviceId, "FORBIDDEN",
                    "Extended display requires the same logged-in account");
                return;
            }

            if (IsDeviceExtendedDisplayActive(args.ClientDeviceId))
            {
                DisconnectExtendedDisplayByDevice(args.ClientDeviceId, notifyPeer: false);
            }

            if (_extendedDisplays.Count >= MaxConcurrentExtendedDisplays)
            {
                await _signaling.SendConnectRejectAsync(
                    args.SessionId, args.ClientDeviceId, "HOST_BUSY",
                    "Maximum wireless extended displays already connected");
                return;
            }

            var hostMode = _settings.Settings.ConnectionMode;
            bool hostRelayAllowed = hostMode is RemoteConnectionMode.Auto or RemoteConnectionMode.RelayOnly;
            if (args.RelayOnly && !hostRelayAllowed)
            {
                await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "RELAY_NOT_ALLOWED",
                    "Host connection method does not allow the Cloud Relay");
                return;
            }
            bool relayOnly = hostMode == RemoteConnectionMode.RelayOnly || args.RelayOnly;
            bool interfaceOnly = hostMode == RemoteConnectionMode.DirectOnly;
            bool hostEncrypt = args.EncryptionRequired || _settings.Settings.EnableEncryption;
            if (args.EnableEncryption != hostEncrypt)
            {
                await _signaling.SendConnectRejectAsync(
                    args.SessionId, args.ClientDeviceId, "ENCRYPTION_MISMATCH",
                    "Encryption setting mismatch between host and device");
                return;
            }

            if (!await EnsureVirtualDisplayDriverInstalledAsync())
            {
                await _signaling.SendConnectRejectAsync(
                    args.SessionId, args.ClientDeviceId, "VIRTUAL_DISPLAY_DRIVER_UNAVAILABLE",
                    "Virtual display driver is unavailable on host");
                return;
            }

            byte[] sessionToken = Convert.FromHexString(args.SessionId);
            if (sessionToken.Length != 16)
            {
                await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "BAD_TOKEN", "Invalid session token");
                return;
            }

            using var hostEcdh = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
            byte[] hostPubBytes = hostEcdh.PublicKey.ExportSubjectPublicKeyInfo();
            byte[] challengeNonce = RandomNumberGenerator.GetBytes(16);
            byte[] clientPubBytes = Convert.FromBase64String(args.ClientPublicKeyBase64);
            byte[] tempTag = ComputeAccessAuthTag(
                args.SameAccountAuthSecret, sessionToken, challengeNonce, clientPubBytes, hostPubBytes);
            byte[] emptyFixed = new byte[32];

            byte[]? aesKey = null;
            IntPtr transport = IntPtr.Zero;
            Task<(IntPtr Handle, string CandidatesJson)>? preTransportTask = null;
            CloudRelayTransport? hostRelay = null;
            bool pluggedVdd = false;
            OsmiumVirtualDisplayInfo vddInfo = default;
            bool registeredRuntime = false;

            var authTcs = new TaskCompletionSource<ConnectAuthEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var bridgeReadyTcs = new TaskCompletionSource<BridgeReadyEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var relayFallbackTcs = new TaskCompletionSource<RelayFallbackEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);

            void OnAuth(ConnectAuthEventArgs a)
            {
                if (a.SessionId == args.SessionId) authTcs.TrySetResult(a);
            }

            void OnBridgeReady(BridgeReadyEventArgs br)
            {
                if (br.SessionId == args.SessionId) bridgeReadyTcs.TrySetResult(br);
            }

            void OnRelayFallback(RelayFallbackEventArgs rf)
            {
                if (hostRelayAllowed && rf.SessionId == args.SessionId &&
                    !string.Equals(rf.Channel, "audio", StringComparison.OrdinalIgnoreCase))
                {
                    relayFallbackTcs.TrySetResult(rf);
                }
            }

            _signaling.ConnectAuthReceived += OnAuth;
            _signaling.BridgeReady += OnBridgeReady;
            _signaling.RelayFallbackReceived += OnRelayFallback;

            try
            {
                await _signaling.SendConnectChallengeAsync(
                    args.SessionId,
                    args.ClientDeviceId,
                    Convert.ToBase64String(hostPubBytes),
                    Convert.ToBase64String(challengeNonce),
                    hostEncrypt,
                    relayOnly: relayOnly);

                var (stunHost, stunPort) = relayOnly ? (null, (ushort)0) : GetStunEndpoint();
                if (!relayOnly && _settings.Settings.StunPortOverride <= 0 &&
                    !string.IsNullOrWhiteSpace(args.StunHost) && args.StunPort > 0)
                {
                    (stunHost, stunPort) = (args.StunHost, args.StunPort);
                }

                bool enableIPv6Direct = _settings.Settings.EnableIPv6Direct;
                preTransportTask = Task.Run(() => CreateSessionTransport(stunHost, stunPort, enableIPv6Direct, interfaceOnly));

                ConnectAuthEventArgs authMsg;
                using (var authTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(15)))
                using (authTimeout.Token.Register(() => authTcs.TrySetCanceled()))
                {
                    try
                    {
                        authMsg = await authTcs.Task;
                    }
                    catch (OperationCanceledException)
                    {
                        return;
                    }
                }

                byte[] receivedTag;
                try
                {
                    receivedTag = Convert.FromBase64String(authMsg.AuthTagBase64);
                }
                catch
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "INVALID_ACCESS_CODE", "Auth failed");
                    return;
                }

                byte[] expectedTag = tempTag;
                if (authMsg.BoundAuth)
                {
                    aesKey = DeriveSessionAesKey(hostEcdh, clientPubBytes, sessionToken);
                    expectedTag = BindSignalingAuthTag(aesKey, tempTag);
                }
                if (receivedTag.Length != 32 || !CryptographicOperations.FixedTimeEquals(receivedTag, expectedTag))
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "INVALID_ACCESS_CODE", "Auth failed");
                    return;
                }

                string localCandidatesJson;
                using (var probeTimeout = new CancellationTokenSource(GetEffectiveProbeTimeout()))
                {
                    var probe = preTransportTask;
                    preTransportTask = null;
                    (transport, localCandidatesJson) =
                        await CompleteTransportProbeAsync(probe, relayOnly, enableIPv6Direct, probeTimeout.Token);
                }

                if (transport == IntPtr.Zero)
                {
                    await _signaling.SendConnectRejectAsync(args.SessionId, args.ClientDeviceId, "TRANSPORT_ERROR", "Failed to bind socket");
                    return;
                }

                if (!await _signaling.SendConnectAuthVerifiedAsync(
                        args.SessionId,
                        args.ClientDeviceId,
                        AppVersionInfo.Current,
                        relayOnly ? "[]" : localCandidatesJson,
                        "[]"))
                {
                    return;
                }

                BridgeReadyEventArgs bridge;
                using (var bridgeTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(15)))
                using (bridgeTimeout.Token.Register(() => bridgeReadyTcs.TrySetCanceled()))
                {
                    try
                    {
                        bridge = await bridgeReadyTcs.Task;
                    }
                    catch (OperationCanceledException)
                    {
                        return;
                    }
                }

                aesKey ??= DeriveSessionAesKey(hostEcdh, clientPubBytes, sessionToken);
                if (hostMode == RemoteConnectionMode.Auto && !relayOnly) ConfigureMainlandP2p(transport, bridge);
                NativeMethods.Osmium_SetTransportPunchHint(transport, bridge.PunchDelayMs, bridge.SamePublicNetwork ? 1 : 0);

                int transportRoute = 0;
                var epSb = new StringBuilder(128);
                string peerCandidates = interfaceOnly ? StripPunchCandidates(bridge.CandidatesJson) : bridge.CandidatesJson;
                bool skipDirectVideo = relayOnly || localCandidatesJson == "[]" ||
                    string.IsNullOrWhiteSpace(peerCandidates) || peerCandidates == "[]";
                int maxDirectAttempts = GetEffectiveP2pMaxAttempts();
                int p2pPunchTimeoutMs = GetEffectiveP2pPunchTimeoutMs();
                async Task<bool> TryDirectVideoAsync()
                {
                    int punchOk = 0;
                    for (int attempt = 1; !skipDirectVideo && attempt <= maxDirectAttempts; attempt++)
                    {
                        if (attempt > 1)
                        {
                            try
                            {
                                await _signaling.SendBridgeCandidatesAsync(args.SessionId, localCandidatesJson, "[]");
                            }
                            catch
                            {
                            }
                        }

                        long attemptStartMs = Environment.TickCount64;
                        epSb.Clear();
                        punchOk = await Task.Run(() => NativeMethods.Osmium_ConnectPeerP2P(
                            transport, sessionToken, 2, peerCandidates, p2pPunchTimeoutMs,
                            out transportRoute, epSb, epSb.Capacity));
                        if (punchOk != 0) break;
                        if (Environment.TickCount64 - attemptStartMs < 200 || relayFallbackTcs.Task.IsCompleted) break;
                    }
                    return punchOk != 0;
                }

                NativeMethods.Osmium_SetTransportEncryption(transport, hostEncrypt ? 1 : 0);
                if (hostEncrypt)
                {
                    NativeMethods.Osmium_SetTransportKey(transport, aesKey);
                }

                async Task<bool> SwitchToRelayAsync()
                {
                    if (!hostRelayAllowed || NativeMethods.Osmium_GetTransportRoute(transport) == 1) return false;
                    try
                    {
                        if (!relayFallbackTcs.Task.IsCompleted)
                        {
                            await _signaling.SendRelayFallbackAsync(args.SessionId);
                        }
                    }
                    catch
                    {
                    }

                    RelayFallbackEventArgs? allocation = null;
                    try
                    {
                        allocation = await _signaling.WaitForRelayAllocationAsync(
                            relayFallbackTcs.Task, args.SessionId, "video", CancellationToken.None);
                    }
                    catch
                    {
                    }

                    if (allocation == null || string.IsNullOrWhiteSpace(allocation.RelayToken)) return false;

                    hostRelay?.Dispose();
                    hostRelay = new CloudRelayTransport(transport, "Extended Display Relay", _log);
                    bool ok = await hostRelay.ConnectAndBindAsync(
                        sessionToken, 2, GetEffectiveRelayConnectTimeoutMs(), CancellationToken.None, _signaling, allocation);
                    if (!ok)
                    {
                        hostRelay.Dispose();
                        hostRelay = null;
                        return false;
                    }

                    transportRoute = 4;
                    return true;
                }

                bool allowUpgrade = hostMode == RemoteConnectionMode.Auto && GetEffectiveRelayAutoUpgrade(relayOnly);
                var (upgStunHost, upgStunPort) = allowUpgrade ? GetStunEndpoint() : (null, (ushort)0);
                NativeMethods.Osmium_ConfigureTransportP2pUpgrade(
                    transport,
                    allowUpgrade ? 1 : 0,
                    upgStunHost,
                    upgStunPort,
                    GetEffectiveRelayUpgradeInitialDelayMs(),
                    GetEffectiveRelayUpgradeIntervalMs());

                if (!await TryDirectVideoAsync() && !await SwitchToRelayAsync())
                {
                    return;
                }

                NativeMethods.Osmium_SetTransportKcpEnabled(transport,
                    (bridge.KcpEnabled && transportRoute != 4 && GetEffectiveKcpAllowed()) ? 1 : 0);

                int hostAuthTimeoutMs = transportRoute switch
                {
                    4 => 12000,
                    _ => relayFallbackTcs.Task.IsCompleted ? 2500 : 5500
                };
                int authOk = NativeMethods.Osmium_WaitClientAuthHost(
                    transport, tempTag, emptyFixed, 0, hostAuthTimeoutMs, out var negotiatedProfile);
                if (authOk == 0 && transportRoute is 2 or 3 && await SwitchToRelayAsync())
                {
                    NativeMethods.Osmium_SetTransportKcpEnabled(transport, 0);
                    authOk = NativeMethods.Osmium_WaitClientAuthHost(
                        transport, tempTag, emptyFixed, 0, 12000, out negotiatedProfile);
                }

                CryptographicOperations.ZeroMemory(aesKey);
                aesKey = null;

                if (authOk != 1)
                {
                    await RejectTunnelAuthAsync(args, authOk);
                    return;
                }

                var spec = args.ExtendedDisplaySpec ?? new ExtendedDisplaySpec();
                int reqW = spec.Width > 0 ? spec.Width : (negotiatedProfile.TargetWidth > 0 ? negotiatedProfile.TargetWidth : 1920);
                int reqH = spec.Height > 0 ? spec.Height : (negotiatedProfile.TargetHeight > 0 ? negotiatedProfile.TargetHeight : 1080);
                int reqHz = Math.Clamp(spec.RefreshRate > 0 ? spec.RefreshRate : (negotiatedProfile.Fps > 0 ? negotiatedProfile.Fps : 60),
                    30, OsmiumSettings.MaxStreamFps);

                bool plugOk = await Task.Run(() => NativeMethods.Osmium_PlugVirtualDisplay(
                    reqW, reqH, reqHz, spec.PhysicalWidthMm, spec.PhysicalHeightMm, out vddInfo) != 0);
                if (!plugOk)
                {
                    await _signaling.SendConnectRejectAsync(
                        args.SessionId, args.ClientDeviceId, "VIRTUAL_DISPLAY_PLUG_FAILED",
                        "Failed to create virtual extended display");
                    return;
                }

                pluggedVdd = true;
                var initialPlacement = RestoreExtendedDisplayPlacement(args.ClientDeviceId, vddInfo.SlotId);
                int displayHz = vddInfo.RefreshRate > 0 ? vddInfo.RefreshRate : reqHz;

                var s = _settings.Settings;
                var hostCfg = new OsmiumHostConfig
                {
                    DisplayIndex = vddInfo.DisplayIndex,
                    MaxWidth = vddInfo.Width,
                    MaxHeight = vddInfo.Height,
                    MaxFps = Math.Min(reqHz, displayHz),
                    MaxBitrateKbps = s.HostLimitVideoRates ? s.HostMaxBitrateKbps : 0,
                    RelayMaxBitrateKbps = GetEffectiveRelayMaxBitrateKbps(),
                    CodecPreference = (int)s.HostCodec,
                    EncoderPreference = (int)s.HostEncoderMode,
                    CaptureAudio = 0,
                    AllowInputControl = 1,
                    CaptureCursor = 1,
                    AllowRemoteDriverMgmt = 0,
                    RequireLocalDriverConfirm = 0,
                    PreferredEncoderGpuId = string.IsNullOrWhiteSpace(s.PreferredEncoderGpuId)
                        ? null
                        : s.PreferredEncoderGpuId.Trim(),
                    TargetDisplayDeviceName = vddInfo.DeviceName,
                    IsExtendedDisplay = 1,
                    WakeDisplayOnConnect = 0
                };

                if (negotiatedProfile.TargetWidth <= 0 || negotiatedProfile.TargetHeight <= 0)
                {
                    negotiatedProfile.TargetWidth = vddInfo.Width;
                    negotiatedProfile.TargetHeight = vddInfo.Height;
                }
                if (negotiatedProfile.Fps <= 0) negotiatedProfile.Fps = hostCfg.MaxFps;
                if (negotiatedProfile.BitrateKbps <= 0)
                {
                    negotiatedProfile.BitrateKbps = transportRoute == 4 ? 12000 : 25000;
                }

                string deviceLabel = _account.ResolveAccountDeviceName(
                    args.ClientDeviceId,
                    !string.IsNullOrWhiteSpace(args.ControllerDeviceName) ? args.ControllerDeviceName : args.ClientName);

                var info = new ExtendedDisplaySessionInfo
                {
                    SessionId = args.SessionId,
                    ClientDeviceId = DeviceIdentity.NormalizeDeviceId(args.ClientDeviceId),
                    ClientDeviceName = deviceLabel,
                    SlotId = vddInfo.SlotId,
                    DisplayIndex = vddInfo.DisplayIndex,
                    DeviceName = vddInfo.DeviceName,
                    Width = vddInfo.Width,
                    Height = vddInfo.Height,
                    RefreshRate = displayHz,
                    TransportRoute = transportRoute,
                    StartedAtUtc = DateTime.UtcNow
                };

                var runtime = new ExtendedDisplayRuntime
                {
                    Info = info,
                    InitialPlacement = initialPlacement,
                    Transport = transport,
                    Relay = hostRelay
                };

                runtime.StatsCb = (in OsmiumHostStats _) => { };
                runtime.LogCb = msg => _log.Info($"[ExtDisplay:{info.SlotId}] {msg}");
                runtime.EndedCb = (code, endReason) =>
                {
                    _ = Task.Run(() => DisconnectExtendedDisplay(
                        args.SessionId,
                        notifyPeer: false,
                        reason: string.IsNullOrWhiteSpace(endReason) ? "Extended display ended" : endReason));
                };

                var cbs = new OsmiumHostCallbacks
                {
                    OnStatsUpdated = Marshal.GetFunctionPointerForDelegate(runtime.StatsCb),
                    OnEnded = Marshal.GetFunctionPointerForDelegate(runtime.EndedCb),
                    OnLog = Marshal.GetFunctionPointerForDelegate(runtime.LogCb),
                    OnConfirmDriverAction = IntPtr.Zero,
                    OnAuxData = IntPtr.Zero
                };

                int started = NativeMethods.Osmium_StartHostSession(
                    transport, in hostCfg, in negotiatedProfile, in cbs, out IntPtr hostHandle,
                    fixedFrameRate: s.HostFixedFrameRate);
                if (started == 0 || hostHandle == IntPtr.Zero)
                {
                    await _signaling.SendConnectRejectAsync(
                        args.SessionId, args.ClientDeviceId, "HOST_START_FAILED",
                        "Failed to start extended display streaming session");
                    return;
                }

                runtime.HostHandle = hostHandle;
                if (!relayOnly && hostRelayAllowed && hostEncrypt && transportRoute != 1)
                {
                    runtime.RelayRecovery = new DirectRelayRecovery(_signaling, _log, args.SessionId,
                        sessionToken,
                        transport, 2, GetEffectiveRelayConnectTimeoutMs(),
                        hasExistingRelay: () => runtime.Relay?.ConnectionInfo != null,
                        pendingOffer: runtime.Relay == null ? relayFallbackTcs.Task : null);
                }
                _extendedDisplays[args.SessionId] = runtime;
                registeredRuntime = true;

                await _signaling.SendSessionConfirmAsync(args.SessionId);
                _log.Info($"Started wireless extended display for {deviceLabel}: {vddInfo.DeviceName} ({vddInfo.Width}x{vddInfo.Height}@{info.RefreshRate}Hz, slot={vddInfo.SlotId})");
                ExtendedDisplaysChanged?.Invoke();
            }
            finally
            {
                _signaling.ConnectAuthReceived -= OnAuth;
                _signaling.BridgeReady -= OnBridgeReady;
                _signaling.RelayFallbackReceived -= OnRelayFallback;

                if (aesKey != null) CryptographicOperations.ZeroMemory(aesKey);

                if (preTransportTask != null)
                {
                    _ = preTransportTask.ContinueWith(t =>
                    {
                        if (t.IsCompletedSuccessfully && t.Result.Handle != IntPtr.Zero)
                        {
                            NativeMethods.Osmium_DestroyTransport(t.Result.Handle);
                        }
                    }, TaskScheduler.Default);
                }

                if (!registeredRuntime)
                {
                    hostRelay?.Dispose();
                    if (transport != IntPtr.Zero) NativeMethods.Osmium_DestroyTransport(transport);
                    if (pluggedVdd) NativeMethods.Osmium_UnplugVirtualDisplay(vddInfo.SlotId);
                }
            }
        }
        catch (Exception ex)
        {
            _log.Error($"HandleIncomingExtendedDisplayConnectAsync error: {ex}");
        }
    }
}

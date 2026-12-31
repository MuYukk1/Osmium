using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed partial class P2PCoordinator
{
    private const string LanSessionPrefix = "lan:";
    public const string LanPathLost = "LAN_PATH_LOST";
    private const int LanSetupTimeoutMs = 45_000;
    private const int LanAuthTimeoutMs = 4000;
    private const int MaxLanClientSessions = 4;
    private LanHostSession? _lanHostSession;

    private sealed record LanHostSession(string Fingerprint, CancellationTokenSource Lifetime);

    internal async Task RunLanControllerAsync(LanChannel channel, string hostName, Func<bool> isAuthorized, Action openingWindow,
        CancellationTokenSource lifetime, ClientConnectUiSink? uiSink = null)
    {
        var launch = uiSink?.LaunchSessionAsync ?? LaunchRemoteSessionAsync ?? throw new LanRemoteException("Lan_ErrorUnavailable");
        string target = LanSessionPrefix + channel.PeerFingerprint;
        string sessionId = LanSessionPrefix + Guid.NewGuid().ToString("N");
        var state = new ClientSessionState
        {
            SessionId = sessionId,
            TargetDeviceId = target,
            Lifetime = lifetime,
            LanReady = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously)
        };
        lock (_clientLock)
        {
            if (_clientSessions.Values.Count(session => session.LanReady != null) == MaxLanClientSessions ||
                IsControllingDeviceLocked(target) || HasIncomingSessionLocked(target))
                throw new LanRemoteException("Lan_ErrorBusy");
            _clientSessions.Add(sessionId, state);
        }

        using var feedbackLog = _account.BeginFeedbackLog(host: false);
        IntPtr transport = IntPtr.Zero;
        using var setup = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
        setup.CancelAfter(LanSetupTimeoutMs);
        try
        {
            RemoteSessionStateChanged?.Invoke();
            setup.Token.ThrowIfCancellationRequested();
            uiSink?.Stage?.Invoke(Tr("Conn_Punching", "Establishing direct connection..."));
            (transport, ushort localPort) = CreateLanMediaTransport(channel.Local.Address);
            var request = new byte[2];
            BinaryPrimitives.WriteUInt16BigEndian(request, localPort);
            await channel.SendAsync(LanMessage.Connect, request, setup.Token).ConfigureAwait(false);
            var config = CreateClientConfig(target, $"Osmium - {hostName}");
            bool isVirtualLan = LanNetwork.IsVirtualInterfaceAddress(channel.Local.Address) ||
                LanNetwork.DescribePeerNetwork(channel.Remote.Address.ToString())?.IsVirtual == true;
            string endpoint;
            using (var offer = LanMediaOffer.Decode(await channel.ExpectAsync(LanMessage.MediaOffer, LanMediaOffer.Size,
                       setup.Token).ConfigureAwait(false)))
            {
                setup.Token.ThrowIfCancellationRequested();
                endpoint = OpenLanMedia(transport, channel.Remote.Address, offer.Port, offer, host: false, isVirtualLan);
                int authenticated = await Task.Run(() => NativeMethods.Osmium_AuthenticateClient(transport, offer.AuthTag,
                    in config, LanAuthTimeoutMs), setup.Token).ConfigureAwait(false);
                if (authenticated != 1) throw new LanRemoteException("Lan_ErrorMedia");
            }

            setup.Token.ThrowIfCancellationRequested();
            if (!isAuthorized()) throw new LanRemoteException("Lan_ErrorNotPaired");
            lock (_clientLock) state.Transport = transport;
            openingWindow();
            var window = launch(new RemoteSessionLaunchArgs
            {
                FeedbackLog = feedbackLog,
                Transport = transport,
                SessionId = sessionId,
                TargetDeviceId = target,
                HostName = Tr("Session_WhoControllingWhomFmt", "{0} is controlling {1}",
                    LanNames.Sanitize(_settings.Identity.DeviceName), hostName),
                TargetDeviceName = hostName,
                TransportRoute = isVirtualLan ? 3 : 1,
                ActiveEndpoint = endpoint,
                SignalingServerUrl = string.Empty,
                SignalingServerHost = string.Empty,
                SignalingServerIp = string.Empty,
                InitialConfig = config,
                Encrypted = true,
                IsLan = true
            });

            var monitor = MonitorLanHostAsync(channel, state, setup, window);
            try
            {
                await window.ConfigureAwait(false);
            }
            finally
            {
                CancelSessionLifetime(setup);
                await monitor.ConfigureAwait(false);
            }
        }
        finally
        {
            lock (_clientLock)
            {
                state.Transport = IntPtr.Zero;
                _clientSessions.Remove(sessionId);
            }
            if (transport != IntPtr.Zero) NativeMethods.Osmium_DestroyTransport(transport);
            RemoteSessionStateChanged?.Invoke();
        }
    }

    private async Task MonitorLanHostAsync(LanChannel channel, ClientSessionState state, CancellationTokenSource setup,
        Task window)
    {
        var received = channel.ExpectAsync(LanMessage.Established, 0, setup.Token);
        bool interrupted = false;
        try
        {
            var ready = state.LanReady!.Task.WaitAsync(setup.Token);
            if (await Task.WhenAny(ready, received).ConfigureAwait(false) == received)
                await received.ConfigureAwait(false);
            await ready.ConfigureAwait(false);
            await channel.SendAsync(LanMessage.Ready, setup.Token).ConfigureAwait(false);
            await received.ConfigureAwait(false);
            setup.CancelAfter(Timeout.InfiniteTimeSpan);
            lock (_clientLock) state.Established = true;
            ClientSessionEstablished?.Invoke(state.SessionId, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
            await channel.WaitForCloseAsync(setup.Token).ConfigureAwait(false);
            interrupted = !LanNetwork.GetInterfaces().Any(net => net.Address.Equals(channel.Local.Address) &&
                net.Reaches(channel.Remote.Address));
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or SocketException or OperationCanceledException)
        {
            interrupted = !window.IsCompleted && !state.Lifetime.IsCancellationRequested && ex is not LanRemoteException &&
                (ex is IOException or SocketException || (!state.Established && ex is OperationCanceledException));
            if (interrupted) await Task.WhenAny(window, Task.Delay(350)).ConfigureAwait(false);
        }
        finally
        {
            CancelSessionLifetime(setup);
            try { await received.ConfigureAwait(false); }
            catch (Exception ex) when (ex is IOException or InvalidDataException or SocketException or OperationCanceledException) { }
            bool notify;
            lock (_clientLock)
            {
                notify = !window.IsCompleted && !state.LocalEnded;
                state.PeerEnded = true;
            }

            if (notify) ClientSessionEnded?.Invoke(state.SessionId, interrupted ? LanPathLost : string.Empty);
        }
    }

    internal async Task RunLanHostAsync(LanChannel channel, byte[] request, string peerName, string localName,
        Func<bool> isAuthorized, CancellationToken cancellation)
    {
        bool viewOnly = !EffectiveAllowInputControl;
        ushort peerPort = BinaryPrimitives.ReadUInt16BigEndian(request);
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        using var setup = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
        setup.CancelAfter(LanSetupTimeoutMs);
        string sessionId = LanSessionPrefix + Guid.NewGuid().ToString("N");
        string peerId = LanSessionPrefix + channel.PeerFingerprint;
        var pending = new PendingIncomingPeer(peerId, false, lifetime);
        await WaitForHostStopAsync(setup.Token).ConfigureAwait(false);
        bool reserved;
        lock (_clientLock)
        {
            reserved = !HasActiveHostPipeline && !_pendingIncomingPeers.Values.Any(peer => peer.ReservesControlSlot) &&
                       !IsControllingDeviceLocked(peerId);
            if (reserved) _pendingIncomingPeers.Add(sessionId, pending);
        }
        if (!reserved)
        {
            await channel.RejectAsync(LanRejection.Busy, setup.Token).ConfigureAwait(false);
            return;
        }

        IntPtr transport = IntPtr.Zero;
        uint? displaySlot = null;
        LanHostSession? created = null;
        bool interrupted = false;
        try
        {
            if (peerPort == 0 || !EffectiveAllowRemoteControl || !isAuthorized())
            {
                await channel.RejectAsync(LanRejection.Unavailable, setup.Token).ConfigureAwait(false);
                return;
            }

            (transport, ushort localPort) = CreateLanMediaTransport(channel.Local.Address);
            bool isVirtualLan = LanNetwork.IsVirtualInterfaceAddress(channel.Local.Address) ||
                LanNetwork.DescribePeerNetwork(channel.Remote.Address.ToString())?.IsVirtual == true;
            OsmiumClientConfig profile;
            string endpoint;
            using (var offer = LanMediaOffer.Create(localPort))
            {
                await offer.SendAsync(channel, setup.Token).ConfigureAwait(false);
                setup.Token.ThrowIfCancellationRequested();
                endpoint = OpenLanMedia(transport, channel.Remote.Address, peerPort, offer, host: true, isVirtualLan);
                var auth = await Task.Run(() =>
                {
                    int result = NativeMethods.Osmium_WaitClientAuthHost(transport, offer.AuthTag, offer.AuthTag,
                        0, LanAuthTimeoutMs, out var negotiated);
                    return (result, negotiated);
                }, setup.Token).ConfigureAwait(false);
                if (auth.result != 1) return;
                profile = auth.negotiated;
            }

            viewOnly |= !EffectiveAllowInputControl;
            if (_settings.Settings.RequireApprovalDialog && !await ConfirmLanAccessAsync(channel, peerName, viewOnly, setup.Token)
                    .ConfigureAwait(false))
            {
                await channel.RejectAsync(LanRejection.Declined, setup.Token).ConfigureAwait(false);
                return;
            }

            PrepareHostEnvironment(peerId, null);
            var settings = _settings.Settings;
            var config = CreateHostCaptureConfig(settings, viewOnly, isWebClient: false);
            config.AllowRemoteDriverMgmt = 0;
            bool virtualDisplay = settings.HostDisplayBehavior is HostDisplayBehavior.Extend or HostDisplayBehavior.Primary or
                HostDisplayBehavior.Only;
            if (virtualDisplay)
            {
                if (!await EnsureVirtualDisplayDriverInstalledAsync().ConfigureAwait(false)) return;
                setup.Token.ThrowIfCancellationRequested();
                if (!TryBeginHostDisplayBehavior(peerId, settings.HostDisplayBehavior, profile, out var display)) return;
                displaySlot = display.SlotId;
                config.DisplayIndex = display.DisplayIndex;
                config.TargetDisplayDeviceName = display.DeviceName;
            }

            var sessionInfo = new HostSessionActiveInfo
            {
                SessionId = sessionId,
                PeerDeviceId = peerId,
                PeerName = peerName,
                ControllerDeviceName = peerName,
                ControllerDisplayName = peerName,
                HostDisplayName = localName,
                ActiveEndpoint = endpoint,
                TransportRoute = isVirtualLan ? 3 : 1
            };

            if (config.AllowInputControl != 0) MarkHostInputStarting(pending);
            lock (_hostLock)
            {
                setup.Token.ThrowIfCancellationRequested();
                if (HasActiveHostPipeline || !EffectiveAllowRemoteControl || !isAuthorized()) return;
                if (config.AllowInputControl != 0 && !EffectiveAllowInputControl) return;
                created = StartLanCapture(channel.PeerFingerprint, peerId, transport, lifetime, config, profile,
                    sessionInfo, displaySlot, isAuthorized);
                if (created == null) return;
                transport = IntPtr.Zero;
                displaySlot = null;
            }

            if (config.AllowInputControl == 0) HostSettingsLockChanged?.Invoke();
            await channel.ExpectAsync(LanMessage.Ready, 0, setup.Token).ConfigureAwait(false);
            if (!EffectiveAllowRemoteControl || !isAuthorized() || !MarkHostSessionEstablished(sessionId)) return;
            await channel.SendAsync(LanMessage.Established, setup.Token).ConfigureAwait(false);
            setup.CancelAfter(Timeout.InfiniteTimeSpan);
            await channel.WaitForCloseAsync(setup.Token).ConfigureAwait(false);
            interrupted = !LanNetwork.GetInterfaces().Any(net => net.Address.Equals(channel.Local.Address) &&
                net.Reaches(channel.Remote.Address));
        }
        catch (Exception ex) when (created != null && !setup.IsCancellationRequested &&
                                   ex is SocketException or IOException and not LanRemoteException)
        {
            interrupted = true;
        }
        catch (LanRemoteException)
        {
            await channel.RejectAsync(LanRejection.Unavailable, setup.Token).ConfigureAwait(false);
        }
        finally
        {
            if (created != null) StopHostSession(false, interrupted ? LanPathLost : "LAN controller disconnected",
                expectedSessionId: sessionId);
            if (transport != IntPtr.Zero) NativeMethods.Osmium_DestroyTransport(transport);
            RestoreHostDisplayBehavior(displaySlot);
            ReleaseIncomingPeer(sessionId, pending);
        }
    }

    private Task<bool> ConfirmLanAccessAsync(LanChannel channel, string peerName, bool viewOnly, CancellationToken cancellation) =>
        ConfirmLanConnectionAsync?.Invoke(peerName, channel.Remote.Address.ToString(), viewOnly, cancellation) ?? Task.FromResult(false);

    public Func<string, string, bool, CancellationToken, Task<bool>>? ConfirmLanConnectionAsync { get; set; }

    private LanHostSession? StartLanCapture(string fingerprint, string peerId, IntPtr transport,
        CancellationTokenSource lifetime, OsmiumHostConfig config, OsmiumClientConfig profile,
        HostSessionActiveInfo info, uint? displaySlot, Func<bool> isAuthorized)
    {
        string sessionId = info.SessionId;
        var aux = new AuxTransferChannel(isController: false, sendRaw: (data, length) =>
        {
            _hostNativeHandleLock.EnterReadLock();
            try
            {
                IntPtr handle;
                lock (_hostLock)
                    handle = _activeHostSessionId == sessionId ? _activeHostHandle : IntPtr.Zero;
                return handle != IntPtr.Zero && NativeMethods.Osmium_HostSendAuxData(handle, data, length) != 0;
            }
            finally { _hostNativeHandleLock.ExitReadLock(); }
        }, log: _log)
        {
            AcceptSessionSignOut = config.AllowInputControl != 0 && Environment.UserInteractive,
            GetHostAllowsFileTransfer = () => config.AllowInputControl != 0 && _hostSessionEstablished &&
                EffectiveAllowInputControl && _settings.SessionClipboardAllowed && _settings.Settings.HostAllowFileTransfer,
            ValidateIncomingTransfer = (_, _) => AuxTransferRejectReason.Disabled
        };
        if (config.AllowInputControl != 0 && ConfirmShellAsync is { } confirmShell)
        {
            aux.EnablePortMappingHost((_, _, _) => Task.FromResult(false), async (direct, cancellation) =>
            {
                if (!direct || !isAuthorized() || !IsCurrentEstablishedHost()) return false;
                return await confirmShell(info.PeerName, true, cancellation).ConfigureAwait(false) &&
                    isAuthorized() && IsCurrentEstablishedHost();
            }, new TerminalAccess(_terminals, new ShellOwner(fingerprint, "lan", _account.LoginGeneration),
                () => isAuthorized() && IsCurrentEstablishedHost(), RequestAdminTerminalAsync));
        }
        bool IsCurrentEstablishedHost()
        {
            lock (_hostLock)
                return _activeHostSessionId == sessionId && _hostSessionEstablished &&
                    !_account.IsLocked && !_settings.IsServiceHostMode && EffectiveAllowInputControl;
        }

        var host = new LanHostSession(fingerprint, lifetime);
        var callbackOwner = new HostCallbacks(
            (in OsmiumHostStats stats) => RecordHostVideoStats(sessionId, in stats),
            (code, message) =>
            {
                _ = Task.Run(() => StopHostSession(false, message, expectedSessionId: sessionId));
            },
            (data, length) =>
            {
                if (data == IntPtr.Zero || length <= 0 || !ReferenceEquals(Volatile.Read(ref _hostAuxChannel), aux)) return;
                byte[] copy = new byte[length];
                Marshal.Copy(data, copy, 0, length);
                aux.HandleIncomingPacket(copy);
            });
        var callbacks = callbackOwner.ToNative();

        if (NativeMethods.Osmium_StartHostSession(transport, in config, in profile, in callbacks,
                out var handle, fixedFrameRate: _settings.Settings.HostFixedFrameRate,
                mirrorPhysicalDisplay: _settings.Settings.HostDisplayBehavior == HostDisplayBehavior.Mirrored &&
                    WindowsCompatibility.SupportsVirtualDisplay && !_settings.IsServiceHostMode &&
                    config.AllowInputControl != 0 && isAuthorized()) == 0 || handle == IntPtr.Zero)
        {
            aux.Dispose();
            return null;
        }

        if (_settings.Settings.HostAllowVirtualKeyboard && config.AllowInputControl != 0 && isAuthorized())
            HidMaestroInput.ConfigureHost(handle, _settings.Settings.HostAllowHidMaestro);

        if (config.AllowInputControl != 0) BindHostClipboard(aux, lan: true);
        _lanHostSession = host;
        _hostCallbacks = callbackOwner;
        Volatile.Write(ref _hostAuxChannel, aux);
        _activeHostHandle = handle;
        _activeHostTransport = transport;
        _activeHostSessionId = sessionId;
        Volatile.Write(ref _activeHostPeerId, peerId);
        _activeHostDisplaySlot = displaySlot;
        _hostViewOnlySession = config.AllowInputControl == 0;
        _hostSessionEstablished = false;
        _pendingHostSessionInfo = info;
        _pendingHostRefreshTempCode = false;
        _hostVideoWatchdogCts = new CancellationTokenSource();
        Volatile.Write(ref _hostVideoWatchdogFrames, -1);
        Volatile.Write(ref _hostVideoWatchdogLastStatsTickMs, Environment.TickCount64);
        StartHostVideoWatchdog(sessionId, _hostVideoWatchdogCts.Token);
        return host;
    }

    internal string? ActiveLanController
    {
        get
        {
            lock (_hostLock) return _hostSessionEstablished ? _lanHostSession?.Fingerprint : null;
        }
    }

    internal void DisconnectLanController(string fingerprint)
    {
        EndHostGrace(LanSessionPrefix + fingerprint);
        string? sessionId;
        lock (_hostLock)
            sessionId = _lanHostSession?.Fingerprint == fingerprint ? _activeHostSessionId : null;
        if (sessionId != null) StopHostSession(false, "LAN pairing revoked", expectedSessionId: sessionId);
    }

    internal void DisconnectLanTarget(string fingerprint)
    {
        string target = LanSessionPrefix + fingerprint;
        ClientSessionState[] sessions;
        lock (_clientLock)
            sessions = _clientSessions.Values.Where(session => session.TargetDeviceId == target).ToArray();
        foreach (var session in sessions) CancelSessionLifetime(session.Lifetime);
    }

    private static (IntPtr Transport, ushort Port) CreateLanMediaTransport(IPAddress local)
    {
        if (NativeMethods.Osmium_CreateLanTransport(LanNetwork.ToNumber(local), out var transport, out ushort port) != 0 &&
            transport != IntPtr.Zero && port != 0) return (transport, port);

        if (transport != IntPtr.Zero) NativeMethods.Osmium_DestroyTransport(transport);
        throw new LanRemoteException("Lan_ErrorMedia");
    }

    private static string OpenLanMedia(IntPtr transport, IPAddress peer, ushort port, LanMediaOffer offer, bool host,
        bool isVirtualLan)
    {
        if (NativeMethods.Osmium_ConnectLanTransport(transport, LanNetwork.ToNumber(peer), port, host ? 2 : 1,
                offer.Key, isVirtualLan ? 1 : 0) == 0)
            throw new LanRemoteException("Lan_ErrorMedia");
        return new IPEndPoint(peer, port).ToString();
    }
}

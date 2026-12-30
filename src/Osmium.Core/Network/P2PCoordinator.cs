using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed class HostStatusDisplayDto
{
    [JsonPropertyName("displayKey")] public string? DisplayKey { get; set; }

    [JsonPropertyName("left")] public int? Left { get; set; }
    [JsonPropertyName("top")] public int? Top { get; set; }
    [JsonPropertyName("index")]
    public int Index
    {
        get;
        set;
    }

    [JsonPropertyName("width")]
    public int Width
    {
        get;
        set;
    }

    [JsonPropertyName("height")]
    public int Height
    {
        get;
        set;
    }

    [JsonPropertyName("refreshRate")]
    public int RefreshRate
    {
        get;
        set;
    }

    [JsonPropertyName("isPrimary")]
    public bool IsPrimary
    {
        get;
        set;
    }

    [JsonPropertyName("name")]
    public string Name
    {
        get;
        set;
    } = string.Empty;

    [JsonPropertyName("deviceName")]
    public string DeviceName
    {
        get;
        set;
    } = string.Empty;
}

public sealed class HostSystemDisplayDto
{
    [JsonPropertyName("index")] public int Index { get; set; }
    [JsonPropertyName("token")] public uint Token { get; set; }
    [JsonPropertyName("scale")] public int Scale { get; set; }
    [JsonPropertyName("scales")] public int[] Scales { get; set; } = [];
    [JsonPropertyName("refreshRate")] public int RefreshRate { get; set; }
    [JsonPropertyName("refreshRates")] public int[] RefreshRates { get; set; } = [];
    [JsonPropertyName("orientation")] public int Orientation { get; set; } = -1;
    [JsonPropertyName("orientations")] public int[] Orientations { get; set; } = [];
    [JsonPropertyName("hdrSupported")] public bool HdrSupported { get; set; }
    [JsonPropertyName("hdrEnabled")] public bool HdrEnabled { get; set; }
}

public enum SmartMouseMode
{
    Absolute,
    Confined,
    Relative
}

public enum SmartMouseVisibility
{
    Unknown,
    Visible,
    Hidden
}

public sealed class HostSmartMouseStatusDto
{
    [JsonPropertyName("sequence")] public ulong Sequence { get; set; }
    [JsonPropertyName("displayIndex")] public int DisplayIndex { get; set; } = -1;
    [JsonPropertyName("mode")] public SmartMouseMode Mode { get; set; }
    [JsonPropertyName("visibility")] public SmartMouseVisibility Visibility { get; set; }
    [JsonPropertyName("x")] public float? X { get; set; }
    [JsonPropertyName("y")] public float? Y { get; set; }
}

public sealed class HostKeyboardStatusDto
{
    [JsonPropertyName("protocol")] public int Protocol { get; set; }
    [JsonPropertyName("inputAllowed")] public bool InputAllowed { get; set; }
    [JsonPropertyName("virtualAllowed")] public bool VirtualAllowed { get; set; }
    [JsonPropertyName("virtualStatus")] public int VirtualStatus { get; set; }
    [JsonPropertyName("inputBackend")] public int? InputBackend { get; set; }
    [JsonPropertyName("hidMaestroAvailable")] public bool? HidMaestroAvailable { get; set; }
    [JsonPropertyName("failedBackend")] public int? FailedBackend { get; set; }
}

public enum SessionVirtualDisplayResult
{
    Created = 1,
    Removed = 2,
    InvalidMode = 3,
    DriverUnavailable = 4,
    Failed = 5,
    Restricted = 6
}

public sealed class HostSessionVirtualDisplayDto
{
    [JsonPropertyName("superSupported")] public bool SuperSupported { get; set; }
    [JsonPropertyName("exclusive")] public bool Exclusive { get; set; }
    [JsonPropertyName("standardSupported")] public bool StandardSupported { get; set; } = true;
    [JsonPropertyName("ready")] public bool Ready { get; set; }
    [JsonPropertyName("requestId")] public uint RequestId { get; set; }
    [JsonPropertyName("result")] public SessionVirtualDisplayResult Result { get; set; }
    [JsonPropertyName("index")] public int Index { get; set; } = -1;
    [JsonPropertyName("width")] public int Width { get; set; }
    [JsonPropertyName("height")] public int Height { get; set; }
    [JsonPropertyName("refreshRate")] public int RefreshRate { get; set; }
    [JsonPropertyName("streamFailed")] public bool StreamFailed { get; set; }
}

public sealed class HostDesktopPairDto
{
    [JsonPropertyName("available")] public bool Available { get; set; }
    [JsonPropertyName("active")] public bool Active { get; set; }
    [JsonPropertyName("requestId")] public uint RequestId { get; set; }
}

public sealed record HostFpsLimitDto(
    [property: JsonPropertyName("requested")] int Requested,
    [property: JsonPropertyName("max")] int Max);

public sealed class HostSessionStatusDto
{
    [JsonPropertyName("inputAllowed")] public bool? InputAllowed { get; set; }
    [JsonPropertyName("desktopPair")] public HostDesktopPairDto? DesktopPair { get; set; }
    [JsonPropertyName("extendedDisplay")] public bool ExtendedDisplay { get; set; }
    [JsonPropertyName("sessionVirtualDisplay")] public HostSessionVirtualDisplayDto? SessionVirtualDisplay { get; set; }
    [JsonPropertyName("systemDisplay")] public HostSystemDisplayDto? SystemDisplay { get; set; }
    [JsonPropertyName("keyboard")] public HostKeyboardStatusDto? Keyboard { get; set; }
    [JsonPropertyName("windowsFpsLimit")] public HostFpsLimitDto? WindowsFpsLimit { get; set; }
    [JsonPropertyName("bandwidthDrop")] public bool BandwidthDrop { get; set; }

    [JsonPropertyName("transportRoute")]
    public int TransportRoute { get; set; }

    [JsonPropertyName("displayFirstFrameId")] public uint DisplayFirstFrameId { get; set; }

    [JsonPropertyName("activeDisplayIndex")]
    public int ActiveDisplayIndex
    {
        get;
        set;
    }

    [JsonPropertyName("nativeWidth")]
    public int NativeWidth
    {
        get;
        set;
    }

    [JsonPropertyName("nativeHeight")]
    public int NativeHeight
    {
        get;
        set;
    }

    [JsonPropertyName("streamWidth")]
    public int StreamWidth
    {
        get;
        set;
    }

    [JsonPropertyName("streamHeight")]
    public int StreamHeight
    {
        get;
        set;
    }

    [JsonPropertyName("fps")]
    public int Fps
    {
        get;
        set;
    }

    [JsonPropertyName("bitrateKbps")]
    public int BitrateKbps
    {
        get;
        set;
    }

    [JsonPropertyName("encoderBitrateKbps")]
    public int EncoderBitrateKbps { get; set; }

    [JsonPropertyName("hostHdrEnabled")]
    public bool HostHdrEnabled
    {
        get;
        set;
    }

    [JsonPropertyName("hdr")]
    public bool Hdr
    {
        get;
        set;
    }

    [JsonPropertyName("yuv444")]
    public bool Yuv444
    {
        get;
        set;
    }

    [JsonPropertyName("mouseMode")]
    public int MouseMode
    {
        get;
        set;
    }

    [JsonPropertyName("virtualMouseEngaged")]
    public bool VirtualMouseEngaged
    {
        get;
        set;
    }

    [JsonPropertyName("virtualMouseHardware")]
    public bool VirtualMouseHardware
    {
        get;
        set;
    }

    [JsonPropertyName("smartMouse")] public HostSmartMouseStatusDto? SmartMouse { get; set; }

    [JsonPropertyName("virtualSpeakerActive")]
    public bool VirtualSpeakerActive
    {
        get;
        set;
    }

    [JsonPropertyName("virtualMicActive")]
    public bool VirtualMicActive
    {
        get;
        set;
    }

    [JsonPropertyName("screenLocked")]
    public bool ScreenLocked
    {
        get;
        set;
    }

    [JsonPropertyName("secureDesktopActive")]
    public bool SecureDesktopActive { get; set; }

    [JsonPropertyName("lockPinSupported")]
    public bool LockPinSupported { get; set; }

    [JsonPropertyName("lockPinReadyAt")]
    public long LockPinReadyAt { get; set; }

    [JsonIgnore]
    public bool RequiresSecureDesktopInput => ScreenLocked || SecureDesktopActive;

    [JsonPropertyName("allowPrivacyScreen")]
    public bool AllowPrivacyScreen
    {
        get;
        set;
    }

    [JsonPropertyName("privacyScreenActive")]
    public bool PrivacyScreenActive
    {
        get;
        set;
    }

    [JsonPropertyName("hasUsbIpDriver")]
    public bool HasUsbIpDriver
    {
        get;
        set;
    }

    [JsonPropertyName("allowRemoteDriverMgmt")]
    public bool AllowRemoteDriverMgmt
    {
        get;
        set;
    } = true;

    [JsonPropertyName("lastAction")]
    public string LastAction
    {
        get;
        set;
    } = string.Empty;

    [JsonPropertyName("lastActionSeq")]
    public uint LastActionSeq
    {
        get;
        set;
    }

    [JsonPropertyName("displays")]
    public List<HostStatusDisplayDto> Displays
    {
        get;
        set;
    } = [];

    public void RestoreDesktopPairDisplays()
    {
        if (Displays.Count >= 2 || DesktopPair?.Available != true || Keyboard?.Protocol != 1 ||
            ExtendedDisplay || SessionVirtualDisplay?.Exclusive == true || ActiveDisplayIndex is not (0 or 1) ||
            Displays.Any(display => display.Index is not (0 or 1))) return;

        for (int index = 0; index < 2; index++)
        {
            if (Displays.Any(display => display.Index == index)) continue;
            Displays.Insert(index, new HostStatusDisplayDto
            {
                Index = index,
                Width = ActiveDisplayIndex == index ? NativeWidth : 0,
                Height = ActiveDisplayIndex == index ? NativeHeight : 0
            });
        }
    }
}

public sealed class RemoteSessionLaunchArgs
{
    public FeedbackSessionLog? FeedbackLog { get; init; }

    public required IntPtr Transport
    {
        get;
        init;
    }

    public required string SessionId
    {
        get;
        init;
    }

    public required string TargetDeviceId
    {
        get;
        init;
    }

    public required string HostName
    {
        get;
        init;
    }

    public string TargetDeviceName
    {
        get;
        init;
    } = string.Empty;

    public required int TransportRoute
    {
        get;
        init;
    }

    public required string ActiveEndpoint
    {
        get;
        init;
    }

    public Func<string?>? GetSignalingProtocol { get; init; }
    public Func<RelayConnectionInfo?>? GetVideoRelayInfo { get; init; }
    public Func<RelayConnectionInfo?>? GetAudioRelayInfo { get; init; }
    public Func<Task<bool>>? RequestRelaySwitchAsync { get; init; }
    public Action<SessionRouteSelection>? PinVideoRoute { get; init; }
    // Enables background direct probes for a session that started without them (relay only).
    public Action? ArmDirectUpgrade { get; init; }
    public bool RelayOnly { get; init; }
    public bool AutomaticVideoRecovery { get; init; }
    public bool CanAutomaticallyUseRelay { get; init; }

    public required string SignalingServerUrl
    {
        get;
        init;
    }

    public required string SignalingServerHost
    {
        get;
        init;
    }

    public required string SignalingServerIp
    {
        get;
        init;
    }

    public required OsmiumClientConfig InitialConfig
    {
        get;
        init;
    }

    public bool KcpEnabled
    {
        get;
        init;
    }

    public bool Encrypted { get; init; }
    public bool IsLan { get; init; }
    public string? LockPinOwner { get; init; }
    public bool ViewOnly { get; init; }

    public Action<IntPtr>? OnClientHandleReady
    {
        get;
        init;
    }
}

public sealed class HostSessionActiveInfo
{
    public required string SessionId
    {
        get;
        init;
    }

    public required string PeerDeviceId
    {
        get;
        init;
    }

    public required string PeerName
    {
        get;
        init;
    }

    public string? ControllerUserId
    {
        get;
        init;
    }

    public string ControllerDeviceName
    {
        get;
        init;
    } = string.Empty;

    public bool IsSameAccount
    {
        get;
        init;
    }

    public string ControllerDisplayName
    {
        get;
        init;
    } = string.Empty;

    public string HostDisplayName
    {
        get;
        init;
    } = string.Empty;

    public required string ActiveEndpoint
    {
        get;
        init;
    }

    public required int TransportRoute
    {
        get;
        init;
    }

}

/// <summary>
/// Per-connect UI callbacks. The global <see cref="P2PCoordinator.ClientStageUpdated"/> style
/// events cannot be attributed to a session, so a page that starts a connect passes its own sink
/// here; that keeps two simultaneous connects in the same process from writing into each other's
/// progress dialog (issue #28).
/// </summary>
public sealed class ClientConnectUiSink
{
    public delegate void StageProgress(string text, long? deadlineMs = null);

    public StageProgress? Stage { get; init; }
    public bool Recovering { get; init; }
    public SessionRecovery? Recovery { get; init; }
    public int NetworkRevision { get; init; }
    public int? RetryDelayMs { get; set; }

    public Action? StreamStarted
    {
        get;
        init;
    }

    public Func<RemoteSessionLaunchArgs, Task>? LaunchSessionAsync { get; init; }
    public Func<FileWorkspace, CancellationToken, Task>? OpenFileWorkspaceAsync { get; init; }
}

public sealed partial class P2PCoordinator : IDisposable
{
    private sealed class ClientSessionState
    {
        public required string SessionId { get; init; }
        public required string TargetDeviceId { get; init; }
        public bool Established { get; set; }
        public bool FileTransferOnly { get; init; }
        public bool AutomaticRouting { get; set; }
        public IntPtr Transport { get; set; }
        public bool DirectRoute => Transport != IntPtr.Zero && NativeMethods.Osmium_GetTransportRoute(Transport) is >= 1 and <= 3;
        public bool PeerEnded { get; set; }
        public bool PeerInterrupted { get; set; }
        public bool LocalEnded { get; set; }
        public TaskCompletionSource? LanReady { get; init; }
        public required CancellationTokenSource Lifetime { get; init; }
    }

    private readonly SettingsService _settings;
    private readonly SignalingClient _signaling;
    private readonly AccountService _account;
    private readonly HostTerminalPool _terminals;

    private readonly LoggingService _log;

    private readonly object _hostLock = new();
    private IntPtr _activeHostHandle = IntPtr.Zero;
    private volatile HostStop? _stoppingHost;
    private IntPtr _activeHostTransport = IntPtr.Zero;
    private IntPtr _activeHostAudioTransport = IntPtr.Zero;
    private CloudRelayTransport? _activeHostRelay;
    private DirectRelayRecovery? _activeHostRecovery;
    private CloudRelayTransport? _activeHostAudioRelay;
    private CancellationTokenSource? _activeHostAudioCts;
    private Task? _activeHostAudioTask;
    private WebRtcPeerTransport? _activeHostWebRtc;
    private string? _activeHostSessionId;
    private string? _activeHostPeerId;
    private volatile bool _hostSessionEstablished;
    private WindowsEnergySaverSession? _hostEnergySaverSession;
    private HostSessionActiveInfo? _pendingHostSessionInfo;
    private bool _pendingHostRefreshTempCode;
    private CancellationTokenSource? _hostConfirmTimeoutCts;

    private readonly object _clientLock = new();
    // One entry per outbound (controller) session. A device may control several hosts at the same
    // time, and may also be a host while it does so (issue #28), so no single "active" slot exists.
    private readonly Dictionary<string, ClientSessionState> _clientSessions = new(StringComparer.Ordinal);
    private sealed record PendingIncomingPeer(string PeerId, bool ExtendedDisplay, CancellationTokenSource Lifetime, bool FileTransferOnly = false)
    {
        public bool ReservesControlSlot => !ExtendedDisplay && !FileTransferOnly;
        public TaskCompletionSource Released { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public volatile bool HandshakeStarted;
        public volatile bool StartingWithInput;
    }

    private readonly Dictionary<string, PendingIncomingPeer> _pendingIncomingPeers =
        new(StringComparer.Ordinal);
    private long _connectCooldownUntilTickMs;
    private readonly ReaderWriterLockSlim _hostNativeHandleLock = new(LockRecursionPolicy.NoRecursion);

    private HostCallbacks? _hostCallbacks;
    private AuxTransferChannel? _hostAuxChannel;
    private CancellationTokenSource? _hostClipboardWatchCts;
    private volatile bool _hostViewOnlySession;
    private volatile bool _hostRemoteSharedClipboardEnabled;
    private volatile bool _hostRemoteFileTransferEnabled;
    private volatile int _hostRemoteFileTransferDirection;
    private volatile int _hostRemoteMaxFileTransferMb = 256;
    private WindowsClipboardSync? _hostClipboardSync;

    public Func<IncomingConnectEventArgs, bool, CancellationToken, Task<bool>>? ConfirmIncomingConnectionAsync
    {
        get;
        set;
    }

    public Func<bool, string, Task<bool>>? ConfirmDriverActionAsync
    {
        get;
        set;
    }

    public Func<string, string, int, CancellationToken, Task<bool>>? ConfirmPortMappingAsync { get; set; }
    public Func<string, bool, CancellationToken, Task<bool>>? ConfirmShellAsync { get; set; }
    public Func<CancellationToken, Task<bool>>? RequestAdminTerminalAsync { get; set; }

    public Func<RemoteSessionLaunchArgs, Task>? LaunchRemoteSessionAsync
    {
        get;
        set;
    }

    public Func<AccountChallengeInfo, Task<bool>>? SolveRemoteCaptchaAsync
    {
        get;
        set;
    }

    public Func<string, object[], string>? Localizer
    {
        get;
        set;
    }

    private static bool IsVersionCompatibilityError(string code, string reason) =>
        (int.TryParse(code, out int numericCode) && numericCode == OsmiumErrorCode.VersionUnsupported) ||
        string.Equals(code, "VERSION_INCOMPATIBLE", StringComparison.OrdinalIgnoreCase) ||
        string.Equals(code, "VERSION_UNSUPPORTED", StringComparison.OrdinalIgnoreCase) ||
        string.Equals(reason, "VERSION_INCOMPATIBLE", StringComparison.OrdinalIgnoreCase);

    private string GetVersionCompatibilityMessage() =>
        Tr("Conn_VersionIncompatible", OsmiumErrorCode.VersionUnsupported.ToString());

    private string Tr(string key, string fallback, params object[] args)
    {
        if (Localizer != null)
        {
            string res = Localizer(key, args);
            if (!string.IsNullOrEmpty(res) && res != key) return res;
        }

        return args.Length > 0 ? string.Format(fallback, args) : fallback;
    }

    public event Action<HostSessionActiveInfo>? HostSessionStarted;
    public event Action<OsmiumHostStats>? HostStatsUpdated;
    public event Action<string>? HostSessionEnded;
    public event Action? HostCleanupDeferred;

    public event Action<string>? ClientStageUpdated;
    public event Action? ClientStreamStarted;
    public event Action<string, long>? ClientSessionEstablished;
    public event Action<OsmiumClientStats>? ClientStatsUpdated;
    public event Action<string, string>? ClientSessionEnded;
    public event Action<int>? ConnectCooldownChanged;
    public event Action? RemoteSessionStateChanged;
    public event Action? HostSettingsLockChanged;

    // Native input can start before the host handle is published or the session is confirmed.
    public bool IsHostSettingsLocked
    {
        get
        {
            lock (_clientLock) return HasActiveHostPipeline || _pendingIncomingPeers.Values.Any(peer => peer.StartingWithInput);
        }
    }

    public bool HasActiveHostPipeline => Volatile.Read(ref _activeHostHandle) != IntPtr.Zero || _stoppingHost != null;
    public bool IsHostStreaming => _activeHostHandle != IntPtr.Zero && _hostSessionEstablished;
    public bool IsHostViewOnly => _hostViewOnlySession;

    public bool IsClientSessionActive
    {
        get
        {
            lock (_clientLock) return _clientSessions.Count > 0;
        }
    }

    public bool IsAnyRemoteSessionActive => IsHostStreaming || IsClientSessionActive;

    /// <summary>
    /// Whether this device accepts incoming remote control. Being a controller yourself is not a
    /// reason to refuse (that would make two-way control impossible), so only the user's own
    /// preference decides.
    /// </summary>
    public bool EffectiveAllowRemoteControl => _settings.Settings.AllowRemoteControl;
    private bool EffectiveAllowInputControl => EffectiveAllowRemoteControl && _settings.Settings.HostAllowInputControl;

    public int ActiveClientSessionCount
    {
        get
        {
            lock (_clientLock) return _clientSessions.Count;
        }
    }

    public bool IsClientSessionEstablished(string sessionId)
    {
        if (string.IsNullOrEmpty(sessionId)) return false;
        lock (_clientLock)
        {
            return _clientSessions.TryGetValue(sessionId, out var state) && state.Established;
        }
    }

    /// <summary>
    /// True when this device is already controlling <paramref name="targetDeviceId"/>. Used to avoid
    /// opening a second window onto the same host.
    /// </summary>
    public bool IsControllingDevice(string targetDeviceId)
    {
        if (string.IsNullOrWhiteSpace(targetDeviceId)) return false;
        string normalized = DeviceIdentity.NormalizeDeviceId(targetDeviceId);
        lock (_clientLock)
        {
            return IsControllingDeviceLocked(normalized);
        }
    }

    private bool IsControllingDeviceLocked(string deviceId)
        => _clientSessions.Values.Any(state => !state.FileTransferOnly && state.TargetDeviceId == deviceId && !state.PeerEnded && !state.LocalEnded);

    public bool CanLaunchClientSession(string sessionId)
    {
        lock (_clientLock)
        {
            return _clientSessions.TryGetValue(sessionId, out var state) && !state.PeerEnded && !state.LocalEnded;
        }
    }

    public void ReportClientSessionFailure(string sessionId, string reason) =>
        ReportClientSessionFailure(sessionId, reason, pendingOnly: false);

    private void ReportClientSessionFailure(string sessionId, string reason, bool pendingOnly)
    {
        string target;
        CancellationTokenSource? lanLifetime;
        lock (_clientLock)
        {
            if (!_clientSessions.TryGetValue(sessionId, out var state) || state.PeerEnded || state.LocalEnded ||
                (pendingOnly && state.Established)) return;
            state.LocalEnded = true;
            target = state.TargetDeviceId;
            lanLifetime = state.LanReady != null ? state.Lifetime : null;
        }

        if (lanLifetime != null) CancelSessionLifetime(lanLifetime);
        else _ = _signaling.SendSessionEndAsync(sessionId, target, reason, role: "client", failed: true);
    }

    public bool IsControlledByDevice(string targetDeviceId)
    {
        string normalized = DeviceIdentity.NormalizeDeviceId(targetDeviceId);
        if (normalized.Length == 0) return false;
        lock (_clientLock)
        {
            return HasIncomingSessionLocked(normalized);
        }
    }

    private bool HasIncomingSessionLocked(string deviceId)
        => Volatile.Read(ref _activeHostPeerId) == deviceId ||
           _pendingIncomingPeers.Values.Any(peer => !peer.FileTransferOnly && peer.PeerId == deviceId) ||
           IsDeviceExtendedDisplayActive(deviceId);

    public Task ConfirmClientSessionAsync(string sessionId)
    {
        if (string.IsNullOrWhiteSpace(sessionId)) return Task.CompletedTask;
        if (sessionId.StartsWith(LanSessionPrefix, StringComparison.Ordinal))
        {
            lock (_clientLock)
            {
                if (_clientSessions.TryGetValue(sessionId, out var state)) state.LanReady?.TrySetResult();
            }
            return Task.CompletedTask;
        }
        return _signaling.SendSessionConfirmAsync(sessionId);
    }

    public DateTimeOffset? HostSessionStartedAtUtc
    {
        get;
        private set;
    }

    public HostSessionActiveInfo? ActiveHostSessionInfo
    {
        get;
        private set;
    }

    public int RemainingConnectCooldownMs
    {
        get
        {
            long until = Interlocked.Read(ref _connectCooldownUntilTickMs);
            if (until <= 0) return 0;
            long remaining = until - Environment.TickCount64;
            return remaining > 0 ? (int)Math.Min(int.MaxValue, remaining) : 0;
        }
    }

    public P2PCoordinator(SettingsService settings, SignalingClient signaling, AccountService account,
        LoggingService log)
    {
        _settings = settings;
        _signaling = signaling;
        _account = account;
        _log = log;

        _terminals = new HostTerminalPool(() => _settings.Settings.TerminalIdleMinutes,
            login => login == _account.LoginGeneration && !_account.IsLocked && EffectiveAllowInputControl && !_settings.IsServiceHostMode);
        _settings.SessionClipboardPolicyChanged += RefreshHostClipboardPolicy;
        _signaling.CanHostInput = () => EffectiveAllowInputControl;
        _signaling.IncomingConnect += OnIncomingConnect;
        _signaling.SessionEnded += OnSignalingSessionEnded;
        _signaling.SessionEstablishedReceived += OnSignalingSessionEstablished;
        _signaling.ConnectCooldownUpdated += OnSignalingConnectCooldownUpdated;
        _account.SessionChanged += RevokeSessionVirtualDisplayOnAccountChange;
    }

    public async Task BlacklistControllerOnDeviceAsync(string targetHostDeviceId)
    {
        string norm = DeviceIdentity.NormalizeDeviceId(targetHostDeviceId);
        await _signaling.SendAccountBlacklistUserAsync(norm);
        if (norm == _settings.Identity.DeviceId && HasActiveHostPipeline)
        {
            StopHostSession();
        }
    }

    private void OnSignalingConnectCooldownUpdated(int remainingMs, string reason)
    {
        if (remainingMs <= 0)
        {
            if (string.Equals(reason, "REGISTERED", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(reason, "CLEARED", StringComparison.OrdinalIgnoreCase))
            {
                Interlocked.Exchange(ref _connectCooldownUntilTickMs, 0);
                ConnectCooldownChanged?.Invoke(0);
            }

            return;
        }

        long until = Environment.TickCount64 + remainingMs;
        Interlocked.Exchange(ref _connectCooldownUntilTickMs, until);
        _log.Info($"Server granted controller connect cooldown: {remainingMs}ms ({reason})");
        ConnectCooldownChanged?.Invoke(remainingMs);
    }

    private async Task SendClientSessionEndAndAwaitCooldownAsync(string sessionId, string targetDeviceId, string reason)
    {
        var ackTcs = new TaskCompletionSource<int>(TaskCreationOptions.RunContinuationsAsynchronously);

        void OnCooldown(int remainingMs, string _)
        {
            if (remainingMs > 0)
            {
                ackTcs.TrySetResult(remainingMs);
            }
        }

        _signaling.ConnectCooldownUpdated += OnCooldown;
        try
        {
            await _signaling.SendSessionEndAsync(sessionId, targetDeviceId, reason, role: "client");
            if (_signaling.State != SignalingConnectionState.Connected) return;
            using var timeoutCts = new CancellationTokenSource(TimeSpan.FromMilliseconds(500));
            using var reg = timeoutCts.Token.Register(() => ackTcs.TrySetResult(0));
            await ackTcs.Task;
        }
        catch
        {
        }
        finally
        {
            _signaling.ConnectCooldownUpdated -= OnCooldown;
        }
    }

    private (string host, ushort stunPort) GetStunEndpoint()
    {
        var uri = new Uri(SignalingClient.NormalizeServerUrl(_settings.Settings.SignalingServerUrl));
        if (_settings.Settings.StunPortOverride > 0)
        {
            return (uri.Host, (ushort)_settings.Settings.StunPortOverride);
        }

        string host = !string.IsNullOrWhiteSpace(_signaling.AdvertisedStunHost)
            ? _signaling.AdvertisedStunHost
            : uri.Host;
        return (host, _signaling.AdvertisedStunPort);
    }

    private TimeSpan GetEffectiveProbeTimeout()
    {
        var s = _settings.Settings;
        int ms = s.AdvancedSettingsUnlocked ? Math.Clamp(s.AdvStunProbeTimeoutMs, 1000, 10000) : 3500;
        return TimeSpan.FromMilliseconds(ms);
    }

    private int GetEffectiveP2pPunchTimeoutMs()
    {
        var s = _settings.Settings;
        return s.AdvancedSettingsUnlocked ? Math.Clamp(s.AdvP2pPunchTimeoutMs, 600, 6000) : 1800;
    }

    private int GetEffectiveP2pMaxAttempts()
    {
        var s = _settings.Settings;
        return s.AdvancedSettingsUnlocked ? Math.Clamp(s.AdvP2pMaxAttempts, 1, 5) : 2;
    }

    private bool GetEffectiveKcpAllowed()
    {
        var s = _settings.Settings;
        return !s.AdvancedSettingsUnlocked || s.AdvKcpMode != 1;
    }

    private bool GetEffectiveRelayAutoUpgrade(bool relayOnly)
    {
        if (relayOnly) return false;
        var s = _settings.Settings;
        return !s.AdvancedSettingsUnlocked || s.AdvRelayAutoUpgradeP2p;
    }

    private void ConfigureMainlandP2p(IntPtr transport, BridgeReadyEventArgs bridge)
    {
        int hint = bridge.P2pQualityHint ?? BridgeReadyEventArgs.UnclassifiedP2p;
        try { NativeMethods.Osmium_ConfigureMainlandP2p(transport, hint); }
        catch (EntryPointNotFoundException) { _log.Warn("Mainland P2P monitoring unavailable"); }
    }

    public void SetAutomaticRelayFallback(bool enabled)
    {
        lock (_clientLock)
        {
            _settings.Settings.AutomaticRelayFallback = enabled;
            foreach (var session in _clientSessions.Values)
            {
                if (session.LanReady == null && session.Transport != IntPtr.Zero)
                    NativeMethods.Osmium_SetAutomaticRelayFallback(session.Transport,
                        enabled && session.AutomaticRouting ? 1 : 0);
            }
        }
        _settings.SaveSettings();
    }

    private void ConfigureDirectStandby(IntPtr transport)
    {
        // Disabling relay upgrades must not disable IPv6 to IPv4 failover.
        const int standbyOnly = 2;
        var (host, port) = GetStunEndpoint();
        NativeMethods.Osmium_ConfigureTransportP2pUpgrade(transport,
            GetEffectiveRelayAutoUpgrade(false) ? 1 : standbyOnly, host, port,
            GetEffectiveRelayUpgradeInitialDelayMs(), GetEffectiveRelayUpgradeIntervalMs());
    }

    private int GetEffectiveRelayUpgradeInitialDelayMs()
    {
        var s = _settings.Settings;
        return s.AdvancedSettingsUnlocked ? Math.Clamp(s.AdvRelayUpgradeInitialDelaySec, 1, 120) * 1000 : 1000;
    }

    private int GetEffectiveRelayUpgradeIntervalMs()
    {
        var s = _settings.Settings;
        return s.AdvancedSettingsUnlocked ? Math.Clamp(s.AdvRelayUpgradeIntervalSec, 10, 180) * 1000 : 15000;
    }

    private int GetEffectiveRelayConnectTimeoutMs()
    {
        var s = _settings.Settings;
        return s.AdvancedSettingsUnlocked ? Math.Clamp(s.AdvRelayConnectTimeoutMs, 4000, 30000) : 12000;
    }

    private int GetEffectiveRelayMaxBitrateKbps()
    {
        var s = _settings.Settings;
        return s.AdvancedSettingsUnlocked ? Math.Clamp(s.AdvRelayMaxBitrateKbps, 2000, 60000) : 16000;
    }

    private static (IntPtr Handle, string CandidatesJson) CreateSessionTransport(string? stunHost, ushort stunPort,
        bool enableIPv6Direct, bool interfaceOnly = false)
    {
        var candidates = new StringBuilder(4096);
        int created = NativeMethods.Osmium_CreateSessionTransport(stunHost, stunPort, interfaceOnly,
            enableIPv6Direct, LocalProxyPolicy.Bypass, out IntPtr handle, candidates, candidates.Capacity);
        return created != 0 && handle != IntPtr.Zero
            ? (handle, candidates.ToString())
            : (IntPtr.Zero, "[]");
    }

    private static void ReleaseTransportWhenReady(Task<(IntPtr Handle, string CandidatesJson)>? probe)
    {
        if (probe == null) return;
        _ = probe.ContinueWith(task =>
        {
            if (task.IsCompletedSuccessfully && task.Result.Handle != IntPtr.Zero)
            {
                NativeMethods.Osmium_DestroyTransport(task.Result.Handle);
            }
        }, TaskScheduler.Default);
    }

    private static async Task<(IntPtr Handle, string CandidatesJson)> CompleteTransportProbeAsync(
        Task<(IntPtr Handle, string CandidatesJson)> probe, bool relayOnly, bool enableIPv6Direct, CancellationToken deadline,
        CancellationToken cancellation = default)
    {
        try
        {
            var result = await probe.WaitAsync(deadline);
            if (result.Handle != IntPtr.Zero) return result;
        }
        catch (OperationCanceledException) when (deadline.IsCancellationRequested)
        {
            ReleaseTransportWhenReady(probe);
            cancellation.ThrowIfCancellationRequested();
        }


        var local = CreateSessionTransport(null, 0, enableIPv6Direct, interfaceOnly: !relayOnly);
        return local.Handle != IntPtr.Zero || relayOnly ? local : CreateSessionTransport(null, 0, enableIPv6Direct);
    }

    private static byte[] DeriveSessionAesKey(
        ECDiffieHellman localEcdh,
        byte[] peerPublicKeyBytes,
        byte[] sessionToken16)
    {
        using var peerEcdh = ECDiffieHellman.Create();
        peerEcdh.ImportSubjectPublicKeyInfo(peerPublicKeyBytes, out _);
        byte[] rawSecret = localEcdh.DeriveRawSecretAgreement(peerEcdh.PublicKey);
        try
        {
            byte[] info = Encoding.ASCII.GetBytes("OSM1-SESSION-KEY-V1");
            return HKDF.DeriveKey(HashAlgorithmName.SHA256, rawSecret, 32, sessionToken16, info);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(rawSecret);
        }
    }

    private static byte[] DeriveAudioSessionToken(byte[] sessionToken16)
    {
        byte[] tok = (byte[])sessionToken16.Clone();
        if (tok.Length >= 16)
        {
            tok[15] ^= 0xA5;
        }

        return tok;
    }

    private static byte[] DeriveAudioAesKey(byte[] sessionAesKey32)
    {
        using var hmac = new HMACSHA256(sessionAesKey32);
        return hmac.ComputeHash(Encoding.ASCII.GetBytes("OSM2-AUDIO-KEY"));
    }

    private static byte[] ComputeAccessAuthTag(
        string accessCode,
        byte[] sessionToken16,
        byte[] challengeNonce,
        byte[] clientPub,
        byte[] hostPub)
    {
        byte[] codeBytes = Encoding.UTF8.GetBytes(accessCode.Trim().ToUpperInvariant());
        byte[] codeHash = SHA256.HashData(codeBytes);
        try
        {
            using var hmac = new HMACSHA256(codeHash);
            using var ms = new MemoryStream();
            ms.Write(sessionToken16);
            ms.Write(challengeNonce);
            ms.Write(clientPub);
            ms.Write(hostPub);
            return hmac.ComputeHash(ms.ToArray());
        }
        finally
        {
            CryptographicOperations.ZeroMemory(codeBytes);
            CryptographicOperations.ZeroMemory(codeHash);
        }
    }

    private static byte[] BindSignalingAuthTag(byte[] aesKey, byte[] authTag)
    {
        ReadOnlySpan<byte> context = "OSM1-CONNECT-AUTH-V2"u8;
        Span<byte> input = stackalloc byte[context.Length + 32];
        context.CopyTo(input);
        authTag.CopyTo(input[context.Length..]);
        byte[] bound = HMACSHA256.HashData(aesKey, input);
        CryptographicOperations.ZeroMemory(input);
        return bound;
    }

    /// <summary>
    /// Removes punch-dependent candidates (types such as "nat-s+1" / "nat-sh") from a candidate
    /// JSON array. Used by <see cref="RemoteConnectionMode.DirectOnly"/>, which must only try addresses
    /// that are reachable without NAT hole punching.
    /// </summary>
    private static string StripPunchCandidates(string candidatesJson)
    {
        if (string.IsNullOrWhiteSpace(candidatesJson) ||
            string.Equals(candidatesJson, "[]", StringComparison.Ordinal))
        {
            return candidatesJson;
        }

        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(candidatesJson);
            if (doc.RootElement.ValueKind != System.Text.Json.JsonValueKind.Array) return candidatesJson;

            var sb = new StringBuilder(candidatesJson.Length);
            sb.Append('[');
            int kept = 0;
            foreach (var candidate in doc.RootElement.EnumerateArray())
            {
                string type = candidate.TryGetProperty("type", out var typeEl) &&
                              typeEl.ValueKind == System.Text.Json.JsonValueKind.String
                    ? typeEl.GetString() ?? string.Empty
                    : string.Empty;
                if (type.StartsWith("nat-", StringComparison.OrdinalIgnoreCase)) continue;
                if (kept++ > 0) sb.Append(',');
                sb.Append(candidate.GetRawText());
            }

            sb.Append(']');
            return kept == doc.RootElement.GetArrayLength() ? candidatesJson : sb.ToString();
        }
        catch
        {
            return candidatesJson;
        }
    }

    public Task<(bool success, string message)> ConnectToSameAccountDeviceAsync(
        string targetDeviceId,
        bool viewOnly,
        CancellationToken ct = default,
        ClientConnectUiSink? uiSink = null)
        => ConnectToRemoteAsync(targetDeviceId, string.Empty, ct, sameAccountConnect: true, viewOnly: viewOnly,
            uiSink: uiSink);

    private async Task<bool> RefreshSignalingAuthAsync(CancellationToken ct)
    {
        if (!_account.IsLoggedIn) return false;
        if (_signaling.IsDeviceIdRejectedForAuth(_account.BoundDeviceId))
        {
            _log.Warn(
                $"Skipping connect auth refresh: account device ID {_account.BoundDeviceId} was rejected by signaling server");
            return false;
        }

        var rotate = await _account.RotateLtokenAsync();
        if (!rotate.Ok || !_account.HasLtoken) return false;
        if (_signaling.IsDeviceIdRejectedForAuth(_account.BoundDeviceId)) return false;

        await _signaling.UpdateAuthTokenAsync(_account.CurrentLtoken);
        if (_signaling.State == SignalingConnectionState.Connected && !_signaling.IsAccountAuthenticated)
        {
            await _signaling.WaitForAccountAuthAsync(TimeSpan.FromSeconds(3), ct);
        }

        return _account.IsLoggedIn && _account.HasLtoken &&
               !_signaling.IsDeviceIdRejectedForAuth(_account.BoundDeviceId);
    }

    public async Task<(bool success, string message)> ConnectToRemoteAsync(
        string targetDeviceId,
        string accessCode,
        CancellationToken ct = default,
        bool sameAccountConnect = false,
        bool viewOnly = false,
        bool captchaRetried = false,
        bool authRetried = false,
        ClientConnectUiSink? uiSink = null)
    {
        var openWorkspace = uiSink?.OpenFileWorkspaceAsync;
        bool fileTransferOnly = openWorkspace != null;
        bool recovering = uiSink?.Recovering == true;
        bool NetworkChanged() => uiSink?.Recovery != null && uiSink.NetworkRevision != uiSink.Recovery.Revision;
        void RetryNetwork(int delayMs = 0)
        {
            if (uiSink?.Recovery != null) uiSink.RetryDelayMs = Math.Max(0, delayMs);
        }
        if (fileTransferOnly && !sameAccountConnect)
            return (false, Tr("FileTransfer_ChannelUnavailable", "Unable to open the file channel."));
        // NOTE: this used to refuse while the local device was being controlled by someone else.
        // Being a host and a controller at the same time is supported (issue #28): the native
        // engine keeps one handle per session, so both directions can run concurrently.

        // Progress goes to the global event (kept for compatibility) and to the caller's own sink,
        // so simultaneous connects cannot overwrite each other's progress dialog.
        void ReportStage(string text, long? deadlineMs = null)
        {
            if (string.IsNullOrEmpty(text)) return;
            ClientStageUpdated?.Invoke(text);
            uiSink?.Stage?.Invoke(text, deadlineMs);
        }

        void ReportStreamStarted()
        {
            ClientStreamStarted?.Invoke();
            uiSink?.StreamStarted?.Invoke();
        }

        string normalizedTarget = DeviceIdentity.NormalizeDeviceId(targetDeviceId);
        if (normalizedTarget.Length < 6)
        {
            return (false, Tr("Conn_InvalidId", "Please enter a valid target Device ID"));
        }

        if (!fileTransferOnly)
            viewOnly |= _account.FindPeerDevice(normalizedTarget)?.AllowInput == false;

        string ReverseSessionMessage()
            => Tr("Conn_ReverseSession", OsmiumErrorCode.ReverseSession.ToString());

        if (!fileTransferOnly && IsControlledByDevice(normalizedTarget))
        {
            return (false, ReverseSessionMessage());
        }

        if (!sameAccountConnect && string.IsNullOrWhiteSpace(accessCode))
        {
            return (false, Tr("Conn_EmptyCode", "Please enter an access code"));
        }

        if (_signaling.State != SignalingConnectionState.Connected || (recovering && !_signaling.IsTransportRegistered))
        {
            RetryNetwork();
            return (false, Tr("Conn_Offline", "Device is offline; please check network connection or server URL"));
        }

        if (!_account.IsLoggedIn && !_signaling.GuestControllerEnabled)
        {
            return (false,
                Tr("Conn_AccountRequired", "Please sign in to an Osmium account before initiating remote control"));
        }

        if (_account.IsLoggedIn)
        {
            if (!authRetried && (_account.IsLtokenExpiringSoon || !_signaling.IsAccountAuthenticated))
            {
                await RefreshSignalingAuthAsync(ct);
            }
            else if (!await _account.EnsureAuthenticatedAsync())
            {
                return (false,
                    Tr("Conn_AccountRequired", "Please sign in to an Osmium account before initiating remote control"));
            }

            if (!_account.IsLoggedIn || !_account.HasLtoken)
            {
                return (false, Tr("Acc_ErrAuthRequired", "Session expired; please sign in again"));
            }

            if (_signaling.IsDeviceIdRejectedForAuth(_account.BoundDeviceId) && !_signaling.IsAccountAuthenticated)
            {
                return (false, Tr("Acc_ErrAuthRequired", "Session expired; please sign in again"));
            }

            if (_account.IsLocked)
            {
                return (false, Tr("Acc_ErrLocked", "Account is currently locked"));
            }
        }

        int activeCooldownMs = RemainingConnectCooldownMs;
        if (!fileTransferOnly && activeCooldownMs > 0)
        {
            RetryNetwork(activeCooldownMs);
            int waitSeconds = Math.Max(1, (int)Math.Ceiling(activeCooldownMs / 1000.0));
            return (false, Tr("Conn_CooldownWait", "Please wait {0}s before connecting again", waitSeconds));
        }

        byte[] sessionToken = RandomNumberGenerator.GetBytes(16);
        byte[] audioSessionToken = DeriveAudioSessionToken(sessionToken);
        string sessionId = Convert.ToHexString(sessionToken);
        var connectionMode = (recovering ? uiSink?.Recovery?.RouteSelection : null) switch
        {
            SessionRouteSelection.Relay => RemoteConnectionMode.RelayOnly,
            SessionRouteSelection.Direct when _settings.Settings.ConnectionMode != RemoteConnectionMode.DirectOnly =>
                RemoteConnectionMode.PunchOnly,
            _ => _settings.Settings.ConnectionMode
        };
        bool relayOnly = !fileTransferOnly && connectionMode == RemoteConnectionMode.RelayOnly;
        // "Direct only" must not punch through NAT, and neither punch-only nor direct-only may
        // silently fall back to the cloud relay.
        bool punchEnabled = fileTransferOnly || connectionMode != RemoteConnectionMode.DirectOnly;
        bool recoveringLan = recovering && uiSink?.Recovery?.RecoveringLan == true && !relayOnly;
        bool relayFallbackAllowed = !fileTransferOnly && (relayOnly ||
            (connectionMode == RemoteConnectionMode.Auto && !recoveringLan &&
                (!recovering || _settings.Settings.AutomaticRelayFallback)));
        _log.Info($"Connecting with method {connectionMode} (punch={punchEnabled}, relayFallback={relayFallbackAllowed})");

        IntPtr transport = IntPtr.Zero;
        Task<(IntPtr Handle, string CandidatesJson)>? preTransportTask = null;
        CloudRelayTransport? clientRelay = null;
        DirectRelayRecovery? clientRecovery = null;
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(ct);
        ct = lifetime.Token;
        bool requestSent = false;
        bool launchedSessionHandledEnd = false;
        CancellationTokenRegistration pendingCancellation = default;

        bool firstClientSession;
        lock (_clientLock)
        {
            if (fileTransferOnly && _updateHandoff)
                return (false, Tr("Conn_UpdateInProgress", "Osmium is updating. Try again after the update."));

            if (!fileTransferOnly && HasIncomingSessionLocked(normalizedTarget))
            {
                return (false, ReverseSessionMessage());
            }

            _clientSessions[sessionId] = new ClientSessionState
            {
                SessionId = sessionId,
                TargetDeviceId = normalizedTarget,
                FileTransferOnly = fileTransferOnly,
                Established = false,
                Lifetime = lifetime
            };
            firstClientSession = _clientSessions.Count == 1;
        }

        using var feedbackLog = fileTransferOnly ? null : _account.BeginFeedbackLog(host: false);
        if (firstClientSession)
        {
            // Announce that we are a controller, but keep the "accepting remote control" flag as
            // the user configured it: being a controller must not disable being a host (#28).
            _ = _signaling.UpdateStatusAsync(EffectiveAllowRemoteControl, _settings.Identity.DeviceName);
        }

        RemoteSessionStateChanged?.Invoke();

        try
        {
            using var clientEcdh = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
            byte[] clientPubBytes = clientEcdh.PublicKey.ExportSubjectPublicKeyInfo();
            string clientPubB64 = Convert.ToBase64String(clientPubBytes);

            var challengeTcs =
                new TaskCompletionSource<ConnectChallengeEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var bridgeReadyTcs =
                new TaskCompletionSource<BridgeReadyEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var relayFallbackTcs =
                new TaskCompletionSource<RelayFallbackEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
            var rejectTcs =
                new TaskCompletionSource<ConnectRejectEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);

            void OnChallenge(ConnectChallengeEventArgs c)
            {
                if (c.SessionId == sessionId) challengeTcs.TrySetResult(c);
            }

            void OnBridgeReady(BridgeReadyEventArgs br)
            {
                if (br.SessionId == sessionId) bridgeReadyTcs.TrySetResult(br);
            }

            void OnRelayFallback(RelayFallbackEventArgs rf)
            {
                if (rf.SessionId == sessionId &&
                    !string.Equals(rf.Channel, "audio", StringComparison.OrdinalIgnoreCase))
                {
                    relayFallbackTcs.TrySetResult(rf);
                }
            }

            void OnReject(ConnectRejectEventArgs r)
            {
                if (r.SessionId == sessionId) rejectTcs.TrySetResult(r);
            }

            _signaling.ConnectChallengeReceived += OnChallenge;
            _signaling.BridgeReady += OnBridgeReady;
            if (!fileTransferOnly) _signaling.RelayFallbackReceived += OnRelayFallback;
            _signaling.ConnectRejected += OnReject;

            byte[]? aesKey = null;
            byte[]? authTag = null;
            try
            {
                bool clientEncrypt = fileTransferOnly || _signaling.EncryptionRequired || _settings.Settings.EnableEncryption;
                string? pinOwner = sameAccountConnect && clientEncrypt && _account.IsLoggedIn
                    ? _account.CurrentUserId : null;
                ReportStage(Tr("Conn_Requesting", "Connecting to {0}...",
                    DeviceIdentity.FormatDeviceId(normalizedTarget)));


                var (stunHost, stunPort) = relayOnly ? (null, (ushort)0) : GetStunEndpoint();
                bool interfaceOnly = !relayOnly && !punchEnabled;
                bool enableIPv6Direct = _settings.Settings.EnableIPv6Direct;
                preTransportTask = Task.Run(() => CreateSessionTransport(stunHost, stunPort, enableIPv6Direct, interfaceOnly));

                ct.ThrowIfCancellationRequested();
                if (!fileTransferOnly) PrepareVideoAdapter(_settings.Settings.PreferredDecoderGpuId);
                requestSent = true;
                await _signaling.SendConnectRequestAsync(
                    sessionId,
                    normalizedTarget,
                    clientPubB64,
                    "[]",
                    clientEncrypt,
                    _account.CurrentLtoken,
                    sameAccountConnect,
                    viewOnly,
                    relayOnly,
                    fileTransferOnly,
                    fastP2pRecovery: !fileTransferOnly && !relayOnly && relayFallbackAllowed &&
                        connectionMode == RemoteConnectionMode.Auto && _settings.Settings.AutomaticRelayFallback);
                pendingCancellation = ct.Register(() =>
                    ReportClientSessionFailure(sessionId, "Client canceled connection", pendingOnly: true));

                string RemoteDisabledMessage() => fileTransferOnly
                    ? Tr("FileTransfer_RemotePermissionRequired",
                        "This server requires the target device to allow remote control even for standalone file transfers.")
                    : Tr("Conn_TargetRemoteDisabled", "Target device has disabled remote control");

                (bool rejected, string rejectMsg) FormatReject(ConnectRejectEventArgs rej)
                {
                    if (recovering && rej.Code == "HOST_BUSY") RetryNetwork();
                    if (fileTransferOnly && rej.Code == "FILE_TRANSFER_P2P_REQUIRED")
                        return (true, FileWorkspaceP2pFailure());
                    if (rej.Code == "FILE_TRANSFER_NOT_ALLOWED")
                    {
                        string? os = _account.FindPeerDevice(normalizedTarget)?.OsVersion;
                        if (os?.Contains("Windows", StringComparison.OrdinalIgnoreCase) == true)
                            return (true, Tr("FileTransfer_StandaloneDeniedWindows", "Enable file transfer in Settings → General → File Transfer on the target Windows device."));
                        if (os?.Contains("macOS", StringComparison.OrdinalIgnoreCase) == true)
                            return (true, Tr("FileTransfer_StandaloneDeniedMac", "Grant folder access from the target Mac’s local device page."));
                        return (true, Tr("FileTransfer_StandaloneDenied", "Enable standalone file transfer in the target device’s file transfer settings."));
                    }
                    if (IsVersionCompatibilityError(rej.Code, rej.Reason))
                        return (true, GetVersionCompatibilityMessage());
                    if (int.TryParse(rej.Code, out int numericCode))
                    {
                        switch (numericCode)
                        {
                            case OsmiumErrorCode.AccountAuthRequired:
                                return (true,
                                    Tr("Acc_ErrAuthRequired", "Session expired; please sign in again"));
                            case OsmiumErrorCode.AccountLocked:
                                return (true, Tr("Acc_ErrLocked", "Account is currently locked"));
                            case OsmiumErrorCode.BlacklistedByHost:
                                return (true,
                                    Tr("Conn_BlacklistedByHost", "Your account has been blocked by the target device"));
                            case OsmiumErrorCode.CaptchaRequired:
                                return (true,
                                    Tr("Conn_CaptchaRequired",
                                        "Daily remote control limit reached; please complete security verification"));
                            case OsmiumErrorCode.ConnectCooldown:
                            {
                                int cdMs = rej.CooldownMs > 0 ? rej.CooldownMs : RemainingConnectCooldownMs;
                                if (recovering || NetworkChanged()) RetryNetwork(cdMs);
                                int waitSeconds = Math.Max(1, (int)Math.Ceiling(Math.Max(1000, cdMs) / 1000.0));
                                return (true,
                                    Tr("Conn_CooldownWait", "Please wait {0}s before connecting again", waitSeconds));
                            }
                            case OsmiumErrorCode.DeviceOffline:
                                if (recovering || NetworkChanged()) RetryNetwork();
                                return (true, Tr("Conn_TargetOffline", "Target device is currently offline"));
                            case OsmiumErrorCode.RemoteDisabled:
                                return (true, RemoteDisabledMessage());
                            case OsmiumErrorCode.SelfConnect:
                                return (true, Tr("Conn_SelfConnect", "Cannot connect to this device itself"));
                            case OsmiumErrorCode.ReverseSession:
                                return (true, ReverseSessionMessage());
                            case OsmiumErrorCode.RateLimited:
                                return (true, Tr("Acc_ErrRateLimited", "Too many requests; please try again shortly"));
                        }
                    }

                    if (string.Equals(rej.Code, "REMOTE_DISABLED", StringComparison.OrdinalIgnoreCase))
                    {
                        return (true, RemoteDisabledMessage());
                    }

                    if (string.Equals(rej.Code, "ENCRYPTION_MISMATCH", StringComparison.OrdinalIgnoreCase))
                    {
                        return (true,
                            Tr("Conn_EncryptionMismatch",
                                "Encryption setting mismatch: both host and controller must enable or disable encrypted transport"));
                    }

                    if (string.Equals(rej.Code, "INVALID_ACCESS_CODE", StringComparison.OrdinalIgnoreCase))
                    {
                        return (true, Tr("Conn_InvalidCode", "Incorrect access code"));
                    }

                    if (string.Equals(rej.Code, "AUTH_TIMEOUT", StringComparison.OrdinalIgnoreCase))
                    {
                        return (true, Tr("Conn_AuthTimeout", "Verification timed out"));
                    }

                    if (string.Equals(rej.Code, ApprovalTimeoutCode, StringComparison.OrdinalIgnoreCase))
                    {
                        return (true, Tr("Conn_Timeout", ApprovalTimeoutCode));
                    }

                    if (string.Equals(rej.Code, "RELAY_NOT_ALLOWED", StringComparison.OrdinalIgnoreCase))
                    {
                        return (true, Tr("Conn_HostRelayBlocked",
                            "The target device's connection method does not allow the Cloud Relay"));
                    }

                    return string.IsNullOrWhiteSpace(rej.Reason)
                        ? (true, Tr("Conn_RejectedCode", "Connection rejected - {0}", rej.Code))
                        : (true, Tr("Conn_Rejected", "Connection rejected {0}: {1}", rej.Code, rej.Reason));
                }

                ConnectChallengeEventArgs challenge;
                using (var challengeTimeout = CancellationTokenSource.CreateLinkedTokenSource(ct))
                {
                    challengeTimeout.CancelAfter(TimeSpan.FromSeconds(20));
                    using var reg =
                        challengeTimeout.Token.Register(() => challengeTcs.TrySetCanceled(challengeTimeout.Token));
                    var finished = await Task.WhenAny(challengeTcs.Task, rejectTcs.Task);
                    if (finished == rejectTcs.Task)
                    {
                        var rej = await rejectTcs.Task;
                        bool hasNumericCode = int.TryParse(rej.Code, out int rejNum);
                        if (!authRetried &&
                            hasNumericCode &&
                            rejNum == OsmiumErrorCode.AccountAuthRequired &&
                            _account.IsLoggedIn)
                        {
                            _log.Warn(
                                "Connect rejected with AccountAuthRequired (2010); refreshing ltoken and retrying once");
                            bool refreshed = await RefreshSignalingAuthAsync(ct);
                            if (refreshed)
                            {
                                return await ConnectToRemoteAsync(
                                    targetDeviceId,
                                    accessCode,
                                    ct,
                                    sameAccountConnect,
                                    viewOnly,
                                    captchaRetried,
                                    authRetried: true,
                                    uiSink: uiSink);
                            }
                        }

                        bool isCaptchaReject = hasNumericCode &&
                                               rejNum == OsmiumErrorCode.CaptchaRequired;
                        if (!captchaRetried &&
                            isCaptchaReject &&
                            rej.Challenge != null &&
                            SolveRemoteCaptchaAsync != null)
                        {
                            ReportStage(Tr("Conn_CaptchaRequired",
                                "Daily remote control limit reached; please complete security verification"));
                            bool solved = await SolveRemoteCaptchaAsync(rej.Challenge);
                            if (solved)
                            {
                                return await ConnectToRemoteAsync(
                                    targetDeviceId,
                                    accessCode,
                                    ct,
                                    sameAccountConnect,
                                    viewOnly,
                                    captchaRetried: true,
                                    authRetried: authRetried,
                                    uiSink: uiSink);
                            }

                            return (false, Tr("Conn_CaptchaCancelled", "Security verification was canceled"));
                        }

                        var (_, msg) = FormatReject(rej);
                        return (false, msg);
                    }

                    challenge = await challengeTcs.Task;
                }

                string encodedNonce = challenge.HostChallengeNonceBase64;
                bool fileChallenge = encodedNonce.StartsWith(FileWorkspaceSignaling.ChallengePrefix, StringComparison.Ordinal);
                if (challenge.RelayOnly && !relayFallbackAllowed)
                    return (false, fileTransferOnly ? FileWorkspaceP2pFailure() :
                        Tr("Conn_ModeRelayRequired", "The target requires a Cloud Relay connection, which the current connection method does not allow"));
                if (fileChallenge != fileTransferOnly ||
                    (fileTransferOnly && string.IsNullOrWhiteSpace(challenge.SameAccountAuthSecret)))
                    return (false, Tr("FileTransfer_ChannelUnavailable", "The target did not accept the file channel."));

                if (challenge.EnableEncryption != clientEncrypt ||
                    (challenge.EncryptionRequired && !challenge.EnableEncryption))
                {
                    return (false,
                        Tr("Conn_EncryptionMismatch",
                            "Encryption setting mismatch: both host and controller must enable or disable encrypted transport"));
                }

                string effectiveCode = sameAccountConnect && !string.IsNullOrEmpty(challenge.SameAccountAuthSecret)
                    ? challenge.SameAccountAuthSecret
                    : accessCode;
                if (string.IsNullOrWhiteSpace(effectiveCode))
                {
                    return (false, Tr("Conn_InvalidCode", "Incorrect access code"));
                }

                byte[] hostPubBytes = Convert.FromBase64String(challenge.HostPublicKeyBase64);
                if (fileTransferOnly)
                {
                    effectiveCode = FileWorkspaceSignaling.AccessCode(effectiveCode);
                    encodedNonce = encodedNonce[FileWorkspaceSignaling.ChallengePrefix.Length..];
                }
                byte[] challengeNonce = Convert.FromBase64String(encodedNonce);
                aesKey = DeriveSessionAesKey(clientEcdh, hostPubBytes, sessionToken);
                authTag = ComputeAccessAuthTag(effectiveCode, sessionToken, challengeNonce, clientPubBytes,
                    hostPubBytes);

                relayOnly |= challenge.RelayOnly;
                if (!relayOnly && _settings.Settings.StunPortOverride <= 0 &&
                    !string.IsNullOrWhiteSpace(challenge.StunHost) && challenge.StunPort > 0)
                {
                    (stunHost, stunPort) = (challenge.StunHost, challenge.StunPort);
                }

                ReportStage(relayOnly
                    ? Tr("Conn_VerifyingAuth", "Verifying access code...")
                    : Tr("Conn_Probing", "Detecting network endpoints..."));
                string localCandidatesJson;
                using (var probeTimeout = CancellationTokenSource.CreateLinkedTokenSource(ct))
                {
                    probeTimeout.CancelAfter(GetEffectiveProbeTimeout());
                    var videoProbe = preTransportTask;
                    preTransportTask = null;
                    (transport, localCandidatesJson) =
                        await CompleteTransportProbeAsync(videoProbe, relayOnly, enableIPv6Direct, probeTimeout.Token, ct);
                }

                if (transport == IntPtr.Zero)
                {
                    RetryNetwork();
                    return (false, Tr("Conn_BindFailed", "Unable to bind local UDP transport port"));
                }
                bool automaticVideoRecovery = connectionMode == RemoteConnectionMode.Auto && !relayOnly;
                NativeMethods.Osmium_SetAutomaticRelayFallback(transport,
                    automaticVideoRecovery && !fileTransferOnly && _settings.Settings.AutomaticRelayFallback ? 1 : 0);
                if (automaticVideoRecovery)
                {
                    try { NativeMethods.Osmium_EnableVideoRecovery(transport); }
                    catch (EntryPointNotFoundException) { automaticVideoRecovery = false; }
                }

                // "Direct only" advertises only addresses the peer can reach without punching.
                string advertisedCandidatesJson = relayOnly ? "[]" : localCandidatesJson;
                if (!punchEnabled)
                {
                    advertisedCandidatesJson = StripPunchCandidates(localCandidatesJson);
                    _log.Info("Direct-only mode: advertised candidates exclude NAT punching endpoints");
                }

                ReportStage(Tr("Conn_VerifyingAuth", "Verifying access code..."));


                if (!await _signaling.SendConnectAuthAsync(
                        sessionId,
                        normalizedTarget,
                        Convert.ToBase64String(challenge.BoundAuth || fileTransferOnly ? BindSignalingAuthTag(aesKey, authTag) : authTag),
                        advertisedCandidatesJson, ct, fileWorkspace: fileTransferOnly))
                {
                    RetryNetwork();
                    return (false,
                        Tr("Conn_Offline", "Device is offline; please check network connection or server URL"));
                }

                BridgeReadyEventArgs bridge;
                using (var bridgeTimeout = CancellationTokenSource.CreateLinkedTokenSource(ct))
                {
                    bridgeTimeout.CancelAfter(TimeSpan.FromSeconds(18));
                    using var reg =
                        bridgeTimeout.Token.Register(() => bridgeReadyTcs.TrySetCanceled(bridgeTimeout.Token));
                    var waitBridgeTask = Task.WhenAny(bridgeReadyTcs.Task, rejectTcs.Task);
                    while (!waitBridgeTask.IsCompleted && !bridgeTimeout.IsCancellationRequested)
                    {
                        using var retryDelayCts = CancellationTokenSource.CreateLinkedTokenSource(bridgeTimeout.Token);
                        var retryDelay = Task.Delay(TimeSpan.FromSeconds(4), retryDelayCts.Token);
                        var step = await Task.WhenAny(waitBridgeTask, retryDelay);
                        if (step == waitBridgeTask)
                        {
                            retryDelayCts.Cancel();
                            break;
                        }

                        if (!bridgeTimeout.IsCancellationRequested)
                        {
                            if (!await _signaling.SendBridgeCandidatesAsync(
                                    sessionId,
                                    advertisedCandidatesJson,
                                    ct: ct, fileWorkspace: fileTransferOnly))
                            {
                                RetryNetwork();
                                return (false,
                                    Tr("Conn_Offline",
                                        "Device is offline; please check network connection or server URL"));
                            }
                        }
                    }

                    var finished = await waitBridgeTask;
                    if (finished == rejectTcs.Task)
                    {
                        var (_, msg) = FormatReject(await rejectTcs.Task);
                        return (false, msg);
                    }

                    try
                    {
                        bridge = await bridgeReadyTcs.Task;
                    }
                    catch (OperationCanceledException) when (!ct.IsCancellationRequested)
                    {
                        RetryNetwork();
                        return (false, Tr("Conn_BridgeTimeout", "Timed out establishing connection bridge"));
                    }
                }

                NativeMethods.Osmium_SetNatPunchConservative(_settings.Settings.ConservativeNatPunch ? 1 : 0);
                if (NetworkChanged())
                {
                    RetryNetwork();
                    return (false, Tr("Conn_ReconnectingNetwork", "Reconnecting..."));
                }
                NativeMethods.Osmium_SetTransportPunchHint(transport, bridge.PunchDelayMs,
                    bridge.SamePublicNetwork ? 1 : 0);
                if (automaticVideoRecovery && !fileTransferOnly) ConfigureMainlandP2p(transport, bridge);
                // "Direct only" also refuses the peer's punch-dependent endpoints, otherwise
                // ConnectPeerP2P would still punch through the NAT.
                string peerCandidatesJson = bridge.CandidatesJson;
                if (!punchEnabled)
                {
                    peerCandidatesJson = StripPunchCandidates(bridge.CandidatesJson);
                }

                bool skipDirectVideo = relayOnly || advertisedCandidatesJson == "[]" ||
                                       string.IsNullOrWhiteSpace(peerCandidatesJson) ||
                                       peerCandidatesJson == "[]";
                int maxDirectAttempts = GetEffectiveP2pMaxAttempts();
                int p2pPunchTimeoutMs = GetEffectiveP2pPunchTimeoutMs();
                var epSb = new StringBuilder(128);
                int transportRoute = 0;
                async Task<bool> TryDirectVideoAsync()
                {
                    int punchOk = 0;
                    for (int attempt = 1; !skipDirectVideo && attempt <= maxDirectAttempts; attempt++)
                    {
                        ct.ThrowIfCancellationRequested();
                        ReportStage(attempt == 1
                            ? Tr("Conn_Punching", "Establishing direct connection...")
                            : Tr("Conn_PunchRetryingFmt", "Retrying direct connection ({0}/{1})...", attempt,
                                maxDirectAttempts));

                        if (attempt > 1)
                        {
                            try
                            {
                                await _signaling.SendBridgeCandidatesAsync(sessionId, advertisedCandidatesJson,
                                    ct: ct, fileWorkspace: fileTransferOnly);
                            }
                            catch
                            {
                            }
                        }

                        long attemptStartMs = Environment.TickCount64;
                        epSb.Clear();
                        punchOk = await Task.Run(() => NativeMethods.Osmium_ConnectPeerP2P(
                            transport,
                            sessionToken,
                            1,
                            peerCandidatesJson,
                            p2pPunchTimeoutMs,
                            out transportRoute,
                            epSb,
                            epSb.Capacity), ct);

                        if (punchOk != 0)
                        {
                            _log.Info(
                                $"Client video direct P2P succeeded (attempt={attempt}, route={transportRoute}, ep={epSb})");
                            break;
                        }

                        if (Environment.TickCount64 - attemptStartMs < 200 ||
                            (relayFallbackAllowed && relayFallbackTcs.Task.IsCompleted))
                        {
                            break;
                        }
                    }
                    return punchOk != 0;
                }

                NativeMethods.Osmium_SetTransportEncryption(transport, clientEncrypt ? 1 : 0);
                if (clientEncrypt)
                {
                    NativeMethods.Osmium_SetTransportKey(transport, aesKey);
                }

                bool relayTimedOut = false;
                bool relayAttempted = false;

                string ConnectionFailure()
                {
                    string direct = connectionMode switch
                    {
                        RemoteConnectionMode.DirectOnly => Tr("Conn_DirectPathFailed", "Direct connection failed"),
                        RemoteConnectionMode.PunchOnly => Tr("Conn_PunchPathFailed", "P2P hole punching failed"),
                        _ => Tr("Conn_DirectOrPunchFailed", "Direct/P2P connection failed")
                    };
                    if (!relayAttempted) return direct;
                    string relay = relayTimedOut
                        ? Tr("Conn_RelayStartupTimeout", "Cloud relay connection timed out")
                        : Tr("Conn_RelayFailed", "Cloud relay connection failed");
                    return skipDirectVideo ? relay :
                        Tr("Conn_MultiplePathsFailedFmt", "Connection failed ({0}, {1})", direct, relay);
                }

                void ReportRelayWait(RelayWait wait)
                {
                    string label = wait.Phase switch
                    {
                        RelayStartupPhase.Allocating => Tr("Conn_RequestingRelay", "Requesting Cloud Relay…"),
                        RelayStartupPhase.Queued when wait.Queue is { } queue => Tr("Conn_RelayQueue",
                            "Relay full - Position {0} of {1}", queue.Position, queue.Total),
                        RelayStartupPhase.WaitingForPeer => Tr("Conn_WaitingRelayPeer", "Waiting for the relay peer…"),
                        _ => Tr("Conn_ConnectingRelay", "Connecting to Cloud Relay…")
                    };
                    ReportStage(label, wait.DeadlineMs);
                }

                bool FastP2pAuth() => bridge.MainlandP2p && automaticVideoRecovery && relayFallbackAllowed &&
                    _settings.Settings.AutomaticRelayFallback && transportRoute == 3;

                async Task<bool> SwitchToCloudRelayAsync()
                {
                    if (NetworkChanged()) return false;
                    if (!relayFallbackAllowed || NativeMethods.Osmium_GetTransportRoute(transport) == 1) return false;
                    relayAttempted = true;

                    RelayFallbackEventArgs? allocation = null;
                    ReportStage(Tr("Conn_RequestingRelay", "Requesting Cloud Relay…"));
                    try
                    {
                        if (!relayFallbackTcs.Task.IsCompleted)
                            await _signaling.SendRelayFallbackAsync(sessionId, "video", FastP2pAuth(), ct);
                        allocation = await _signaling.WaitForRelayAllocationAsync(
                            relayFallbackTcs.Task, sessionId, "video", ct, ReportRelayWait);
                    }
                    catch (TimeoutException)
                    {
                        relayTimedOut = true;
                    }
                    catch (OperationCanceledException) when (!ct.IsCancellationRequested)
                    {
                    }

                    if (allocation == null || string.IsNullOrWhiteSpace(allocation.RelayToken)) return false;

                    clientRelay?.Dispose();
                    clientRelay = new CloudRelayTransport(transport, "Relay", _log)
                    {
                        StartupProgress = ReportRelayWait
                    };
                    bool relayOk = await clientRelay.ConnectAndBindAsync(sessionToken, 1,
                        GetEffectiveRelayConnectTimeoutMs(), ct, _signaling, allocation);
                    ct.ThrowIfCancellationRequested();
                    if (!relayOk)
                    {
                        relayTimedOut = clientRelay.StartupTimedOut;
                        clientRelay.Dispose();
                        clientRelay = null;
                        return false;
                    }

                    transportRoute = 4;
                    epSb.Clear();
                    epSb.Append(clientRelay.EndpointLabel);
                    bool allowUpgrade = GetEffectiveRelayAutoUpgrade(relayOnly);
                    var (upgStunHost, upgStunPort) = allowUpgrade ? GetStunEndpoint() : (null, (ushort)0);
                    NativeMethods.Osmium_ConfigureTransportP2pUpgrade(
                        transport,
                        allowUpgrade ? 1 : 0,
                        upgStunHost,
                        upgStunPort,
                        GetEffectiveRelayUpgradeInitialDelayMs(),
                        GetEffectiveRelayUpgradeIntervalMs());
                    return true;
                }

                bool connected = await TryDirectVideoAsync();
                if (fileTransferOnly && (!connected || !IsFileWorkspaceP2p(transport)))
                {
                    if (recovering || NetworkChanged()) RetryNetwork();
                    return (false, FileWorkspaceP2pFailure());
                }
                if (!connected)
                {
                    if (NetworkChanged())
                    {
                        RetryNetwork();
                        return (false, ConnectionFailure());
                    }
                    if (!relayFallbackAllowed)
                    {
                        if (recovering) RetryNetwork();
                        return (false, ConnectionFailure());
                    }

                    if (!skipDirectVideo)
                    {
                        ReportStage(Tr("Conn_SwitchingRelay",
                            "Direct channel unreachable, switching to Cloud Relay..."));
                    }
                    connected = await SwitchToCloudRelayAsync();
                }

                if (!connected)
                {
                    RetryNetwork();
                    return (false, ConnectionFailure());
                }

                bool effectiveKcp = !fileTransferOnly && bridge.KcpEnabled && transportRoute != 4 && GetEffectiveKcpAllowed();
                NativeMethods.Osmium_SetTransportKcpEnabled(transport, effectiveKcp ? 1 : 0);

                var s = _settings.Settings;
                var clientCfg = CreateClientConfig(normalizedTarget,
                    $"Osmium - {challenge.HostName} ({DeviceIdentity.FormatDeviceId(normalizedTarget)})");
                bool viewer = !fileTransferOnly && (viewOnly || challenge.ViewOnly);
                if (viewer)
                {
                    clientCfg.EnableVirtualMic = clientCfg.EnableVirtualSpeaker = 0;
                    clientCfg.LocalMicDeviceId = null;
                }
                if (transportRoute == 4)
                    clientCfg.BitrateKbps = Math.Min(clientCfg.BitrateKbps, _signaling.RelayBitrateLimitKbps(sessionId));

                ReportStage(transportRoute == 4
                    ? Tr("Conn_VerifyingRelay", "Cloud relay active, verifying access code...")
                    : Tr("Conn_VerifyingDirect", "Direct channel active, verifying access code..."));
                int authRes;
                try
                {
                    int authTimeoutMs = transportRoute switch
                    {
                        4 => 10000,
                        _ => relayFallbackAllowed && relayFallbackTcs.Task.IsCompleted ? 2500 : 5000
                    };
                    authRes = await Task.Run(
                        () => NativeMethods.Osmium_AuthenticateClient(transport, authTag, in clientCfg, authTimeoutMs),
                        ct);

                    if (authRes == 0 && transportRoute is 2 or 3 && relayFallbackAllowed)
                    {
                        if (await SwitchToCloudRelayAsync())
                        {
                            effectiveKcp = false;
                            NativeMethods.Osmium_SetTransportKcpEnabled(transport, 0);
                            clientCfg.BitrateKbps = Math.Min(clientCfg.BitrateKbps,
                                _signaling.RelayBitrateLimitKbps(sessionId));
                            ReportStage(
                                Tr("Conn_VerifyingRelay", "Cloud relay active, verifying access code..."));
                            authRes = await Task.Run(
                                () => NativeMethods.Osmium_AuthenticateClient(transport, authTag, in clientCfg, 10000),
                                ct);
                        }
                    }
                    else if (authRes == 0 && !relayFallbackAllowed)
                    {
                        _log.Warn($"Connection method {connectionMode} forbids the relay fallback after a failed direct handshake");
                    }

                }
                finally
                {
                    if (aesKey != null)
                    {
                        CryptographicOperations.ZeroMemory(aesKey);
                        aesKey = null;
                    }

                    if (authTag != null)
                    {
                        CryptographicOperations.ZeroMemory(authTag);
                        authTag = null;
                    }
                }

                if (relayAttempted && transportRoute != 4)
                {
                    RetryNetwork();
                    return (false, ConnectionFailure());
                }
                if (authRes == -1)
                {
                    return (false, Tr("Conn_InvalidCode", "Incorrect access code"));
                }

                if (authRes == 0)
                {
                    RetryNetwork();
                    return (false, fileTransferOnly ? FileWorkspaceP2pFailure() : Tr("Conn_AuthTimeout", "Verification timed out"));
                }

                if (openWorkspace != null)
                {
                    if (!IsFileWorkspaceP2p(transport)) return (false, FileWorkspaceP2pFailure());
                    try
                    {
                        using var data = CreateFileWorkspaceChannel(transport, controller: true);
                        using var workspace = new FileWorkspace(data, () => true, () => true, () => true);
                        using var sharing = CancellationTokenSource.CreateLinkedTokenSource(ct);
                        long started = Environment.TickCount64;
                        lock (_clientLock)
                        {
                            if (_clientSessions.TryGetValue(sessionId, out var fileState)) fileState.Transport = transport;
                        }
                        var pump = PumpFileWorkspaceAsync(transport, data, () => true, sharing.Token);
                        try
                        {
                            var page = openWorkspace(workspace, sharing.Token);
                            await Task.WhenAny(page, pump);
                            await sharing.CancelAsync();
                            await Task.WhenAll(page, pump);
                            if (await pump && !ct.IsCancellationRequested)
                            {
                                if (Environment.TickCount64 - started >= 30000) uiSink?.Recovery?.Stable();
                                RetryNetwork();
                            }
                        }
                        finally
                        {
                            await sharing.CancelAsync();
                            await pump;
                        }
                    }
                    finally
                    {
                        launchedSessionHandledEnd = true;
                        await _signaling.SendSessionEndAsync(sessionId, normalizedTarget, "File transfer closed", role: "client");
                    }
                    return (true, Tr("Conn_SessionEnded", "Session ended"));
                }

                bool isSameAccountSession = !string.IsNullOrWhiteSpace(challenge.SameAccountAuthSecret) ||
                                            _account.FindPeerDevice(normalizedTarget) != null;
                string hostWhom = isSameAccountSession
                    ? _account.ResolveAccountDeviceName(normalizedTarget, challenge.HostName)
                    : challenge.HostName;
                string targetDeviceName = hostWhom;
                if (!isSameAccountSession && !string.IsNullOrWhiteSpace(hostWhom))
                {
                    int sepIdx = hostWhom.IndexOf(" - ", StringComparison.Ordinal);
                    if (sepIdx >= 0 && sepIdx + 3 < hostWhom.Length)
                    {
                        targetDeviceName = hostWhom[(sepIdx + 3)..];
                    }
                }

                if (!isSameAccountSession)
                {
                    _settings.RecordRecentSession(normalizedTarget, hostWhom);
                }
                ReportStage(Tr("Conn_Starting", "Starting remote desktop..."));
                uiSink?.Recovery?.ObserveVideoRoute(transportRoute);

                if (transportRoute is 2 or 3 && automaticVideoRecovery)
                {
                    ConfigureDirectStandby(transport);
                }
                if (!relayOnly && transportRoute != 1 && (transportRoute != 4 || automaticVideoRecovery))
                {
                    clientRecovery = new DirectRelayRecovery(_signaling, _log, sessionId,
                        sessionToken, transport, 1,
                        GetEffectiveRelayConnectTimeoutMs(), automatic: automaticVideoRecovery,
                        hasExistingRelay: () => clientRelay?.ConnectionInfo != null,
                        automaticEnabled: () => _settings.Settings.AutomaticRelayFallback);
                }

                var launchRemoteSession = uiSink?.LaunchSessionAsync ?? LaunchRemoteSessionAsync;
                if (launchRemoteSession != null)
                {
                    string sigUrl = SignalingClient.NormalizeServerUrl(s.SignalingServerUrl);
                    string sigHost = new Uri(sigUrl).Host;
                    string sigIp = sigHost;
                    string controllerWho = isSameAccountSession
                        ? _account.GetEffectiveLocalDeviceName()
                        : (!string.IsNullOrWhiteSpace(_account.CurrentUsername)
                            ? _account.CurrentUsername
                            : (!string.IsNullOrWhiteSpace(challenge.ControllerUserName)
                                ? challenge.ControllerUserName
                                : _account.GetEffectiveLocalDeviceName()));
                    string displayHeader = viewer
                        ? $"{Tr("Peer_ViewOnlyAction", "View only")} · {hostWhom}"
                        : Tr("Session_WhoControllingWhomFmt", "{0} is controlling {1}", controllerWho, hostWhom);
                    if (!string.IsNullOrWhiteSpace(_signaling.ResolvedServerIp))
                    {
                        sigIp = _signaling.ResolvedServerIp;
                    }

                    var launchArgs = new RemoteSessionLaunchArgs
                    {
                        FeedbackLog = feedbackLog,
                        Transport = transport,
                        SessionId = sessionId,
                        TargetDeviceId = normalizedTarget,
                        HostName = displayHeader,
                        TargetDeviceName = targetDeviceName,
                        TransportRoute = transportRoute,
                        ActiveEndpoint = epSb.ToString(),
                        GetSignalingProtocol = () => _signaling.HttpProtocol,
                        GetVideoRelayInfo = () => clientRelay?.ConnectionInfo ?? clientRecovery?.ConnectionInfo,
                        GetAudioRelayInfo = () => clientRelay?.ConnectionInfo ?? clientRecovery?.ConnectionInfo,
                        RequestRelaySwitchAsync = clientRecovery == null ? null : clientRecovery.RequestRelayAsync,
                        PinVideoRoute = selection =>
                        {
                            lock (_clientLock)
                            {
                                if (!_clientSessions.TryGetValue(sessionId, out var state) ||
                                    state.Transport == IntPtr.Zero || state.Transport != transport) return;
                                if (uiSink?.Recovery is { } recovery) recovery.RouteSelection = selection;
                                state.AutomaticRouting = false;
                                NativeMethods.Osmium_SetAutomaticRelayFallback(transport, 0);
                                NativeMethods.Osmium_ConfigureTransportP2pUpgrade(transport, 0, null, 0, 0, 0);
                            }
                        },
                        ArmDirectUpgrade = () =>
                        {
                            var (armStunHost, armStunPort) = GetStunEndpoint();
                            NativeMethods.Osmium_ConfigureTransportP2pUpgrade(transport, 1, armStunHost, armStunPort,
                                GetEffectiveRelayUpgradeInitialDelayMs(), GetEffectiveRelayUpgradeIntervalMs());
                        },
                        RelayOnly = relayOnly,
                        AutomaticVideoRecovery = automaticVideoRecovery,
                        CanAutomaticallyUseRelay = automaticVideoRecovery && transportRoute != 1,
                        SignalingServerUrl = sigUrl,
                        SignalingServerHost = sigHost,
                        SignalingServerIp = sigIp,
                        InitialConfig = clientCfg,
                        ViewOnly = viewer,
                        KcpEnabled = effectiveKcp,
                        Encrypted = clientEncrypt,
                        LockPinOwner = !viewer && !string.IsNullOrWhiteSpace(challenge.SameAccountAuthSecret)
                            ? pinOwner : null,
                    };

                    lock (_clientLock)
                    {
                        if (_clientSessions.TryGetValue(sessionId, out var state))
                        {
                            state.Established = false;
                            state.Transport = transport;
                            state.AutomaticRouting = automaticVideoRecovery && transportRoute != 1;
                            NativeMethods.Osmium_SetAutomaticRelayFallback(transport,
                                state.AutomaticRouting && _settings.Settings.AutomaticRelayFallback ? 1 : 0);
                        }
                    }

                    try
                    {
                        ct.ThrowIfCancellationRequested();
                        if (!CanLaunchClientSession(sessionId))
                            return (false, Tr("Conn_SessionEnded", "Session ended"));
                        ReportStreamStarted();
                        await launchRemoteSession(launchArgs);
                    }
                    finally
                    {
                        launchedSessionHandledEnd = true;
                        bool endReported;
                        bool wasEstablished;
                        lock (_clientLock)
                        {
                            bool known = _clientSessions.TryGetValue(sessionId, out var state);
                            endReported = known && (state!.PeerEnded || state.LocalEnded);
                            wasEstablished = known && state!.Established;
                        }

                        if (!endReported)
                        {
                            if (wasEstablished)
                            {
                                await SendClientSessionEndAndAwaitCooldownAsync(sessionId, normalizedTarget,
                                    "Client closed session");
                            }
                            else
                            {
                                await _signaling.SendSessionEndAsync(sessionId, normalizedTarget,
                                    "Client closed before mutual confirmation", role: "client", failed: true);
                            }
                        }
                    }

                    return (true, Tr("Conn_SessionEnded", "Session ended"));
                }

                // The legacy SDL window always forwards input.
                if (viewer) return (false, Tr("Session_ViewOnlyUnavailable", "Unable to start a view-only session."));

                // Kept as locals (not fields) so concurrent sessions each own their native
                // callbacks; a shared field would drop the delegate of the session started first
                // while its native function pointers were still in use.
                OsmiumClientStartedDelegate startedDelegate = (w, h, codec, dec) =>
                {
                    feedbackLog?.Connected();
                    _log.Info($"Client stream started: {w}x{h} {codec} via {dec}");
                    _ = ConfirmClientSessionAsync(sessionId);
                    ReportStreamStarted();
                };
                OsmiumClientStatsDelegate statsDelegate = (in OsmiumClientStats stats) =>
                {
                    if (stats.TransportRoute == 4)
                    {
                        int lossX100 = NativeMethods.Osmium_GetTransportLossSample(transport);
                        if (lossX100 >= 0)
                            _signaling.ReportRelayLoss(sessionId, lossX100 / 100.0);
                    }
                    feedbackLog?.Sample(in stats);
                    ClientStatsUpdated?.Invoke(stats);
                };
                OsmiumClientEndedDelegate endedDelegate = (code, msg) =>
                {
                    _log.Info($"Client stream ended ({code}): {msg}");
                    ReportClientSessionFailure(sessionId, msg);
                    ClientSessionEnded?.Invoke(sessionId, msg);
                };

                var callbacks = new OsmiumClientCallbacks
                {
                    OnStarted =
                        System.Runtime.InteropServices.Marshal.GetFunctionPointerForDelegate(startedDelegate),
                    OnStatsUpdated =
                        System.Runtime.InteropServices.Marshal.GetFunctionPointerForDelegate(statsDelegate),
                    OnEnded =
                        System.Runtime.InteropServices.Marshal.GetFunctionPointerForDelegate(endedDelegate),
                    OnLog = IntPtr.Zero,
                    OnStatusJson = IntPtr.Zero
                };

                clientCfg.ShowPerformanceOverlay = s.ShowPerformanceOverlay ? 1 : 0;
                lock (_clientLock)
                {
                    if (_clientSessions.TryGetValue(sessionId, out var state))
                    {
                        state.Established = false;
                        state.Transport = transport;
                    }
                }

                try
                {
                    await Task.Run(() => NativeMethods.Osmium_RunClientSession(transport, in clientCfg, in callbacks),
                        CancellationToken.None);
                }
                finally
                {
                    launchedSessionHandledEnd = true;
                    bool wasEstablished;
                    bool endReported;
                    lock (_clientLock)
                    {
                        bool known = _clientSessions.TryGetValue(sessionId, out var state);
                        wasEstablished = known && state!.Established;
                        endReported = known && (state!.PeerEnded || state.LocalEnded);
                    }

                    if (!endReported && wasEstablished)
                    {
                        await SendClientSessionEndAndAwaitCooldownAsync(sessionId, normalizedTarget,
                            "Client closed session");
                    }
                    else if (!endReported)
                    {
                        await _signaling.SendSessionEndAsync(sessionId, normalizedTarget,
                            "Client closed before mutual confirmation", role: "client", failed: true);
                    }
                }

                return (true, Tr("Conn_SessionEnded", "Session ended"));
            }
            finally
            {
                if (aesKey != null) CryptographicOperations.ZeroMemory(aesKey);
                if (authTag != null) CryptographicOperations.ZeroMemory(authTag);
                _signaling.ConnectChallengeReceived -= OnChallenge;
                _signaling.BridgeReady -= OnBridgeReady;
                _signaling.RelayFallbackReceived -= OnRelayFallback;
                _signaling.ConnectRejected -= OnReject;
            }
        }
        catch (OperationCanceledException)
        {
            if (!ct.IsCancellationRequested) RetryNetwork();
            return (false, Tr("Conn_Timeout", "Connection timed out or canceled"));
        }
        catch (Exception ex)
        {
            if (ex is IOException or HttpRequestException or System.Net.Sockets.SocketException)
                RetryNetwork();
            _log.Error($"ConnectToRemoteAsync error: {ex}");
            return (false, ex.Message);
        }
        finally
        {
            pendingCancellation.Dispose();
            _signaling.ForgetLiveSession(sessionId);
            if (requestSent && !launchedSessionHandledEnd)
            {
                ReportClientSessionFailure(sessionId, "Client connection failed before session established");
            }

            clientRecovery?.Dispose();
            clientRelay?.Dispose();
            ReleaseTransportWhenReady(preTransportTask);
            if (transport != IntPtr.Zero)
            {
                lock (_clientLock)
                {
                    if (_clientSessions.TryGetValue(sessionId, out var state))
                        state.Transport = IntPtr.Zero;
                }
                NativeMethods.Osmium_DestroyTransport(transport);
            }

            bool noMoreClientSessions;
            lock (_clientLock)
            {
                if (_clientSessions.Remove(sessionId, out var finished) && finished.PeerInterrupted &&
                    !finished.LocalEnded && (fileTransferOnly || !launchedSessionHandledEnd))
                    RetryNetwork();
                noMoreClientSessions = _clientSessions.Count == 0;
            }

            if (noMoreClientSessions)
            {
                _ = _signaling.UpdateStatusAsync(EffectiveAllowRemoteControl, _settings.Identity.DeviceName);
            }

            RemoteSessionStateChanged?.Invoke();
        }
    }
}

using System.Text.Json.Serialization;
using Osmium.Core.Network;

namespace Osmium.Core.Models;

public enum VideoCodecPreference
{
    Auto = 0,
    H264 = 1,
    Hevc = 2,
    Av1 = 3
}

public enum HardwarePreference
{
    Auto = 0,
    ForceHardware = 1,
    ForceSoftware = 2
}

public enum HostDisplayBehavior
{
    Unchanged = 0,
    Extend = 1,
    Primary = 2,
    Only = 3,
    Mirrored = 4
}

public enum StreamWindowMode
{
    Fullscreen = 0,
    BorderlessWindowed = 1,
    Windowed = 2
}

public enum CaptureSysKeysMode
{
    Off = 0,
    FullscreenOnly = 1,
    Always = 2
}

public enum RemoteKeyboardMapping
{
    Physical,
    Layout
}

public enum AudioChannelConfig
{
    Stereo = 0,
    Surround51 = 1,
    Surround71 = 2
}

/// <summary>
/// How an outgoing remote session is allowed to reach the host.
/// </summary>
public enum RemoteConnectionMode
{
    /// <summary>Punch a direct path, fall back to the cloud relay when that fails.</summary>
    Auto = 0,

    /// <summary>Only peer-to-peer (LAN, public address or NAT hole punching); never use the relay.</summary>
    PunchOnly = 1,

    /// <summary>Only addresses that are directly reachable; no NAT hole punching and no relay.</summary>
    DirectOnly = 2,

    /// <summary>Always go through the cloud relay, never connect peer-to-peer.</summary>
    RelayOnly = 3
}

public enum NetworkAdapterPolicy
{
    Auto = 0,
    PreferSelected = 1,
    OnlySelected = 2
}

public enum UiWindowDisplayMode
{
    Windowed = 0,
    Maximized = 1,
    Fullscreen = 2
}

/// <summary>
/// How the remote picture is placed inside the session window (#9).
/// </summary>
public enum RemoteDisplayMode
{
    /// <summary>Keep the host aspect ratio and letterbox the extra space.</summary>
    Fit = 0,

    /// <summary>Fill the whole surface; the picture may be distorted.</summary>
    Stretch = 1,

    /// <summary>One host pixel per output pixel, clipped to the surface.</summary>
    Original = 2,
    Fill = 3,
    Expand = 4,
    Tile = 5
}

public enum AppThemePreference
{
    Light = 0,
    Dark = 1,
    System = 2
}

public enum OsdDetailLevel
{
    Compact = 0,
    Standard = 1,
    Detailed = 2
}

public enum NetworkOsdSize
{
    Small,
    Medium,
    Large
}

public enum RemoteMouseMode
{
    ControllerMouse = 0,
    VirtualMouse = 1,
    SmartMode = 2
}

public enum FileTransferDirection
{
    Bidirectional = 0,
    ControllerToHostOnly = 1,
    HostToControllerOnly = 2
}

public sealed class RecentSessionRecord
{
    public string DeviceId
    {
        get;
        set;
    } = string.Empty;

    public string Alias
    {
        get;
        set;
    } = string.Empty;

    public string? Remark { get; set; }

    public DateTimeOffset LastConnectedAt
    {
        get;
        set;
    } = DateTimeOffset.UtcNow;

    public string FormattedId => DeviceIdentity.FormatDeviceId(DeviceId);
    public string DisplayName => !string.IsNullOrWhiteSpace(Remark) ? Remark
        : !string.IsNullOrWhiteSpace(Alias) ? Alias : FormattedId;
}

public sealed class VirtualLanRoomRecord
{
    public string RoomCode { get; set; } = string.Empty;
    public string Label { get; set; } = string.Empty;
    public DateTimeOffset LastJoinedAt { get; set; } = DateTimeOffset.UtcNow;
}

public sealed class RemoteSessionProfile
{
    public bool IsSparse { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? TargetWidth { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? TargetHeight { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? ScalePercent { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? Fps { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? AutoAdjustBitrate { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? BitrateKbps { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? EnableHdr { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? EnableYuv444 { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? EnableVsync { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public RemoteMouseMode? MouseMode { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public RemoteKeyboardMapping? KeyboardMapping { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? PreferVirtualKeyboard { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? VirtualSpeaker { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? VirtualMic { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? LocalMicDeviceId { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? SharedClipboard { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? FileTransfer { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? DisplayKey { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? DisplayIndex { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? PrivacyScreen { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? SignOutAfterSession { get; set; }

    public RemoteSessionProfile Clone() => new()
    {
        IsSparse = true,
        TargetWidth = TargetWidth,
        TargetHeight = TargetHeight,
        ScalePercent = ScalePercent,
        Fps = Fps,
        AutoAdjustBitrate = AutoAdjustBitrate,
        BitrateKbps = BitrateKbps,
        EnableHdr = EnableHdr,
        EnableYuv444 = EnableYuv444,
        EnableVsync = EnableVsync,
        MouseMode = MouseMode,
        KeyboardMapping = KeyboardMapping,
        PreferVirtualKeyboard = PreferVirtualKeyboard,
        VirtualSpeaker = VirtualSpeaker,
        VirtualMic = VirtualMic,
        LocalMicDeviceId = LocalMicDeviceId,
        SharedClipboard = SharedClipboard,
        FileTransfer = FileTransfer,
        DisplayKey = DisplayKey,
        DisplayIndex = DisplayIndex,
        PrivacyScreen = PrivacyScreen,
        SignOutAfterSession = SignOutAfterSession
    };

    public bool HasAnyOverride() =>
        TargetWidth.HasValue || TargetHeight.HasValue || ScalePercent.HasValue || Fps.HasValue ||
        AutoAdjustBitrate.HasValue || BitrateKbps.HasValue || EnableHdr.HasValue ||
        EnableYuv444.HasValue || EnableVsync.HasValue || MouseMode.HasValue ||
        KeyboardMapping.HasValue || PreferVirtualKeyboard.HasValue ||
        VirtualSpeaker.HasValue || VirtualMic.HasValue || LocalMicDeviceId != null ||
        SharedClipboard.HasValue || FileTransfer.HasValue ||
        !string.IsNullOrEmpty(DisplayKey) || (DisplayIndex.HasValue && DisplayIndex.Value >= 0) ||
        PrivacyScreen.HasValue || SignOutAfterSession.HasValue;
}

public readonly record struct RemoteOsdPosition(double X, double Y);

public readonly record struct RemoteOsdLayout(RemoteOsdPosition? Performance, RemoteOsdPosition? Network);

public sealed record RemoteSessionWindowSize(int Width, int Height)
{
    public bool IsMaximized { get; init; } = true;
}

public sealed class OsmiumSettings : IJsonOnDeserializing
{
    public List<PortMappingRule> PortMappingRules { get; set; } = [];
    public int ParallelFileTransfers { get; set; } = 3;

    public const string FixedSignalingServerUrl = "https://api.osmium.org.cn";
    public const int MinStreamFps = 10;
    public const int DefaultStreamWidth = 1920;
    public const int DefaultStreamHeight = 1080;
    public const int MaxStreamWidth = 8192;
    public const int MaxStreamHeight = 4320;
    public const int MaxStreamFps = 460;
    public const int FollowHostFps = -1;
    public static IReadOnlyList<int> StreamFpsPresets { get; } =
        Array.AsReadOnly<int>([30, 60, 90, 120, 144, 165, 180, 240, 360, MaxStreamFps]);

    public static int ResolveStreamFps(int preference, int hostHz = 0)
    {
        int fps = preference == FollowHostFps ? hostHz : preference;
        return Math.Clamp(fps > 0 ? fps : 60, MinStreamFps, MaxStreamFps);
    }

    public string SignalingServerOverride
    {
        get;
        set;
    } = string.Empty;

    [JsonIgnore]
    public string SignalingServerUrl => string.IsNullOrWhiteSpace(SignalingServerOverride)
        ? FixedSignalingServerUrl
        : SignalingServerOverride.Trim();

    public string? LastAnnouncedUpdateVersion
    {
        get;
        set;
    }

    public Dictionary<string, MessageCenterReadState> MessageCenterReadStates
    {
        get;
        set;
    } = new(StringComparer.Ordinal);

    public int StunPortOverride
    {
        get;
        set;
    } = 0;

    [JsonIgnore] public bool AutoConnectSignaling => true;

    public RemoteConnectionMode ConnectionMode
    {
        get;
        set;
    } = RemoteConnectionMode.Auto;

    /// <summary>
    /// Legacy "relay only" flag, kept so settings written by older builds still load correctly.
    /// It is now a view onto <see cref="RemoteConnectionMode"/>.
    /// </summary>
    public bool RelayOnly
    {
        get => ConnectionMode == RemoteConnectionMode.RelayOnly;
        set
        {
            if (value)
            {
                ConnectionMode = RemoteConnectionMode.RelayOnly;
            }
            else if (ConnectionMode == RemoteConnectionMode.RelayOnly)
            {
                ConnectionMode = RemoteConnectionMode.Auto;
            }
        }
    }

    public bool EnableIPv6Direct { get; set; }

    public bool ConservativeNatPunch
    {
        get;
        set;
    }

    public bool BypassLocalProxy
    {
        get;
        set;
    } = true;

    public bool EnableEncryption
    {
        get;
        set;
    } = true;

    public bool AllowRemoteControl
    {
        get;
        set;
    } = true;

    public const int DefaultLanPort = 47642;

    public bool AllowLanRemoteControl { get; set; }

    public bool ShowLanPeersInSidebar { get; set; }

    public int LanCardColumns { get; set; } = 1;

    public int LanListenPort { get; set; } = DefaultLanPort;

    public bool AutomaticRelayFallback { get; set; } = true;

    public bool RequireApprovalDialog
    {
        get;
        set;
    } = false;

    /// <summary>
    /// Picture placement used by the controlling window. Remembered across
    /// sessions and switchable from the in-session menu (#9).
    /// </summary>
    public RemoteDisplayMode DisplayMode
    {
        get;
        set;
    } = RemoteDisplayMode.Fit;

    public bool FullscreenBarOnLeft { get; set; }

    /// <summary>
    /// Local playback volume of the remote audio, in percent. It only scales
    /// what this machine plays; the host keeps capturing audio unchanged.
    /// </summary>
    public int ClientOutputVolume
    {
        get;
        set;
    } = 100;

    // -1 follows the current primary display. Older settings store an explicit index.
    public int HostDisplayIndex { get; set; } = -1;
    public string HostDisplayName { get; set; } = string.Empty;

    public HostDisplayBehavior HostDisplayBehavior { get; set; }

    public bool AllowCaptureSettingsWhileControlled { get; set; }

    public int HostMaxWidth
    {
        get;
        set;
    } = 0;

    public int HostMaxHeight
    {
        get;
        set;
    } = 0;

    public bool HostLimitVideoRates
    {
        get;
        set;
    }

    public bool HostFixedFrameRate
    {
        get;
        set;
    }

    public int HostMaxFps
    {
        get;
        set;
    } = 120;

    public int HostMaxBitrateKbps
    {
        get;
        set;
    } = 60000;

    public VideoCodecPreference HostCodec
    {
        get;
        set;
    } = VideoCodecPreference.Auto;

    public HardwarePreference HostEncoderMode
    {
        get;
        set;
    } = HardwarePreference.Auto;

    public bool HostCaptureAudio
    {
        get;
        set;
    } = true;

    public int TerminalIdleMinutes { get; set; } = 1440;

    public bool HostAllowInputControl
    {
        get;
        set;
    } = true;

    public bool HostCaptureCursor
    {
        get;
        set;
    } = true;

    public bool HostWakeDisplayOnConnect
    {
        get;
        set;
    } = true;

    public bool HostDisableEnergySaverDuringSession
    {
        get;
        set;
    } = true;

    public bool HostAllowPrivacyScreen
    {
        get;
        set;
    } = true;

    public bool HostUsePrivacyWallpaper
    {
        get;
        set;
    }

    public bool HostAllowRemoteDriverMgmt
    {
        get;
        set;
    } = true;

    public bool HostRequireDriverConfirm
    {
        get;
        set;
    } = false;

    public int SettingsSchemaVersion
    {
        get;
        set;
    } = 0;

    public int TargetWidth
    {
        get;
        set;
    } = DefaultStreamWidth;

    public int TargetHeight
    {
        get;
        set;
    } = DefaultStreamHeight;

    public int Fps
    {
        get;
        set;
    } = 60;

    public int BitrateKbps
    {
        get;
        set;
    } = 20000;

    public bool UnlockBitrate
    {
        get;
        set;
    } = false;

    public bool AutoAdjustBitrate
    {
        get;
        set;
    } = true;

    public int PacketSize
    {
        get;
        set;
    } = 0;

    public NetworkAdapterPolicy NetworkAdapterPolicy
    {
        get;
        set;
    } = NetworkAdapterPolicy.Auto;

    public string PreferredNetworkAdapterId
    {
        get;
        set;
    } = string.Empty;

    public StreamWindowMode WindowMode
    {
        get;
        set;
    } = StreamWindowMode.Windowed;

    public VideoCodecPreference VideoCodec
    {
        get;
        set;
    } = VideoCodecPreference.Auto;

    public HardwarePreference VideoDecoderMode
    {
        get;
        set;
    } = HardwarePreference.Auto;

    public string PreferredEncoderGpuId
    {
        get;
        set;
    } = string.Empty;

    public string PreferredEncoderGpuName
    {
        get;
        set;
    } = string.Empty;

    public string PreferredDecoderGpuId
    {
        get;
        set;
    } = string.Empty;

    public string PreferredDecoderGpuName
    {
        get;
        set;
    } = string.Empty;

    public bool EnableVsync
    {
        get;
        set;
    } = true;

    public bool EnableFramePacing
    {
        get;
        set;
    } = false;

    public bool EnableHdr
    {
        get;
        set;
    } = false;

    public bool EnableYuv444
    {
        get;
        set;
    } = false;

    public bool ShowPerformanceOverlay
    {
        get;
        set;
    } = false;

    public OsdDetailLevel OsdDetailLevel
    {
        get;
        set;
    } = OsdDetailLevel.Standard;

    public bool ShowNetworkOsd { get; set; }

    public bool OsdPositionLocked { get; set; }

    public NetworkOsdSize NetworkOsdSize { get; set; } = NetworkOsdSize.Medium;

    public int ClientScalePercent
    {
        get;
        set;
    } = 100;

    public bool ShowConnectionWarnings
    {
        get;
        set;
    } = true;

    public bool ShowConfigurationWarnings
    {
        get;
        set;
    } = true;

    public AudioChannelConfig AudioChannels
    {
        get;
        set;
    } = AudioChannelConfig.Stereo;

    public bool MuteHostSpeakers
    {
        get;
        set;
    } = false;

    public bool MuteOnFocusLoss
    {
        get;
        set;
    } = false;

    public string PreferredLocalMicDeviceId
    {
        get;
        set;
    } = string.Empty;

    public bool AbsoluteMouseMode
    {
        get;
        set;
    } = true;

    public RemoteMouseMode PreferredMouseMode
    {
        get;
        set;
    } = RemoteMouseMode.SmartMode;

    public bool AbsoluteTouchMode
    {
        get;
        set;
    } = true;

    public bool SwapMouseButtons
    {
        get;
        set;
    } = false;

    public bool ReverseScrollDirection
    {
        get;
        set;
    } = false;

    public CaptureSysKeysMode CaptureSysKeys
    {
        get;
        set;
    } = CaptureSysKeysMode.Always;

    public uint BossKeyModifiers { get; set; } = 7;
    public uint BossKeyVirtualKey { get; set; } = 0x42;

    public bool MultiController
    {
        get;
        set;
    } = true;

    public bool SwapFaceButtons
    {
        get;
        set;
    } = false;

    public bool GamepadMouse
    {
        get;
        set;
    } = true;

    public bool BackgroundGamepad
    {
        get;
        set;
    } = false;

    public UiWindowDisplayMode UiDisplayMode
    {
        get;
        set;
    } = UiWindowDisplayMode.Windowed;

    public AppThemePreference UiTheme
    {
        get;
        set;
    } = AppThemePreference.Light;

    public uint? ThemeAccentArgb { get; set; }

    public bool UseBackgroundAccent { get; set; } = true;

    public bool KeepAwake
    {
        get;
        set;
    } = true;

    public bool CloseToTray
    {
        get;
        set;
    } = true;

    public bool VirtualLanP2pOnly
    {
        get;
        set;
    } = true;

    public bool VirtualLanUdpBroadcast
    {
        get;
        set;
    } = true;

    public string VirtualLanBootstrapNodes
    {
        get;
        set;
    } = string.Empty;

    public List<VirtualLanRoomRecord> RecentVirtualLanRooms
    {
        get;
        set;
    } = [];

    public bool ConfirmRemoteWindowClose { get; set; } = true;

    public bool HideToTrayOnMinimize
    {
        get;
        set;
    } = false;

    public bool ShowLaunchAnimation
    {
        get;
        set;
    } = true;

    public bool HostNotifyOnConnect
    {
        get;
        set;
    } = true;

    public bool HostFlashTaskbarOnConnect
    {
        get;
        set;
    } = true;

    public bool HostLockWindowDuringRemote
    {
        get;
        set;
    } = false;

    public bool HostLockScreenAfterSession
    {
        get;
        set;
    } = false;

    public bool HostPopupWindowOnConnect
    {
        get;
        set;
    } = false;

    public bool HostPopupWindowOnlyNonSameAccount
    {
        get;
        set;
    } = false;

    // Earlier versions also persisted the default true. Only an explicit user
    // choice can authorize file access independently of interactive remote control.
    public bool StandaloneFileTransferEnabled { get; set; } = true;
    public bool StandaloneFileTransferExplicitlyEnabled { get; set; }

    [JsonIgnore]
    public bool AllowStandaloneFiles => StandaloneFileTransferEnabled &&
        ((AllowRemoteControl && HostAllowInputControl) || StandaloneFileTransferExplicitlyEnabled);

    public bool HostAllowFileTransfer
    {
        get;
        set;
    } = true;

    public bool HostAllowRemotePower
    {
        get;
        set;
    } = false;

    public bool HostAllowQuickLaunch
    {
        get;
        set;
    } = false;

    private volatile bool _allowSessionClipboard = true;

    public bool AllowSessionClipboard
    {
        get => _allowSessionClipboard;
        set => _allowSessionClipboard = value;
    }

    void IJsonOnDeserializing.OnDeserializing()
    {
        EnableSharedClipboard = false;
        EnableFileTransfer = false;
    }

    public bool EnableSharedClipboard
    {
        get;
        set;
    } = true;

    public bool SharedClipboardSyncImages
    {
        get;
        set;
    } = true;

    public int SharedClipboardMaxSizeMb
    {
        get;
        set;
    } = 5;

    public bool EnableFileTransfer
    {
        get;
        set;
    } = true;

    public FileTransferDirection FileTransferDirection
    {
        get;
        set;
    } = FileTransferDirection.Bidirectional;

    // Saved for compatibility with clipboard file transfers.
    public int FileTransferMaxSizeMb
    {
        get;
        set;
    } = 256;

    public bool AdvancedSettingsUnlocked
    {
        get;
        set;
    } = false;

    public int AdvStunProbeTimeoutMs
    {
        get;
        set;
    } = 3500;

    public int AdvP2pPunchTimeoutMs
    {
        get;
        set;
    } = 1800;

    public int AdvP2pMaxAttempts
    {
        get;
        set;
    } = 2;

    public int AdvKcpMode
    {
        get;
        set;
    } = 0;

    public int AdvKcpIntervalMs
    {
        get;
        set;
    } = 10;

    public int AdvKcpMinRtoMs
    {
        get;
        set;
    } = 20;

    public int AdvKcpWndSize
    {
        get;
        set;
    } = 128;

    public bool AdvRelayAutoUpgradeP2p
    {
        get;
        set;
    } = true;

    public int AdvRelayUpgradeInitialDelaySec
    {
        get;
        set;
    } = 1;

    public int AdvRelayUpgradeIntervalSec
    {
        get;
        set;
    } = 15;

    public int AdvRelayMaxVideoQueueKb
    {
        get;
        set;
    } = 512;

    public int AdvRelaySendWindowMaxKb
    {
        get;
        set;
    } = 1024;

    public int AdvRelayConnectTimeoutMs
    {
        get;
        set;
    } = 12000;

    public int AdvRelaySilenceTimeoutMs
    {
        get;
        set;
    } = 4000;

    public int AdvRelayMaxBitrateKbps
    {
        get;
        set;
    } = 16000;

    public int AdvSwapChainBufferCount
    {
        get;
        set;
    } = 2;

    public int AdvPresentSyncMode
    {
        get;
        set;
    } = 0;

    public int AdvSwDecodeThreads
    {
        get;
        set;
    } = 4;

    public bool AdvHostGpuZeroCopyEncode
    {
        get;
        set;
    } = true;

    public int AdvHostFecMode
    {
        get;
        set;
    } = 0;

    public int AdvHostCaptureMode
    {
        get;
        set;
    } = 0;

    public void ResetAdvancedSettingsToDefaults()
    {
        AdvStunProbeTimeoutMs = 3500;
        AdvP2pPunchTimeoutMs = 1800;
        AdvP2pMaxAttempts = 2;
        AdvKcpMode = 0;
        AdvKcpIntervalMs = 10;
        AdvKcpMinRtoMs = 20;
        AdvKcpWndSize = 128;
        AdvRelayAutoUpgradeP2p = true;
        AdvRelayUpgradeInitialDelaySec = 1;
        AdvRelayUpgradeIntervalSec = 15;
        AdvRelayMaxVideoQueueKb = 512;
        AdvRelaySendWindowMaxKb = 1024;
        AdvRelayConnectTimeoutMs = 12000;
        AdvRelaySilenceTimeoutMs = 4000;
        AdvRelayMaxBitrateKbps = 16000;
        AdvSwapChainBufferCount = 2;
        AdvPresentSyncMode = 0;
        AdvSwDecodeThreads = 4;
        AdvHostGpuZeroCopyEncode = true;
        AdvHostFecMode = 0;
        AdvHostCaptureMode = 0;
    }

    public bool HostAllowVirtualKeyboard { get; set; } = true;
    public bool HostAllowHidMaestro { get; set; } = true;
    public bool AutoInstallUsbIp { get; set; } = true;
    public bool AutoInstallHidMaestro { get; set; } = true;

    public bool ShowSameAccountDevicesInSidebar
    {
        get;
        set;
    } = true;

    public bool ShowLocalDeviceInSidebar
    {
        get;
        set;
    } = true;

    public HashSet<string> HiddenSidebarDeviceIds
    {
        get;
        set;
    } = new(StringComparer.Ordinal);

    public string Language
    {
        get;
        set;
    } = "auto";

    public List<RecentSessionRecord> RecentSessions
    {
        get;
        set;
    } = [];

    public Dictionary<string, RemoteSessionProfile> RemoteSessionProfiles
    {
        get;
        set;
    } = new(StringComparer.Ordinal);

    public Dictionary<string, RemoteSessionWindowSize> RemoteSessionWindowSizes { get; set; } = new();

    public Dictionary<string, RemoteOsdLayout> RemoteSessionOsdLayouts { get; set; } = new();

    public static int GetDefaultBitrateKbps(int width, int height, int fps, bool yuv444 = false)
    {
        int effW = width > 0 ? width : 1920;
        int effH = height > 0 ? height : 1080;
        long pixels = (long)Math.Max(1, effW) * Math.Max(1, effH);
        double highResWeight = Math.Clamp((pixels - 1920L * 1080) / (2560.0 * 1440 - 1920.0 * 1080), 0.0, 1.0);
        double linearFpsLimit = 60.0 + 120.0 * highResWeight;
        double fpsFactor = fps <= linearFpsLimit
            ? fps / 30.0
            : linearFpsLimit / 30.0 * Math.Pow(fps / linearFpsLimit, 0.75);
        (long px, double factor)[] table =
        [
            (640L * 360L, 1.0),
            (854L * 480L, 2.0),
            (1280L * 720L, 5.0),
            (1920L * 1080L, 10.0),
            (2560L * 1440L, 20.0),
            (3840L * 2160L, 40.0),
            (5120L * 2880L, 65.0),
            (7680L * 4320L, 120.0)
        ];

        double resFactor = table[^1].factor;
        for (int i = 0; i < table.Length; i++)
        {
            if (pixels == table[i].px)
            {
                resFactor = table[i].factor;
                break;
            }

            if (pixels < table[i].px)
            {
                if (i == 0)
                {
                    resFactor = table[0].factor;
                }
                else
                {
                    double t = (double)(pixels - table[i - 1].px) / (table[i].px - table[i - 1].px);
                    resFactor = table[i - 1].factor + t * (table[i].factor - table[i - 1].factor);
                }

                break;
            }
        }

        if (yuv444) resFactor *= 2.0;

        return Math.Clamp((int)Math.Round(resFactor * fpsFactor) * 1000, 1000, 500000);
    }
}

import 'dart:math' as math;

import '../strings.dart';
import 'boss_key.dart';
import 'gamepad_mapping.dart';
import 'port_rule.dart';

import '../constants/osmium_constants.dart';
import '../input/hid_key_map.dart';

export '../input/hid_key_map.dart' show CommandKeyMapping;

enum OsdLevel { off, compact, standard, detailed }

enum NetworkOsdSize { small, medium, large }

enum ThemePreference { system, light, dark }

/// How the session window opens.
enum SessionWindowMode { windowed, fullScreen }

enum VideoCodecPref { auto, h264, hevc, av1 }

/// Windows `HardwarePreference` for the host encoder.
enum HostEncoderMode { auto, hardware, software }

/// Windows `AccessCodeRefreshPolicy`; indices match the Windows values.
enum AccessCodeRefreshPolicy { manualOnly, afterEachSession, onAppStartup }

// The order is also used by the auxiliary transfer protocol.
enum FileTransferDirection { bidirectional, controllerToHost, hostToController }

class ConnectionHistoryEntry {
  const ConnectionHistoryEntry({
    required this.deviceId,
    required this.deviceName,
    this.savedAccessCode = '',
    required this.lastConnectedAtMs,
    this.sameAccount = false,
  });

  final String deviceId;
  final String deviceName;
  final String savedAccessCode;
  final int lastConnectedAtMs;
  final bool sameAccount;

  Map<String, dynamic> toJson() => {
    'deviceId': deviceId,
    'deviceName': deviceName,
    'savedAccessCode': savedAccessCode,
    'lastConnectedAtMs': lastConnectedAtMs,
    'sameAccount': sameAccount,
  };

  factory ConnectionHistoryEntry.fromJson(Map<String, dynamic> json) {
    return ConnectionHistoryEntry(
      deviceId: (json['deviceId'] ?? '').toString(),
      deviceName: (json['deviceName'] ?? '').toString(),
      savedAccessCode: (json['savedAccessCode'] ?? '').toString(),
      lastConnectedAtMs: (json['lastConnectedAtMs'] as num?)?.toInt() ?? 0,
      sameAccount: json['sameAccount'] == true,
    );
  }
}

class OsmiumSettings {
  static const defaultClipboardInlineLimitMiB = 5;
  static const maxClipboardInlineLimitMiB = 64;

  const OsmiumSettings({
    this.desiredWidth = 1920,
    this.desiredHeight = 1080,
    this.desiredFps = 60,
    this.desiredBitrateKbps = 12000,
    this.autoBitrate = true,
    this.codecPref = VideoCodecPref.auto,
    this.enableHdr = false,
    this.enableYuv444 = false,
    this.enableAudio = true,
    this.enableEncryption = true,
    this.relayOnly = false,
    this.enableIpv6Direct = false,
    this.conservativeNatPunch = false,
    this.signalingServerOverride = '',
    this.muteOnFocusLoss = false,
    this.muteHostSpeakers = false,
    this.stunPortOverride = 0,
    this.udpVideoMtu = 0,
    this.bypassLocalProxy = true,
    this.requireApprovalDialog = false,
    this.useFixedAccessCode = false,
    this.allowRemoteControl = true,
    this.hostViewOnlyApproved = false,
    this.hostCaptureAudio = true,
    this.hostCaptureCursor = true,
    this.hostAllowInputControl = true,
    this.terminalIdleMinutes = 1440,
    this.hostAllowFileTransfer = true,
    this.standaloneFileTransferEnabled = true,
    this.standaloneFileTransferExplicit = false,
    this.standaloneFileTransferRoot = '',
    this.standaloneFileTransferExtraRoots = const [],
    this.hostAllowClipboard = true,
    this.hostAllowQuickLaunch = false,
    this.hostRememberAuthorization = false,
    this.hostAllowRemotePower = false,
    this.osdLevel = OsdLevel.compact,
    this.showNetworkOsd = false,
    this.networkOsdSize = NetworkOsdSize.medium,
    this.osdPositionLocked = false,
    this.languagePreference = AppLanguage.system,
    this.themePreference = ThemePreference.system,
    this.useBackgroundAccent = false,
    this.themeAccentArgb,
    this.allowSessionClipboard = true,
    this.sharedClipboardEnabled = true,
    this.clipboardInlineLimitMiB = defaultClipboardInlineLimitMiB,
    this.fileTransferEnabled = true,
    this.fileTransferDirection = FileTransferDirection.bidirectional,
    this.sessionWindowMode = SessionWindowMode.windowed,
    this.confirmCloseSessionWindow = true,
    this.commandKeyMapping = CommandKeyMapping.ctrl,
    this.captureSystemKeys = false,
    this.absoluteMouse = true,
    this.smartMouse = false,
    this.swapMouseButtons = false,
    this.reverseScroll = false,
    this.multiController = false,
    this.gamepadMouse = false,
    this.swapFaceButtons = false,
    this.backgroundGamepad = false,
    this.gamepadBindings = const {},
    this.gamepadProfiles = const {},
    this.keepAwake = true,
    this.connectionWarnings = true,
    this.portRules = const [],
    this.showLocalDeviceInSidebar = true,
    this.showSidebarDevices = true,
    this.hiddenSidebarDeviceIds = const [],
    this.unlockBitrate = false,
    this.hostDisplayIndex = 0,
    this.hostX11Monitor = '',
    this.hostMacDisplayUuid = '',
    this.hostMaxWidth = 0,
    this.hostMaxHeight = 0,
    this.hostLimitVideoRates = false,
    this.hostFixedFrameRate = false,
    this.hostMaxFps = 120,
    this.hostMaxBitrateKbps = 60000,
    this.hostCodec = VideoCodecPref.auto,
    this.hostEncoderMode = HostEncoderMode.auto,
    this.accessCodeRefreshPolicy = AccessCodeRefreshPolicy.afterEachSession,
    this.hostAllowPrivacyScreen = true,
    this.hostUsePrivacyWallpaper = false,
    this.hostNotifyOnConnect = true,
    this.hostFlashDockOnConnect = true,
    this.allowCaptureSettingsWhileControlled = false,
    this.hostLockWindowDuringRemote = false,
    this.hostLockScreenAfterSession = false,
    this.bossKeyModifiers = BossKeyShortcut.defaultModifiers,
    this.bossKeyKeyCode = BossKeyShortcut.defaultKeyCode,
  });

  final int desiredWidth;
  final int desiredHeight;
  final int desiredFps;
  final int desiredBitrateKbps;
  final bool autoBitrate;
  final VideoCodecPref codecPref;

  OsmiumSettings get forDecoder {
    final size = OsmiumConstants.fitDecoderResolution(
      desiredWidth,
      desiredHeight,
    );
    if (size == (desiredWidth, desiredHeight)) return this;
    return copyWith(desiredWidth: size.$1, desiredHeight: size.$2);
  }

  /// Bitrate ceiling sent to the host. In auto mode it follows resolution and
  /// frame rate (same table as the desktop client); the host's congestion
  /// control then adapts below it to what the link carries.
  int get streamBitrateKbps => autoBitrate
      ? recommendedBitrateKbps(
          desiredWidth,
          desiredHeight,
          desiredFps,
          yuv444: enableYuv444,
        )
      : desiredBitrateKbps;

  static int recommendedBitrateKbps(
    int width,
    int height,
    int fps, {
    bool yuv444 = false,
  }) {
    final effW = width > 0 ? width : 1920;
    final effH = height > 0 ? height : 1080;
    final pixels = effW * effH;
    final highResWeight = ((pixels - 1920 * 1080) / (2560 * 1440 - 1920 * 1080))
        .clamp(0.0, 1.0);
    final linearFpsLimit = 60.0 + 120.0 * highResWeight;
    final fpsFactor = fps <= linearFpsLimit
        ? fps / 30.0
        : linearFpsLimit / 30.0 * math.pow(fps / linearFpsLimit, 0.75);
    const table = <(int, double)>[
      (640 * 360, 1.0),
      (854 * 480, 2.0),
      (1280 * 720, 5.0),
      (1920 * 1080, 10.0),
      (2560 * 1440, 20.0),
      (3840 * 2160, 40.0),
      (5120 * 2880, 65.0),
      (7680 * 4320, 120.0),
    ];
    var resFactor = table.last.$2;
    for (var i = 0; i < table.length; i++) {
      if (pixels <= table[i].$1) {
        if (i == 0 || pixels == table[i].$1) {
          resFactor = table[i].$2;
        } else {
          final t =
              (pixels - table[i - 1].$1) / (table[i].$1 - table[i - 1].$1);
          resFactor = table[i - 1].$2 + t * (table[i].$2 - table[i - 1].$2);
        }
        break;
      }
    }
    if (yuv444) resFactor *= 2.0;
    return ((resFactor * fpsFactor).round() * 1000).clamp(1000, 500000);
  }

  final bool enableHdr;
  final bool enableYuv444;
  final bool enableAudio;
  final bool enableEncryption;
  final bool relayOnly;
  final bool enableIpv6Direct;
  final bool conservativeNatPunch;
  final String signalingServerOverride;
  final bool muteOnFocusLoss;

  String get signalingServerUrl => signalingServerOverride.trim().isEmpty
      ? OsmiumConstants.defaultSignalingUrl
      : signalingServerOverride.trim();
  final bool muteHostSpeakers;
  final int stunPortOverride;
  final int udpVideoMtu;
  final bool bypassLocalProxy;

  /// Ask on this Mac before a code-verified, non-same-account peer connects.
  final bool requireApprovalDialog;

  /// Also accept the Keychain-stored fixed code (Windows UseFixedAccessCode).
  final bool useFixedAccessCode;
  final bool allowRemoteControl;
  // The old default for allowRemoteControl was true even on Macs without input access.
  final bool hostViewOnlyApproved;
  final bool hostCaptureAudio;
  final bool hostCaptureCursor;
  final bool hostAllowInputControl;
  final int terminalIdleMinutes;
  final bool hostAllowFileTransfer;
  final bool standaloneFileTransferEnabled;
  // Older versions saved the enabled default even without a user choice.
  final bool standaloneFileTransferExplicit;
  final String standaloneFileTransferRoot;
  final List<String> standaloneFileTransferExtraRoots;
  List<String> get standaloneFileTransferRoots => [
    if (standaloneFileTransferRoot.isNotEmpty) standaloneFileTransferRoot,
    ...standaloneFileTransferExtraRoots,
  ];
  final bool hostAllowClipboard;
  final bool hostAllowQuickLaunch;

  /// Reuse a portal grant when the user next enables hosting.
  final bool hostRememberAuthorization;
  final bool hostAllowRemotePower;
  final OsdLevel osdLevel;
  final bool showNetworkOsd;
  final NetworkOsdSize networkOsdSize;
  final bool osdPositionLocked;
  final AppLanguage languagePreference;
  final ThemePreference themePreference;
  final bool useBackgroundAccent;
  final int? themeAccentArgb;
  final bool allowSessionClipboard;
  final bool sharedClipboardEnabled;
  bool get shareClipboard => allowSessionClipboard && sharedClipboardEnabled;
  bool get shareClipboardFiles => allowSessionClipboard && fileTransferEnabled;
  bool get allowHostClipboard => allowSessionClipboard && hostAllowClipboard;
  bool get allowHostClipboardFiles => allowSessionClipboard && hostAllowFileTransfer;
  final int clipboardInlineLimitMiB;
  int get clipboardInlineLimitBytes => clipboardInlineLimitMiB * 1024 * 1024;
  final bool fileTransferEnabled;
  final FileTransferDirection fileTransferDirection;
  final SessionWindowMode sessionWindowMode;
  final bool confirmCloseSessionWindow;
  final CommandKeyMapping commandKeyMapping;

  /// Swallow Cmd+Tab and other system shortcuts while streaming
  /// (needs the Accessibility permission).
  final bool captureSystemKeys;

  /// Absolute pointer by default; pointer lock switches to relative.
  final bool absoluteMouse;
  final bool smartMouse;
  final bool swapMouseButtons;
  final bool reverseScroll;
  final bool multiController;
  final bool gamepadMouse;
  final bool swapFaceButtons;
  final bool backgroundGamepad;
  final Map<String, String> gamepadBindings;
  final Map<String, Map<String, String>> gamepadProfiles;

  Map<String, String> bindingsForGamepad(String profile) =>
      gamepadProfiles[profile] ?? gamepadBindings;

  final bool keepAwake;
  final bool connectionWarnings;
  final List<PortRule> portRules;
  final bool showLocalDeviceInSidebar;
  final bool showSidebarDevices;
  final List<String> hiddenSidebarDeviceIds;

  /// Raises the manual bitrate slider ceiling from 150 to 500 Mbps.
  final bool unlockBitrate;

  /// Preferred starting display. A temporary fallback never changes this index.
  final int hostDisplayIndex;

  /// XRandR monitor name for an explicit selection, independent of layout and mode.
  final String hostX11Monitor;
  final String hostMacDisplayUuid;

  /// 0×0 keeps the display's native resolution.
  final int hostMaxWidth;
  final int hostMaxHeight;

  /// [hostMaxFps] and [hostMaxBitrateKbps] apply only while this is on.
  final bool hostLimitVideoRates;
  final bool hostFixedFrameRate;
  final int hostMaxFps;
  final int hostMaxBitrateKbps;

  /// Used when the controller leaves the codec on auto (Windows HostCodec).
  final VideoCodecPref hostCodec;
  final HostEncoderMode hostEncoderMode;
  final AccessCodeRefreshPolicy accessCodeRefreshPolicy;

  /// Lets the controller black out this Mac's screens while input is allowed.
  final bool hostAllowPrivacyScreen;

  /// Show the imported picture instead of black on the privacy screen.
  final bool hostUsePrivacyWallpaper;
  final bool hostNotifyOnConnect;

  /// Windows HostFlashTaskbarOnConnect: badge and bounce the Dock icon.
  final bool hostFlashDockOnConnect;
  final bool allowCaptureSettingsWhileControlled;
  final bool hostLockWindowDuringRemote;
  final bool hostLockScreenAfterSession;
  final int bossKeyModifiers;
  final int bossKeyKeyCode;

  BossKeyShortcut get bossKey =>
      BossKeyShortcut.sanitized(bossKeyModifiers, bossKeyKeyCode);

  OsmiumSettings copyWith({
    int? desiredWidth,
    int? desiredHeight,
    int? desiredFps,
    int? desiredBitrateKbps,
    bool? autoBitrate,
    VideoCodecPref? codecPref,
    bool? enableHdr,
    bool? enableYuv444,
    bool? enableAudio,
    bool? enableEncryption,
    bool? relayOnly,
    bool? enableIpv6Direct,
    bool? conservativeNatPunch,
    String? signalingServerOverride,
    bool? muteOnFocusLoss,
    bool? muteHostSpeakers,
    int? stunPortOverride,
    int? udpVideoMtu,
    bool? bypassLocalProxy,
    bool? requireApprovalDialog,
    bool? useFixedAccessCode,
    bool? allowRemoteControl,
    bool? hostViewOnlyApproved,
    bool? hostCaptureAudio,
    bool? hostCaptureCursor,
    bool? hostAllowInputControl,
    int? terminalIdleMinutes,
    bool? hostAllowFileTransfer,
    bool? standaloneFileTransferEnabled,
    bool? standaloneFileTransferExplicit,
    String? standaloneFileTransferRoot,
    List<String>? standaloneFileTransferExtraRoots,
    bool? hostAllowClipboard,
    bool? hostAllowQuickLaunch,
    bool? hostRememberAuthorization,
    bool? hostAllowRemotePower,
    OsdLevel? osdLevel,
    bool? showNetworkOsd,
    NetworkOsdSize? networkOsdSize,
    bool? osdPositionLocked,
    AppLanguage? languagePreference,
    ThemePreference? themePreference,
    bool? useBackgroundAccent,
    int? themeAccentArgb,
    bool clearThemeAccent = false,
    bool? allowSessionClipboard,
    bool? sharedClipboardEnabled,
    int? clipboardInlineLimitMiB,
    bool? fileTransferEnabled,
    FileTransferDirection? fileTransferDirection,
    SessionWindowMode? sessionWindowMode,
    bool? confirmCloseSessionWindow,
    CommandKeyMapping? commandKeyMapping,
    bool? captureSystemKeys,
    bool? absoluteMouse,
    bool? smartMouse,
    bool? swapMouseButtons,
    bool? reverseScroll,
    bool? multiController,
    bool? gamepadMouse,
    bool? swapFaceButtons,
    bool? backgroundGamepad,
    Map<String, String>? gamepadBindings,
    Map<String, Map<String, String>>? gamepadProfiles,
    bool? keepAwake,
    bool? connectionWarnings,
    List<PortRule>? portRules,
    bool? showLocalDeviceInSidebar,
    bool? showSidebarDevices,
    List<String>? hiddenSidebarDeviceIds,
    bool? unlockBitrate,
    int? hostDisplayIndex,
    String? hostX11Monitor,
    String? hostMacDisplayUuid,
    int? hostMaxWidth,
    int? hostMaxHeight,
    bool? hostLimitVideoRates,
    bool? hostFixedFrameRate,
    int? hostMaxFps,
    int? hostMaxBitrateKbps,
    VideoCodecPref? hostCodec,
    HostEncoderMode? hostEncoderMode,
    AccessCodeRefreshPolicy? accessCodeRefreshPolicy,
    bool? hostAllowPrivacyScreen,
    bool? hostUsePrivacyWallpaper,
    bool? hostNotifyOnConnect,
    bool? hostFlashDockOnConnect,
    bool? allowCaptureSettingsWhileControlled,
    bool? hostLockWindowDuringRemote,
    bool? hostLockScreenAfterSession,
    int? bossKeyModifiers,
    int? bossKeyKeyCode,
  }) {
    return OsmiumSettings(
      desiredWidth: desiredWidth ?? this.desiredWidth,
      desiredHeight: desiredHeight ?? this.desiredHeight,
      desiredFps: desiredFps ?? this.desiredFps,
      desiredBitrateKbps: desiredBitrateKbps ?? this.desiredBitrateKbps,
      autoBitrate: autoBitrate ?? this.autoBitrate,
      codecPref: codecPref ?? this.codecPref,
      enableHdr: enableHdr ?? this.enableHdr,
      enableYuv444: enableYuv444 ?? this.enableYuv444,
      enableAudio: enableAudio ?? this.enableAudio,
      enableEncryption: enableEncryption ?? this.enableEncryption,
      relayOnly: relayOnly ?? this.relayOnly,
      enableIpv6Direct: enableIpv6Direct ?? this.enableIpv6Direct,
      conservativeNatPunch: conservativeNatPunch ?? this.conservativeNatPunch,
      signalingServerOverride:
          signalingServerOverride ?? this.signalingServerOverride,
      muteOnFocusLoss: muteOnFocusLoss ?? this.muteOnFocusLoss,
      muteHostSpeakers: muteHostSpeakers ?? this.muteHostSpeakers,
      stunPortOverride: stunPortOverride ?? this.stunPortOverride,
      udpVideoMtu: udpVideoMtu ?? this.udpVideoMtu,
      bypassLocalProxy: bypassLocalProxy ?? this.bypassLocalProxy,
      requireApprovalDialog:
          requireApprovalDialog ?? this.requireApprovalDialog,
      useFixedAccessCode: useFixedAccessCode ?? this.useFixedAccessCode,
      allowRemoteControl: allowRemoteControl ?? this.allowRemoteControl,
      hostViewOnlyApproved: allowRemoteControl == false
          ? false
          : hostViewOnlyApproved ?? this.hostViewOnlyApproved,
      hostCaptureAudio: hostCaptureAudio ?? this.hostCaptureAudio,
      hostCaptureCursor: hostCaptureCursor ?? this.hostCaptureCursor,
      hostAllowInputControl:
          hostAllowInputControl ?? this.hostAllowInputControl,
      terminalIdleMinutes: (terminalIdleMinutes ?? this.terminalIdleMinutes).clamp(1, 10080),
      hostAllowFileTransfer:
          hostAllowFileTransfer ?? this.hostAllowFileTransfer,
      standaloneFileTransferEnabled:
          standaloneFileTransferEnabled ?? this.standaloneFileTransferEnabled,
      standaloneFileTransferExplicit: standaloneFileTransferEnabled == false
          ? false
          : standaloneFileTransferExplicit ??
                this.standaloneFileTransferExplicit,
      standaloneFileTransferRoot:
          standaloneFileTransferRoot ?? this.standaloneFileTransferRoot,
      standaloneFileTransferExtraRoots:
          standaloneFileTransferExtraRoots ??
          this.standaloneFileTransferExtraRoots,
      hostAllowClipboard: hostAllowClipboard ?? this.hostAllowClipboard,
      hostAllowQuickLaunch: hostAllowQuickLaunch ?? this.hostAllowQuickLaunch,
      hostRememberAuthorization:
          hostRememberAuthorization ?? this.hostRememberAuthorization,
      hostAllowRemotePower: hostAllowRemotePower ?? this.hostAllowRemotePower,
      osdLevel: osdLevel ?? this.osdLevel,
      showNetworkOsd: showNetworkOsd ?? this.showNetworkOsd,
      networkOsdSize: networkOsdSize ?? this.networkOsdSize,
      osdPositionLocked: osdPositionLocked ?? this.osdPositionLocked,
      languagePreference: languagePreference ?? this.languagePreference,
      themePreference: themePreference ?? this.themePreference,
      useBackgroundAccent: useBackgroundAccent ?? this.useBackgroundAccent,
      themeAccentArgb: clearThemeAccent
          ? null
          : (themeAccentArgb ?? this.themeAccentArgb),
      allowSessionClipboard: allowSessionClipboard ?? this.allowSessionClipboard,
      sharedClipboardEnabled:
          sharedClipboardEnabled ?? this.sharedClipboardEnabled,
      clipboardInlineLimitMiB:
          clipboardInlineLimitMiB ?? this.clipboardInlineLimitMiB,
      fileTransferEnabled: fileTransferEnabled ?? this.fileTransferEnabled,
      fileTransferDirection:
          fileTransferDirection ?? this.fileTransferDirection,
      sessionWindowMode: sessionWindowMode ?? this.sessionWindowMode,
      confirmCloseSessionWindow:
          confirmCloseSessionWindow ?? this.confirmCloseSessionWindow,
      commandKeyMapping: commandKeyMapping ?? this.commandKeyMapping,
      captureSystemKeys: captureSystemKeys ?? this.captureSystemKeys,
      absoluteMouse: absoluteMouse ?? this.absoluteMouse,
      smartMouse: smartMouse ?? this.smartMouse,
      swapMouseButtons: swapMouseButtons ?? this.swapMouseButtons,
      reverseScroll: reverseScroll ?? this.reverseScroll,
      multiController: multiController ?? this.multiController,
      gamepadMouse: gamepadMouse ?? this.gamepadMouse,
      swapFaceButtons: swapFaceButtons ?? this.swapFaceButtons,
      backgroundGamepad: backgroundGamepad ?? this.backgroundGamepad,
      gamepadBindings: gamepadBindings ?? this.gamepadBindings,
      gamepadProfiles: gamepadProfiles ?? this.gamepadProfiles,
      keepAwake: keepAwake ?? this.keepAwake,
      connectionWarnings: connectionWarnings ?? this.connectionWarnings,
      portRules: portRules ?? this.portRules,
      showLocalDeviceInSidebar:
          showLocalDeviceInSidebar ?? this.showLocalDeviceInSidebar,
      showSidebarDevices: showSidebarDevices ?? this.showSidebarDevices,
      hiddenSidebarDeviceIds:
          hiddenSidebarDeviceIds ?? this.hiddenSidebarDeviceIds,
      unlockBitrate: unlockBitrate ?? this.unlockBitrate,
      hostDisplayIndex: hostDisplayIndex ?? this.hostDisplayIndex,
      hostX11Monitor: hostX11Monitor ?? this.hostX11Monitor,
      hostMacDisplayUuid: hostMacDisplayUuid ?? this.hostMacDisplayUuid,
      hostMaxWidth: hostMaxWidth ?? this.hostMaxWidth,
      hostMaxHeight: hostMaxHeight ?? this.hostMaxHeight,
      hostLimitVideoRates: hostLimitVideoRates ?? this.hostLimitVideoRates,
      hostFixedFrameRate: hostFixedFrameRate ?? this.hostFixedFrameRate,
      hostMaxFps: hostMaxFps ?? this.hostMaxFps,
      hostMaxBitrateKbps: hostMaxBitrateKbps ?? this.hostMaxBitrateKbps,
      hostCodec: hostCodec ?? this.hostCodec,
      hostEncoderMode: hostEncoderMode ?? this.hostEncoderMode,
      accessCodeRefreshPolicy:
          accessCodeRefreshPolicy ?? this.accessCodeRefreshPolicy,
      hostAllowPrivacyScreen:
          hostAllowPrivacyScreen ?? this.hostAllowPrivacyScreen,
      hostUsePrivacyWallpaper:
          hostUsePrivacyWallpaper ?? this.hostUsePrivacyWallpaper,
      hostNotifyOnConnect: hostNotifyOnConnect ?? this.hostNotifyOnConnect,
      hostFlashDockOnConnect:
          hostFlashDockOnConnect ?? this.hostFlashDockOnConnect,
      allowCaptureSettingsWhileControlled:
          allowCaptureSettingsWhileControlled ??
          this.allowCaptureSettingsWhileControlled,
      hostLockWindowDuringRemote:
          hostLockWindowDuringRemote ?? this.hostLockWindowDuringRemote,
      hostLockScreenAfterSession:
          hostLockScreenAfterSession ?? this.hostLockScreenAfterSession,
      bossKeyModifiers: bossKeyModifiers ?? this.bossKeyModifiers,
      bossKeyKeyCode: bossKeyKeyCode ?? this.bossKeyKeyCode,
    );
  }

  Map<String, dynamic> toJson() => {
    'desiredWidth': desiredWidth,
    'desiredHeight': desiredHeight,
    'desiredFps': desiredFps,
    'desiredBitrateKbps': desiredBitrateKbps,
    'autoBitrate': autoBitrate,
    'codecPref': codecPref.index,
    'enableHdr': enableHdr,
    'enableYuv444': enableYuv444,
    'enableAudio': enableAudio,
    'enableEncryption': enableEncryption,
    'relayOnly': relayOnly,
    'enableIpv6Direct': enableIpv6Direct,
    'conservativeNatPunch': conservativeNatPunch,
    'signalingServerOverride': signalingServerOverride,
    'muteOnFocusLoss': muteOnFocusLoss,
    'muteHostSpeakers': muteHostSpeakers,
    'stunPortOverride': stunPortOverride,
    'udpVideoMtu': udpVideoMtu,
    'bypassLocalProxy': bypassLocalProxy,
    'requireApprovalDialog': requireApprovalDialog,
    'useFixedAccessCode': useFixedAccessCode,
    'allowRemoteControl': allowRemoteControl,
    'hostViewOnlyApproved': hostViewOnlyApproved,
    'hostCaptureAudio': hostCaptureAudio,
    'hostCaptureCursor': hostCaptureCursor,
    'hostAllowInputControl': hostAllowInputControl,
    'terminalIdleMinutes': terminalIdleMinutes,
    'hostAllowFileTransfer': hostAllowFileTransfer,
    'standaloneFileTransferEnabled': standaloneFileTransferEnabled,
    'standaloneFileTransferExplicit': standaloneFileTransferExplicit,
    'standaloneFileTransferRoot': standaloneFileTransferRoot,
    'standaloneFileTransferExtraRoots': standaloneFileTransferExtraRoots,
    'hostAllowClipboard': hostAllowClipboard,
    'hostAllowQuickLaunch': hostAllowQuickLaunch,
    'hostRememberAuthorization': hostRememberAuthorization,
    'hostAllowRemotePower': hostAllowRemotePower,
    'osdLevel': osdLevel.index,
    'showNetworkOsd': showNetworkOsd,
    'networkOsdSize': networkOsdSize.index,
    'osdPositionLocked': osdPositionLocked,
    'languagePreference': languagePreference.name,
    'themePreference': themePreference.index,
    'useBackgroundAccent': useBackgroundAccent,
    if (themeAccentArgb != null) 'themeAccentArgb': themeAccentArgb,
    'allowSessionClipboard': allowSessionClipboard,
    'sharedClipboardEnabled': sharedClipboardEnabled,
    'clipboardInlineLimitMiB': clipboardInlineLimitMiB,
    'fileTransferEnabled': fileTransferEnabled,
    'fileTransferDirection': fileTransferDirection.index,
    'sessionWindowMode': sessionWindowMode.index,
    'confirmCloseSessionWindow': confirmCloseSessionWindow,
    'commandKeyMapping': commandKeyMapping.index,
    'captureSystemKeys': captureSystemKeys,
    'absoluteMouse': absoluteMouse,
    'smartMouse': smartMouse,
    'swapMouseButtons': swapMouseButtons,
    'reverseScroll': reverseScroll,
    'multiController': multiController,
    'gamepadMouse': gamepadMouse,
    'swapFaceButtons': swapFaceButtons,
    'backgroundGamepad': backgroundGamepad,
    'gamepadBindings': gamepadBindings,
    'gamepadProfiles': gamepadProfiles,
    'keepAwake': keepAwake,
    'connectionWarnings': connectionWarnings,
    'portRules': [for (final rule in portRules) rule.toJson()],
    'showLocalDeviceInSidebar': showLocalDeviceInSidebar,
    'showSidebarDevices': showSidebarDevices,
    'hiddenSidebarDeviceIds': hiddenSidebarDeviceIds,
    'unlockBitrate': unlockBitrate,
    'hostDisplayIndex': hostDisplayIndex,
    if (hostX11Monitor.isNotEmpty) 'hostX11Monitor': hostX11Monitor,
    if (hostMacDisplayUuid.isNotEmpty) 'hostMacDisplayUuid': hostMacDisplayUuid,
    'hostMaxWidth': hostMaxWidth,
    'hostMaxHeight': hostMaxHeight,
    'hostLimitVideoRates': hostLimitVideoRates,
    'hostFixedFrameRate': hostFixedFrameRate,
    'hostMaxFps': hostMaxFps,
    'hostMaxBitrateKbps': hostMaxBitrateKbps,
    'hostCodec': hostCodec.index,
    'hostEncoderMode': hostEncoderMode.index,
    'accessCodeRefreshPolicy': accessCodeRefreshPolicy.index,
    'hostAllowPrivacyScreen': hostAllowPrivacyScreen,
    'hostUsePrivacyWallpaper': hostUsePrivacyWallpaper,
    'hostNotifyOnConnect': hostNotifyOnConnect,
    'hostFlashDockOnConnect': hostFlashDockOnConnect,
    'allowCaptureSettingsWhileControlled': allowCaptureSettingsWhileControlled,
    'hostLockWindowDuringRemote': hostLockWindowDuringRemote,
    'hostLockScreenAfterSession': hostLockScreenAfterSession,
    'bossKeyModifiers': bossKeyModifiers,
    'bossKeyKeyCode': bossKeyKeyCode,
  };

  factory OsmiumSettings.fromJson(Map<String, dynamic> json) {
    T enumAt<T>(List<T> values, dynamic idx, T fallback) {
      final i = (idx as num?)?.toInt();
      if (i == null || i < 0 || i >= values.length) return fallback;
      return values[i];
    }

    return OsmiumSettings(
      desiredWidth: (json['desiredWidth'] as num?)?.toInt() ?? 1920,
      desiredHeight: (json['desiredHeight'] as num?)?.toInt() ?? 1080,
      desiredFps: ((json['desiredFps'] as num?)?.toInt() ?? 60).clamp(
        OsmiumConstants.minStreamFps,
        OsmiumConstants.maxStreamFps,
      ),
      desiredBitrateKbps:
          (json['desiredBitrateKbps'] as num?)?.toInt() ?? 12000,
      autoBitrate: json['autoBitrate'] != false,
      codecPref: enumAt(
        VideoCodecPref.values,
        json['codecPref'],
        VideoCodecPref.auto,
      ),
      enableHdr: json['enableHdr'] == true,
      enableYuv444: json['enableYuv444'] == true,
      enableAudio: json['enableAudio'] != false,
      enableEncryption: json['enableEncryption'] != false,
      relayOnly: json['relayOnly'] == true,
      enableIpv6Direct: json['enableIpv6Direct'] == true,
      conservativeNatPunch: json['conservativeNatPunch'] == true,
      signalingServerOverride: (json['signalingServerOverride'] ?? '')
          .toString()
          .trim(),
      udpVideoMtu: (json['udpVideoMtu'] as num?)?.toInt() ?? 0,
      muteOnFocusLoss: json['muteOnFocusLoss'] == true,
      muteHostSpeakers: json['muteHostSpeakers'] == true,
      stunPortOverride:
          (json['stunPortOverride'] as num?)?.toInt().clamp(0, 65535) ?? 0,
      bypassLocalProxy: json['bypassLocalProxy'] != false,
      requireApprovalDialog: json['requireApprovalDialog'] == true,
      useFixedAccessCode: json['useFixedAccessCode'] == true,
      allowRemoteControl: json['allowRemoteControl'] != false,
      hostViewOnlyApproved:
          json['allowRemoteControl'] == true &&
          json['hostViewOnlyApproved'] == true,
      hostCaptureAudio: json['hostCaptureAudio'] != false,
      hostCaptureCursor: json['hostCaptureCursor'] != false,
      hostAllowInputControl: json['hostAllowInputControl'] != false,
      terminalIdleMinutes: (int.tryParse(json['terminalIdleMinutes'].toString()) ?? 1440).clamp(1, 10080),
      hostAllowFileTransfer: json['hostAllowFileTransfer'] != false,
      standaloneFileTransferEnabled:
          json['standaloneFileTransferEnabled'] != false,
      standaloneFileTransferExplicit:
          json['standaloneFileTransferEnabled'] == true &&
          json['standaloneFileTransferExplicit'] == true,
      standaloneFileTransferRoot: json['standaloneFileTransferRoot'] is String
          ? json['standaloneFileTransferRoot'] as String
          : '',
      standaloneFileTransferExtraRoots:
          (json['standaloneFileTransferExtraRoots'] is List
                  ? json['standaloneFileTransferExtraRoots'] as List
                  : const [])
              .whereType<String>()
              .where(
                (path) =>
                    path.startsWith('/') &&
                    path != json['standaloneFileTransferRoot'],
              )
              .toSet()
              .toList(growable: false),
      hostAllowClipboard: json.isEmpty || json['hostAllowClipboard'] == true,
      hostAllowQuickLaunch: json['hostAllowQuickLaunch'] == true,
      hostRememberAuthorization: json['hostRememberAuthorization'] == true,
      hostAllowRemotePower: json['hostAllowRemotePower'] == true,
      osdLevel: enumAt(OsdLevel.values, json['osdLevel'], OsdLevel.compact),
      showNetworkOsd: json['showNetworkOsd'] == true,
      networkOsdSize: enumAt(
        NetworkOsdSize.values,
        json['networkOsdSize'],
        NetworkOsdSize.medium,
      ),
      osdPositionLocked: json['osdPositionLocked'] == true,
      languagePreference: AppLanguage.parse(json['languagePreference']),
      themePreference: enumAt(
        ThemePreference.values,
        json['themePreference'],
        ThemePreference.system,
      ),
      useBackgroundAccent: json['useBackgroundAccent'] == true,
      themeAccentArgb: (json['themeAccentArgb'] as num?)?.toInt(),
      allowSessionClipboard: !json.containsKey('allowSessionClipboard') ||
          json['allowSessionClipboard'] == true,
      sharedClipboardEnabled: json['sharedClipboardEnabled'] != false,
      clipboardInlineLimitMiB:
          (json['clipboardInlineLimitMiB'] is int
                  ? json['clipboardInlineLimitMiB'] as int
                  : defaultClipboardInlineLimitMiB)
              .clamp(1, maxClipboardInlineLimitMiB),
      fileTransferEnabled: json['fileTransferEnabled'] != false,
      fileTransferDirection: enumAt(
        FileTransferDirection.values,
        json['fileTransferDirection'],
        FileTransferDirection.bidirectional,
      ),
      sessionWindowMode: enumAt(
        SessionWindowMode.values,
        json['sessionWindowMode'],
        SessionWindowMode.windowed,
      ),
      confirmCloseSessionWindow: json['confirmCloseSessionWindow'] != false,
      commandKeyMapping: enumAt(
        CommandKeyMapping.values,
        json['commandKeyMapping'],
        CommandKeyMapping.ctrl,
      ),
      captureSystemKeys: json['captureSystemKeys'] == true,
      absoluteMouse: json['absoluteMouse'] != false,
      smartMouse: json['smartMouse'] == true,
      swapMouseButtons: json['swapMouseButtons'] == true,
      reverseScroll: json['reverseScroll'] == true,
      multiController: json['multiController'] == true,
      gamepadMouse: json['gamepadMouse'] == true,
      swapFaceButtons: json['swapFaceButtons'] == true,
      backgroundGamepad: json['backgroundGamepad'] == true,
      gamepadBindings: GamepadMapping.decode(json['gamepadBindings']),
      gamepadProfiles: {
        if (json['gamepadProfiles'] case final Map profiles)
          for (final entry in profiles.entries)
            if (entry.key case final String key
                when key.isNotEmpty && entry.value is Map)
              key: GamepadMapping.decode(entry.value),
      },
      keepAwake: json['keepAwake'] != false,
      connectionWarnings: json['connectionWarnings'] != false,
      portRules:
          (json['portRules'] is List ? json['portRules'] as List : const [])
              .map(PortRule.parse)
              .whereType<PortRule>()
              .toList(),
      showLocalDeviceInSidebar: json['showLocalDeviceInSidebar'] != false,
      showSidebarDevices: json['showSidebarDevices'] != false,
      hiddenSidebarDeviceIds:
          (json['hiddenSidebarDeviceIds'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toList(),
      unlockBitrate: json['unlockBitrate'] == true,
      hostDisplayIndex: math.max(
        0,
        (json['hostDisplayIndex'] as num?)?.toInt() ?? 0,
      ),
      hostX11Monitor: json['hostX11Monitor'] as String? ?? '',
      hostMacDisplayUuid: json['hostMacDisplayUuid'] as String? ?? '',
      hostMaxWidth: math.max(0, (json['hostMaxWidth'] as num?)?.toInt() ?? 0),
      hostMaxHeight: math.max(0, (json['hostMaxHeight'] as num?)?.toInt() ?? 0),
      hostLimitVideoRates: json['hostLimitVideoRates'] == true,
      hostFixedFrameRate: json['hostFixedFrameRate'] == true,
      hostMaxFps: ((json['hostMaxFps'] as num?)?.toInt() ?? 120).clamp(
        OsmiumConstants.minStreamFps,
        OsmiumConstants.maxStreamFps,
      ),
      hostMaxBitrateKbps:
          ((json['hostMaxBitrateKbps'] as num?)?.toInt() ?? 60000).clamp(
            2000,
            500000,
          ),
      hostCodec: enumAt(
        VideoCodecPref.values,
        json['hostCodec'],
        VideoCodecPref.auto,
      ),
      hostEncoderMode: enumAt(
        HostEncoderMode.values,
        json['hostEncoderMode'],
        HostEncoderMode.auto,
      ),
      accessCodeRefreshPolicy: enumAt(
        AccessCodeRefreshPolicy.values,
        json['accessCodeRefreshPolicy'],
        AccessCodeRefreshPolicy.afterEachSession,
      ),
      hostAllowPrivacyScreen: json['hostAllowPrivacyScreen'] != false,
      hostUsePrivacyWallpaper: json['hostUsePrivacyWallpaper'] == true,
      hostNotifyOnConnect: json['hostNotifyOnConnect'] != false,
      hostFlashDockOnConnect: json['hostFlashDockOnConnect'] != false,
      allowCaptureSettingsWhileControlled:
          json['allowCaptureSettingsWhileControlled'] == true,
      hostLockWindowDuringRemote: json['hostLockWindowDuringRemote'] == true,
      hostLockScreenAfterSession: json['hostLockScreenAfterSession'] == true,
      bossKeyModifiers: BossKeyShortcut.sanitized(
        (json['bossKeyModifiers'] as num?)?.toInt(),
        (json['bossKeyKeyCode'] as num?)?.toInt(),
      ).modifiers,
      bossKeyKeyCode: BossKeyShortcut.sanitized(
        (json['bossKeyModifiers'] as num?)?.toInt(),
        (json['bossKeyKeyCode'] as num?)?.toInt(),
      ).keyCode,
    );
  }
}

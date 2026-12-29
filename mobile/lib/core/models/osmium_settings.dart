import 'dart:math' as math;

import 'package:osmium_mobile/core/constants/osmium_constants.dart';

enum ControlMode {
  /// Default: direct screen tap-to-click with precision drag/long-press right-click
  directTouch,

  /// Precision virtual cursor / trackpad mode with micro-deceleration & magnifier
  precisionMouse,
}

enum CursorSizeMode { host, controller }

enum OsdLevel { off, compact, standard, detailed }
enum NetworkOsdSize { small, medium, large }

enum StreamDisplaySource { fixed, host, controller }

/// Picture placement inside the session surface (#9).
enum DisplayMode {
  /// Keep the host aspect ratio and letterbox the extra space.
  fit,

  /// Fill the whole surface; the picture may be distorted.
  stretch,

  /// One host pixel per physical screen pixel, pannable.
  original,
}

/// Resolution preset for the virtual extended display hosted by a PC.
enum ExtendedDisplayScalePreset { native, comfortable, fhd1080p, qhd1440p }

/// Desired orientation of the virtual extended display.
enum ExtendedDisplayOrientation { landscape, portrait, followDevice }

enum ThemePreference { system, light, dark, monetSystem }

/// UI language. [system] follows the OS locale (English fallback).
enum AppLanguage { system, zh, en }

enum VideoCodecPref { auto, h264, hevc, av1 }

/// How an outgoing session may reach the host, mirroring the desktop setting.
enum RemoteConnectionMode { auto, punchOnly, directOnly, relayOnly }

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
  const OsmiumSettings({
    this.controlMode = ControlMode.directTouch,
    this.cursorSensitivity = 1.15,
    this.precisionMouseAccelerationEnabled = false,
    this.gameLookSpeed = 2.2,
    this.gameLookSensitivity = 1.0,
    this.touchTapMode = false,
    this.capturedMouseSensitivity = 1.0,
    this.externalScrollSensitivity = defaultExternalScrollSensitivity,
    this.cursorSizeMode = CursorSizeMode.controller,
    this.cursorScale = 1.0,
    this.precisionMagnifierEnabled = true,
    this.precisionDockEnabled = true,
    this.pinchZoomEnabled = true,
    this.autoShowIme = false,
    this.altCapsLockAsAltTab = false,
    this.enableHaptics = true,
    this.desiredWidth = 1920,
    this.desiredHeight = 1080,
    this.desiredFps = 60,
    this.resolutionSource = StreamDisplaySource.fixed,
    this.frameRateSource = StreamDisplaySource.fixed,
    this.desiredBitrateKbps = 12000,
    this.autoBitrate = true,
    this.unlockBitrate = false,
    this.codecPref = VideoCodecPref.auto,
    this.enableHdr = false,
    this.enableYuv444 = false,
    this.enableAudio = true,
    this.enableEncryption = true,
    this.showControllerOnlyDevices = false,
    this.showLanTab = true,
    this.sessionDebugLogging = false,
    this.connectionMode = RemoteConnectionMode.auto,
    this.automaticRelayFallback = true,
    this.enableIpv6Direct = false,
    this.bypassLocalProxy = true,
    this.conservativeNatPunch = false,
    this.signalingServerOverride = '',
    this.osdLevel = OsdLevel.off,
    this.touchRipples = true,
    this.showNetworkOsd = false,
    this.connectionWarnings = true,
    this.osdPositionLocked = false,
    this.networkOsdSize = NetworkOsdSize.medium,
    this.themePreference = ThemePreference.system,
    this.themeColorArgb = defaultThemeColorArgb,
    this.useBackgroundAccent = true,
    this.languagePreference = AppLanguage.system,
    this.sharedClipboardEnabled = true,
    this.clipboardInlineMb = 5,
    this.fileTransferEnabled = true,
    this.keyboardOpacity = 0.78,
    this.displayMode = DisplayMode.fit,
    this.extendedDisplayScalePreset = ExtendedDisplayScalePreset.native,
    this.extendedDisplayOrientation = ExtendedDisplayOrientation.landscape,
    this.extendedDisplayMaxFps = 0,
    this.extendedDisplayViewOnly = false,
  });

  final ControlMode controlMode;
  final double cursorSensitivity;
  final bool precisionMouseAccelerationEnabled;

  /// Right-finger look pad: overall slide speed and fine sensitivity.
  final double gameLookSpeed;
  final double gameLookSensitivity;

  /// Game picture tap mode: false = click at cursor, true = click at tapped spot.
  final bool touchTapMode;

  final double capturedMouseSensitivity;
  final double externalScrollSensitivity;
  final CursorSizeMode cursorSizeMode;
  final double cursorScale;
  final bool precisionMagnifierEnabled;
  final bool precisionDockEnabled;
  final bool pinchZoomEnabled;
  final bool autoShowIme;
  final bool altCapsLockAsAltTab;
  final bool enableHaptics;
  final int desiredWidth;
  final int desiredHeight;
  final int desiredFps;
  final StreamDisplaySource resolutionSource;
  final StreamDisplaySource frameRateSource;
  final int desiredBitrateKbps;
  final bool autoBitrate;
  final bool unlockBitrate;
  final VideoCodecPref codecPref;

  static const int slateArgb = 0xFF64748B;
  static const int defaultThemeColorArgb = slateArgb;
  static const int skyBlueArgb = 0xFF2F80ED;
  static const int defaultMaxBitrateKbps = 150000;
  static const int unlockedMaxBitrateKbps = 500000;
  static const double minCursorScale = 0.5;
  static const double maxCursorScale = 1.5;
  static const double minExternalScrollSensitivity = 0.1;
  static const double maxExternalScrollSensitivity = 2.0;
  static const double defaultExternalScrollSensitivity = 1.0;

  int get maxBitrateKbps =>
      unlockBitrate ? unlockedMaxBitrateKbps : defaultMaxBitrateKbps;

  double get maxBitrateMbps => maxBitrateKbps / 1000.0;

  /// Bitrate ceiling sent to the host. In auto mode it follows resolution and
  /// frame rate (same table as the desktop client); the host's congestion
  /// control then adapts below it to what the link carries.
  int get streamBitrateKbps => (autoBitrate
          ? recommendedBitrateKbps(
              desiredWidth,
              desiredHeight,
              desiredFps,
              yuv444: enableYuv444,
            )
          : desiredBitrateKbps)
      .clamp(1000, maxBitrateKbps);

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
  final bool showControllerOnlyDevices;
  final bool showLanTab;
  final bool sessionDebugLogging;
  final RemoteConnectionMode connectionMode;
  final bool automaticRelayFallback;

  /// Legacy view used by the connection pipeline.
  bool get relayOnly => connectionMode == RemoteConnectionMode.relayOnly;
  final bool enableIpv6Direct;
  final bool bypassLocalProxy;
  final bool conservativeNatPunch;
  final String signalingServerOverride;
  final OsdLevel osdLevel;
  final bool touchRipples;
  final bool showNetworkOsd;
  final bool connectionWarnings;
  final bool osdPositionLocked;
  final NetworkOsdSize networkOsdSize;

  String get signalingServerUrl => signalingServerOverride.trim().isEmpty
      ? OsmiumConstants.defaultSignalingUrl
      : signalingServerOverride.trim();
  final ThemePreference themePreference;

  /// User-selected ARGB accent color (opaque `0xFFRRGGBB`).
  final int themeColorArgb;
  final bool useBackgroundAccent;

  /// Language used by the UI; [AppLanguage.system] follows the OS.
  final AppLanguage languagePreference;
  final bool sharedClipboardEnabled;
  final int clipboardInlineMb;
  final bool fileTransferEnabled;
  final double keyboardOpacity;

  /// Picture placement used by the session surface (#9).
  final DisplayMode displayMode;

  /// Resolution preset applied to a wireless extended display.
  final ExtendedDisplayScalePreset extendedDisplayScalePreset;

  /// Target orientation of the wireless extended display.
  final ExtendedDisplayOrientation extendedDisplayOrientation;

  /// Frame-rate cap for the extended display; 0 keeps the device refresh rate.
  final int extendedDisplayMaxFps;

  /// Starts extended-display sessions view-only so the phone stays a pure screen.
  final bool extendedDisplayViewOnly;

  OsmiumSettings copyWith({
    ControlMode? controlMode,
    double? cursorSensitivity,
    bool? precisionMouseAccelerationEnabled,
    double? gameLookSpeed,
    double? gameLookSensitivity,
    bool? touchTapMode,
    double? capturedMouseSensitivity,
    double? externalScrollSensitivity,
    CursorSizeMode? cursorSizeMode,
    double? cursorScale,
    bool? precisionMagnifierEnabled,
    bool? precisionDockEnabled,
    bool? pinchZoomEnabled,
    bool? autoShowIme,
    bool? altCapsLockAsAltTab,
    bool? enableHaptics,
    int? desiredWidth,
    int? desiredHeight,
    int? desiredFps,
    StreamDisplaySource? resolutionSource,
    StreamDisplaySource? frameRateSource,
    int? desiredBitrateKbps,
    bool? autoBitrate,
    bool? unlockBitrate,
    VideoCodecPref? codecPref,
    bool? enableHdr,
    bool? enableYuv444,
    bool? enableAudio,
    bool? enableEncryption,
    bool? showControllerOnlyDevices,
    bool? showLanTab,
    bool? sessionDebugLogging,
    RemoteConnectionMode? connectionMode,
    bool? automaticRelayFallback,
    bool? enableIpv6Direct,
    bool? bypassLocalProxy,
    bool? conservativeNatPunch,
    String? signalingServerOverride,
    OsdLevel? osdLevel,
    bool? touchRipples,
    bool? showNetworkOsd,
    bool? connectionWarnings,
    bool? osdPositionLocked,
    NetworkOsdSize? networkOsdSize,
    ThemePreference? themePreference,
    int? themeColorArgb,
    bool? useBackgroundAccent,
    AppLanguage? languagePreference,
    bool? sharedClipboardEnabled,
    int? clipboardInlineMb,
    bool? fileTransferEnabled,
    double? keyboardOpacity,
    DisplayMode? displayMode,
    ExtendedDisplayScalePreset? extendedDisplayScalePreset,
    ExtendedDisplayOrientation? extendedDisplayOrientation,
    int? extendedDisplayMaxFps,
    bool? extendedDisplayViewOnly,
  }) {
    return OsmiumSettings(
      controlMode: controlMode ?? this.controlMode,
      cursorSensitivity: cursorSensitivity ?? this.cursorSensitivity,
      precisionMouseAccelerationEnabled:
          precisionMouseAccelerationEnabled ??
          this.precisionMouseAccelerationEnabled,
      gameLookSpeed: gameLookSpeed ?? this.gameLookSpeed,
      gameLookSensitivity: gameLookSensitivity ?? this.gameLookSensitivity,
      touchTapMode: touchTapMode ?? this.touchTapMode,
      capturedMouseSensitivity:
          capturedMouseSensitivity ?? this.capturedMouseSensitivity,
      externalScrollSensitivity:
          externalScrollSensitivity ?? this.externalScrollSensitivity,
      cursorSizeMode: cursorSizeMode ?? this.cursorSizeMode,
      cursorScale: cursorScale ?? this.cursorScale,
      precisionMagnifierEnabled:
          precisionMagnifierEnabled ?? this.precisionMagnifierEnabled,
      precisionDockEnabled: precisionDockEnabled ?? this.precisionDockEnabled,
      pinchZoomEnabled: pinchZoomEnabled ?? this.pinchZoomEnabled,
      autoShowIme: autoShowIme ?? this.autoShowIme,
      altCapsLockAsAltTab:
          altCapsLockAsAltTab ?? this.altCapsLockAsAltTab,
      enableHaptics: enableHaptics ?? this.enableHaptics,
      desiredWidth: desiredWidth ?? this.desiredWidth,
      desiredHeight: desiredHeight ?? this.desiredHeight,
      desiredFps: desiredFps ?? this.desiredFps,
      resolutionSource: resolutionSource ?? this.resolutionSource,
      frameRateSource: frameRateSource ?? this.frameRateSource,
      desiredBitrateKbps: desiredBitrateKbps ?? this.desiredBitrateKbps,
      autoBitrate: autoBitrate ?? this.autoBitrate,
      unlockBitrate: unlockBitrate ?? this.unlockBitrate,
      codecPref: codecPref ?? this.codecPref,
      enableHdr: enableHdr ?? this.enableHdr,
      enableYuv444: enableYuv444 ?? this.enableYuv444,
      enableAudio: enableAudio ?? this.enableAudio,
      enableEncryption: enableEncryption ?? this.enableEncryption,
      showLanTab: showLanTab ?? this.showLanTab,
      showControllerOnlyDevices:
          showControllerOnlyDevices ?? this.showControllerOnlyDevices,
      sessionDebugLogging: sessionDebugLogging ?? this.sessionDebugLogging,
      connectionMode: connectionMode ?? this.connectionMode,
      automaticRelayFallback: automaticRelayFallback ?? this.automaticRelayFallback,
      enableIpv6Direct: enableIpv6Direct ?? this.enableIpv6Direct,
      bypassLocalProxy: bypassLocalProxy ?? this.bypassLocalProxy,
      conservativeNatPunch: conservativeNatPunch ?? this.conservativeNatPunch,
      signalingServerOverride:
          signalingServerOverride ?? this.signalingServerOverride,
      osdLevel: osdLevel ?? this.osdLevel,
      touchRipples: touchRipples ?? this.touchRipples,
      showNetworkOsd: showNetworkOsd ?? this.showNetworkOsd,
      connectionWarnings: connectionWarnings ?? this.connectionWarnings,
      osdPositionLocked: osdPositionLocked ?? this.osdPositionLocked,
      networkOsdSize: networkOsdSize ?? this.networkOsdSize,
      themePreference: themePreference ?? this.themePreference,
      themeColorArgb: themeColorArgb != null
          ? normalizeThemeColorArgb(themeColorArgb)
          : this.themeColorArgb,
      useBackgroundAccent: useBackgroundAccent ?? this.useBackgroundAccent,
      languagePreference: languagePreference ?? this.languagePreference,
      sharedClipboardEnabled:
          sharedClipboardEnabled ?? this.sharedClipboardEnabled,
      clipboardInlineMb: clipboardInlineMb ?? this.clipboardInlineMb,
      fileTransferEnabled: fileTransferEnabled ?? this.fileTransferEnabled,
      keyboardOpacity: keyboardOpacity ?? this.keyboardOpacity,
      displayMode: displayMode ?? this.displayMode,
      extendedDisplayScalePreset:
          extendedDisplayScalePreset ?? this.extendedDisplayScalePreset,
      extendedDisplayOrientation:
          extendedDisplayOrientation ?? this.extendedDisplayOrientation,
      extendedDisplayMaxFps: extendedDisplayMaxFps ?? this.extendedDisplayMaxFps,
      extendedDisplayViewOnly:
          extendedDisplayViewOnly ?? this.extendedDisplayViewOnly,
    );
  }

  Map<String, dynamic> toJson() => {
    'controlMode': controlMode.index,
    'cursorSensitivity': cursorSensitivity,
    'precisionMouseAccelerationEnabled': precisionMouseAccelerationEnabled,
    'gameLookSpeed': gameLookSpeed,
    'gameLookSensitivity': gameLookSensitivity,
    'touchTapMode': touchTapMode,
    'capturedMouseSensitivity': capturedMouseSensitivity,
    'externalScrollSensitivity': externalScrollSensitivity,
    'cursorSizeMode': cursorSizeMode.index,
    'cursorScale': cursorScale,
    'precisionMagnifierEnabled': precisionMagnifierEnabled,
    'precisionDockEnabled': precisionDockEnabled,
    'pinchZoomEnabled': pinchZoomEnabled,
    'autoShowIme': autoShowIme,
    'altCapsLockAsAltTab': altCapsLockAsAltTab,
    'enableHaptics': enableHaptics,
    'desiredWidth': desiredWidth,
    'desiredHeight': desiredHeight,
    'desiredFps': desiredFps,
    'resolutionSource': resolutionSource.name,
    'frameRateSource': frameRateSource.name,
    'desiredBitrateKbps': desiredBitrateKbps,
    'autoBitrate': autoBitrate,
    'unlockBitrate': unlockBitrate,
    'codecPref': codecPref.index,
    'enableHdr': enableHdr,
    'enableYuv444': enableYuv444,
    'enableAudio': enableAudio,
    'enableEncryption': enableEncryption,
    'showControllerOnlyDevices': showControllerOnlyDevices,
    'showLanTab': showLanTab,
    'sessionDebugLogging': sessionDebugLogging,
    'automaticRelayFallback': automaticRelayFallback,
    'relayOnly': relayOnly,
    'connectionMode': connectionMode.name,
    'enableIpv6Direct': enableIpv6Direct,
    'bypassLocalProxy': bypassLocalProxy,
    'conservativeNatPunch': conservativeNatPunch,
    'signalingServerOverride': signalingServerOverride,
    'osdLevel': osdLevel.index,
    'touchRipples': touchRipples,
    'showNetworkOsd': showNetworkOsd,
    'connectionWarnings': connectionWarnings,
    'osdPositionLocked': osdPositionLocked,
    'networkOsdSize': networkOsdSize.index,
    'themePreference': themePreference.index,
    'themeColorArgb': themeColorArgb,
    'useBackgroundAccent': useBackgroundAccent,
    'useDefaultThemeColor': themeColorArgb == defaultThemeColorArgb,
    'languagePreference': languagePreference.name,
    'sharedClipboardEnabled': sharedClipboardEnabled,
    'clipboardInlineMb': clipboardInlineMb,
    'fileTransferEnabled': fileTransferEnabled,
    'keyboardOpacity': keyboardOpacity,
    'displayMode': displayMode.index,
    'extendedDisplayScalePreset': extendedDisplayScalePreset.name,
    'extendedDisplayOrientation': extendedDisplayOrientation.name,
    'extendedDisplayMaxFps': extendedDisplayMaxFps,
    'extendedDisplayViewOnly': extendedDisplayViewOnly,
  };

  /// Reads the connection method, falling back to the flag older builds wrote.
  static RemoteConnectionMode _connectionModeFromJson(Map<String, dynamic> json) {
    final name = json['connectionMode']?.toString();
    for (final mode in RemoteConnectionMode.values) {
      if (mode.name == name) return mode;
    }
    return json['relayOnly'] == true
        ? RemoteConnectionMode.relayOnly
        : RemoteConnectionMode.auto;
  }

  /// Ensures stored theme colors are always opaque `0xFFRRGGBB`.
  static int normalizeThemeColorArgb(int argb) =>
      0xFF000000 | (argb & 0x00FFFFFF);

  static int _themeColorArgbFromJson(Map<String, dynamic> json) {
    final raw = json['themeColorArgb'];
    final useDefault = json['useDefaultThemeColor'];
    if (useDefault == true || (useDefault == null && raw == skyBlueArgb)) {
      return defaultThemeColorArgb;
    }
    if (raw is int) return normalizeThemeColorArgb(raw);
    if (raw is num) return normalizeThemeColorArgb(raw.toInt());
    if (raw is String) {
      final cleaned = raw.trim().replaceFirst('#', '');
      final parsed = int.tryParse(cleaned, radix: 16);
      if (parsed != null) return normalizeThemeColorArgb(parsed);
    }
    return defaultThemeColorArgb;
  }

  /// Reads the language choice, falling back to the system locale.
  static AppLanguage _languagePreferenceFromJson(Map<String, dynamic> json) {
    final name = json['languagePreference']?.toString();
    for (final language in AppLanguage.values) {
      if (language.name == name) return language;
    }
    return AppLanguage.system;
  }

  /// Reads the extended display scale preset, falling back to native.
  static ExtendedDisplayScalePreset _scalePresetFromJson(
    Map<String, dynamic> json,
  ) {
    final name = json['extendedDisplayScalePreset']?.toString();
    for (final preset in ExtendedDisplayScalePreset.values) {
      if (preset.name == name) return preset;
    }
    return ExtendedDisplayScalePreset.native;
  }

  /// Reads the extended display orientation, falling back to landscape.
  static ExtendedDisplayOrientation _extendedDisplayOrientationFromJson(
    Map<String, dynamic> json,
  ) {
    final name = json['extendedDisplayOrientation']?.toString();
    for (final orientation in ExtendedDisplayOrientation.values) {
      if (orientation.name == name) return orientation;
    }
    return ExtendedDisplayOrientation.landscape;
  }

  factory OsmiumSettings.fromJson(Map<String, dynamic> json) {
    T enumAt<T>(List<T> values, dynamic idx, T fallback) {
      final i = (idx as num?)?.toInt();
      if (i == null || i < 0 || i >= values.length) return fallback;
      return values[i];
    }

    StreamDisplaySource displaySource(Object? name) =>
        StreamDisplaySource.values.firstWhere(
          (source) => source.name == name,
          orElse: () => StreamDisplaySource.fixed,
        );

    final scrollSensitivity = json['externalScrollSensitivity'];
    return OsmiumSettings(
      controlMode: enumAt(
        ControlMode.values,
        json['controlMode'],
        ControlMode.directTouch,
      ),
      cursorSensitivity:
          (json['cursorSensitivity'] as num?)?.toDouble() ?? 1.15,
      precisionMouseAccelerationEnabled:
          json['precisionMouseAccelerationEnabled'] == true,
      gameLookSpeed:
          ((json['gameLookSpeed'] as num?)?.toDouble() ?? 2.2).clamp(0.4, 3.0),
      gameLookSensitivity:
          ((json['gameLookSensitivity'] as num?)?.toDouble() ?? 1.0)
              .clamp(0.4, 2.5),
      touchTapMode: json['touchTapMode'] == true,
      capturedMouseSensitivity:
          ((json['capturedMouseSensitivity'] as num?)?.toDouble() ?? 1.0)
              .clamp(0.4, 2.5),
      externalScrollSensitivity:
          scrollSensitivity is num && scrollSensitivity.isFinite
          ? scrollSensitivity.toDouble().clamp(
              minExternalScrollSensitivity,
              maxExternalScrollSensitivity,
            )
          : defaultExternalScrollSensitivity,
      cursorSizeMode: enumAt(
        CursorSizeMode.values,
        json['cursorSizeMode'],
        CursorSizeMode.controller,
      ),
      cursorScale: ((json['cursorScale'] as num?)?.toDouble() ?? 1.0)
          .clamp(minCursorScale, maxCursorScale),
      precisionMagnifierEnabled: json['precisionMagnifierEnabled'] != false,
      precisionDockEnabled: json['precisionDockEnabled'] != false,
      pinchZoomEnabled: json['pinchZoomEnabled'] != false,
      autoShowIme: json['autoShowIme'] == true,
      altCapsLockAsAltTab: json['altCapsLockAsAltTab'] == true,
      enableHaptics: json['enableHaptics'] != false,
      desiredWidth: (json['desiredWidth'] as num?)?.toInt() ?? 1920,
      desiredHeight: (json['desiredHeight'] as num?)?.toInt() ?? 1080,
      desiredFps: ((json['desiredFps'] as num?)?.toInt() ?? 60).clamp(
        OsmiumConstants.minStreamFps,
        OsmiumConstants.maxStreamFps,
      ),
      resolutionSource: displaySource(json['resolutionSource']),
      frameRateSource: displaySource(json['frameRateSource']),
      desiredBitrateKbps:
          (json['desiredBitrateKbps'] as num?)?.toInt() ?? 12000,
      autoBitrate: json['autoBitrate'] != false,
      unlockBitrate: json['unlockBitrate'] == true,
      codecPref: enumAt(
        VideoCodecPref.values,
        json['codecPref'],
        VideoCodecPref.auto,
      ),
      enableHdr: json['enableHdr'] == true,
      enableYuv444: json['enableYuv444'] == true,
      enableAudio: json['enableAudio'] != false,
      enableEncryption: json['enableEncryption'] != false,
      showControllerOnlyDevices: json['showControllerOnlyDevices'] == true,
      showLanTab: json['showLanTab'] != false,
      sessionDebugLogging: json['sessionDebugLogging'] == true,
      connectionMode: _connectionModeFromJson(json),
      automaticRelayFallback: json['automaticRelayFallback'] != false,
      enableIpv6Direct: json['enableIpv6Direct'] == true,
      bypassLocalProxy: json['bypassLocalProxy'] != false,
      conservativeNatPunch: json['conservativeNatPunch'] == true,
      signalingServerOverride:
          (json['signalingServerOverride'] ?? '').toString().trim(),
      osdLevel: enumAt(OsdLevel.values, json['osdLevel'], OsdLevel.off),
      touchRipples: json['touchRipples'] != false,
      showNetworkOsd: json['showNetworkOsd'] == true,
      connectionWarnings: json['connectionWarnings'] != false,
      osdPositionLocked: json['osdPositionLocked'] == true,
      networkOsdSize: enumAt(
        NetworkOsdSize.values, json['networkOsdSize'], NetworkOsdSize.medium,
      ),
      themePreference: enumAt(
        ThemePreference.values,
        json['themePreference'],
        ThemePreference.system,
      ),
      themeColorArgb: _themeColorArgbFromJson(json),
      useBackgroundAccent: json['useBackgroundAccent'] != false,
      languagePreference: _languagePreferenceFromJson(json),
      sharedClipboardEnabled: json['sharedClipboardEnabled'] != false,
      clipboardInlineMb:
          (json['clipboardInlineMb'] as num?)?.toInt().clamp(1, 64) ?? 5,
      fileTransferEnabled: json['fileTransferEnabled'] != false,
      keyboardOpacity: (json['keyboardOpacity'] as num?)?.toDouble() ?? 0.78,
      displayMode: enumAt(DisplayMode.values, json['displayMode'], DisplayMode.fit),
      extendedDisplayScalePreset: _scalePresetFromJson(json),
      extendedDisplayOrientation:
          _extendedDisplayOrientationFromJson(json),
      extendedDisplayMaxFps:
          (json['extendedDisplayMaxFps'] as num?)?.toInt() ?? 0,
      extendedDisplayViewOnly: json['extendedDisplayViewOnly'] == true,
    );
  }
}


import 'dart:async';
import 'package:osmium_network/remote_ink.dart';
import 'package:osmium_network/terminal_wire.dart';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:osmium_network/feedback.dart';
import 'package:osmium_network/https_channel.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PhysicalKeyboardKey;
import 'package:osmium_clipboard/clipboard_source.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/models/extended_display_spec.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/models/port_mapping_rule.dart';
import 'package:osmium_mobile/core/models/remote_session_profile.dart';
import 'package:osmium_mobile/core/models/stream_display_options.dart';
import 'package:osmium_mobile/services/engine/harmony_platform.dart';
import 'package:osmium_mobile/services/engine/osmium_engine.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_network/lan_channel.dart';
import 'package:osmium_mobile/services/network/lan_client.dart';
import 'package:osmium_network/lan_network.dart';
import 'package:osmium_network/mainland_p2p_monitor.dart';
import 'package:osmium_network/session_recovery.dart';
import 'package:osmium_mobile/services/signaling/signaling_client.dart';
import 'package:osmium_mobile/services/signaling/reconnect_window.dart';
import 'package:osmium_mobile/services/session/aux_channel.dart';
import 'package:osmium_mobile/services/session/community_relay_connection.dart';
import 'package:osmium_mobile/services/session/direct_retry.dart';
import 'package:osmium_mobile/services/session/lock_pin.dart';
import 'package:osmium_mobile/services/session/port_mapping_client.dart';
import 'package:osmium_mobile/services/storage/session_debug_log.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

/// How long "punch only" / "direct only" keep their promise before behaving like Auto.
const _videoRecoveryLossMs = 2000;
const _verifiedIpv4StandbyGraceMs = 750;
const _videoRelayRetryMs = 4000;

Map<String, int> firstFrameTimings(Uint8List payload) {
  if (payload.length != 16 && payload.length != 32) return const {};
  final data = ByteData.sublistView(payload);
  const keys = [
    'videoChunkMs', 'keyframeMs', 'decodeStartMs', 'renderMs',
    'codecCreateMs', 'codecCreatedMs', 'codecReadyMs', 'firstInputMs',
  ];
  final timings = <String, int>{};
  for (var i = 0; i < payload.length ~/ 4; i++) {
    final value = data.getUint32(i * 4, Endian.host);
    if (value != 0xffffffff) timings[keys[i]] = value;
  }
  return timings;
}

typedef DisplaySwitchState = ({int target, bool ready, Offset? entrySide});

enum SessionPhase {
  idle,
  requesting,
  authenticating,
  negotiatingTransport,
  connectingRelay,
  startingStream,
  streaming,
  ended,
  failed,
}

class SessionConnectRequest {
  const SessionConnectRequest({
    required this.targetDeviceId,
    required this.targetDeviceName,
    this.quickLaunch,
    this.lanPeer,
    this.accessCode = '',
    this.sameAccount = false,
    this.viewOnly = false,
    this.openTerminal = false,
    this.extendedDisplay = false,
    this.extendedDisplayWidth = 0,
    this.extendedDisplayHeight = 0,
    this.extendedDisplayRefreshRate = 0,
    this.extendedDisplayInviteId = '',
    this.extendedDisplayPhysicalWidthMm = 0,
    this.extendedDisplayPhysicalHeightMm = 0,
    this.extendedDisplayPortrait = false,
  });

  factory SessionConnectRequest.forQuickLaunch(
    QuickLaunchAppDto item,
    AccountDeviceDto? device,
  ) => SessionConnectRequest(
    targetDeviceId: item.deviceId,
    targetDeviceName: device?.displayName ?? item.deviceName,
    sameAccount: true,
    viewOnly: device?.allowInput == false,
    quickLaunch: item,
  );

  final String targetDeviceId;
  final String targetDeviceName;
  final QuickLaunchAppDto? quickLaunch;
  final LanPeer? lanPeer;
  final String accessCode;
  final bool sameAccount;
  final bool viewOnly;
  final bool openTerminal;
  final bool extendedDisplay;
  final int extendedDisplayWidth;
  final int extendedDisplayHeight;
  final int extendedDisplayRefreshRate;
  final String extendedDisplayInviteId;
  final int extendedDisplayPhysicalWidthMm;
  final int extendedDisplayPhysicalHeightMm;
  final bool extendedDisplayPortrait;

  SessionConnectRequest copyWith({
    String? targetDeviceId,
    String? targetDeviceName,
    QuickLaunchAppDto? quickLaunch,
    LanPeer? lanPeer,
    String? accessCode,
    bool? sameAccount,
    bool? viewOnly,
    bool? extendedDisplay,
    int? extendedDisplayWidth,
    int? extendedDisplayHeight,
    int? extendedDisplayRefreshRate,
    String? extendedDisplayInviteId,
    int? extendedDisplayPhysicalWidthMm,
    int? extendedDisplayPhysicalHeightMm,
    bool? extendedDisplayPortrait,
  }) {
    return SessionConnectRequest(
      targetDeviceId: targetDeviceId ?? this.targetDeviceId,
      targetDeviceName: targetDeviceName ?? this.targetDeviceName,
      quickLaunch: quickLaunch ?? this.quickLaunch,
      lanPeer: lanPeer ?? this.lanPeer,
      accessCode: accessCode ?? this.accessCode,
      sameAccount: sameAccount ?? this.sameAccount,
      viewOnly: viewOnly ?? this.viewOnly,
      extendedDisplay: extendedDisplay ?? this.extendedDisplay,
      extendedDisplayWidth: extendedDisplayWidth ?? this.extendedDisplayWidth,
      extendedDisplayHeight:
          extendedDisplayHeight ?? this.extendedDisplayHeight,
      extendedDisplayRefreshRate:
          extendedDisplayRefreshRate ?? this.extendedDisplayRefreshRate,
      extendedDisplayInviteId:
          extendedDisplayInviteId ?? this.extendedDisplayInviteId,
      extendedDisplayPhysicalWidthMm:
          extendedDisplayPhysicalWidthMm ?? this.extendedDisplayPhysicalWidthMm,
      extendedDisplayPhysicalHeightMm: extendedDisplayPhysicalHeightMm ??
          this.extendedDisplayPhysicalHeightMm,
      extendedDisplayPortrait:
          extendedDisplayPortrait ?? this.extendedDisplayPortrait,
    );
  }
}

/// Runs one FFI call that owns a native transport. Production defers it to a
/// worker isolate; tests run it inline against a fake engine.
typedef TransportOpRunner = Future<T> Function<T>(
  int transportAddr,
  FutureOr<T> Function() op,
);

/// Runs a transport-independent FFI call (STUN gather / socket bind).
typedef EngineOpRunner = Future<T> Function<T>(FutureOr<T> Function() op);

typedef _VideoParams = ({
  int width,
  int height,
  int fps,
  int bitrateKbps,
  bool hdr,
  bool yuv444,
});

Future<T> _defaultTransportOpRunner<T>(
  int transportAddr,
  FutureOr<T> Function() op,
) => Isolate.run(op);

Future<T> _defaultEngineOpRunner<T>(FutureOr<T> Function() op) =>
    Isolate.run(op);

// Isolate.run copies the closure's entire captured context. A closure created
// inside `_connect` drags along its completers and subscriptions, which are
// unsendable, so worker-isolate ops are built here and capture only arguments.
(int, String)? Function() _createTransportOp(
  OsmiumEngine Function() engineFactory,
  String? stunHost,
  int stunPort,
  bool enableIpv6Direct, {
  bool interfaceOnly = false,
}) => () {
  final created = engineFactory().createTransport(
    stunHost: stunHost,
    stunPort: stunPort,
    enableIpv6Direct: enableIpv6Direct,
    interfaceOnly: interfaceOnly,
  );
  if (created == null) return null;
  return (created.handle.address, created.candidatesJson);
};

({bool connected, int route, String endpoint, Map<String, Object>? timing}) Function() _connectPeerOp(
  OsmiumEngine Function() engineFactory,
  int transportAddr,
  Uint8List sessionToken,
  String peerCandidatesJson,
  int timeoutMs,
  Stopwatch? dispatchClock, {
  bool inspectTimeout = false,
}) => () {
  // The VM copies the running stopwatch's monotonic start tick into this
  // isolate. Keep the log, controller and subscriptions on the UI isolate.
  final startedUs = dispatchClock?.elapsedMicroseconds ?? 0;
  final engine = engineFactory();
  final loadedUs = dispatchClock?.elapsedMicroseconds ?? 0;
  final transport = Pointer<Void>.fromAddress(transportAddr);
  final res = engine.connectPeerP2P(
    transport: transport,
    sessionToken16: sessionToken,
    peerCandidatesJson: peerCandidatesJson,
    timeoutMs: timeoutMs,
  );
  Map<String, Object>? timing;
  if (dispatchClock != null || (inspectTimeout && !res.success)) {
    final finishedUs = dispatchClock?.elapsedMicroseconds;
    // Read before _runTransportOp releases the transport, even on timeout.
    // A missing diagnostic on an older engine must not fail a connection.
    Map<String, int> native = const {};
    try {
      native = engine.readPunchTiming(transport);
    } catch (_) {}
    timing = {
      if (finishedUs != null) ...{
        'dispatchToIsolateUs': startedUs,
        'engineLoadUs': loadedUs - startedUs,
        'ffiUs': finishedUs - loadedUs,
      },
      if (native.isNotEmpty) 'native': native,
    };
  }
  return (connected: res.success, route: res.route, endpoint: res.endpoint, timing: timing);
};

@visibleForTesting
const connectPeerOpForTesting = _connectPeerOp;

(int, String) Function() _authenticateOp(
  OsmiumEngine Function() engineFactory,
  int transportAddr,
  Uint8List authTag,
  OsmiumSettings settings,
  int timeoutMs,
) =>
    () => engineFactory().authenticateClient(
      transport: Pointer<Void>.fromAddress(transportAddr),
      authTag32: authTag,
      settings: settings,
      timeoutMs: timeoutMs,
    );

/// Shows the security captcha for a connect challenge; resolves true once the
/// server marked it solved.
typedef ConnectCaptchaSolver = Future<bool> Function(
  AccountChallengeInfo challenge,
);

String get _accountRequiredText =>
    OsmiumI18n.current.onlySignedInAccountsInGoodStandingCanStartARemot;
String get _captchaRequiredText =>
    OsmiumI18n.current.youVeReachedTheDailyRemoteSessionSecurityThresho;

/// Mirrors Windows `P2PCoordinator.FormatReject` (zh-CN strings).
String formatConnectReject(ConnectRejectEvent rej) {
  final code = rej.code.trim().toUpperCase();
  if (int.tryParse(code) == OsmiumErrorCode.versionUnsupported ||
      code == 'VERSION_INCOMPATIBLE' ||
      code == 'VERSION_UNSUPPORTED' ||
      rej.reason.trim().toUpperCase() == 'VERSION_INCOMPATIBLE') {
    return OsmiumI18n.current.incompatibleRemoteVersions;
  }
  switch (int.tryParse(code)) {
    case OsmiumErrorCode.accountAuthRequired:
      return _accountRequiredText;
    case OsmiumErrorCode.accountLocked:
      return OsmiumI18n.current.thisAccountIsLockedUnlockItFirst;
    case OsmiumErrorCode.blacklistedByHost:
      return OsmiumI18n.current.theHostAccountBlockedYouSoYouCanTStartARemoteSes;
    case OsmiumErrorCode.captchaRequired:
      return _captchaRequiredText;
    case OsmiumErrorCode.connectCooldown:
      final waitSeconds = max(1, (max(1000, rej.cooldownMs) / 1000).ceil());
      return OsmiumI18n.current.tooManyAttemptsWait(waitSeconds);
    case OsmiumErrorCode.deviceOffline:
      return OsmiumI18n.current.theTargetDeviceIsOffline;
    case OsmiumErrorCode.remoteDisabled:
      return OsmiumI18n.current.remoteControlIsDisabledOnTheTargetDevice;
    case OsmiumErrorCode.selfConnect:
      return OsmiumI18n.current.youCanTConnectToThisDeviceItself;
    case OsmiumErrorCode.rateLimited:
      return OsmiumI18n.current.tooManyRequestsTryAgainLater;
    case OsmiumErrorCode.deviceIdConflict:
      return OsmiumI18n.current.deviceIdConflictPleaseTryAgain;
  }

  // Host-originated string codes; the host sends English reasons.
  switch (code) {
    case 'REMOTE_DISABLED':
      return OsmiumI18n.current.remoteControlIsDisabledOnTheTargetDevice;
    case 'ENCRYPTION_MISMATCH':
      return OsmiumI18n.current.encryptionSettingsDonTMatchTheHostAndTheControll;
    case 'INVALID_ACCESS_CODE':
      return OsmiumI18n.current.incorrectAccessCodeTheHostDeclinedTheConnection;
    case 'HOST_BUSY':
      return OsmiumI18n.current.anotherDeviceIsAlreadyControllingTheTarget;
    case 'USER_DECLINED':
      return OsmiumI18n.current.theOtherSideDeclinedThisConnection;
    case 'VIRTUAL_DISPLAY_DRIVER_UNAVAILABLE':
      return OsmiumI18n.current.thePcDoesnTHaveTheVirtualExtendedDisplayDriverYe;
    case 'VIRTUAL_DISPLAY_PLUG_FAILED':
      return OsmiumI18n.current.thePcCouldnTCreateTheVirtualExtendedDisplayPleas;
    case 'EXTENDED_DISPLAY_SAME_ACCOUNT_REQUIRED':
      return OsmiumI18n.current.wirelessExtendedDisplayOnlyWorksBetweenDevicesOn;
    case 'EXTENDED_DISPLAY_UNSUPPORTED_PLATFORM':
      return OsmiumI18n.current.theTargetDeviceDoesnTSupportWirelessExtendedDisp;
    case 'HOST_START_FAILED':
      return OsmiumI18n.current.thePcCouldnTStartExtendedScreenStreaming;
  }

  if (rej.reason.trim().isNotEmpty) return rej.reason.trim();
  return rej.code.trim().isEmpty ? OsmiumI18n.current.theHostDeclinedTheConnection : OsmiumI18n.current.connectionDeclinedWithCode(rej.code.trim());
}

class RemoteSessionController extends ChangeNotifier {
  RemoteSessionController({
    required this.engine,
    required this.platformBridge,
    required this.signaling,
    required OsmiumSettings initialSettings,
    RemoteSessionProfile? profile,
    this.onProfileChanged,
    this.solveCaptcha,
    this.refreshAuthToken,
    this.recoveryToken,
    this.onDesktopWallpaperReceived,
    this.onDisconnectRequested,
    this.feedbackUserId,
    this.lockPinStore,
    this.isSessionForeground,
    OsmiumEngine Function()? isolateEngineFactory,
    TransportOpRunner? transportOpRunner,
    EngineOpRunner? engineOpRunner,
  }) : _settings = initialSettings,
       profile = profile ?? RemoteSessionProfile(),
       _isolateEngineFactory = isolateEngineFactory ?? OsmiumEngine.new,
       _transportOpRunner = transportOpRunner ?? _defaultTransportOpRunner,
       _engineOpRunner = engineOpRunner ?? _defaultEngineOpRunner;

  final OsmiumEngine engine;
  final PlatformBridge platformBridge;
  final SignalingClient signaling;

  final ConnectCaptchaSolver? solveCaptcha;
  final Future<String?> Function()? refreshAuthToken;
  final Future<String?> Function()? recoveryToken;
  final Future<void> Function()? onDisconnectRequested;
  final LockPinStore? lockPinStore;
  final bool Function()? isSessionForeground;
  LockPinAutofill? _pinAutofill;

  bool get canConfigureLockPin =>
      _pinAutofill != null && lockPinStore?.current == true &&
      _phase == SessionPhase.streaming && !_cancelling && !_disposed &&
      !_viewOnly && !isExtendedDisplay && _hostStatus.lockPinSupported;

  void cancelLockPin() => _pinAutofill?.cancelPending();
  final void Function(String deviceId, Uint8List wallpaperBytes)?
  onDesktopWallpaperReceived;
  final OsmiumEngine Function() _isolateEngineFactory;
  final TransportOpRunner _transportOpRunner;
  final EngineOpRunner _engineOpRunner;

  OsmiumSettings _settings;
  OsmiumSettings get settings => _settings;
  ({int width, int height, int refreshRate}) _controllerDisplay = (
    width: 1920,
    height: 1080,
    refreshRate: 60,
  );
  ({int width, int height, int refreshRate})? _extendedDisplaySpec;
  _VideoParams? _lastVideoParams;

  int get videoBitrateKbps => _resolveVideoSettings().streamBitrateKbps;

  /// Choices from earlier sessions with this host; updated as the user changes them.
  final RemoteSessionProfile profile;
  final void Function(RemoteSessionProfile profile)? onProfileChanged;
  bool _profileRestored = false;

  void _saveProfile() => onProfileChanged?.call(profile);

  bool get _canSendSignOut =>
      !isExtendedDisplay && !_viewOnlyLocked &&
      (_terminalEncryption || _lanChannel != null) &&
      _request?.targetDeviceId.isNotEmpty == true;

  bool get canSetSignOutAfterSession =>
      !_disposed && !_cancelling && !_viewOnly && !viewOnlyLocked &&
      _sessionEstablished && _hasReceivedFirstFrame && _canSendSignOut &&
      _auxChannel?.acknowledgedSignOut != null;

  bool get signOutAfterSession => profile.signOutAfterSession;

  bool get signOutPending => canSetSignOutAfterSession &&
      _auxChannel?.acknowledgedSignOut != signOutAfterSession;

  void setSignOutAfterSession(bool value) {
    if (!canSetSignOutAfterSession || value == signOutAfterSession) return;
    profile.signOutAfterSession = value;
    _saveProfile();
    _sendAuxFeatureConfig();
    notifyListeners();
  }

  void saveOsdPosition(OsdPosition position, {required bool network}) {
    if (network) {
      if (profile.networkOsdPosition == position) return;
      profile.networkOsdPosition = position;
    } else {
      if (profile.performanceOsdPosition == position) return;
      profile.performanceOsdPosition = position;
    }
    _saveProfile();
  }

  SessionPhase _phase = SessionPhase.idle;
  SessionPhase get phase => _phase;
  final String? feedbackUserId;
  SessionDebugLog? _sessionDebugLog;

  String _statusText = '';
  String get statusText =>
      reconnecting && recoverySeconds > 0 ? '$_statusText  ${recoverySeconds}s' : _statusText;
  Timer? _relayCountdown;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  AccountChallengeInfo? _pendingCaptcha;
  AccountChallengeInfo? get pendingCaptcha => _pendingCaptcha;

  final _recovery = SessionRecovery();
  StreamSubscription<void>? _defaultNetwork;
  bool get reconnecting => _recovery.active && !_hasReceivedFirstFrame;
  int get recoverySeconds => _recovery.elapsedSeconds;
  int _attemptNetwork = 0;
  bool _quickRetryUsed = false;
  int _resumeAttempts = 0;
  List<PortMappingRule> _resumeMappings = const [];
  SessionConnectRequest? _request;
  SessionConnectRequest? get request => _request;
  bool get isExtendedDisplay =>
      _request?.extendedDisplay == true || _hostStatus.extendedDisplay;

  int _extWidth = 0;
  int _extHeight = 0;
  int _extRefreshHz = 0;
  bool _extPortrait = false;
  int get extendedDisplayWidth => _extWidth;
  int get extendedDisplayHeight => _extHeight;
  int get extendedDisplayRefreshRate => _extRefreshHz;
  bool get extendedDisplayPortrait => _extPortrait;

  static Future<({int width, int height, int refreshRate})>
  resolveNativeExtendedDisplaySpec(
    PlatformBridge platformBridge, {
    NativeDisplayMetrics? metrics,
  }) async {
    final nativeSize = await platformBridge.getDisplayPixelSize();
    final displayMetrics = metrics ?? await platformBridge.getDisplayMetrics();
    try {
      final view = PlatformDispatcher.instance.views.firstOrNull;
      final display = view?.display;
      final displaySize = display?.size;
      final fallbackSize = displaySize?.isEmpty == false
          ? displaySize
          : view?.physicalSize;
      final rawWidth = nativeSize?.width ?? fallbackSize?.width.round() ?? 0;
      final rawHeight = nativeSize?.height ?? fallbackSize?.height.round() ?? 0;
      if (rawWidth > 0 && rawHeight > 0) {
        final width = max(rawWidth, rawHeight);
        final height = min(rawWidth, rawHeight);
        final rawHz = displayMetrics != null && displayMetrics.refreshRate > 0
            ? displayMetrics.refreshRate.round()
            : display?.refreshRate.round() ?? 0;
        final refreshRate = (rawHz > 0 ? rawHz : 60).clamp(
          30,
          OsmiumConstants.maxStreamFps,
        );
        return (
          width: width.clamp(320, OsmiumConstants.maxStreamWidth) & ~1,
          height: height.clamp(320, OsmiumConstants.maxStreamHeight) & ~1,
          refreshRate: refreshRate,
        );
      }
    } catch (_) {}
    return (width: 1920, height: 1080, refreshRate: 60);
  }

  String _sessionId = '';
  LanChannel? _lanChannel;
  String _hostName = '';
  String get hostName =>
      _hostName.isNotEmpty ? _hostName : (_request?.targetDeviceName ?? '');
  String get targetDeviceId => _request?.targetDeviceId ?? '';

  int? _textureId;
  int? get textureId => _textureId;

  int _surfaceHandleId = 0;
  bool _floatingActive = false;
  bool _activityVisible = true;
  bool _floatingDrag = false;

  SessionStatsSnapshot _stats = const SessionStatsSnapshot();
  SessionStatsSnapshot get stats => _stats;
  final _osdAverager = SessionStatsAverager();
  SessionStatsSnapshot _osdStats = const SessionStatsSnapshot();
  SessionStatsSnapshot get osdStats => _osdStats;
  DateTime? _connectedAt;
  DateTime? get connectedAt => _connectedAt;
  String _peerEndpoint = '';
  String get peerIp => _stripPort(_peerEndpoint);
  String _localIp = '';
  List<Map<String, dynamic>> _localCandidates = const [];

  static String _stripPort(String endpoint) {
    if (endpoint.isEmpty) return '';
    if (endpoint.startsWith('[')) {
      final end = endpoint.indexOf(']');
      return end > 1 ? endpoint.substring(1, end) : endpoint;
    }
    final firstColon = endpoint.indexOf(':');
    if (firstColon != -1 && firstColon == endpoint.lastIndexOf(':')) {
      return endpoint.substring(0, firstColon);
    }
    return endpoint;
  }

  String localIpForRoute(int transportRoute) {
    if (_localIp.isNotEmpty) return _localIp;
    final candidates = <(String ip, String type)>[];
    for (final entry in _localCandidates) {
      final ip = (entry['ip'] as String?)?.trim() ?? '';
      final type = (entry['type'] as String?)?.trim() ?? '';
      if (ip.isEmpty ||
          ip == '127.0.0.1' ||
          ip == '::1' ||
          type == 'loopback') {
        continue;
      }
      candidates.add((ip, type));
    }
    if (candidates.isEmpty) return '';

    String? firstWhere(bool Function((String ip, String type)) test) {
      for (final c in candidates) {
        if (test(c)) return c.$1;
      }
      return null;
    }

    return switch (transportRoute) {
          2 => firstWhere(
              (c) =>
                  c.$1.contains(':') &&
                  !c.$1.toLowerCase().startsWith('fe80:'),
            ) ??
            firstWhere((c) => c.$1.contains(':')),
          3 => firstWhere((c) => c.$2 == 'srflx') ??
            firstWhere((c) => c.$2 == 'lan4') ??
            firstWhere((c) => !c.$1.contains(':')),
          1 => firstWhere((c) => c.$2 == 'lan4') ??
            firstWhere((c) => !c.$1.contains(':')),
          _ => firstWhere((c) => c.$2 == 'srflx') ??
            firstWhere((c) => c.$2 == 'lan4') ??
            candidates.first.$1,
        } ??
        '';
  }
  bool _weakNetwork = false;
  bool get weakNetwork =>
      _phase == SessionPhase.streaming && _hasReceivedFirstFrame && _weakNetwork;

  HostSessionStatusDto _hostStatus = const HostSessionStatusDto();
  final _displaySwitch = ValueNotifier<DisplaySwitchState?>(null);
  ValueListenable<DisplaySwitchState?> get displaySwitch => _displaySwitch;
  Timer? _displaySwitchTimeout;
  int _originFirstFrame = 0;
  int? _originPresentedFrame;
  int _originReceivedFrames = 0;
  ({int requested, int max})? _shownWindowsFpsLimit;
  HostSessionStatusDto get hostStatus => _hostStatus;

  int _nextSuperScreenRequest = 0;
  int _pendingSuperScreenRequest = 0;
  Timer? _superScreenTimeout;

  HostSessionVirtualDisplayDto? get superScreen {
    final display = _hostStatus.sessionVirtualDisplay;
    if (_viewOnly || _viewOnlyLocked || isExtendedDisplay ||
        _request?.sameAccount != true || _request?.lanPeer != null ||
        display?.canOfferSuperScreen != true) {
      return null;
    }
    return display;
  }

  bool get superScreenPending => _pendingSuperScreenRequest != 0;

  bool get canChangeSuperScreen =>
      _phase == SessionPhase.streaming && _sessionHandle != null &&
      !_disposed && !_cancelling && !superScreenPending &&
      superScreen != null;

  HostDisplayScaleDto? _hostDisplayScale;
  int? _requestedHostDisplayScale;
  Timer? _hostDisplayScaleTimeout;

  HostDisplayScaleDto? get hostDisplayScale {
    final display = _hostDisplayScale;
    if (isExtendedDisplay || display?.index != _hostStatus.activeDisplayIndex) {
      return null;
    }
    return display;
  }

  bool get canChangeHostDisplayScale =>
      _phase == SessionPhase.streaming &&
      _sessionHandle != null &&
      !_disposed &&
      !_cancelling &&
      !_viewOnly &&
      !_hostStatus.requiresSecureDesktopInput &&
      _requestedHostDisplayScale == null &&
      hostDisplayScale != null;

  HostTextFocus _textFocus = HostTextFocus.none;
  HostTextFocus get textFocus => _textFocus;
  bool _textFocusAnswered = false;
  Timer? _textFocusTimer;

  int _remoteCursorShape = 32512;
  int get remoteCursorShape => _remoteCursorShape;

  // A session created without audio cannot start playback until reconnect.
  bool _nativeAudioEnabled = false;
  bool get audioAvailable =>
      _settings.enableAudio && (_sessionHandle == null || _nativeAudioEnabled);
  bool get audioMuted => !audioAvailable || (profile.audioMuted ?? false);

  /// Playback level of the received audio on this device, 0..1.
  double get audioVolume => (profile.audioVolume ?? 1.0).clamp(0.0, 1.0);

  bool _virtualSpeaker = false;
  bool get virtualSpeaker => _virtualSpeaker;

  bool _micEnabled = false;
  int _micGeneration = 0;
  int _micGenerationAtConnect = 0;
  bool get micEnabled => _micEnabled;
  bool get canUseMic =>
      !_viewOnly &&
      !isExtendedDisplay &&
      !_cancelling &&
      _sessionHandle != null &&
      _hostStatus.micMode != HostMicMode.unavailable;

  bool _pointerCaptureActive = false;
  double _capturedMouseRemainderX = 0;
  double _capturedMouseRemainderY = 0;
  Offset _externalScrollRemainder = Offset.zero;
  final _pendingMouseClicks = <int, Timer>{};
  bool get pointerCaptureActive => _pointerCaptureActive;

  (int, int)? _lastMouseMode;

  bool get canChooseCursorSize =>
      !_pointerCaptureActive &&
      !_viewOnly &&
      !isExtendedDisplay &&
      !_hostStatus.requiresSecureDesktopInput;

  bool get showsControllerCursor =>
      canChooseCursorSize &&
      _settings.cursorSizeMode == CursorSizeMode.controller;

  final _connectedGamepads = <int>{};
  bool _viewOnly = false;
  bool get viewOnly => _viewOnly;

  /// A session requested or granted as view-only cannot be upgraded locally.
  bool _viewOnlyLocked = false;
  bool get viewOnlyLocked => _viewOnlyLocked;

  late int _orientationMode =
      profile.orientationMode ?? 2; // 0=system, 1=portrait, 2=landscape
  int get orientationMode => _orientationMode;
  int _streamOrientationMode = 0;
  bool _layoutEditorLandscape = false;
  bool _terminalVisible = false;
  bool _resumeKeyboard = false;
  bool _resumePointer = false;

  bool enterTerminal() {
    if (_terminalVisible || terminalLink == null || _disposed) return false;
    _terminalVisible = true;
    _resumeKeyboard = _physicalKeyboardActive;
    _resumePointer = _pointerCaptureActive;
    setPhysicalKeyboardActive(false);
    if (_resumePointer) unawaited(platformBridge.setPointerCapture(false));
    unawaited(platformBridge.setOrientationLock(1));
    return true;
  }

  void leaveTerminal() {
    if (!_terminalVisible) return;
    _terminalVisible = false;
    if (_disposed || _cancelling || _phase != SessionPhase.streaming) return;
    unawaited(_applyStreamOrientation(_streamOrientationMode));
    if (_resumeKeyboard) setPhysicalKeyboardActive(true);
    if (_resumePointer && !viewOnlyLocked && !_hostStatus.requiresSecureDesktopInput) {
      unawaited(platformBridge.setPointerCapture(true));
    }
  }


  AuxTransferProgressEvent? _lastTransferProgress;
  AuxTransferProgressEvent? get lastTransferProgress => _lastTransferProgress;

  String? _toastMessage;
  String? get toastMessage => _toastMessage;

  Pointer<Void>? _transportHandle;
  Pointer<Void>? _sessionHandle;
  late final inkBoard = InkBoard((bytes) {
    final handle = _sessionHandle;
    if (handle == null || _phase != SessionPhase.streaming) return false;
    return engine.sendAuxData(handle, bytes);
  });
  NativeKeyPair? _keyPair;

  CommunityRelayConnection? _videoCommunityRelay;
  Uint8List? _sessionRelayToken;
  bool _relayPreferred = false;
  bool _relaySwitchPending = false;
  // Relay-only sessions start without a P2P upgrade path; leaving the relay arms it.
  bool _directUpgradeOff = false;
  String? _upgradeStunHost;
  int _upgradeStunPort = 0;
  bool _leavingRelay = false;
  bool get leavingRelay => _leavingRelay;
  bool get relayToggleIsOn => _stats.transportRoute == 4;
  bool get relaySwitchPending => _relaySwitchPending;
  bool get isLanVideo => engine.getTransportRoute(_transportHandle) == 1;
  bool get videoRoutePinned => _recovery.routePinned || _settings.connectionMode != RemoteConnectionMode.auto;
  final _relayBound = <int>{};
  HttpsChannel? _relayWs;
  Timer? _relayPumpTimer;
  Timer? _relaySilenceTimer;
  Timer? _videoRouteTimer;
  bool get _isVideoOnRelay => engine.getTransportRoute(_transportHandle) == 4;
  String _videoRelayLocation = '';

  /// Which relay step failed last, surfaced in the error text for diagnostics.
  String _relayStage = '';
  String get videoRelayLocation => _videoRelayLocation;
  Timer? _eventPollTimer;
  Timer? _statsTimer;
  Timer? _mainlandP2pTimer;

  AuxTransferChannel? _auxChannel;
  PortMappingClient? _portMapping;
  bool _terminalEncryption = false;
  TerminalLink? get terminalLink => _phase == SessionPhase.streaming && _hasReceivedFirstFrame &&
      !_viewOnly && !_viewOnlyLocked && !_disposed && !_cancelling && !isExtendedDisplay &&
      (_terminalEncryption || _request?.lanPeer != null) ? _portMapping?.terminals : null;
  StreamSubscription<NativeInputEvent>? _nativeInputSub;
  final Map<Object, WinKeySpec> _pressedPhysicalKeys = {};
  final Map<WinKeySpec, Timer> _tapKeyReleases = {};
  bool _physicalKeyboardActive = false;
  bool _nativeKeyboardCaptureActive = false;
  bool get nativeKeyboardCaptureActive => _nativeKeyboardCaptureActive;
  StreamSubscription<(String, String)>? _sessionEndSub;
  StreamSubscription<String>? _relayBitrateSub;
  StreamSubscription<String>? _sessionEstablishedSub;
  int _clipboardGeneration = 0;
  Timer? _clipboardWatch;
  bool _checkingClipboard = false;
  int? _observedClipboardRevision;
  ClipboardTransferPhase _clipboardStatus = ClipboardTransferPhase.idle;
  Timer? _clipboardHintTimer;

  ClipboardTransferPhase get clipboardStatus =>
      _clipboardHintTimer == null ? ClipboardTransferPhase.idle : _clipboardStatus;

  void _setClipboardStatus(ClipboardTransferPhase phase) {
    if (_disposed || _cancelling) return;
    if (phase == ClipboardTransferPhase.disabled && _settings.sharedClipboardEnabled &&
        _auxChannel?.hostClipboardDenied == true) {
      phase = ClipboardTransferPhase.hostDenied;
    }
    if (_clipboardStatus == phase && _clipboardHintTimer != null) return;
    _clipboardHintTimer?.cancel();
    _clipboardStatus = phase;
    _clipboardHintTimer = phase == ClipboardTransferPhase.idle
        ? null
        : Timer(const Duration(seconds: 3), () {
            _clipboardHintTimer = null;
            if (!_disposed && !_cancelling) notifyListeners();
          });
    notifyListeners();
  }

  StreamSubscription<List<String>>? _auxFilesSub;
  StreamSubscription<Uint8List>? _auxWallpaperSub;
  StreamSubscription<AuxTransferProgressEvent>? _auxProgressSub;

  bool _disposed = false;
  bool _cancelling = false;
  bool _hasReceivedFirstFrame = false;
  bool get hasReceivedFirstFrame => _hasReceivedFirstFrame;

  // `bridge_ready` reached means the host already holds a session handle for
  // us, so a failure must be reported with session_end(failed:true) or the host
  // keeps the slot reserved and rejects the retry with HOST_BUSY.
  bool _requestSubmitted = false;
  bool _signalingEndSent = false;
  Future<void>? _cleanupFuture;
  bool _sessionConfirmed = false;
  bool _sessionEstablished = false;
  bool _reliableAuxTransport = false;
  int _relayAttempts = 0;

  // Every connect() run gets a generation. Stale runs may finish their awaits
  // but must never mutate session state or tear down a newer session.
  int _connectEpoch = 0;

  // Native transport addresses referenced by in-flight Isolate.run FFI calls.
  // Cleanup defers destroyTransport for these addresses so a cancel cannot free
  // a transport while connectPeerP2P/authenticateClient is still using it.
  final Set<int> _nativeOpsInFlight = <int>{};
  final Map<int, Pointer<Void>> _deferredTransportDestroy =
      <int, Pointer<Void>>{};

  bool _isStale(int epoch) =>
      _disposed || epoch != _connectEpoch || _cancelling;

  Future<T> _runTransportOp<T>(
    int transportAddr,
    FutureOr<T> Function() op,
  ) async {
    _nativeOpsInFlight.add(transportAddr);
    try {
      return await _transportOpRunner<T>(transportAddr, op);
    } finally {
      _nativeOpsInFlight.remove(transportAddr);
      final deferred = _deferredTransportDestroy.remove(transportAddr);
      if (deferred != null) {
        engine.destroyTransport(deferred);
      }
    }
  }

  void clearToast() {
    if (_toastMessage != null) {
      _toastMessage = null;
      notifyListeners();
    }
  }

  void showToast(String message) => _emitToast(message);

  void _emitToast(String msg) {
    _toastMessage = msg;
    notifyListeners();
  }

  void showQuickLaunchProgress(String title, String stage, {bool failed = false}) {
    if (_disposed) return;
    _hostName = title;
    _errorMessage = failed ? stage : null;
    _setPhase(failed ? SessionPhase.failed : SessionPhase.idle, stage);
  }

  void _setPhase(SessionPhase next, String label) {
    if (_disposed) return;
    if (next != SessionPhase.streaming) _cancelDisplaySwitch();
    if (next != SessionPhase.connectingRelay) _stopRelayCountdown();
    _phase = next;
    _sessionDebugLog?.record('phase', {'phase': next.name});
    _statusText = label;
    notifyListeners();
  }

  Future<void> connect(SessionConnectRequest req, {required String ltoken}) {
    _quickRetryUsed = false;
    _recovery.reset();
    _resumeAttempts = 0;
    _resumeMappings = const [];
    if (Platform.isAndroid || isHarmonyOS) {
      _defaultNetwork ??= platformBridge.defaultNetworkChanges.listen((_) {
        if (_disposed || _phase == SessionPhase.idle ||
            _phase == SessionPhase.ended || _phase == SessionPhase.failed) {
          return;
        }
        _recovery.signalChange();
        _networkChanged();
      }, onError: (Object _) {});
    }
    return _connect(req, ltoken: ltoken, captchaRetried: false, authRetried: false);
  }

  Future<void> _connect(
    SessionConnectRequest req, {
    required String ltoken,
    required bool captchaRetried,
    bool authRetried = false,
    bool afterCleanup = false,
  }) async {
    final generation = _recovery.generation;
    if ((!afterCleanup && _phase != SessionPhase.idle) ||
        _transportHandle != null ||
        _sessionHandle != null ||
        _relayWs != null ||
        _textureId != null) {
      await disconnect(notifySignaling: false, resetState: false);
    }

    if (_disposed || generation != _recovery.generation) return;
    final epoch = ++_connectEpoch;
    _attemptNetwork = _recovery.revision;
    _recovery.watch(_networkChanged);
    final clipboardSource = _loadClipboardSource();
    final connectionMode = switch (_recovery.routeSelection) {
      SessionRouteSelection.relay => RemoteConnectionMode.relayOnly,
      SessionRouteSelection.direct when _settings.connectionMode != RemoteConnectionMode.directOnly =>
        RemoteConnectionMode.punchOnly,
      _ => _settings.connectionMode,
    };
    final automaticVideoRecovery =
        engine.supportsDirectRecovery && connectionMode == RemoteConnectionMode.auto;
    if (_settings.sessionDebugLogging) {
      _sessionDebugLog = SessionDebugLog()
        ..record('session_started', {
          'schema': 1,
          'feedbackOwner': feedbackUserId == null ? null : feedbackOwner(feedbackUserId!),
          'platform': Platform.operatingSystem,
          'connectionMode': connectionMode.name,
          'automaticRelayFallback': _settings.automaticRelayFallback,
          'directRecoverySupported': engine.supportsDirectRecovery,
          'requestedWidth': _settings.desiredWidth,
          'requestedHeight': _settings.desiredHeight,
          'requestedFps': _settings.desiredFps,
          'requestedBitrateKbps': _settings.streamBitrateKbps,
          'codecPreference': _settings.codecPref.name,
          'extendedDisplay': req.extendedDisplay,
          'hdrRequested': !usesAndroidVideoPolicy && _settings.enableHdr,
          'yuv444Requested': _settings.enableYuv444,
        });
    }
    var relayOnly = connectionMode == RemoteConnectionMode.relayOnly;
    var punchEnabled = connectionMode != RemoteConnectionMode.directOnly;
    final relayFallbackAllowed = relayOnly ||
        (connectionMode == RemoteConnectionMode.auto && !_recovery.recoveringLan &&
            (!_recovery.active || _settings.automaticRelayFallback));
    _cancelling = false;
    _request = req;
    _hostName = req.targetDeviceName;
    _viewOnlyLocked = req.viewOnly;
    _viewOnly = req.viewOnly ||
        (req.extendedDisplay && _settings.extendedDisplayViewOnly);
    _extWidth = 0;
    _extHeight = 0;
    _extRefreshHz = 0;
    _extPortrait = false;
    _errorMessage = null;
    _pendingCaptcha = null;
    _hasReceivedFirstFrame = false;
    _stats = const SessionStatsSnapshot();
    _osdStats = const SessionStatsSnapshot();
    _osdAverager.reset();
    _connectedAt = null;
    _peerEndpoint = '';
    _localIp = '';
    _localCandidates = const [];
    _profileRestored = false;
    _micGenerationAtConnect = _micGeneration;
    _hostStatus = const HostSessionStatusDto();
    _clearSuperScreenRequest();
    _pinAutofill?.stop();
    _pinAutofill = null;
    _shownWindowsFpsLimit = null;
    _hostDisplayScale = null;
    _clearPendingHostDisplayScale();
    _extendedDisplaySpec = null;
    _lastVideoParams = null;
    _requestSubmitted = false;
    _signalingEndSent = false;
    _sessionConfirmed = false;
    _sessionEstablished = false;
    _reliableAuxTransport = false;
    _relayAttempts = 0;
    _relayStage = '';

    bool aborted() => _isStale(epoch);

    if (!engine.isAvailable) {
      _fail(OsmiumI18n.current.failedToLoadTheNativeEngineLibraryOnlyAndroidDev);
      return;
    }

    if (req.lanPeer case final peer?) {
      await _connectLan(epoch, req, peer, clipboardSource);
      return;
    }

    _setPhase(SessionPhase.requesting, _recovery.active
        ? OsmiumI18n.current.reconnectingNetwork : OsmiumI18n.current.contactingTheHost);
    final signalLog = _sessionDebugLog;
    final signalClock = Stopwatch()..start();
    final ready = await signaling.ensureConnectedAndResponsive(
      foreground: true,
      trace: signalLog == null ? null : (stage, data) =>
          signalLog.record('signaling_check', {'stage': stage, ...data}),
    );
    if (aborted()) return;
    final connected = ready && signaling.canRequestRelay;
    signalLog?.record('signaling_result', {
      'ready': connected,
      'waitMs': signalClock.elapsedMilliseconds,
      'networkChanged': _attemptNetwork != _recovery.revision,
    });
    if (!connected) {
      final error = signaling.registrationError;
      if (error != null && (!_recovery.resumingStream || signaling.registrationStopped)) {
        _fail(error < 0 ? OsmiumI18n.current.signalingIsnTAvailableTryAgainShortly :
            formatConnectReject(ConnectRejectEvent(sessionId: '', code: '$error', reason: '')));
        return;
      }
      if (!_retryNetwork(waitForSignaling: true)) {
        _fail(OsmiumI18n.current.notConnectedToSignalingCheckYourNetworkAndTryAga);
      }
      return;
    }

    if (_recovery.active && ltoken.isEmpty && recoveryToken != null) {
      final current = await recoveryToken!();
      if (aborted()) return;
      if (current == null) {
        _fail(_accountRequiredText);
        return;
      }
      ltoken = current;
    }

    if (ltoken.trim().isEmpty) {
      if (!authRetried && refreshAuthToken != null) {
        await _retryAfterAuthRefresh(req, captchaRetried, epoch);
        return;
      }
      _fail(_accountRequiredText);
      return;
    }

    final window = signaling.reconnectWindow;
    final target = DeviceIdentity.normalizeDeviceId(req.targetDeviceId);
    Future<bool> waitForRequestWindow() async {
      final waiting = Stopwatch()..start();
      while (!aborted()) {
        final remaining = window.remainingMs;
        if (remaining <= 0) break;
        final blocked = remaining + waiting.elapsedMilliseconds >
            ReconnectWindow.maxAutomaticWaitMs;
        signalLog?.record('connect_cooldown', {
          'remainingMs': remaining, 'sinceEndMs': window.sinceEnd(target),
          'waiting': !blocked,
        });
        if (blocked) {
          _fail(OsmiumI18n.current.tooManyAttemptsWait((remaining / 1000).ceil()));
          return false;
        }
        await Future<void>.delayed(Duration(milliseconds: remaining));
      }
      if (aborted()) return false;
      if (!signaling.canRequestRelay) {
        if (!_retryNetwork(waitForSignaling: true)) {
          _fail(OsmiumI18n.current.signalingDisconnectedPleaseTryAgain);
        }
        return false;
      }
      return true;
    }

    // A session_end acknowledgement and its cooldown may arrive after the
    // previous session UI has already closed. Avoid opening stale mappings.
    if (!req.extendedDisplay && window.remainingMs > 0 && !await waitForRequestWindow()) return;

    unawaited(_keepAwake(true).catchError((_) {}));
    unawaited(platformBridge.setImmersiveMode(true));

    // Generate 16-byte session token & uppercase hex sessionId (matches Osmium C# Convert.ToHexString)
    final rng = Random.secure();
    final sessionToken = Uint8List.fromList(
      List<int>.generate(16, (_) => rng.nextInt(256)),
    );
    final sid = sessionToken
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    _sessionId = sid;

    if (_recovery.active) _setPhase(SessionPhase.requesting, OsmiumI18n.current.contactingTheHost);

    // Step 1: Generate ephemeral ECDH P-256 keypair
    _keyPair = engine.generateKeyPair();
    if (_keyPair == null) {
      _fail(OsmiumI18n.current.keyGenerationFailed);
      return;
    }

    // Set up signaling listeners scoped to this run's sessionId.
    final debugLog = _sessionDebugLog;
    final clock = debugLog == null ? null : (Stopwatch()..start());
    int? requestAt, authAt, verifiedAt;
    int? since(int? mark) => mark == null ? null : clock!.elapsedMilliseconds - mark;
    final challengeComp = Completer<ConnectChallengeEvent>();
    final bridgeComp = Completer<BridgeReadyEvent>();
    var authVerified = false;
    final relayFallbackComp = Completer<RelayFallbackEvent>();
    Stopwatch? bridgeClock;
    var relayReady = false;
    var relayRequested = false;
    final rejectComp = Completer<ConnectRejectEvent>();
    final wsLostComp = Completer<void>();
    _sessionEndSub = signaling.sessionEndedStream.listen((event) {
      if (event.$1 != sid || aborted()) return;
      final route = engine.getTransportRoute(_transportHandle);
      if (event.$2 == SignalingClient.peerOfflineReason) {
        if (_phase == SessionPhase.streaming && route >= 1 && route <= 3) return;
        if (_recovery.active || _phase == SessionPhase.streaming || _attemptNetwork != _recovery.revision) {
          _signalingEndSent = true;
          _fail(OsmiumI18n.current.theTargetDeviceIsOffline, transient: true);
          if (!wsLostComp.isCompleted) wsLostComp.complete();
          return;
        }
      }
      _handleRemoteEnded(event.$2, fromSignaling: true);
      if (!wsLostComp.isCompleted) wsLostComp.complete();
    });

    final subs = <StreamSubscription<dynamic>>[
      signaling.stateStream.listen((s) {
        if (s != SignalingConnectionState.connected && !wsLostComp.isCompleted) {
          wsLostComp.complete();
        }
      }),
      signaling.challengeStream.listen((e) {
        if (e.sessionId == sid && !challengeComp.isCompleted) {
          debugLog?.record('connect_challenge', {
            'requestToChallengeMs': since(requestAt),
            'relayOnly': e.relayOnly,
          });
          challengeComp.complete(e);
        }
      }),
      signaling.authVerifiedStream.listen((id) {
        if (id != sid || authVerified || aborted()) return;
        authVerified = true;
        verifiedAt = clock?.elapsedMilliseconds;
        debugLog?.record('connect_auth_verified', {'authToVerifiedMs': since(authAt)});
      }),
      signaling.bridgeReadyStream.listen((e) {
        if (e.sessionId == sid && !bridgeComp.isCompleted) {
          debugLog?.record('bridge_ready', {
            'authToBridgeMs': since(authAt),
            if (verifiedAt != null) 'verifiedToBridgeMs': since(verifiedAt),
            'punchDelayMs': e.punchDelayMs,
            'p2pQualityHint': e.p2pQualityHint,
            'samePublicNetwork': e.samePublicNetwork,
            'peerPublicIpv6': e.candidatesJson.contains('"pub6-optin"'),
          });
          bridgeComp.complete(e);
          if (_sessionDebugLog != null) bridgeClock = Stopwatch()..start();
        }
      }),
      signaling.relayFallbackStream.listen((e) {
        if (e.sessionId == sid &&
            e.channel == 'video' &&
            !e.replacement &&
            !relayFallbackComp.isCompleted) {
          relayReady = hasRelayAdmission(e, e.relayToken) && _hasVideoRelayEndpoint(e);
          relayFallbackComp.complete(e);
        }
      }),
      signaling.rejectStream.listen((e) {
        if (e.sessionId == sid && !rejectComp.isCompleted) {
          rejectComp.complete(e);
        }
      }),
    ];

    AccountChallengeInfo? captchaToSolve;
    bool authRetryNeeded = false;
    int? quickRetryMs;

    void recoverSignaling() {
      if (aborted()) return;
      debugLog?.record('signaling_lost', {'phase': _phase.name});
      final disconnected = !signaling.canRequestRelay;
      signaling.ensureAlive(forceProbe: !disconnected);
      if (!_retryNetwork(waitForSignaling: disconnected)) {
        _fail(OsmiumI18n.current.signalingDisconnectedPleaseTryAgain);
      }
    }

    Future<T?> awaitOrReject<T>(
      Future<T> targetFuture,
      Duration timeout, {
      bool allowCaptchaRetry = false,
      bool allowAuthRetry = false,
      String? ipv6Candidates,
    }) async {
      // The cached connection may have died between the readiness check and
      // the actual request. Validate it before the 18–20 s response deadline.
      final watchdog = Timer(const Duration(milliseconds: 1200), () {
        if (aborted() || wsLostComp.isCompleted) return;
        debugLog?.record('signaling_response_probe', {
          'phase': _phase.name, 'authVerified': authVerified,
        });
        signaling.ensureAlive(forceProbe: true);
        if (ipv6Candidates != null && authVerified && !bridgeComp.isCompleted &&
            signaling.canRequestRelay) {
          signaling.sendBridgeCandidates(sessionId: sid, candidatesJson: ipv6Candidates);
          debugLog?.record('bridge_candidates_refresh');
        }
      });
      final result = await Future.any<Object?>([
        targetFuture,
        rejectComp.future,
        wsLostComp.future.then((_) => const _SignalingLostSentinel()),
      ]).timeout(timeout, onTimeout: () => const _TimeoutSentinel()).whenComplete(watchdog.cancel);
      if (aborted()) return null;
      if (result is _SignalingLostSentinel) {
        recoverSignaling();
        return null;
      }
      if (result is ConnectRejectEvent) {
        final numericCode = int.tryParse(result.code.trim());
        final safeCode = ReconnectWindow.diagnosticCode(result.code);
        final retryMs = window.retryDelay(
          target: target,
          code: safeCode,
          alreadyRetried: _quickRetryUsed,
          beforeChallenge: allowAuthRetry && !challengeComp.isCompleted && !authVerified,
          extendedDisplay: req.extendedDisplay,
          recovering: _recovery.active,
        );
        debugLog?.record('connect_rejected', {
          'code': safeCode, 'phase': _phase.name, 'requestMs': since(requestAt),
          'sinceEndMs': window.sinceEnd(target), 'cooldownMs': result.cooldownMs,
          'remainingMs': window.remainingMs, 'quickRetryMs': retryMs,
          'protocol': signaling.httpProtocol,
        });
        if (retryMs != null) {
          _quickRetryUsed = true;
          _requestSubmitted = false;
          quickRetryMs = retryMs;
          return null;
        }
        if (allowAuthRetry &&
            !authRetried &&
            refreshAuthToken != null &&
            numericCode == OsmiumErrorCode.accountAuthRequired) {
          authRetryNeeded = true;
          return null;
        }
        final challenge = result.challenge;
        if (allowCaptchaRetry &&
            !captchaRetried &&
            challenge != null &&
            solveCaptcha != null &&
            numericCode == OsmiumErrorCode.captchaRequired) {
          captchaToSolve = challenge;
          return null;
        }
        if (_recovery.active &&
            (numericCode == OsmiumErrorCode.connectCooldown ||
                numericCode == OsmiumErrorCode.deviceOffline ||
                result.code.trim().toUpperCase() == 'HOST_BUSY') &&
            _retryNetwork(cooldownMs: result.cooldownMs)) {
          return null;
        }
        _pendingCaptcha = challenge;
        _fail(formatConnectReject(result));
        return null;
      }
      if (result is _TimeoutSentinel) {
        _fail(OsmiumI18n.current.connectionTimedOutMakeSureTheTargetDeviceIsOnlin, transient: true);
        return null;
      }
      return result as T;
    }

    Timer? bridgeRetry;
    Future<(int, String)?>? preTransportFuture;
    Future<NativeSurfaceInfo?>? preSurfaceFuture;
    try {
      final engineFactory = _isolateEngineFactory;
      final enableIpv6Direct = _settings.enableIpv6Direct;
      engine.setNatPunchConservative(_settings.conservativeNatPunch);
      final probePublic = punchEnabled && !relayOnly;
      final preStunHost = probePublic ? signaling.advertisedStunHost : null;
      final preStunPort = probePublic ? signaling.advertisedStunPort : 0;
      _attemptNetwork = _recovery.revision;
      final probeAt = clock?.elapsedMilliseconds;
      preTransportFuture = _engineOpRunner<(int, String)?>(
        !punchEnabled && !relayOnly
            ? _createTransportOp(engineFactory, null, 0, enableIpv6Direct, interfaceOnly: true)
            : _createTransportOp(engineFactory, preStunHost, preStunPort, enableIpv6Direct),
      );
      preTransportFuture.ignore();
      if (debugLog != null) {
        preTransportFuture.then((result) {
          if (aborted()) return;
          debugLog.record('candidate_probe_complete', {
            'probeMs': since(probeAt),
            'success': result != null,
          });
        }).ignore();
      }

      // Ordinary remote control does not send local display metrics in
      // connect_request. Fetch them concurrently with the host challenge.
      final displayFuture = resolveNativeExtendedDisplaySpec(platformBridge);
      displayFuture.ignore();
      ResolvedExtendedDisplaySpec? extSpec;
      if (req.extendedDisplay) {
        final display = await displayFuture;
        if (aborted()) return;
        _controllerDisplay = display;
        final metrics = await platformBridge.getDisplayMetrics();
        if (aborted()) return;
        final orientation = req.extendedDisplayPortrait
            ? ExtendedDisplayOrientation.portrait
            : _settings.extendedDisplayOrientation;
        var resolved = resolveExtendedDisplaySpec(
          metrics: metrics,
          scalePreset: _settings.extendedDisplayScalePreset,
          orientation: orientation,
          maxFps: _settings.extendedDisplayMaxFps,
        );
        if (req.extendedDisplayWidth > 0 ||
            req.extendedDisplayHeight > 0 ||
            req.extendedDisplayRefreshRate > 0 ||
            req.extendedDisplayPhysicalWidthMm > 0 ||
            req.extendedDisplayPhysicalHeightMm > 0) {
          final width = (req.extendedDisplayWidth > 0
                  ? req.extendedDisplayWidth
                  : resolved.width)
              .clamp(320, OsmiumConstants.maxStreamWidth)
              .toInt() &
              ~1;
          final height = (req.extendedDisplayHeight > 0
                  ? req.extendedDisplayHeight
                  : resolved.height)
              .clamp(320, OsmiumConstants.maxStreamHeight)
              .toInt() &
              ~1;
          final refreshHz = (req.extendedDisplayRefreshRate > 0
                  ? req.extendedDisplayRefreshRate
                  : resolved.refreshRate)
              .clamp(30, OsmiumConstants.maxStreamFps)
              .toInt();
          final physicalWidthMm = (req.extendedDisplayPhysicalWidthMm > 0
                  ? req.extendedDisplayPhysicalWidthMm
                  : resolved.physicalWidthMm)
              .clamp(0, 1500)
              .toInt();
          final physicalHeightMm = (req.extendedDisplayPhysicalHeightMm > 0
                  ? req.extendedDisplayPhysicalHeightMm
                  : resolved.physicalHeightMm)
              .clamp(0, 1000)
              .toInt();
          resolved = ResolvedExtendedDisplaySpec(
            width: width,
            height: height,
            refreshRate: refreshHz,
            physicalWidthMm: physicalWidthMm,
            physicalHeightMm: physicalHeightMm,
            isPortrait: height > width,
          );
        }
        extSpec = resolved;
      }
      final extWidth = extSpec?.width ?? 0;
      final extHeight = extSpec?.height ?? 0;
      final extRefreshHz = extSpec?.refreshRate ?? 0;
      _extWidth = extWidth;
      _extHeight = extHeight;
      _extRefreshHz = extRefreshHz;
      _extPortrait = extSpec?.isPortrait ?? false;
      if (req.extendedDisplay) {
        _extendedDisplaySpec = (
          width: extWidth,
          height: extHeight,
          refreshRate: extRefreshHz,
        );
      }
      if (!req.extendedDisplay && window.remainingMs > 0 && !await waitForRequestWindow()) return;
      if (aborted()) return;
      final encrypted = signaling.encryptionRequired || _settings.enableEncryption;
      _terminalEncryption = encrypted;
      requestAt = clock?.elapsedMilliseconds;
      final reqSent = signaling.sendConnectRequest(
        sessionId: sid,
        targetDeviceId: req.targetDeviceId,
        clientPublicKeyBase64: _keyPair!.publicKeyBase64,
        enableEncryption: encrypted,
        ltoken: ltoken,
        sameAccountConnect: req.sameAccount || req.extendedDisplay,
        viewOnly: req.viewOnly,
        relayOnly: relayOnly,
        fastP2pRecovery: automaticVideoRecovery && _settings.automaticRelayFallback && !relayOnly && relayFallbackAllowed,
        extendedDisplay: req.extendedDisplay,
        extendedDisplaySpec: extSpec?.toSignalingSpec(
          inviteId: _recovery.active ? '' : req.extendedDisplayInviteId,
        ),
      );
      _requestSubmitted = reqSent;
      debugLog?.record('connect_request', {
        'queued': reqSent, 'relayOnly': relayOnly,
        'sinceEndMs': window.sinceEnd(target), 'quickRetry': _quickRetryUsed,
      });
      if (!reqSent) {
        recoverSignaling();
        return;
      }

      final challenge = await awaitOrReject(
        challengeComp.future,
        const Duration(seconds: 20),
        allowCaptchaRetry: true,
        allowAuthRetry: true,
      );
      if (aborted()) return;
      if (authRetryNeeded) {
        await _retryAfterAuthRefresh(req, captchaRetried, epoch);
        return;
      }
      final captcha = captchaToSolve;
      if (captcha != null) {
        await _retryAfterCaptcha(req, ltoken, captcha, authRetried, epoch);
        return;
      }
      if (challenge == null) return;
      if (!req.extendedDisplay) {
        final display = await displayFuture;
        if (aborted()) return;
        _controllerDisplay = display;
      }
      final effectiveSettings = _resolveVideoSettings();
      if (challenge.viewOnly && !_viewOnlyLocked) {
        _viewOnly = _viewOnlyLocked = true;
        _emitToast(OsmiumI18n.current.hostInputNotAllowed);
      }
      if (challenge.hostName.isNotEmpty) {
        _hostName = challenge.hostName;
      }

      // A host that asks for the relay cannot be reached directly. Honour the
      // request as older builds did, otherwise the client advertises punch
      // candidates the host will never use and the session strands on a direct
      // attempt before it ever asks for a relay route.
      if (challenge.relayOnly && !relayFallbackAllowed) {
        _fail(OsmiumI18n.current.connectionLost);
        return;
      }
      if (challenge.relayOnly) {
        relayOnly = true;
        punchEnabled = false;
      }

      // Windows rejects any host/controller encryption mismatch before ECDH.
      if (challenge.enableEncryption != encrypted) {
        _fail(OsmiumI18n.current.encryptionMismatchTheHostAndControllerMustBothEn);
        return;
      }

      // Step 4: Derive ECDH + HKDF-SHA256 AES key & HMAC auth tag
      _setPhase(SessionPhase.authenticating, OsmiumI18n.current.verifyingTheSecurityKey);
      final peerPubBytes = base64Decode(challenge.hostPublicKeyBase64);
      final store = lockPinStore;
      if (store != null && store.current && encrypted && req.sameAccount &&
          req.targetDeviceId.isNotEmpty && store.deviceId == req.targetDeviceId &&
          !req.extendedDisplay && !_viewOnly &&
          (challenge.sameAccountAuthSecret?.isNotEmpty ?? false) &&
          engine.supportsLockPin) {
        _pinAutofill = LockPinAutofill(
          store,
          () => canConfigureLockPin && isSessionForeground?.call() == true,
          () => sendSystemAction(8),
          (readyAt, pin) => _hostStatus.lockPinReadyAt == readyAt &&
              _hostStatus.screenLocked && _hostStatus.secureDesktopActive &&
              engine.sendLockPin(_sessionHandle, readyAt, pin),
          _emitToast,
        );
      }
      final nonceBytes = base64Decode(challenge.hostChallengeNonceBase64);
      final effectiveCode =
          (req.sameAccount &&
              (challenge.sameAccountAuthSecret?.isNotEmpty ?? false))
          ? challenge.sameAccountAuthSecret!
          : DeviceIdentity.normalizeAccessCode(req.accessCode);
      if (effectiveCode.trim().isEmpty) {
        _fail(OsmiumI18n.current.invalidAccessCode);
        return;
      }

      final material = engine.deriveSessionMaterial(
        keyHandle: _keyPair!.handle,
        peerPubSpkiDer: peerPubBytes,
        sessionToken16: sessionToken,
        challengeNonce: nonceBytes,
        accessCode: effectiveCode,
      );
      engine.destroyKeyPair(_keyPair!.handle);
      _keyPair = null;

      if (material == null) {
        _fail(OsmiumI18n.current.keyNegotiationFailed);
        return;
      }

      // Step 5: Claim speculatively pre-gathered UDP transport & STUN candidates, then piggyback
      // directly inside connect_auth for a 2-RTT handshake (zero extra version/bridge RTTs).
      _setPhase(SessionPhase.negotiatingTransport, OsmiumI18n.current.probingForADirectConnection);
      final stunHost = challenge.stunHost.isNotEmpty
          ? challenge.stunHost
          : signaling.advertisedStunHost;
      final stunPort = challenge.stunPort > 0
          ? challenge.stunPort
          : signaling.advertisedStunPort;

      Future<(int, String)?> claimProbe(Future<(int, String)?> probe) async {
        try {
          final res = !punchEnabled
              ? await probe
              : await probe.timeout(const Duration(milliseconds: 3500));
          if (res != null) return res;
        } on TimeoutException {
          unawaited(
            probe.then((result) {
              if (result != null) {
                engine.destroyTransport(Pointer<Void>.fromAddress(result.$1));
              }
            }),
          );
        }
        if (aborted()) return null;
        if (!relayOnly) {
          final local = await _engineOpRunner<(int, String)?>(
            _createTransportOp(engineFactory, null, 0, enableIpv6Direct, interfaceOnly: true),
          );
          if (local != null) return local;
        }
        return _engineOpRunner<(int, String)?>(
          _createTransportOp(engineFactory, null, 0, enableIpv6Direct),
        );
      }

      final waitAt = clock?.elapsedMilliseconds;
      var reprobed = false;
      var transportRes = await claimProbe(preTransportFuture);
      preTransportFuture = null;

      if (punchEnabled &&
          !relayOnly &&
          !aborted() &&
          transportRes != null &&
          !transportRes.$2.contains('"srflx"') &&
          (stunHost.toLowerCase() != preStunHost?.toLowerCase() ||
              stunPort != preStunPort)) {
        reprobed = true;
        engine.destroyTransport(Pointer<Void>.fromAddress(transportRes.$1));
        transportRes = await claimProbe(
          _engineOpRunner<(int, String)?>(
            _createTransportOp(engineFactory, stunHost, stunPort, enableIpv6Direct),
          ),
        );
      }

      if (transportRes == null) {
        if (!aborted()) _fail(OsmiumI18n.current.failedToInitializeTheTransport, transient: true);
        return;
      }
      final transportPtr = Pointer<Void>.fromAddress(transportRes.$1);
      if (aborted()) {
        engine.destroyTransport(transportPtr);
        return;
      }
      _transportHandle = transportPtr;
      final transportAddr = transportPtr.address;
      final localCandidatesJson = transportRes.$2;
      try {
        final decoded = jsonDecode(localCandidatesJson);
        if (decoded is List) {
          _localCandidates = decoded
              .whereType<Map>()
              .map((entry) => Map<String, dynamic>.from(entry))
              .toList(growable: false);
        }
      } catch (_) {}

      final advertisedCandidatesJson = relayOnly
          ? '[]'
          : (punchEnabled
                ? localCandidatesJson
                : _stripPunchCandidates(localCandidatesJson));
      debugLog?.record('candidates_ready', {
        'waitMs': since(waitAt),
        'reprobed': reprobed,
        'localPublicIpv6': advertisedCandidatesJson.contains('"pub6-optin"'),
        'localSrflx': advertisedCandidatesJson.contains('"srflx"'),
      });
      authAt = clock?.elapsedMilliseconds;
      final authSent = signaling.sendConnectAuth(
        sessionId: sid,
        targetDeviceId: req.targetDeviceId,
        authTagBase64: challenge.boundAuth
            ? base64Encode(material.bindSignalingAuthTag())
            : material.authTagBase64,
        candidatesJson: advertisedCandidatesJson,
      );
      debugLog?.record('connect_auth', {'queued': authSent});
      if (!authSent) {
        recoverSignaling();
        return;
      }

      bridgeRetry = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!aborted() && !bridgeComp.isCompleted) {
          signaling.sendBridgeCandidates(
            sessionId: sid,
            candidatesJson: advertisedCandidatesJson,
          );
        }
      });
      final bridge = await awaitOrReject(
        bridgeComp.future,
        const Duration(seconds: 18),
        ipv6Candidates: enableIpv6Direct && advertisedCandidatesJson.contains('"pub6-optin"')
            ? advertisedCandidatesJson : null,
      );
      bridgeRetry.cancel();
      bridgeRetry = null;
      if (bridge == null || aborted()) return;

      final qualityHint = bridge.p2pQualityHint ?? MainlandP2pMonitor.unclassified;
      if (automaticVideoRecovery && !relayOnly) {
        engine.mainlandP2pMonitor?.configure(transportPtr, qualityHint);
      }
      engine.setTransportPunchHint(
        transport: transportPtr,
        punchDelayMs: bridge.punchDelayMs,
        samePublicNetwork: bridge.samePublicNetwork,
      );
      var peerCandidates = bridge.candidatesJson.trim();
      if (!punchEnabled) {
        peerCandidates = _stripPunchCandidates(peerCandidates).trim();
      }
      final localCandidates = advertisedCandidatesJson.trim();
      final skipDirectVideo = relayOnly ||
          localCandidates.isEmpty || localCandidates == '[]' ||
          peerCandidates.isEmpty || peerCandidates == '[]';
      const maxDirectAttempts = 2;
      Future<bool> tryDirectVideo() async {
        final punchLog = _sessionDebugLog;
        final automatic = connectionMode == RemoteConnectionMode.auto && relayFallbackAllowed;
        final checkSilentRetry = automatic && _settings.automaticRelayFallback &&
            !bridge.samePublicNetwork && enableIpv6Direct &&
            localCandidates.contains('"pub6-optin"') && peerCandidates.contains('"pub6-optin"');
        var timeoutMs = directAttemptMs;
        for (var attempt = 1;
            !skipDirectVideo && attempt <= maxDirectAttempts;
            attempt++) {
          if (aborted()) return false;
          if (relayFallbackAllowed && relayReady) break;
          _setPhase(
            SessionPhase.negotiatingTransport,
            attempt == 1
                ? OsmiumI18n.current.establishingADirectConnection
                : OsmiumI18n.current.directRetry(attempt, maxDirectAttempts),
          );
          if (aborted()) return false;
          if (attempt > 1) {
            signaling.sendBridgeCandidates(
              sessionId: sid,
              candidatesJson: advertisedCandidatesJson,
            );
          }
          punchLog?.record('direct_dispatch', {
            'attempt': attempt,
            'bridgeToDispatchMs': bridgeClock?.elapsedMilliseconds,
            'requestedMs': timeoutMs,
          });
          final elapsed = Stopwatch()..start();
          final p2p = await _runTransportOp(
            transportAddr,
            _connectPeerOp(
              engineFactory,
              transportAddr,
              sessionToken,
              peerCandidates,
              timeoutMs,
              punchLog == null ? null : elapsed,
              inspectTimeout: attempt == 1 && checkSilentRetry,
            ),
          );
          if (aborted()) return false;
          final attemptMs = elapsed.elapsedMilliseconds;
          punchLog?.record('direct_attempt', {
            'attempt': attempt,
            'attemptMs': attemptMs,
            'connected': p2p.connected,
            'route': p2p.route,
            'relayReady': relayReady,
            ...?p2p.timing,
          });
          if (p2p.connected) {
            if (p2p.endpoint.isNotEmpty) _peerEndpoint = p2p.endpoint;
            return true;
          }
          if (attemptMs < 200 ||
              attempt == maxDirectAttempts || (relayFallbackAllowed && relayReady)) {
            break;
          }
          final firstPunch = checkSilentRetry
              ? (p2p.timing?['native'] as Map<String, int>?)
              : null;
          if (!relayFallbackComp.isCompleted && preferRelayBeforeRetry(
            automatic: automatic,
            samePublicNetwork: bridge.samePublicNetwork,
            localCandidates: localCandidates,
            peerCandidates: peerCandidates,
            firstPunch: firstPunch,
          )) {
            relayRequested = signaling.sendRelayFallback(sessionId: sid);
            if (!relayRequested) continue;
            _setPhase(SessionPhase.connectingRelay, OsmiumI18n.current.connectingToTheCloudRelay);
            timeoutMs = await remainingDirectRetryMs(
              relayFallbackComp.future.then((_) => relayReady),
            );
            if (aborted()) return false;
            _sessionDebugLog?.record('early_relay', {
              'retryMs': timeoutMs,
              'silentRepeat': firstPunch?['silentRepeat'] == 1,
            });
            if (timeoutMs == 0) break;
          }
        }

        return false;
      }

      engine.configureTransportCrypto(
        transport: _transportHandle!,
        aesKey32: material.aesKey32,
        enabled: challenge.enableEncryption,
      );


      bool relayTimedOut = false;
      String text(String zh, String en) =>
          OsmiumI18n.languageCode.startsWith('zh') ? zh : en;
      String failedDirectPath() => isLanVideo || connectionMode == RemoteConnectionMode.directOnly
            ? text('直连失败', 'Direct connection failed')
            : connectionMode == RemoteConnectionMode.punchOnly
            ? text('P2P 打洞失败', 'P2P hole punching failed')
            : text('直连/P2P 尝试失败', 'Direct/P2P connection failed');
      String connectionFailure() {
        if (isLanVideo) return failedDirectPath();
        final relayFailure = relayTimedOut ? text('云端中继连接超时', 'Cloud relay connection timed out') : text('云端中继连接失败', 'Cloud relay connection failed');
        final directFailure = failedDirectPath();
        return skipDirectVideo ? relayFailure : text('连接失败（$directFailure，$relayFailure）', 'Connection failed ($directFailure, $relayFailure)');
      }

      bool fastP2pAuth() => bridge.mainlandP2p && automaticVideoRecovery &&
          _settings.automaticRelayFallback && relayFallbackAllowed &&
          engine.getTransportRoute(transportPtr) == 3;

      Future<bool> switchToRelay() async {
        if (isLanVideo || !relayFallbackAllowed) return false;
        relayTimedOut = false;
        _stopRelayCountdown();
        var label = '';
        int? showAfterMs;
        int? deadlineMs;
        void updateStatus() {
          if (aborted()) return;
          final now = relayNowMs;
          final remaining = (deadlineMs ?? now) - now;
          var status = label;
          if (remaining > 0 && now >= (showAfterMs ?? now)) {
            final seconds = (remaining + 999) ~/ 1000;
            final countdown = text('距超时还有 $seconds 秒',
                'Times out in $seconds ${seconds == 1 ? 'second' : 'seconds'}');
            status = '$label\n$countdown';
          }
          if (_phase != SessionPhase.connectingRelay) {
            _setPhase(SessionPhase.connectingRelay, status);
          } else if (_statusText != status) {
            _statusText = status;
            notifyListeners();
          }
        }

        void reportWait(RelayWait wait) {
          if (aborted()) return;
          if (wait.phase == RelayWaitPhase.timedOut) {
            relayTimedOut = true;
            return;
          }
          final queue = wait.queue;
          label = switch (wait.phase) {
            RelayWaitPhase.allocating => text('正在申请云端中继', 'Requesting Cloud Relay…'),
            RelayWaitPhase.queued => OsmiumI18n.current.relayQueue(queue!.position, queue.total),
            RelayWaitPhase.peer => text('正在等待中继对端', 'Waiting for the relay peer…'),
            _ => OsmiumI18n.current.connectingToTheCloudRelay,
          };
          deadlineMs = wait.deadlineMs;
          if (deadlineMs != null) {
            showAfterMs ??= relayNowMs + 5000;
            _relayCountdown ??= Timer.periodic(const Duration(seconds: 1), (_) => updateStatus());
          } else {
            _relayCountdown?.cancel();
            _relayCountdown = null;
          }
          updateStatus();
        }

        if (!relayRequested && !relayFallbackComp.isCompleted) {
          signaling.sendRelayFallback(sessionId: sid, qualityFallback: fastP2pAuth());
        }
        final RelayFallbackEvent route;
        try {
          route = await signaling.waitForRelayAllocation(
            relayFallbackComp.future,
            sessionId: sid,
            channel: 'video',
            cancelled: aborted,
            progress: reportWait,
          );
        } catch (_) {
          return false;
        }
        if (aborted() || !hasRelayAdmission(route, route.relayToken)) {
          _relayStage = 'no-token';
          return false;
        }
        final relayOk = await _openCommunityVideoRelay(
          route,
          sessionToken,
          aborted,
          progress: reportWait,
        );
        if (aborted() || !relayOk) {
          if (!aborted() && _relayStage.isEmpty) _relayStage = 'route';
          return false;
        }
        _relayAttempts++;
        return true;
      }

      // Arm the P2P upgrade before the first transport attempt, exactly as
      // before the connection-mode change. Enabling it right after the relay
      // came up started an upgrade attempt on the fresh relay socket and the
      // session never got media.
      if (automaticVideoRecovery && !relayOnly) {
        engine.enableIpv4Standby(_transportHandle!);
      }
      engine.setAutomaticRelayFallback(
        _transportHandle,
        automaticVideoRecovery && !relayOnly && _settings.automaticRelayFallback,
      );
      _upgradeStunHost = stunHost;
      _upgradeStunPort = stunPort;
      _configureUpgrade(_transportHandle!, !relayOnly && connectionMode == RemoteConnectionMode.auto);

      // Dispatch the native worker before the platform texture request.
      // Keep the latter a Future even if a platform implementation throws
      // synchronously, so the worker is always awaited and cleanup stays paired.
      final directFuture = tryDirectVideo();
      preSurfaceFuture = Future.sync(() => platformBridge.createSurface(
        width: effectiveSettings.desiredWidth > 0
            ? effectiveSettings.desiredWidth
            : 1920,
        height: effectiveSettings.desiredHeight > 0
            ? effectiveSettings.desiredHeight
            : 1080,
      ));
      preSurfaceFuture.ignore();

      var usedRelay = false;
      final punched = await directFuture;
      if (aborted()) return;
      if (!punched) {
        if (!relayFallbackAllowed) {
          _fail(failedDirectPath(), transient: _recovery.active);
          return;
        }
        usedRelay = await switchToRelay();
        if (aborted()) return;
        if (!usedRelay) {
          final base = connectionFailure();
          _fail(
            _relayStage.isEmpty || !kDebugMode ? base : '$base [$_relayStage]',
            transient: true,
          );
          return;
        }
      }

      if (aborted()) return;

      _setPhase(SessionPhase.startingStream, OsmiumI18n.current.startingHardwareLowLatencyDecoding);

      engine.setTransportKcpEnabled(
        transport: _transportHandle!,
        enabled: bridge.kcpEnabled && !usedRelay,
      );

      OsmiumSettings authSettingsFor(bool relay) {
        final limit = signaling.relayBitrateLimitKbps(sid);
        return relay && effectiveSettings.streamBitrateKbps > limit
            ? effectiveSettings.copyWith(autoBitrate: false, desiredBitrateKbps: limit)
            : effectiveSettings;
      }
      Future<(int, String)> authenticate({required bool relay}) =>
          _runTransportOp(
            transportAddr,
            _authenticateOp(
              engineFactory,
              transportAddr,
              material.authTag32,
              authSettingsFor(relay),
              relay ? 10000 : (relayFallbackAllowed && relayReady ? 2500 : 5000),
            ),
          );

      final streamAuthAt = clock?.elapsedMilliseconds;
      var authOutcome = await authenticate(relay: usedRelay);
      if (aborted()) return;

      if (authOutcome.$1 == 0 && !usedRelay && !isLanVideo && relayFallbackAllowed && _relayAttempts == 0) {
        if (await switchToRelay()) {
          usedRelay = true;
          engine.setTransportKcpEnabled(
            transport: _transportHandle!,
            enabled: false,
          );
          if (!aborted()) {
            _setPhase(SessionPhase.authenticating, OsmiumI18n.current.verifyingTheSecurityKey);
            authOutcome = await authenticate(relay: true);
          }
        } else {
          authOutcome = (0, connectionFailure());
        }
      }
      if (aborted()) return;
      _reliableAuxTransport = usedRelay || bridge.kcpEnabled;
      if (authOutcome.$1 <= 0) {
        _fail(
          authOutcome.$2.isNotEmpty ? authOutcome.$2 : OsmiumI18n.current.streamAuthenticationFailed,
          transient: authOutcome.$1 == 0,
        );
        return;
      }

      // Step 12: Claim the prepared texture and start native streaming.
      final claimAt = clock?.elapsedMilliseconds;
      final surface = await preSurfaceFuture;
      preSurfaceFuture = null;
      debugLog?.record('stream_ready', {
        'authMs': claimAt == null ? null : claimAt - streamAuthAt!,
        'surfaceWaitMs': since(claimAt),
      });
      await _startStream(
        epoch: epoch, req: req, surface: surface, effectiveSettings: effectiveSettings,
        clipboardSource: clipboardSource, automaticVideoRecovery: automaticVideoRecovery,
        p2pQualityHint: qualityHint,
        sessionToken: sessionToken, relayOnly: relayOnly, usedRelay: usedRelay,
        extWidth: extWidth, extHeight: extHeight, extRefreshHz: extRefreshHz,
      );
    } catch (e) {
      if (!aborted()) {
        _sessionDebugLog?.record('connect_exception', {
          'type': e.runtimeType.toString(),
        });
        _fail(OsmiumI18n.current.connectionError(e),
            transient: e is SocketException || e is TimeoutException);
      }
    } finally {
      bridgeRetry?.cancel();
      if (preTransportFuture != null) {
        final orphanTransport = preTransportFuture;
        unawaited(
          orphanTransport.then((res) {
            if (res != null) {
              engine.destroyTransport(Pointer<Void>.fromAddress(res.$1));
            }
          }).catchError((_) {}),
        );
      }
      if (preSurfaceFuture != null) {
        final orphanSurface = preSurfaceFuture;
        unawaited(
          orphanSurface.then((surf) {
            if (surf != null && _textureId == null) {
              unawaited(platformBridge.destroySurface(surf.textureId));
            }
          }).catchError((_) {}),
        );
      }
      for (final s in subs) {
        await s.cancel();
      }
      // Only retry a refused request, never an accepted session. Release
      // subscriptions and orphaned probes before creating a fresh session ID.
      if (quickRetryMs case final delay?) {
        if (!aborted()) {
          debugLog?.record('quick_reconnect', {'delayMs': delay});
          await Future<void>.delayed(Duration(milliseconds: delay));
          if (!aborted() && generation == _recovery.generation) {
            await _connect(req, ltoken: ltoken, captchaRetried: captchaRetried,
                authRetried: authRetried);
          }
        }
      }
    }
  }

  Future<void> _startStream({
    required int epoch,
    required SessionConnectRequest req,
    required NativeSurfaceInfo? surface,
    required OsmiumSettings effectiveSettings,
    required Future<Uint8List?> clipboardSource,
    bool automaticVideoRecovery = false,
    int? p2pQualityHint,
    Uint8List? sessionToken,
    bool relayOnly = false,
    bool usedRelay = false,
    int extWidth = 0,
    int extHeight = 0,
    int extRefreshHz = 0,
  }) async {
    bool aborted() => _isStale(epoch);
    if (surface == null || surface.textureId < 0 || aborted()) {
      if (surface != null) {
        unawaited(platformBridge.destroySurface(surface.textureId));
      }
      if (!aborted()) {
        _fail(OsmiumI18n.current.failedToInitializeTheVideoCanvas, transient: _resumeAttempts++ < 2);
      }
      return;
    }

    _textureId = surface.textureId;
    _surfaceHandleId = surface.surfaceHandleId;

    _sessionHandle = engine.startSession(
      transport: _transportHandle!,
      surfaceHandleId: _surfaceHandleId,
      settings: effectiveSettings,
    );
    if (_sessionHandle == null) {
      _fail(OsmiumI18n.current.failedToStartTheDecoder, transient: _resumeAttempts++ < 2);
      return;
    }
    if (aborted()) return;
    _connectedAt ??= DateTime.now();
    _nativeAudioEnabled = effectiveSettings.enableAudio;
    engine.setAudioMute(_sessionHandle, audioMuted);
    engine.setAudioVolume(_sessionHandle, audioVolume);
    _syncMouseMode();
    final debugLog = _sessionDebugLog;
    if (debugLog != null) {
      debugLog.record('transport_started', {'startedOnRelay': usedRelay});
      _recordDebugSample(debugLog, engine.getStats(_sessionHandle));
    }
    _recovery.observeVideoRoute(engine.getTransportRoute(_transportHandle));
    _sessionRelayToken = sessionToken;
    _relayPreferred = relayOnly;
    _directUpgradeOff = relayOnly || videoRoutePinned;
    if (p2pQualityHint != null && automaticVideoRecovery && !relayOnly && !isLanVideo) {
      final transport = _transportHandle!;
      _mainlandP2pTimer?.cancel();
      _mainlandP2pTimer = engine.mainlandP2pMonitor?.watch(
        transport,
        active: () => !aborted() && _transportHandle == transport && _sessionHandle != null &&
            _stats.transportRoute == 3 && _canRecoverDirectVideo(_stats),
        recover: (reason, stillNeeded) => _switchVideoRelay(
          true,
          recovery: (reason: 'p2p_${reason.name}', stillNeeded: stillNeeded),
          urgent: true,
        ),
      );
    }
    _sessionDebugLog?.record('mainland_p2p_monitor', {
      'armed': _mainlandP2pTimer != null,
      'hint': p2pQualityHint,
      'automaticRelayFallback': _settings.automaticRelayFallback,
      'nativeMonitorAvailable': engine.mainlandP2pMonitor != null,
      'transportRoute': engine.getTransportRoute(_transportHandle),
      'relayOnly': relayOnly,
    });
    final overrideDisplayParams = req.extendedDisplay &&
        (effectiveSettings.desiredWidth != extWidth ||
            effectiveSettings.desiredHeight != extHeight ||
            effectiveSettings.desiredFps != extRefreshHz);
    _applyDisplayFrameRate(surface.textureId, effectiveSettings.desiredFps);
    if (overrideDisplayParams) {
      _sendVideoParams(onRelay: usedRelay);
    } else {
      _lastVideoParams = _videoParams(effectiveSettings);
      if (effectiveSettings.enableYuv444) {
        _sendVideoParams(onRelay: usedRelay, keepSizeAndFps: true);
      }
    }
    if (usedRelay) _watchVideoRoute(epoch, _transportHandle!);

    // Use the preloaded clipboard UUID if already available, but never wait
    // on a filesystem lock before listening for the first video frame.
    final source = await clipboardSource.timeout(Duration.zero, onTimeout: () => null);
    if (aborted()) return;
    _setupRuntimePipelines(
      allowAutomaticVideoRecovery: automaticVideoRecovery,
      clipboardSource: source,
    );
    if (source == null) {
      final peer = _auxChannel;
      unawaited(clipboardSource.then((value) {
        if (value == null || aborted() || peer == null || !identical(peer, _auxChannel)) return;
        peer.attachClipboardSource(value);
        _sendAuxFeatureConfig();
      }));
    }

    unawaited(
      _applyStreamOrientation(
        req.extendedDisplay
            ? ((_extPortrait || extHeight > extWidth) ? 1 : 2)
            : _orientationMode,
      ),
    );
    _setPhase(
      SessionPhase.streaming,
      req.extendedDisplay ? OsmiumI18n.current.wirelessExtendedDisplayConnected : OsmiumI18n.current.connected,
    );
  }

  Future<void> _connectLan(int epoch, SessionConnectRequest req, LanPeer peer,
      Future<Uint8List?> clipboardSource) async {
    bool aborted() => _isStale(epoch);
    try {
      unawaited(_keepAwake(true).catchError((_) {}));
      unawaited(platformBridge.setImmersiveMode(true));
      _sessionId = LanNetwork.hex(LanNetwork.randomBytes(16));
      _setPhase(SessionPhase.requesting, _recovery.active
          ? OsmiumI18n.current.waitForPairedLan
          : OsmiumI18n.current.contactingTheHost);
      final display = await resolveNativeExtendedDisplaySpec(platformBridge);
      if (aborted()) return;
      _controllerDisplay = display;
      final settings = _resolveVideoSettings().copyWith(enableEncryption: true);
      final channel = await LanClient.instance.openSession(
        peer,
        recovering: _recovery.active ? () => !aborted() : null,
      );
      if (aborted()) {
        channel.close();
        return;
      }

      _lanChannel = channel;
      _peerEndpoint = LanNetwork.addressOf(channel.remoteIp).address;
      _localIp = LanNetwork.addressOf(channel.localIp).address;
      _setPhase(SessionPhase.negotiatingTransport, OsmiumI18n.current.establishingADirectConnection);
      final local = engine.createLanTransport(channel.localIp);
      _transportHandle = local.transport;
      await channel.send(LanMessage.connect, [local.port >> 8, local.port & 255]);
      final offer = await channel.expect(LanMessage.mediaOffer, size: 34, seconds: 45);
      final tag = Uint8List(32);
      try {
        if (aborted()) return;
        final key = Uint8List.sublistView(offer, 2);
        final port = ByteData.sublistView(offer).getUint16(0);
        if (port == 0 || !engine.connectLanTransport(local.transport, channel.remoteIp, port, key)) {
          throw LanError.media;
        }
        tag.setAll(0, Hmac(sha256, key).convert(ascii.encode('Osmium LAN encrypted media v1')).bytes);
        offer.fillRange(0, offer.length, 0);
        _setPhase(SessionPhase.authenticating, OsmiumI18n.current.verifyingTheSecurityKey);
        final auth = await _runTransportOp(local.transport.address, _authenticateOp(
          _isolateEngineFactory, local.transport.address, tag, settings, 4000,
        ));
        if (aborted()) return;
        if (auth.$1 != 1) throw LanError.media;
      } finally {
        offer.fillRange(0, offer.length, 0);
        tag.fillRange(0, tag.length, 0);
      }

      _setPhase(SessionPhase.startingStream, OsmiumI18n.current.startingHardwareLowLatencyDecoding);
      final surface = await platformBridge.createSurface(
        width: settings.desiredWidth > 0 ? settings.desiredWidth : 1920,
        height: settings.desiredHeight > 0 ? settings.desiredHeight : 1080,
      );
      await _startStream(epoch: epoch, req: req, surface: surface, effectiveSettings: settings,
          clipboardSource: clipboardSource);
      if (aborted() || _lanChannel != channel) return;
      await channel.expect(LanMessage.established, seconds: 45);
      if (aborted()) return;
      _sessionEstablished = true;
      _sendAuxFeatureConfig();
      notifyListeners();
      try {
        await LanClient.instance.rememberAddress(LanPeer(peer.fingerprint, peer.name,
            LanNetwork.addressOf(channel.remoteIp).address, channel.remotePort));
      } on LanError catch (error) {
        if (error != LanError.storage) rethrow;
        if (!aborted()) _emitToast(lanErrorText(error));
      }
      if (aborted()) return;
      unawaited(_monitorLan(channel));
    } catch (error) {
      if (aborted()) return;
      LanClient.reportConnectionFailure(peer, error);
      _fail(lanErrorText(error == LanError.address ? LanError.unavailable : error),
          transient: _recovery.retryLanConnection(error));
    }
  }

  Future<void> _monitorLan(LanChannel channel) async {
    final interrupted = await SessionRecovery.waitForInterruption(channel);
    if (_disposed || _cancelling || _lanChannel != channel) return;
    if ((interrupted || SessionRecovery.silent(_sessionHandle)) && _recoverStream()) {
      return;
    }
    _handleRemoteEnded(OsmiumI18n.current.connectionLost);
  }

  Future<void> _sendLanReady(LanChannel channel) async {
    try {
      await channel.send(LanMessage.ready);
    } catch (_) {
      if (_lanChannel == channel && !_recoverStream()) {
        _handleRemoteEnded(OsmiumI18n.current.connectionLost);
      }
    }
  }

  Future<void> _retryAfterAuthRefresh(
    SessionConnectRequest req,
    bool captchaRetried,
    int epoch,
  ) async {
    _setPhase(SessionPhase.requesting, OsmiumI18n.current.refreshingSignInState);
    final freshLtoken = await refreshAuthToken!();
    if (_isStale(epoch)) return;
    if (freshLtoken == null || freshLtoken.trim().isEmpty) {
      _fail(_accountRequiredText);
      return;
    }
    await _connect(
      req,
      ltoken: freshLtoken,
      captchaRetried: captchaRetried,
      authRetried: true,
    );
  }

  Future<void> _retryAfterCaptcha(
    SessionConnectRequest req,
    String ltoken,
    AccountChallengeInfo challenge,
    bool authRetried,
    int epoch,
  ) async {
    _setPhase(SessionPhase.requesting, _captchaRequiredText);
    final solved = await solveCaptcha!(challenge);
    if (_isStale(epoch)) return;
    if (!solved) {
      _fail(OsmiumI18n.current.securityCheckCancelled);
      return;
    }
    await _connect(
      req,
      ltoken: ltoken,
      captchaRetried: true,
      authRetried: authRetried,
    );
  }

  bool _hasVideoRelayEndpoint(RelayFallbackEvent route) {
    try {
      final uri = _buildRelayUri(
        relayPath: route.relayPath,
        sessionId: route.sessionId,
        relayToken: route.relayToken,
        routeId: route.routeId,
      );
      return uri.host.isNotEmpty && uri.path == '/relay';
    } on FormatException {
      return false;
    }
  }

  Uri _buildRelayUri({
    required String relayPath,
    required String sessionId,
    required String relayToken,
    String? routeId,
  }) {
    final trimmed = relayPath.trim();
    final query = {
      'sessionId': sessionId,
      'role': 'client',
      'routeId': ?routeId,
      'flow': '1',
    };
    if (Uri.parse(trimmed).hasScheme) {
      final parsed = Uri.parse(trimmed);
      if ((!parsed.isScheme('https') && !parsed.isScheme('wss')) ||
          parsed.userInfo.isNotEmpty || parsed.hasFragment || parsed.hasQuery) {
        throw const FormatException('Invalid relay endpoint');
      }
      final normalizedPath = parsed.path.isEmpty || parsed.path == '/'
          ? '/relay'
          : parsed.path;
      return parsed.replace(
        path: normalizedPath,
        queryParameters: query,
      );
    }
    final baseUri = Uri.parse(
      SignalingClient.normalizeServerUrl(signaling.serverUrl),
    );
    final normalizedPath = trimmed.isEmpty
        ? '/relay'
        : (trimmed.startsWith('/') ? trimmed : '/$trimmed');
    return baseUri.replace(path: normalizedPath, queryParameters: query);
  }

  Future<bool> _openCommunityVideoRelay(
    RelayFallbackEvent route,
    Uint8List sessionToken,
    bool Function() aborted, {
    bool liveSwitch = false,
    bool Function()? canOpen,
    RelayWaitSink? progress,
  }) async {
    _videoCommunityRelay?.close();
    final connection = _videoCommunityRelay = CommunityRelayConnection(
      signaling,
      (offer, cancelled, lost, commit, beforeProof) => _connectCloudRelay(
        sessionId: route.sessionId,
        relayPath: offer.relayPath,
        relayToken: offer.relayToken,
        sessionToken: sessionToken,
        aborted: () => aborted() || cancelled(),
        connectionLost: lost,
        allocation: offer,
        commit: commit,
        requirePeerReady: liveSwitch,
        beforeProof: beforeProof,
      ),
      (defer) {
        _relayPumpTimer?.cancel();
        _relayPumpTimer = null;
        _relaySilenceTimer?.cancel();
        _relaySilenceTimer = null;
        _videoRelayLocation = '';
        final socket = _relayWs;
        _relayWs = null;
        closeRelaySocket(socket, defer);
      },
    );
    final connected = await connection.start(route, progress: progress, canOpen: canOpen);
    if (!connected && identical(_videoCommunityRelay, connection)) {
      _videoCommunityRelay = null;
      connection.close();
    }
    return connected;
  }

  Future<void> setRelayPreferred(bool enabled) =>
      enabled || !_isVideoOnRelay ? _switchVideoRelay(enabled) : _leaveVideoRelay();

  void _pinVideoRoute(Pointer<Void> transport, bool relay) {
    _relayPreferred = relay;
    _recovery.routeSelection = relay ? SessionRouteSelection.relay : SessionRouteSelection.direct;
    _directUpgradeOff = true;
    engine.setAutomaticRelayFallback(transport, false);
    _configureUpgrade(transport, false);
  }

  void _configureUpgrade(Pointer<Void> transport, bool enabled) {
    engine.configureTransportP2pUpgrade(
      transport: transport,
      enabled: enabled,
      stunHost: enabled ? _upgradeStunHost : null,
      stunPort: enabled ? _upgradeStunPort : 0,
      initialDelayMs: 1000,
      intervalMs: 15000,
    );
  }

  /// The user's choice in the session overrides the relay-only setting and any
  /// earlier automatic fallback, so ask both ends to probe a direct path again.
  Future<void> _leaveVideoRelay() async {
    final transport = _transportHandle;
    if (_relaySwitchPending || isLanVideo || _phase != SessionPhase.streaming ||
        _sessionHandle == null || transport == null) {
      return;
    }
    final epoch = _connectEpoch;
    bool aborted() =>
        _isStale(epoch) || _transportHandle != transport || _sessionHandle == null;
    _relaySwitchPending = true;
    _leavingRelay = true;
    notifyListeners();
    if (_directUpgradeOff) {
      _directUpgradeOff = false;
      _configureUpgrade(transport, true);
    }
    var route = engine.resumeDirectTransport(transport);
    for (var i = 0; i < 80 && route == 4 && !aborted(); ++i) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      route = engine.getTransportRoute(transport);
    }
    if (aborted()) return;
    final switched = route != 0 && route != 4;
    if (switched) {
      _pinVideoRoute(transport, false);
    } else if (_relayPreferred) {
      engine.setTransportRelayPreference(transport, true);
      _directUpgradeOff = true;
      _configureUpgrade(transport, false);
    }
    if (switched && _videoRouteTimer?.isActive != true) {
      _watchVideoRoute(epoch, transport);
    }
    _relaySwitchPending = false;
    _leavingRelay = false;
    _emitToast(switched
        ? OsmiumI18n.current.sessionDirectSwitched
        : OsmiumI18n.current.sessionDirectSwitchFailed);
    notifyListeners();
  }

  Future<void> _switchVideoRelay(
    bool enabled, {
    ({String reason, bool Function() stillNeeded})? recovery,
    bool urgent = false,
  }) async {
    final transport = _transportHandle;
    final token = _sessionRelayToken;
    final sid = _sessionId.toUpperCase();
    if (_relaySwitchPending || isLanVideo || _phase != SessionPhase.streaming ||
        _sessionHandle == null || transport == null || token == null || sid.isEmpty) {
      return;
    }
    final epoch = _connectEpoch;
    final wasOnRelay = _isVideoOnRelay;
    final automatic = recovery != null;
    final elapsed = Stopwatch()..start();
    var stage = 'standby';
    bool aborted() =>
        _isStale(epoch) || _transportHandle != transport || _sessionHandle == null;
    bool recoveryObsolete() => aborted() || isLanVideo || recovery?.stillNeeded() == false;

    if (automatic && (wasOnRelay || recoveryObsolete())) return;
    _relaySwitchPending = true;
    if (automatic) {
      _sessionDebugLog?.record('video_relay_recovery_started', {
        'transportRoute': _stats.transportRoute,
        'reason': recovery.reason,
        'rttMs': _stats.rttMs,
        'packetLossPercent': _stats.packetLossPercent,
        'fps': _stats.fps,
        'bitrateKbps': _stats.bitrateKbps,
      });
    }
    notifyListeners();
    var switched = false;
    StreamSubscription<RelayFallbackEvent>? subscription;
    Timer? standbyRetry;
    try {
      final state = engine.setTransportRelayPreference(
        transport,
        enabled,
        automaticFallback: automatic,
      );
      switched = enabled ? state == 4 : state != 0;
      if (enabled && !switched && (state == 1 || _relayWs != null)) {
        if (!automatic) _emitToast(OsmiumI18n.current.sessionRelaySwitching);
        final hasRelayStandby = _videoCommunityRelay != null || _relayWs != null;
        if (hasRelayStandby && !automatic) {
          for (var attempt = 0; attempt < 12 && !recoveryObsolete() && !switched; ++attempt) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            if (!recoveryObsolete()) {
              switched = engine.setTransportRelayPreference(
                transport,
                true,
                automaticFallback: automatic,
              ) == 4;
            }
          }
        }
        if ((!hasRelayStandby || automatic) && !switched && !recoveryObsolete()) {
          final stopRelayRequest = Completer<void>();
          if (hasRelayStandby) {
            standbyRetry = Timer.periodic(const Duration(milliseconds: 250), (timer) {
              final obsolete = recoveryObsolete();
              if (!obsolete) {
                switched = engine.setTransportRelayPreference(transport, true, automaticFallback: true) == 4;
              }
              if (obsolete || switched) {
                timer.cancel();
                stopRelayRequest.complete();
              }
            });
          }
          stage = 'signaling';
          final ready = (urgent && signaling.canRequestRelay) || await Future.any<bool>([
            signaling.ensureConnectedAndResponsive(
              timeout: urgent ? const Duration(milliseconds: 600) : const Duration(seconds: 5),
            ),
            if (standbyRetry != null) stopRelayRequest.future.then((_) => false),
          ]);
          if (!ready || switched || recoveryObsolete()) return;
          final offer = Completer<RelayFallbackEvent>();
          subscription = signaling.relayFallbackStream.listen((route) {
            if (route.sessionId.toUpperCase() == sid && route.channel == 'video' && !offer.isCompleted) {
              offer.complete(route);
            }
          });
          final pendingRoute = signaling.waitForRelayAllocation(
            offer.future, sessionId: sid, channel: 'video', cancelled: () => switched || recoveryObsolete(),
          );
          final sent = signaling.sendRelayFallback(sessionId: sid, qualityFallback: urgent);
          stage = sent ? 'allocation' : 'request_failed';
          if (automatic && !aborted()) {
            _sessionDebugLog?.record('video_relay_requested', {
              'sent': sent,
              'elapsedMs': elapsed.elapsedMilliseconds,
            });
          }
          final route = await Future.any<RelayFallbackEvent?>([
            pendingRoute,
            if (standbyRetry != null) stopRelayRequest.future.then((_) => null),
          ]);
          standbyRetry?.cancel();
          if (route != null && !switched && !recoveryObsolete() &&
              !route.unavailable && route.routeId.isNotEmpty && route.relayToken.isNotEmpty) {
            stage = 'connect';
            if (automatic && !aborted()) {
              _sessionDebugLog?.record('video_relay_allocated', {
                'protocol': Uri.tryParse(route.relayPath)?.scheme,
                'elapsedMs': elapsed.elapsedMilliseconds,
              });
            }
            switched = await _openCommunityVideoRelay(
              route,
              token,
              aborted,
              liveSwitch: true,
              canOpen: automatic ? () => !recoveryObsolete() : null,
            );
          } else if (sent && route?.unavailable == true) {
            stage = 'unavailable';
          }
        }
      }
    } catch (e) {
      if (!switched && !recoveryObsolete()) {
        debugPrint('[OsmiumRelay] Live switch failed: ${e.runtimeType}');
      }
    } finally {
      standbyRetry?.cancel();
      if (subscription != null) unawaited(subscription.cancel());
      if (!aborted()) {
        if (enabled && !switched) {
          switched = _isVideoOnRelay;
        }
        if (automatic || (enabled && !switched)) {
          engine.setTransportRelayPreference(transport, automatic && _relayPreferred);
        }
        if (switched) {
          if (!automatic) {
            _pinVideoRoute(transport, enabled);
          }
          if (enabled && !wasOnRelay) {
            _watchVideoRoute(epoch, transport, startedOnRelay: !automatic);
            if (automatic) {
              engine.requestRecoveryKeyframe(_sessionHandle);
            } else {
              engine.requestIdr(_sessionHandle);
            }
          }
        }
        _relaySwitchPending = false;
        if (automatic) {
          _sessionDebugLog?.record('video_relay_recovery_finished', {
            'switched': switched,
            'reason': recovery.reason,
            'switchMs': elapsed.elapsedMilliseconds,
            'stage': switched ? 'connected' : stage,
            if (switched) 'protocol': _relayWs?.protocol,
          });
        }
        if (enabled && (!automatic || switched)) {
          _emitToast(switched ? OsmiumI18n.current.sessionRelaySwitched : OsmiumI18n.current.sessionRelaySwitchFailed);
        }
        notifyListeners();
      }
    }
  }

  Future<bool> _connectCloudRelay({
    required String sessionId,
    required String relayPath,
    required String relayToken,
    required Uint8List sessionToken,
    required bool Function() aborted,
    void Function(String reason)? connectionLost,
    RelayFallbackEvent? allocation,
    CommitRelay? commit,
    RelayWaitSink? progress,
    bool requirePeerReady = false,
    bool Function()? beforeProof,
  }) async {
    Uri? relayUri;
    HttpsChannel? opened;
    try {
      if (aborted()) return false;
      final targetUri = relayUri = _buildRelayUri(
        relayPath: relayPath,
        sessionId: sessionId,
        relayToken: relayToken,
        routeId: allocation?.routeId,
      );

      final headers = relayAdmissionHeaders(allocation, relayToken);
      Future<HttpsChannel> openSocket() => HttpsChannel.connect(targetUri.toString(), headers: headers);
      final ws = allocation != null || progress == null
          ? await openHttpsRelay(targetUri, allocation?.node?.address, openSocket, headers)
          : await openRelaySocket(openSocket(), progress: progress);
      if (aborted() || _transportHandle == null) {
        await ws.close();
        return false;
      }
      opened = ws;
      final transport = _transportHandle!;
      final transportAddr = transport.address;
      if (commit == null) _relayWs = ws;

      var socketBound = false;
      bool bindNative() {
        if (socketBound) return true;
        if (aborted()) return false;
        if ((!_relayBound.contains(transportAddr) ||
                (commit == null && requirePeerReady) ||
                _isVideoOnRelay) &&
            !engine.enableRelay(
              transport: transport,
              sessionToken16: sessionToken,
              label: ws.protocol == 'WSS' ? 'wss-relay' : 'https-relay',
            )) {
          return false;
        }

        _relayBound.add(transportAddr);
        socketBound = true;
        return true;
      }

      final inbound = await openRelayInbound(
        signaling, ws, allocation,
        beforeProof: () => !aborted() && (beforeProof?.call() ?? true),
        commit: commit == null ? null : () => commit(
          () => !aborted() && ws.readyState == HttpsChannel.open && bindNative(),
        ),
      );
      if (inbound == null || aborted() ||
          (commit == null && !identical(_relayWs, ws))) {
        await ws.close();
        return false;
      }
      _relayWs = ws;

      final peerReady = Completer<bool>();
      if (commit != null) peerReady.complete(true);
      var mediaAllowed = allocation == null || commit != null;
      var closed = false;
      void ended(String reason) {
        if (closed) return;
        closed = true;
        if (!peerReady.isCompleted) {
          peerReady.complete(false);
        } else if (socketBound && !aborted() && identical(_relayWs, ws)) {
          connectionLost?.call(reason);
        }
      }

      var flowControl = inbound.flowControl ?? false;
      var receivedBytes = 0;
      var lastAckBytes = 0;
      var lastAckMs = 0;
      final ackClock = Stopwatch()..start();
      var lastRxMs = ackClock.elapsedMilliseconds;
      // Media may arrive before the `relay_peer_ready` control frame (a slow
      // host, or a node that never sends it). Treat the first media frame as
      // readiness instead of dropping it, otherwise the route only ever fails
      // on the 12 s peer-ready timeout.
      var mediaStarted = false;
      inbound.stream.listen(
        (dynamic data) {
          if (aborted() || !identical(_relayWs, ws)) return;
          lastRxMs = ackClock.elapsedMilliseconds;
          if (data is String) {
            try {
              final map = jsonDecode(data) as Map<String, dynamic>;
              if (map['type'] == 'relay_peer_ready' &&
                  (allocation == null || map['routeId'] == allocation.routeId)) {
                mediaAllowed = true;
                flowControl = map['flowControl'] == true;
                if (!peerReady.isCompleted) peerReady.complete(bindNative());
              }
            } catch (_) {}
          } else if (data is List<int>) {
            if (!peerReady.isCompleted && data.length >= 10) {
              mediaAllowed = true;
              peerReady.complete(bindNative());
            }
            if (!mediaAllowed) return;
            mediaStarted = true;
            if (socketBound &&
                !aborted() && _transportHandle?.address == transportAddr) {
              final bytes = data is Uint8List ? data : Uint8List.fromList(data);
              engine.pushRelayBatch(transport, bytes);
              receivedBytes += bytes.length;
              final now = ackClock.elapsedMilliseconds;
              if (flowControl &&
                  ws.readyState == HttpsChannel.open &&
                  (lastAckBytes == 0 || now - lastAckMs >= 20 ||
                      receivedBytes - lastAckBytes >= 32 * 1024)) {
                ws.add('{"type":"relay_ack","bytes":$receivedBytes}');
                lastAckBytes = receivedBytes;
                lastAckMs = now;
              }
            }
          }
        },
        onError: (_) => ended('relay_unreachable'),
        onDone: () => ended(
          ws.closeCode == 1000 ? 'transport_closed' : 'relay_unreachable',
        ),
        cancelOnError: true,
      );

      // Start relay outgoing pump immediately so authenticateClient packets flow
      _relayPumpTimer?.cancel();
      _relayPumpTimer = Timer.periodic(const Duration(milliseconds: 2), (_) {
        if (!mediaAllowed || aborted() || !identical(_relayWs, ws)) return;
        _flushRelayOutgoing(ws, transport);
      });

      if (!peerReady.isCompleted) reportRelayWait(progress, RelayWaitPhase.peer);
      final ready = await peerReady.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () {
          if (requirePeerReady || aborted() || !identical(_relayWs, ws)) {
            peerReady.complete(false);
            return false;
          }
          // The peer has not joined the route yet — usually because the host is
          // still finishing its own direct attempts, which on a long-RTT link
          // easily exceeds this window. Dropping the route here is what broke
          // phone -> relay -> PC: keep the socket, bind the transport and let
          // media flow whenever the host shows up (the pre-route behaviour).
          debugPrint(
            '[OsmiumRelay] peer not ready after 12s; keeping route open',
          );
          mediaAllowed = true;
          final bound = bindNative();
          // Future.timeout leaves its source pending. Hand subsequent closes
          // to the live route even if the peer never sends a ready frame.
          peerReady.complete(bound);
          return bound;
        },
      );
      if (!ready || aborted() || !identical(_relayWs, ws)) {
        if (!ready && !aborted()) {
          _relayStage = 'peer';
          _logRelayFailure('peer_ready_timeout', relayUri, sessionId, null);
        }
        if (identical(_relayWs, ws)) {
          _relayPumpTimer?.cancel();
          _relayPumpTimer = null;
          _relaySilenceTimer?.cancel();
          _relaySilenceTimer = null;
          _relayWs = null;
        }
        await ws.close();
        return false;
      }
      _videoRelayLocation = allocation?.node?.location ?? '';
      if (commit == null && _isVideoOnRelay) {
        _sendVideoParams(onRelay: true, keepSizeAndFps: true);
      }
      if (allocation != null) {
        _relaySilenceTimer?.cancel();
        _relaySilenceTimer = Timer.periodic(
          const Duration(milliseconds: 500),
          (timer) {
            if (aborted() || !identical(_relayWs, ws)) {
              timer.cancel();
              return;
            }
            // Once media flows, 4 s of silence means the route stalled. Before
            // the first frame, allow a long grace: the host may still be
            // joining, and on a high-RTT link the handshake alone takes
            // seconds. Replacing the route this early used to kill relays that
            // would have come up a moment later.
            final idleLimitMs = mediaStarted ? 4000 : 15000;
            if (ackClock.elapsedMilliseconds - lastRxMs >= idleLimitMs) {
              timer.cancel();
              debugPrint(
                '[OsmiumRelay] silent for >= ${idleLimitMs}ms; '
                'requesting replacement route',
              );
              unawaited(ws.close());
              ended('media_timeout');
            }
          },
        );
      }
      return true;
    } catch (e) {
      if (e is TimeoutException && !aborted()) reportRelayWait(progress, RelayWaitPhase.timedOut);
      if (opened != null && identical(_relayWs, opened)) {
        _relayPumpTimer?.cancel();
        _relaySilenceTimer?.cancel();
        _relayWs = null;
        unawaited(opened.close());
      }
      if (aborted()) return false;
      _relayStage = 'ws';
      _logRelayFailure('connect', relayUri, sessionId, e);
      return false;
    }
  }

  static void _logRelayFailure(
    String stage,
    Uri? relayUri,
    String sessionId,
    Object? err,
  ) {
    final node = relayUri == null
        ? 'unknown'
        : '${relayUri.scheme}://${relayUri.authority}${relayUri.path}';
    final rawErr = err?.toString() ?? '';
    final sanitizedErr = rawErr.replaceAll(
      RegExp("([?&]token=)[^&\\s\"']+", caseSensitive: false),
      r'$1<redacted>',
    );
    final httpMatch = RegExp(
      r'HTTP status code:\s*(\d{3})',
      caseSensitive: false,
    ).firstMatch(sanitizedErr);
    final sockCode = err is SocketException ? err.osError?.errorCode : null;
    final parts = <String>[
      'stage=$stage',
      'node=$node',
      if (sessionId.isNotEmpty) 'session=$sessionId',
      if (httpMatch != null) 'http=${httpMatch.group(1)}',
      if (sockCode != null) 'sockErr=$sockCode',
    ];
    debugPrint(
      '[OsmiumRelay] failed (${parts.join(', ')})'
      '${sanitizedErr.isNotEmpty ? ': $sanitizedErr' : ''}',
    );
  }

  void _flushRelayOutgoing(HttpsChannel ws, Pointer<Void> transport) {
    if (ws.readyState != HttpsChannel.open) return;

    final batch = BytesBuilder(copy: false);
    var count = 0;
    while (count < 48) {
      final pkt = engine.pollRelayOutgoing(transport);
      if (pkt == null || pkt.isEmpty) break;
      final hdr = ByteData(2)..setUint16(0, pkt.length, Endian.little);
      batch.add(hdr.buffer.asUint8List());
      batch.add(pkt);
      count++;
      if (batch.length >= 32 * 1024) break;
    }
    if (batch.length > 0) {
      try {
        ws.add(batch.takeBytes());
      } catch (_) {}
    }
  }

  /// Drops NAT-punch candidates so only directly reachable addresses remain.
  static String _stripPunchCandidates(String candidatesJson) {
    final trimmed = candidatesJson.trim();
    if (trimmed.isEmpty || trimmed == '[]') return candidatesJson;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! List) return candidatesJson;
      final kept = decoded.where((entry) {
        if (entry is! Map) return true;
        final type = (entry['type'] ?? '').toString();
        return !type.startsWith('nat-');
      }).toList();
      return kept.length == decoded.length ? candidatesJson : jsonEncode(kept);
    } catch (_) {
      return candidatesJson;
    }
  }

  void _recordDebugSample(
    SessionDebugLog log,
    SessionStatsSnapshot stats, {
    bool force = false,
  }) {
    if (!log.shouldSample(force: force)) return;
    log.record('video_sample', {
      'transportRoute': stats.transportRoute,
      'fps': stats.fps,
      'bitrateKbps': stats.bitrateKbps,
      'rttMs': stats.rttMs,
      'packetLossPercent': stats.packetLossPercent,
      'decodeTimeMs': stats.decodeTimeMs,
      'width': stats.videoWidth,
      'height': stats.videoHeight,
      'codecId': stats.codecId,
      'hdr': stats.isHdr,
      'yuv444': stats.isYuv444,
      'yuv420Fallback': stats.yuv420FallbackActive,
      'receivedFrames': stats.receivedFrames,
      'droppedFrames': stats.droppedFrames,
      'firstFrameRendered': stats.firstFrameRendered,
      'sessionActive': stats.sessionActive,
      if (stats.transportRoute == 4) ...{
        'relayNode': _videoRelayLocation,
        'relayQuotaKbps': signaling.relayBitrateQuotaKbps(_sessionId),
      },
      'native': engine.getSessionDiagnostics(_sessionHandle),
    });
  }

  bool _canRecoverDirectVideo(SessionStatsSnapshot stats) =>
      _phase == SessionPhase.streaming &&
      _recovery.visible &&
      !_relayPreferred &&
      _settings.automaticRelayFallback &&
      !videoRoutePinned &&
      stats.sessionActive &&
      stats.transportRoute >= 2 &&
      stats.transportRoute <= 3 &&
      engine.getTransportRoute(_transportHandle) == stats.transportRoute;

  Future<Uint8List?> _loadClipboardSource() async {
    try {
      return await clipboardSourceUuid(getApplicationSupportDirectory);
    } on Exception {
      return null;
    }
  }

  void _setupRuntimePipelines({
    required bool allowAutomaticVideoRecovery,
    required Uint8List? clipboardSource,
  }) {
    if (_auxChannel != null) unawaited(platformBridge.cancelPendingClipboardWrite());
    _auxChannel?.dispose();
    _portMapping?.dispose();
    _portMapping = null;
    _auxChannel = AuxTransferChannel(
      sendRaw: (bytes) => engine.sendAuxData(_sessionHandle, bytes),
      reliableUnderlyingTransport: _reliableAuxTransport,
      clipboardSource: clipboardSource,
      clipboardSourceConnected: platformBridge.clipboardSourceConnected,
      clearSessionClipboard: platformBridge.clearSessionClipboard,
      cancelPendingClipboardWrite: platformBridge.cancelPendingClipboardWrite,
    );
    final policyChannel = _auxChannel!;
    policyChannel.onSignOutAcknowledged = () {
      if (!_disposed && !_cancelling && identical(_auxChannel, policyChannel)) notifyListeners();
    };
    if (!viewOnlyLocked) {
      _portMapping = PortMappingClient(
        channel: _auxChannel!,
        log: (message) => _emitToast(message),
      )..listen();
    }

    final clipboardPeer = _auxChannel!;
    _setClipboardStatus(ClipboardTransferPhase.idle);
    clipboardPeer.clipboardRevision = platformBridge.clipboardRevision;
    clipboardPeer.onClipboardStateChanged = (outgoing, phase) {
      if (identical(_auxChannel, clipboardPeer)) {
        if (outgoing && phase == ClipboardTransferPhase.disabled) {
          _clipboardGeneration++;
          _observedClipboardRevision = null;
          unawaited(platformBridge.cancelPendingClipboardWrite());
        }
        _setClipboardStatus(phase);
      }
    };
    clipboardPeer.writeClipboardContent =
        (formats, stamp, revision, stillCurrent) async {
          if (!stillCurrent()) return null;
          return !_disposed &&
              !_viewOnly &&
              (_lanChannel == null || _sessionEstablished) &&
              clipboardPeer.clipboardSharingActive &&
              clipboardPeer.peerSupportsRawClipboard &&
              identical(_auxChannel, clipboardPeer) &&
              await platformBridge.writeRemoteClipboardContent(
                formats: formats,
                stamp: stamp.encode(),
                expectedRevision: revision,
                maxBytes: clipboardPeer.clipboardLimitBytes,
              );
        };
    _sendAuxFeatureConfig();
    _observedClipboardRevision = null;
    _clipboardWatch?.cancel();
    _clipboardWatch = Timer.periodic(const Duration(milliseconds: 500), (_) {
      unawaited(_watchLocalClipboard(clipboardPeer));
    });
    unawaited(_watchLocalClipboard(clipboardPeer));

    _auxFilesSub = _auxChannel!.filesReceivedStream.listen((paths) {
      _emitToast(Platform.isIOS
          ? OsmiumI18n.current.savedFilesToOsmiumFolder(paths.length)
          : OsmiumI18n.current.receivedFiles(paths.length));
    });

    _auxWallpaperSub = _auxChannel!.desktopWallpaperStream.listen((bytes) {
      if (!identical(_auxChannel, clipboardPeer)) return;
      final peer = _request?.lanPeer;
      if (peer != null && (!_sessionEstablished || _lanChannel?.fingerprint != peer.fingerprint)) return;
      final targetId = peer?.id ?? _request?.targetDeviceId;
      if (targetId != null && targetId.isNotEmpty && bytes.isNotEmpty) {
        onDesktopWallpaperReceived?.call(targetId, bytes);
      }
    });

    _auxProgressSub = _auxChannel!.progressStream.listen((p) {
      _lastTransferProgress = p;
      if (p.isOutgoing && p.type == AuxTransferType.fileBatch) {
        if (p.failed) {
          _emitToast(
            p.message.isNotEmpty ? p.message : OsmiumI18n.current.failed,
          );
        } else if (p.completed) {
          _emitToast('${p.summaryName} - ${OsmiumI18n.current.completed}');
        }
      }
      notifyListeners();
    });

    _nativeInputSub?.cancel();
    _nativeInputSub = platformBridge.events.listen(_handleNativeInput);

    unawaited(_relayBitrateSub?.cancel());
    _relayBitrateSub = _lanChannel != null ? null : signaling.relayBitrateStream.listen((id) {
      if (_sessionId.toUpperCase() == id && _isVideoOnRelay) {
        _sendVideoParams(onRelay: true, keepSizeAndFps: true);
      }
    });

    _sessionEstablishedSub?.cancel();
    _sessionEstablishedSub = _lanChannel != null ? null : signaling.sessionEstablishedStream.listen((sid) {
      if (sid == _sessionId) {
        _sessionEstablished = true;
        _resumePortMappings();
        notifyListeners();
      }
    });

    // Poll native events every 16ms
    _eventPollTimer?.cancel();
    _eventPollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final sess = _sessionHandle;
      if (sess == null) return;
      for (var i = 0; i < 32; i++) {
        final ev = engine.pollEvent(sess);
        if (ev == null) break;
        switch (ev.type) {
          case 1: // FirstFrameRendered
            final log = _sessionDebugLog;
            if (log != null) {
              final timings = firstFrameTimings(ev.payload);
              if (timings.isNotEmpty) log.record('first_frame_timing', timings);
            }
            if (!_hasReceivedFirstFrame) {
              _onFirstFrameRendered();
              notifyListeners();
            }
            break;
          case 2: // HostStatusJson
            try {
              final map =
                  jsonDecode(utf8.decode(ev.payload)) as Map<String, dynamic>;
              final next = HostSessionStatusDto.fromJson(map);
              final prev = _hostStatus;
              if (isOlderDisplayStatus(prev.displayFirstFrameId, next.displayFirstFrameId)) break;
              final keyboard = map['keyboard'];
              if (_lanChannel != null && !_viewOnlyLocked &&
                  (map['inputAllowed'] == false || (keyboard is Map && keyboard['inputAllowed'] == false))) {
                _viewOnly = _viewOnlyLocked = true;
                _sendAuxFeatureConfig();
                _portMapping?.dispose();
                _portMapping = null;
              }
              final actionChanged = next.lastAction.isNotEmpty &&
                  ((next.lastActionSeq > 0 &&
                          next.lastActionSeq != prev.lastActionSeq) ||
                      next.lastAction != prev.lastAction);
              final sizeChanged =
                  next.streamWidth != prev.streamWidth ||
                  next.streamHeight != prev.streamHeight;
              final bitrateChanged =
                  next.bitrateCeilingKbps != prev.bitrateCeilingKbps ||
                  next.encoderBitrateKbps != prev.encoderBitrateKbps;
              _hostStatus = next;
              inkBoard.setDisplay(next.activeDisplayIndex);
              if (next.requiresSecureDesktopInput || next.sessionVirtualDisplay?.exclusive == true) {
                _cancelDisplaySwitch();
              }
              if (_hasReceivedFirstFrame) _pinAutofill?.update(next);
              final superChanged = _observeSuperScreen(prev, next);
              if (superChanged || next.activeDisplayIndex != prev.activeDisplayIndex) {
                _clearPendingHostDisplayScale();
              }
              if (superChanged || _settings.frameRateSource != StreamDisplaySource.fixed ||
                  _settings.resolutionSource == StreamDisplaySource.host) {
                _sendVideoParams(onRelay: _isVideoOnRelay);
              }
              if (sizeChanged ||
                  bitrateChanged ||
                  next.transportRoute != prev.transportRoute) {
                _sessionDebugLog?.record('host_video_status', {
                  'transportRoute': next.transportRoute,
                  'width': next.streamWidth,
                  'height': next.streamHeight,
                  'fps': next.fps,
                  'bitrateCeilingKbps': next.bitrateCeilingKbps,
                  'encoderBitrateKbps': next.encoderBitrateKbps,
                });
              }
              _virtualSpeaker = next.virtualSpeakerActive;
              // An explicit start before the first status already allows playback.
              if (next.extendedDisplay != prev.extendedDisplay ||
                  (next.micMode != prev.micMode &&
                      (prev.micMode != HostMicMode.unknown ||
                          next.micMode == HostMicMode.unavailable))) {
                _stopMic();
              }
              if (next.requiresSecureDesktopInput && _pointerCaptureActive) {
                unawaited(togglePointerCapture());
              }
              if (next.requiresSecureDesktopInput !=
                      prev.requiresSecureDesktopInput ||
                  next.extendedDisplay != prev.extendedDisplay) {
                _syncMouseMode();
              }
              if (actionChanged) {
                if (next.lastAction == 'VIRTUAL_SPEAKER_ROUTE_FAILED') {
                  _emitToast(OsmiumI18n.current.theHostCouldnTToggleMutePleaseTryAgain);
                } else if (next.lastAction == 'VIRTUAL_AUDIO_ATTACH_FAILED') {
                  _emitToast(OsmiumI18n.current.theHostCouldnTAttachTheVirtualAudioDevicePleaseT);
                } else if (next.lastAction == 'AUDIO_DRIVER_UNAVAILABLE') {
                  _emitToast(OsmiumI18n.current.theHostSVirtualAudioDriverIsnTReadySoItCanTBeEna);
                } else if (next.lastAction == 'DISPLAY_SETTING_FAILED' &&
                    _requestedHostDisplayScale != null) {
                  _clearPendingHostDisplayScale();
                  _emitToast(OsmiumI18n.current.hostDisplayScaleFailed);
                }
              }
              _restoreProfile();
              if (sizeChanged &&
                  next.streamWidth > 0 &&
                  next.streamHeight > 0) {
                platformBridge.resizeSurface(
                  width: next.streamWidth,
                  height: next.streamHeight,
                );
              }
              _showWindowsFpsLimitNotice();
              notifyListeners();
            } catch (_) {}
            break;
          case 3: // AuxData
            final couldSendFiles = canSendFiles;
            _auxChannel?.handleIncomingPacket(ev.payload);
            if (couldSendFiles != canSendFiles) notifyListeners();
            break;
          case 6: // HostTextFocus
            final next = HostTextFocus.fromBytes(ev.payload);
            if (next == null) break;
            _textFocusAnswered = true;
            if (next != _textFocus) {
              _textFocus = next;
              notifyListeners();
            }
            break;
          case 4: // SessionEnded
            if (ev.flags == 1 && _recoverStream()) return;
            final reason = utf8.decode(ev.payload, allowMalformed: true);
            _handleRemoteEnded(reason.isNotEmpty ? reason : OsmiumI18n.current.connectionLost);
            return;
          case 5: // RelayOutgoingPacket
            final ws = _relayWs;
            if (ws != null &&
                ws.readyState == HttpsChannel.open &&
                ev.payload.isNotEmpty) {
              final framed = Uint8List(2 + ev.payload.length);
              ByteData.sublistView(framed)
                  .setUint16(0, ev.payload.length, Endian.little);
              framed.setAll(2, ev.payload);
              try {
                ws.add(framed);
              } catch (_) {}
            }
            break;
          case 7: // RequestSurfaceRebind (native watchdog detected stale/missing surface)
            unawaited(_rebindSurfaceForRecovery());
            break;
          case 8: // HostCursorShape
            if (ev.flags != _remoteCursorShape) {
              _remoteCursorShape = ev.flags;
              notifyListeners();
            }
            break;
          case 9: // HostGamepadRumble
            if (!_viewOnly && ev.payload.length == 2) {
              unawaited(platformBridge.setGamepadRumble(ev.payload[0], ev.payload[1]));
            }
            break;
          case NativeEngineEvent.hostDisplaySettings:
            _updateHostDisplayScale(ev.payload);
            break;
        }
      }
      if (_displaySwitchTimeout != null) _checkDisplayFrame();
    });

    // Poll stats every 300ms
    _statsTimer?.cancel();
    _weakNetwork = false;
    final networkClock = Stopwatch()..start();
    int? networkChangeSince;
    int? severeLossSince;
    int? relayRecoverySince;
    var ipv4SwitchRequested = false;
    var nextRelayRecoveryAt = 0;
    var lastNetworkSampleAt = 0;
    var lastNetworkRoute = 0;

    void cancelIpv4SwitchRequest() {
      if (!ipv4SwitchRequested) return;
      engine.requestIpv4StandbySwitch(_transportHandle, false);
      ipv4SwitchRequested = false;
    }

    _recovery.beginMedia();
    _statsTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (_sessionHandle == null || _disposed) return;
      final next = engine.getStats(_sessionHandle);
      if (next.sessionActive && _recovery.needsRestart(
          _sessionHandle, next.transportRoute, _hasReceivedFirstFrame || next.firstFrameRendered,
          switching: _relaySwitchPending)) {
        if (!_recoverStream() && !_cancelling) _fail(OsmiumI18n.current.connectionLost);
        return;
      }
      final yuvFallbackStarted =
          next.yuv420FallbackActive && !_stats.yuv420FallbackActive;
      final debugLog = _sessionDebugLog;
      if (debugLog != null) {
        final routeChanged = next.transportRoute != _stats.transportRoute;
        if (routeChanged) {
          debugLog.record('route_changed', {
            'previous': _stats.transportRoute,
            'current': next.transportRoute,
          });
        }
        _recordDebugSample(
          debugLog,
          next,
          force: routeChanged || next.colorFlags != _stats.colorFlags,
        );
      }
      final relaySession = _sessionId;
      if (relaySession.isNotEmpty && next.transportRoute == 4 &&
          next.sessionActive) {
        final loss = engine.getTransportLossSample(_transportHandle);
        if (loss != null) signaling.reportRelayLoss(relaySession, loss);
      }
      if (next.firstFrameRendered && !_hasReceivedFirstFrame) {
        _onFirstFrameRendered();
      }
      _stats = next.withTransport(
        next.transportRoute == 4 ? _videoRelayLocation : '',
        _request?.lanPeer == null ? signaling.httpProtocol : null,
        _relayWs?.readyState == HttpsChannel.open ? _relayWs?.protocol : null,
      );
      _osdStats = _osdAverager.add(_stats);
      if (yuvFallbackStarted) _emitToast(OsmiumI18n.current.yuv420DecodeFallback);
      final now = networkClock.elapsedMilliseconds;
      final hasNetworkData = _phase == SessionPhase.streaming &&
          _hasReceivedFirstFrame && next.sessionActive &&
          next.transportRoute > 0;
      final routeChanged = next.transportRoute != lastNetworkRoute;
      final sampleIntervalMs = now - lastNetworkSampleAt;
      final missedStats = sampleIntervalMs > 1500;
      if (!hasNetworkData || routeChanged || missedStats) {
        _weakNetwork = false;
        networkChangeSince = null;
      }
      lastNetworkRoute = next.transportRoute;
      lastNetworkSampleAt = now;
      if (allowAutomaticVideoRecovery) {
        final canRecover = _canRecoverDirectVideo(next);
        final standby = engine.getDirectStandbyStatus(
          canRecover ? _transportHandle : null,
        );
        if (routeChanged || missedStats || !standby.severeLoss) {
          severeLossSince = null;
        }
        if (standby.severeLoss) severeLossSince ??= now;
        final started = severeLossSince;
        final sustainedLoss = started != null && now - started >= _videoRecoveryLossMs;
        final ipv6Failure = canRecover && next.transportRoute == 2
            ? engine.mainlandP2pMonitor?.failure(_transportHandle)
            : null;
        final recoveryReason = switch ((standby.trafficSilent, sustainedLoss)) {
          (true, _) => 'direct_transport_silent',
          (false, true) => 'sustained_direct_packet_loss',
          _ => ipv6Failure == null ? null : 'p2p_${ipv6Failure.name}',
        };
        if (routeChanged || missedStats || recoveryReason == null) {
          relayRecoverySince = null;
          cancelIpv4SwitchRequest();
        }

        if (recoveryReason != null && now >= nextRelayRecoveryAt && !_relaySwitchPending) {
          final recoveryStartedAt = relayRecoverySince ??= now;
          final route = next.transportRoute;
          final waitingForIpv4 = route == 2 && standby.ipv4StandbyVerified &&
              now - recoveryStartedAt < _verifiedIpv4StandbyGraceMs;
          if (waitingForIpv4 && !ipv4SwitchRequested) {
            ipv4SwitchRequested = true;
            engine.requestIpv4StandbySwitch(_transportHandle, true);
            _sessionDebugLog?.record('video_ipv4_recovery_started', {
              'reason': recoveryReason,
              'probeRound': standby.probeRound,
            });
          }

          if (!waitingForIpv4) {
            cancelIpv4SwitchRequest();
            unawaited(
              _switchVideoRelay(
                true,
                recovery: (
                  reason: recoveryReason,
                  stillNeeded: () {
                    if (engine.getTransportRoute(_transportHandle) != route || !_canRecoverDirectVideo(_stats)) return false;
                    final status = engine.getDirectStandbyStatus(_transportHandle);
                    if (recoveryReason == 'direct_transport_silent') return status.trafficSilent;
                    if (recoveryReason != 'sustained_direct_packet_loss') {
                      return ipv6Failure != null && engine.mainlandP2pMonitor?.failure(_transportHandle) == ipv6Failure;
                    }
                    final lossSince = severeLossSince;
                    return status.severeLoss && lossSince != null &&
                        networkClock.elapsedMilliseconds - lossSince >= _videoRecoveryLossMs;
                  },
                ),
              ).whenComplete(() {
                nextRelayRecoveryAt = networkClock.elapsedMilliseconds + _videoRelayRetryMs;
              }),
            );
          }
        }
      }
      if (hasNetworkData) {
        final shouldChange = _weakNetwork
            ? next.rttMs < 120 && next.packetLossPercent < 2
            : next.rttMs >= 150 || next.packetLossPercent >= 4 ||
                  (next.rttMs >= 100 && next.packetLossPercent >= 2);
        networkChangeSince = shouldChange ? (networkChangeSince ?? now) : null;
        final since = networkChangeSince;
        if (since != null && now - since >= (_weakNetwork ? 6000 : 4000)) {
          _weakNetwork = !_weakNetwork;
          networkChangeSince = null;
        }
      }
      notifyListeners();
    });
  }

  void _watchVideoRoute(
    int epoch,
    Pointer<Void> transport, {
    bool startedOnRelay = true,
  }) {
    _videoRouteTimer?.cancel();
    const pollInterval = Duration(milliseconds: 250);
    bool? lastOnRelay;
    HostSessionStatusDto? statusAtSwitch;
    var nextRefreshTick = 0;
    _videoRouteTimer = Timer.periodic(pollInterval, (timer) {
      if (_isStale(epoch) ||
          _sessionHandle == null ||
          _transportHandle?.address != transport.address) {
        timer.cancel();
        return;
      }
      final route = engine.getTransportRoute(transport);
      if (route < 1 || route > 4) return;
      final onRelay = route == 4;
      if (onRelay != lastOnRelay) {
        if (onRelay != (lastOnRelay ?? startedOnRelay)) statusAtSwitch = _hostStatus;
        lastOnRelay = onRelay;
      } else if (statusAtSwitch == null || timer.tick < nextRefreshTick) {
        return;
      }

      _sendVideoParams(onRelay: onRelay, keepSizeAndFps: true);
      // The endpoints can switch at different times. Continue refreshing after
      // the peer catches up so a lost control packet cannot stick indefinitely.
      final peerRoute = _hostStatus.transportRoute;
      final peerReady =
          statusAtSwitch != null &&
          !identical(_hostStatus, statusAtSwitch) &&
          (peerRoute == 0 || (peerRoute == 4) == onRelay);
      final interval = Duration(seconds: peerReady ? 5 : 1);
      nextRefreshTick =
          timer.tick + interval.inMilliseconds ~/ pollInterval.inMilliseconds;
    });
  }

  bool get canOpenFloatingWindow =>
      Platform.isAndroid && !_disposed && !_cancelling && !_floatingActive &&
      _phase == SessionPhase.streaming && _hasReceivedFirstFrame &&
      _sessionHandle != null && _textureId != null && !_terminalVisible &&
      (_stats.videoWidth > 0 || _hostStatus.streamWidth > 0) &&
      (_stats.videoHeight > 0 || _hostStatus.streamHeight > 0);

  Future<bool> openFloatingWindow(int textureId, int width, int height) async {
    if (!canOpenFloatingWindow || textureId != _textureId) return false;
    cancelLockPin();
    _releasePhysicalKeys();
    _releaseMouseButtons();
    if (_pointerCaptureActive) await platformBridge.setPointerCapture(false);
    if (!canOpenFloatingWindow || textureId != _textureId) return false;
    return platformBridge.showFloatingSession(textureId, width, height);
  }

  void _floatingInput(NativeFloatingInputEvent event) {
    if (_disposed || _cancelling || event.textureId != _textureId || !Platform.isAndroid) return;
    if (event.action == 'opened' || event.action == 'closed') {
      _floatingActive = event.action == 'opened';
      if (_floatingDrag) {
        _floatingDrag = false;
        _releaseMouseButtons();
      }
      setSessionVisible(_activityVisible);
      notifyListeners();
      return;
    }
    if (!_floatingActive || _viewOnly || viewOnlyLocked ||
        _phase != SessionPhase.streaming || !_hasReceivedFirstFrame) {
      if (_floatingDrag) {
        _floatingDrag = false;
        _releaseMouseButtons();
      }
      return;
    }
    final x = event.x.clamp(0.0, 1.0);
    final y = event.y.clamp(0.0, 1.0);
    switch (event.action) {
      case 'tap':
        sendMouseClick(1, x: x, y: y);
      case 'right':
        sendMouseClick(3, x: x, y: y);
      case 'down':
        sendAbsoluteMouse(x, y);
        sendMouseButton(1, true);
        _floatingDrag = true;
      case 'move':
        if (_floatingDrag) sendAbsoluteMouse(x, y);
      case 'up':
        if (_floatingDrag) {
          sendAbsoluteMouse(x, y);
          sendMouseButton(1, false);
          _floatingDrag = false;
        }
      case 'wheel':
        sendAbsoluteMouse(x, y);
        sendExternalMouseWheel(dx: 0, dy: event.wheel);
    }
  }

  void _handleNativeInput(NativeInputEvent event) {
    if (_sessionHandle == null) return;
    switch (event) {
      case NativeFloatingInputEvent():
        _floatingInput(event);
        break;
      case NativeRemoteDisconnectRequestedEvent(:final sessionId):
        if (sessionId == _sessionId && !_cancelling && !_disposed) {
          unawaited(onDisconnectRequested?.call() ?? disconnect());
        }
        break;
      case NativeDisplayRateEvent(:final metrics):
        _sessionDebugLog?.record('display_rate', metrics);
        break;
      case NativeSurfaceChangedEvent(:final surfaceHandleId):
        // Android can replay createSurface's original event after StartSession.
        // Re-applying that surface would flush the first queued keyframe.
        if (Platform.isAndroid && surfaceHandleId != 0 && surfaceHandleId == _surfaceHandleId) {
          _sessionDebugLog?.record('surface_replay_skipped');
          break;
        }
        _surfaceHandleId = surfaceHandleId;
        engine.updateSurface(_sessionHandle, surfaceHandleId);
        // Android UpdateSurface already requests a keyframe. A manual refresh
        // here would immediately tear down the decoder a second time.
        if (!Platform.isAndroid && surfaceHandleId != 0) {
          engine.requestIdr(_sessionHandle);
        }
        break;
      case NativePointerDeltaEvent(:final dx, :final dy):
        if (!_viewOnly && _pointerCaptureActive) {
          final sensitivity = _settings.capturedMouseSensitivity;
          final x = dx * sensitivity + _capturedMouseRemainderX;
          final y = dy * sensitivity + _capturedMouseRemainderY;
          final moveX = x.truncate();
          final moveY = y.truncate();
          _capturedMouseRemainderX = x - moveX;
          _capturedMouseRemainderY = y - moveY;
          if (moveX != 0 || moveY != 0) {
            engine.sendMouseMove(
              _sessionHandle,
              absolute: false,
              x: moveX.toDouble(),
              y: moveY.toDouble(),
            );
          }
        }
        break;
      case NativePointerCaptureEvent(:final active):
        if (active && (viewOnlyLocked || _hostStatus.requiresSecureDesktopInput)) {
          unawaited(platformBridge.setPointerCapture(false));
        } else {
          _setPointerCaptureActive(active);
        }
        break;
      case NativePointerButtonEvent(:final button, :final isDown):
        if (!_viewOnly) {
          engine.sendMouseButton(
            _sessionHandle,
            button: button,
            isDown: isDown,
          );
        }
        break;
      case NativePointerWheelEvent(:final dx, :final dy):
        sendExternalMouseWheel(dx: dx, dy: dy);
        break;
      case NativeKeyboardCaptureEvent(:final active):
        final capturing = active && _physicalKeyboardActive;
        if (capturing != _nativeKeyboardCaptureActive) {
          _nativeKeyboardCaptureActive = capturing;
          _releasePhysicalKeys();
        }
        break;
      case NativePhysicalHidKeyEvent(:final usage, :final isDown):
        if (!_nativeKeyboardCaptureActive) break;
        final identity = PhysicalKeyboardKey(0x00070000 | usage);
        final key = WinKeys.fromPhysicalKey(identity);
        if (key != null) sendPhysicalKey(identity, key, isDown);
        break;
      case NativePhysicalKeyEvent(
        :final deviceId,
        :final scanCode,
        :final keyCode,
        :final isDown,
      ):
        final key = WinKeys.fromAndroidKeyboardKey(scanCode, keyCode);
        if (key != null) {
          sendPhysicalKey((deviceId, scanCode, keyCode), key, isDown);
        }
        break;
      case NativeGamepadEvent():
        if (!_viewOnly) {
          if (event.connected) {
            _connectedGamepads.add(event.controllerIndex);
          } else {
            _connectedGamepads.remove(event.controllerIndex);
          }
          engine.sendGamepad(
            _sessionHandle,
            controllerIndex: event.controllerIndex,
            connected: event.connected,
            buttonsMask: event.buttonsMask,
            leftTrigger: event.leftTrigger,
            rightTrigger: event.rightTrigger,
            leftThumbX: event.leftThumbX,
            leftThumbY: event.leftThumbY,
            rightThumbX: event.rightThumbX,
            rightThumbY: event.rightThumbY,
          );
        }
        break;
    }
  }

  /// Sent only after the first decoded frame, mirroring Windows
  /// `_clientStartedDelegate -> ConfirmClientSessionAsync`.
  /// Asks the host to report text focus, repeating until it answers: the
  /// request can be lost, and hosts that predate it never answer at all.
  void _requestTextFocus() {
    _textFocusTimer?.cancel();
    var tries = 1;
    engine.setTextFocusTracking(_sessionHandle, true);
    _textFocusTimer = Timer.periodic(const Duration(seconds: 2), (timer) {
      if (_disposed || _textFocusAnswered || tries >= 5) {
        timer.cancel();
        return;
      }
      tries++;
      engine.setTextFocusTracking(_sessionHandle, true);
    });
  }

  void _onFirstFrameRendered() {
    _hasReceivedFirstFrame = true;
    _restoreAfterReconnect();
    if (_hostStatus.lockPinSupported) _pinAutofill?.update(_hostStatus);
    unawaited(platformBridge.setRemotePlayback(_sessionId, active: true));
    _sessionDebugLog?.record('first_frame_rendered');
    _confirmSessionAfterFirstFrame();
    if (!viewOnlyLocked) _requestTextFocus();
    _syncMouseMode(force: true);
    _showWindowsFpsLimitNotice();
  }

  void _showWindowsFpsLimitNotice() {
    if (!_hasReceivedFirstFrame) return;
    final limit = _hostStatus.windowsFpsLimit;
    if (limit == null || limit.requested != _lastVideoParams?.fps) {
      _shownWindowsFpsLimit = null;
      return;
    }
    if (limit == _shownWindowsFpsLimit) return;
    _shownWindowsFpsLimit = limit;
    _emitToast(
      OsmiumI18n.current.windowsFpsLimitNotice(limit.requested, limit.max),
    );
  }

  void _confirmSessionAfterFirstFrame() {
    if (_disposed || _sessionConfirmed) return;
    final sid = _sessionId;
    if (sid.isEmpty) return;
    _sessionConfirmed = true;
    if (_request?.lanPeer != null) {
      if (_lanChannel case final channel?) unawaited(_sendLanReady(channel));
      return;
    }
    signaling.sendSessionConfirm(sessionId: sid);

    // The signaling socket may still be reconnecting at that moment, so try
    // once more unless the server already reported mutual confirmation.
    Future.delayed(const Duration(seconds: 2), () {
      if (_disposed || _sessionEstablished || _sessionId != sid) return;
      if (_phase != SessionPhase.streaming) return;
      signaling.sendSessionConfirm(sessionId: sid);
    });
  }

  String _formatRemoteEndReason(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed == 'Host disconnected' ||
        trimmed.toLowerCase().contains('host ended')) {
      return OsmiumI18n.current.theHostEndedTheSession;
    }
    if (trimmed == 'HOST_CAPTURE_INIT_FAILED') {
      return OsmiumI18n.current.theHostCouldnTStartScreenCapture;
    }
    String codecArg(String s) {
      final idx = s.indexOf(':');
      if (idx < 0 || idx + 1 >= s.length) return '';
      final v = s.substring(idx + 1).trim();
      return v.toUpperCase() == 'AUTO' ? '' : v;
    }

    if (trimmed.startsWith('HOST_HW_ENCODER_UNAVAILABLE')) {
      final c = codecArg(trimmed);
      return c.isEmpty
          ? OsmiumI18n.current.hardwareEncodingIsnTAvailableOnTheHostSwitchToAu
          : OsmiumI18n.current.codecHardwareUnavailable(c);
    }
    if (trimmed.startsWith('HOST_ENCODER_UNSUPPORTED')) {
      final c = codecArg(trimmed);
      return c.isEmpty
          ? OsmiumI18n.current.theHostDoesnTSupportThisEncodingConfiguration
          : OsmiumI18n.current.codecModeUnsupported(c);
    }
    if (trimmed.startsWith('HOST_ENCODER_INIT_FAILED')) {
      final c = codecArg(trimmed);
      return c.isEmpty
          ? OsmiumI18n.current.theHostSVideoEncoderFailedToStart
          : OsmiumI18n.current.codecInitFailed(c);
    }
    return trimmed;
  }

  void _networkChanged({bool resumed = false}) {
    if (_disposed || _request == null) return;
    _sessionDebugLog?.record(resumed ? 'app_resumed' : 'network_changed',
        {'phase': _phase.name, 'revision': _recovery.revision});
    if (_request!.lanPeer == null) signaling.ensureAlive(forceProbe: true);
    if (_cancelling) return;
    final epoch = _connectEpoch;
    final revision = _recovery.revision;
    Future<void>.delayed(const Duration(milliseconds: 850), () {
      if (_isStale(epoch) || revision != _recovery.revision) return;
      if (_phase == SessionPhase.streaming && _sessionHandle != null) {
        if (SessionRecovery.silent(_sessionHandle)) {
          _recoverStream();
        } else if (_attemptNetwork != revision) {
          _attemptNetwork = revision;
          if (_isVideoOnRelay && !_relaySwitchPending && !_relayPreferred && !_directUpgradeOff) {
            _configureUpgrade(_transportHandle!, true);
          }
        }
      } else if (_attemptNetwork != revision && _request?.lanPeer == null &&
          (_phase == SessionPhase.negotiatingTransport || _phase == SessionPhase.connectingRelay)) {
        if (!resumed) _retryNetwork();
      }
    });
  }

  void setSessionVisible(bool visible) {
    _activityVisible = visible;
    final watching = visible || _floatingActive;
    if (_disposed || _recovery.visible == watching) return;
    _recovery.setVisible(watching, networkChanged: false);
    if (!watching) {
      _releasePhysicalKeys();
      _releaseMouseButtons();
      return;
    }
    _networkChanged(resumed: true);
    if (_sessionHandle == null || _cancelling) return;
    engine.setAudioMute(_sessionHandle, audioMuted);
    engine.requestRecoveryKeyframe(_sessionHandle);
    _sendAuxFeatureConfig();
  }

  void _resumePortMappings() {
    final client = _portMapping;
    if (!_sessionEstablished || !_hasReceivedFirstFrame || _lanChannel != null ||
        _resumeMappings.isEmpty || client == null || viewOnlyLocked) {
      return;
    }
    final rules = _resumeMappings;
    _resumeMappings = const [];
    final epoch = _connectEpoch;
    unawaited(() async {
      for (final rule in rules) {
        if (_isStale(epoch) || client != _portMapping || viewOnlyLocked) return;
        final error = await client.start(rule);
        if (error != null && !_isStale(epoch)) _emitToast(error);
      }
    }());
  }

  void _restoreAfterReconnect() {
    _resumePortMappings();
    _resumeAttempts = 0;
    if (!_recovery.active) return;
    engine.setAudioMute(_sessionHandle, audioMuted);
    _sendVideoParams(onRelay: _isVideoOnRelay, keepSizeAndFps: true);
    _sendAuxFeatureConfig();
  }

  bool _recoverStream() {
    if (_disposed || _cancelling || _phase != SessionPhase.streaming ||
        _sessionHandle == null) {
      return false;
    }
    if (!_hasReceivedFirstFrame && ++_resumeAttempts > 3) return false;
    return _retryNetwork();
  }

  bool _retryNetwork({int cooldownMs = 0, bool waitForSignaling = false}) {
    final req = _request;
    if (_disposed || _cancelling || req == null) return false;
    final paired = req.lanPeer != null;
    if (paired && !_sessionEstablished && !_recovery.active) return false;
    final wait = _recovery.nextDelay(
      cooldownMs: cooldownMs,
      paired: paired,
      canResume: !paired && _sessionEstablished && _hasReceivedFirstFrame
          ? () => signaling.canRequestRelay || signaling.registrationStopped
          : null,
    );
    if (wait == null) return false;
    _sessionDebugLog?.record('network_retry', {
      'phase': _phase.name, 'waitForSignaling': waitForSignaling,
      'delayMs': wait.inMilliseconds, 'cooldownMs': cooldownMs,
    });
    final generation = _recovery.generation;
    if (_sessionHandle != null) {
      _releasePhysicalKeys();
      _releaseMouseButtons();
      if (_portMapping != null && _hasReceivedFirstFrame) _resumeMappings = _portMapping!.activeRules;
    }
    _cancelling = true;
    _recovery.markInterrupted(_sessionHandle, () {
      if (!_disposed && reconnecting) notifyListeners();
    });
    _sendSessionEnd('NETWORK_PATH_LOST', failed: true);
    final release = _cleanupNative(notifySignaling: false);
    _hasReceivedFirstFrame = false;
    _stats = const SessionStatsSnapshot();
    _osdStats = const SessionStatsSnapshot();
    _osdAverager.reset();
    _connectedAt = null;
    _peerEndpoint = '';
    _localIp = '';
    _localCandidates = const [];
    _weakNetwork = false;
    _setPhase(SessionPhase.requesting, paired
        ? OsmiumI18n.current.waitForPairedLan
        : OsmiumI18n.current.reconnectingNetwork);
    unawaited(_reconnect(req, generation, release, wait, waitForSignaling));
    return true;
  }

  Future<void> _reconnect(SessionConnectRequest req, int generation,
      Future<void> release, Duration wait, bool waitForSignaling) async {
    try {
      await release;
      if (_disposed || generation != _recovery.generation) return;
      StreamSubscription<SignalingConnectionState>? subscription;
      if (waitForSignaling) {
        if (signaling.canRequestRelay) {
          _recovery.signalingReady();
          wait = Duration.zero;
        } else {
          subscription = signaling.stateStream.listen((state) {
            if (generation == _recovery.generation && state == SignalingConnectionState.connected &&
                signaling.canRequestRelay) {
              _recovery.signalingReady();
            }
          });
        }
      }
      final bool ready;
      try {
        ready = await _recovery.wait(generation, wait, paired: req.lanPeer != null);
      } finally {
        await subscription?.cancel();
      }
      if (_disposed || _recovery.generation != generation) return;
      if (!ready) {
        _cancelling = false;
        _fail(OsmiumI18n.current.connectionLost);
        return;
      }
      await _connect(req, ltoken: '', captchaRetried: false, afterCleanup: true);
    } catch (_) {
      if (_disposed || _recovery.generation != generation) return;
      _cancelling = false;
      _fail(req.lanPeer != null ? lanErrorText(LanError.unavailable) : OsmiumI18n.current.notConnectedToSignalingCheckYourNetworkAndTryAga);
    }
  }

  void _handleRemoteEnded(String reason, {bool fromSignaling = false}) {
    if (_disposed || _cancelling || _phase == SessionPhase.ended) return;
    if ((reason == 'Client connection timed out' || reason == 'HOST_VIDEO_STALLED' ||
        reason == 'NETWORK_PATH_LOST') && _recoverStream()) {
      return;
    }
    _recovery.reset();
    _cancelling = true;
    _sessionDebugLog?.record('remote_ended', {
      'source': fromSignaling ? 'signaling' : 'native',
      if (reason == 'Connection timed out' ||
          reason == 'Transport closed' ||
          reason == 'Host disconnected')
        'reason': reason,
    });
    if (fromSignaling) {
      _signalingEndSent = true;
    } else {
      _sendSessionEnd(reason, failed: true);
    }
    unawaited(_cleanupNative(notifySignaling: false));
    final display = _formatRemoteEndReason(reason);
    _phase = SessionPhase.ended;
    _statusText = display;
    _errorMessage = display;
    notifyListeners();
  }

  void _fail(String message, {bool transient = false}) {
    if (_disposed || _cancelling) return;
    if (transient && _request != null && _retryNetwork()) return;
    _recovery.reset();
    _sessionDebugLog?.record('connection_failed', {'phase': _phase.name});
    _sendSessionEnd(message, failed: true);
    unawaited(_cleanupNative(notifySignaling: false));
    _phase = SessionPhase.failed;
    _statusText = message;
    _errorMessage = message;
    notifyListeners();
  }

  void _sendSessionEnd(String reason, {required bool failed}) {
    if (_requestSubmitted &&
        !_signalingEndSent &&
        _sessionId.isNotEmpty &&
        _request != null) {
      _signalingEndSent = true;
      signaling.sendSessionEnd(
        sessionId: _sessionId,
        targetDeviceId: _request!.targetDeviceId,
        reason: reason,
        failed: failed,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Input & Control Actions (called from UI)
  // ---------------------------------------------------------------------------

  void sendAbsoluteMouse(double normX, double normY) {
    if (_viewOnly || _sessionHandle == null) return;
    engine.sendMouseMove(
      _sessionHandle,
      absolute: true,
      x: normX.clamp(0.0, 1.0),
      y: normY.clamp(0.0, 1.0),
    );
  }

  void sendRelativeMouse(double dx, double dy) {
    if (_viewOnly || _sessionHandle == null) return;
    engine.sendMouseMove(_sessionHandle, absolute: false, x: dx, y: dy);
  }

  void sendMouseButton(int button, bool isDown) {
    if (_viewOnly || _sessionHandle == null) return;
    _finishMouseClick(button);
    engine.sendMouseButton(_sessionHandle, button: button, isDown: isDown);
  }

  void sendMouseClick(int button, {double? x, double? y}) {
    if (_viewOnly || _sessionHandle == null) return;
    _finishMouseClick(button);
    if (_hostStatus.mouseClick &&
        engine.sendMouseClick(_sessionHandle, button: button, x: x, y: y)) {
      return;
    }

    if (x != null && y != null) {
      if (button == 1 && sendTouchTap(x, y)) return;
      sendAbsoluteMouse(x, y);
    }
    sendMouseButton(button, true);
    _pendingMouseClicks[button] = Timer(
      const Duration(milliseconds: 24),
      () => _finishMouseClick(button),
    );
  }

  void _finishMouseClick(int button) {
    final pending = _pendingMouseClicks.remove(button);
    if (pending == null) return;
    pending.cancel();
    engine.sendMouseButton(_sessionHandle, button: button, isDown: false);
  }

  void _releaseMouseButtons() {
    for (final timer in _pendingMouseClicks.values) {
      timer.cancel();
    }
    _pendingMouseClicks.clear();
    engine.releaseMouseButtons(_sessionHandle);
  }

  void sendMouseWheel({int dx = 0, int dy = 0}) {
    if (_viewOnly || _sessionHandle == null) return;
    engine.sendMouseWheel(_sessionHandle, dx: dx, dy: dy);
  }

  void sendExternalMouseWheel({required double dx, required double dy}) {
    final session = _sessionHandle;
    if (_viewOnly || session == null || !dx.isFinite || !dy.isFinite) return;

    const wheelUnitsPerPixel = 3;
    final sensitivity = _settings.externalScrollSensitivity;
    final limit = 600.0 * min(sensitivity, 1.0);
    final x =
        (dx * sensitivity).clamp(-limit, limit) + _externalScrollRemainder.dx;
    final y =
        (dy * sensitivity).clamp(-limit, limit) + _externalScrollRemainder.dy;
    final wheelX = (x / wheelUnitsPerPixel).truncate() * wheelUnitsPerPixel;
    final wheelY = (y / wheelUnitsPerPixel).truncate() * wheelUnitsPerPixel;
    _externalScrollRemainder = Offset(x - wheelX, y - wheelY);
    if (wheelX != 0 || wheelY != 0) {
      engine.sendMouseWheel(session, dx: wheelX, dy: wheelY);
    }
  }

  int _touchSeq = 0;

  /// Native Windows touch; only for hosts reporting
  /// [HostSessionStatusDto.touchInput].
  void sendTouch(List<TouchContact> contacts) {
    if (_viewOnly || _sessionHandle == null) return;
    _touchSeq = (_touchSeq + 1) & 0xFFFF;
    engine.sendTouch(_sessionHandle, seq: _touchSeq, contacts: contacts);
  }

  bool sendTouchTap(double x, double y) {
    if (_viewOnly ||
        _sessionHandle == null ||
        !_hostStatus.touchTap ||
        _hostStatus.requiresSecureDesktopInput) {
      return false;
    }
    sendTouch([TouchContact(id: 0, phase: TouchPhase.tap, x: x, y: y)]);
    return true;
  }

  void sendKey(WinKeySpec key, bool isDown) {
    if (_viewOnly || _sessionHandle == null) return;
    if (isDown) cancelLockPin();
    engine.sendKey(
      _sessionHandle,
      vk: key.vk,
      scan: key.scan,
      isDown: isDown,
      isExtended: key.isExtended,
    );
  }

  void setPhysicalKeyboardActive(bool active) {
    if (active && (viewOnlyLocked || _terminalVisible)) return;
    if (_physicalKeyboardActive == active) return;
    _physicalKeyboardActive = active;
    if (!active) {
      _nativeKeyboardCaptureActive = false;
      _releasePhysicalKeys();
    }
    unawaited(
      platformBridge.setPhysicalKeyboardCapture(
        enabled: active,
        scanCodes: active && Platform.isAndroid ? WinKeys.androidKeyboardScanCodes : const [],
        keyCodes: active && Platform.isAndroid ? WinKeys.androidKeyboardKeyCodes : const [],
      ),
    );
  }

  static bool _isPhysicalAlt(WinKeySpec key) =>
      key.vk == WinKeys.lAlt.vk ||
      key.vk == WinKeys.rAlt.vk ||
      key.vk == WinKeys.alt.vk;

  void _releasePhysicalKeys() {
    for (final key in _pressedPhysicalKeys.values.toSet()) {
      sendKey(key, false);
    }
    _pressedPhysicalKeys.clear();
  }

  void repeatPhysicalKey(PhysicalKeyboardKey identity) {
    final key = _pressedPhysicalKeys[identity];
    if (key != null) sendKey(key, true);
  }

  void sendPhysicalKey(Object identity, WinKeySpec key, bool isDown) {
    if (isDown) {
      if (!_physicalKeyboardActive || _viewOnly || _sessionHandle == null) return;
      final resolved = _pressedPhysicalKeys[identity] ??
          (_settings.altCapsLockAsAltTab &&
                  key.vk == WinKeys.capsLock.vk &&
                  _pressedPhysicalKeys.values.any(_isPhysicalAlt)
              ? WinKeys.tab
              : key);
      _pressedPhysicalKeys[identity] = resolved;
      sendKey(resolved, true);
    } else {
      final pressed = _pressedPhysicalKeys.remove(identity);
      if (pressed != null &&
          !_pressedPhysicalKeys.values.any((k) => k.vk == pressed.vk)) {
        sendKey(pressed, false);
      }
    }
  }

  void tapKey(WinKeySpec key, {bool immediate = false}) {
    if (_viewOnly || _sessionHandle == null) return;
    final pending = _tapKeyReleases.remove(key);
    if (pending != null) {
      pending.cancel();
      sendKey(key, false);
    }
    sendKey(key, true);
    if (immediate || key.vk == WinKeys.backspace.vk) {
      sendKey(key, false);
      return;
    }
    final epoch = _connectEpoch;
    _tapKeyReleases[key] = Timer(const Duration(milliseconds: 25), () {
      _tapKeyReleases.remove(key);
      if (!_isStale(epoch)) sendKey(key, false);
    });
  }

  void sendCombo(List<WinKeySpec> keys) {
    if (_viewOnly || _sessionHandle == null || keys.isEmpty) return;
    for (final k in keys) {
      sendKey(k, true);
    }
    Future.delayed(const Duration(milliseconds: 35), () {
      for (final k in keys.reversed) {
        sendKey(k, false);
      }
    });
  }

  void sendUnicodeText(String text) {
    if (_viewOnly || _sessionHandle == null || text.isEmpty) return;
    cancelLockPin();
    engine.sendUnicodeText(_sessionHandle, text);
  }

  OsmiumSettings _resolveVideoSettings() {
    final extended = _extendedDisplaySpec;
    final settings = _settings.forStreamSession(
      extendedDisplay: extended != null,
    );
    final display = _hostStatus.sessionVirtualDisplay;
    if (display != null && display.exclusive && display.exists) {
      return settings.copyWith(
        desiredWidth: display.width,
        desiredHeight: display.height,
        desiredFps: display.refreshRate,
        enableHdr: !usesAndroidVideoPolicy && settings.enableHdr,
      );
    }
    final local = _controllerDisplay;
    final host = _hostStatus.displays
        .where((display) => display.index == _hostStatus.activeDisplayIndex)
        .firstOrNull;
    final hostHz = host?.refreshRate ?? 0;
    final (width, height) = switch (settings.resolutionSource) {
      StreamDisplaySource.host when extended != null =>
        host != null && host.width > 0 && host.height > 0
            ? (
                host.width.clamp(320, OsmiumConstants.maxStreamWidth) & ~1,
                host.height.clamp(320, OsmiumConstants.maxStreamHeight) & ~1,
              )
            : (extended.width, extended.height),
      StreamDisplaySource.host => (0, 0),
      StreamDisplaySource.fixed =>
        (settings.desiredWidth, settings.desiredHeight),
      StreamDisplaySource.controller => (local.width, local.height),
    };
    final fps = switch (settings.frameRateSource) {
      StreamDisplaySource.host =>
        hostHz > 0 ? hostHz : (extended?.refreshRate ?? 60),
      StreamDisplaySource.fixed => settings.desiredFps,
      StreamDisplaySource.controller =>
        hostHz > 0 ? min(local.refreshRate, hostHz) : local.refreshRate,
    }.clamp(OsmiumConstants.minStreamFps, OsmiumConstants.maxStreamFps);
    final nativeBudget = settings.autoBitrate && width == 0 && height == 0;
    return settings.copyWith(
      desiredWidth: width,
      desiredHeight: height,
      desiredFps: fps,
      autoBitrate: nativeBudget ? false : null,
      desiredBitrateKbps: nativeBudget
          ? OsmiumSettings.recommendedBitrateKbps(
              _hostStatus.nativeWidth,
              _hostStatus.nativeHeight,
              fps,
              yuv444: settings.enableYuv444,
            )
          : null,
      enableHdr: !usesAndroidVideoPolicy && settings.enableHdr,
    );
  }

  _VideoParams _videoParams(OsmiumSettings settings) => (
    width: settings.desiredWidth,
    height: settings.desiredHeight,
    fps: settings.desiredFps,
    bitrateKbps: settings.streamBitrateKbps,
    hdr: settings.enableHdr,
    yuv444: settings.enableYuv444,
  );

  void _applyDisplayFrameRate(int textureId, int fps) {
    unawaited(platformBridge.setVideoFrameRate(textureId: textureId, fps: fps));
  }

  void applySettings(OsmiumSettings next) {
    final previous = _settings;
    _settings = next;
    if (previous.enableAudio != next.enableAudio && _sessionHandle != null) {
      engine.setAudioMute(_sessionHandle, audioMuted);
    }
    if (previous.externalScrollSensitivity != next.externalScrollSensitivity) {
      _externalScrollRemainder = Offset.zero;
    }
    if (previous.automaticRelayFallback != next.automaticRelayFallback ||
        previous.connectionMode != next.connectionMode) {
      engine.setAutomaticRelayFallback(
        _transportHandle,
        next.automaticRelayFallback &&
        !videoRoutePinned && !_relayPreferred && !isLanVideo,
      );
    }
    if (previous.sharedClipboardEnabled != next.sharedClipboardEnabled ||
        previous.clipboardInlineMb != next.clipboardInlineMb ||
        previous.fileTransferEnabled != next.fileTransferEnabled) {
      _sendAuxFeatureConfig();
    }
    final precisionMouse = next.controlMode == ControlMode.precisionMouse;
    if (previous.controlMode != next.controlMode ||
        (precisionMouse &&
            previous.cursorSizeMode != next.cursorSizeMode)) {
      _syncMouseMode();
    }
    _sendVideoParams(onRelay: _isVideoOnRelay);
    notifyListeners();
  }

  void _sendVideoParams({required bool onRelay, bool keepSizeAndFps = false}) {
    final session = _sessionHandle;
    if (session == null) return;
    final params = _videoParams(_resolveVideoSettings());
    final previous = _lastVideoParams;
    if (!keepSizeAndFps) {
      if (params == previous) return;
      _lastVideoParams = params;
    }
    final preserve = keepSizeAndFps || _hostStatus.sessionVirtualDisplay?.exclusive == true;
    engine.updateVideoParams(
      session,
      width: preserve ? -1 : params.width,
      height: preserve ? -1 : params.height,
      fps: preserve ? 0 : params.fps,
      bitrateKbps: onRelay
          ? params.bitrateKbps.clamp(
              1,
              signaling.relayBitrateLimitKbps(_sessionId),
            )
          : params.bitrateKbps,
      hdr: params.hdr,
      yuv444: params.yuv444,
    );
    final textureId = _textureId;
    if (!keepSizeAndFps &&
        params.fps != previous?.fps &&
        _phase == SessionPhase.streaming &&
        !_cancelling &&
        textureId != null) {
      _applyDisplayFrameRate(textureId, params.fps);
    }
  }

  void _clearSuperScreenRequest() {
    _superScreenTimeout?.cancel();
    _superScreenTimeout = null;
    _pendingSuperScreenRequest = 0;
  }

  void setSuperScreen(int width, int height, int refreshRate) {
    final display = superScreen;
    if (!canChangeSuperScreen || display == null) return;
    final text = OsmiumI18n.current;
    final remove = width == 0 && height == 0 && refreshRate == 0;
    if (remove) {
      if (!display.exclusive) return;
    } else if (_hostStatus.requiresSecureDesktopInput) {
      return _emitToast(text.superScreenRestricted);
    } else if (!display.ready) {
      return _emitToast(text.superScreenDriver);
    } else if (!HostSessionVirtualDisplayDto.isValidSuperMode(width, height, refreshRate)) {
      return _emitToast(text.superScreenInvalid);
    }
    final id = _nextSuperScreenRequest = (_nextSuperScreenRequest % 0xFFFFFFFF) + 1;
    if (!engine.setSuperScreen(
      _sessionHandle,
      requestId: id,
      width: width,
      height: height,
      refreshRate: refreshRate,
    )) {
      return _emitToast(text.superScreenFailed);
    }
    _pendingSuperScreenRequest = id;
    _superScreenTimeout = Timer(const Duration(seconds: 20), () {
      if (_disposed || _pendingSuperScreenRequest != id) return;
      _clearSuperScreenRequest();
      _emitToast(OsmiumI18n.current.superScreenTimeout);
      notifyListeners();
    });
    _emitToast(text.superScreenPending);
    notifyListeners();
  }

  bool _observeSuperScreen(HostSessionStatusDto prev, HostSessionStatusDto next) {
    final old = prev.sessionVirtualDisplay;
    final display = next.sessionVirtualDisplay;
    final wasActive = old?.exclusive == true;
    final active = display?.exclusive == true;
    final text = OsmiumI18n.current;
    final failed = display?.streamFailed == true && old?.streamFailed != true;
    if (superScreenPending &&
        (display == null || !display.superSupported || display.requestId == _pendingSuperScreenRequest)) {
      _clearSuperScreenRequest();
      _emitToast(display == null || !display.superSupported
          ? text.superScreenRestricted
          : switch (display.result) {
              SessionVirtualDisplayResult.created when active && !failed => text.superScreenReady,
              SessionVirtualDisplayResult.removed when !active => text.superScreenRemoved,
              SessionVirtualDisplayResult.invalidMode => text.superScreenInvalid,
              SessionVirtualDisplayResult.driverUnavailable => text.superScreenDriver,
              SessionVirtualDisplayResult.restricted => text.superScreenRestricted,
              _ => text.superScreenFailed,
            });
    } else if (failed && wasActive) {
      _emitToast(text.superScreenFailed);
    }
    return wasActive != active || (active && (old?.width != display?.width ||
        old?.height != display?.height || old?.refreshRate != display?.refreshRate));
  }

  void _cancelDisplaySwitch() {
    _displaySwitchTimeout?.cancel();
    _displaySwitchTimeout = null;
    if (!_disposed) _displaySwitch.value = null;
  }

  void _checkDisplayFrame() {
    final pending = _displaySwitch.value;
    if (_disposed || _cancelling || _sessionHandle == null ||
        _phase != SessionPhase.streaming || isExtendedDisplay ||
        _hostStatus.requiresSecureDesktopInput ||
        _hostStatus.sessionVirtualDisplay?.exclusive == true) {
      _cancelDisplaySwitch();
      return;
    }
    if (pending == null || pending.target != _hostStatus.activeDisplayIndex) return;

    final first = _hostStatus.displayFirstFrameId;
    if (first != 0 && _originFirstFrame != 0 &&
        (first - _originFirstFrame).toSigned(32) <= 0) {
      return;
    }
    final frame = engine.presentedFrameId(_sessionHandle);
    if (frame != null) {
      if (frame == 0) return;
      if (first != 0) {
        if ((frame - first).toSigned(32) < 0) return;
      } else if (frame == _originPresentedFrame) {
        return;
      }
    }
    final current = engine.getStats(_sessionHandle);
    if (frame == null && current.receivedFrames == _originReceivedFrames) return;
    _displaySwitchTimeout?.cancel();
    _displaySwitchTimeout = null;
    if (current.videoWidth != _stats.videoWidth || current.videoHeight != _stats.videoHeight) {
      _stats = current.withTransport(_stats.relayLocation, _stats.signalProtocol, _stats.relayProtocol);
      notifyListeners();
    }
    if (!_disposed && _displaySwitch.value == pending) {
      _displaySwitch.value = (
        target: pending.target,
        ready: true,
        entrySide: pending.entrySide,
      );
    }
  }

  void switchDisplay(
    int displayIndex, {
    bool remember = true,
    Offset? entrySide,
  }) {
    if (_disposed || _cancelling || _sessionHandle == null || isExtendedDisplay ||
        _hostStatus.sessionVirtualDisplay?.exclusive == true) {
      return;
    }
    if (remember && _phase == SessionPhase.streaming && _hasReceivedFirstFrame &&
        !_hostStatus.requiresSecureDesktopInput &&
        displayIndex != _hostStatus.activeDisplayIndex) {
      if (_displaySwitchTimeout != null && _displaySwitch.value?.target == displayIndex) return;
      _originFirstFrame = _hostStatus.displayFirstFrameId;
      _originPresentedFrame = engine.presentedFrameId(_sessionHandle);
      if (_originPresentedFrame == null) {
        _originReceivedFrames = engine.getStats(_sessionHandle).receivedFrames;
      }
      _displaySwitchTimeout?.cancel();
      _displaySwitchTimeout = Timer(const Duration(seconds: 2), _cancelDisplaySwitch);
      _displaySwitch.value = (
        target: displayIndex,
        ready: false,
        entrySide: entrySide,
      );
    } else {
      _cancelDisplaySwitch();
    }
    if (displayIndex != _hostStatus.activeDisplayIndex) {
      _hostDisplayScale = null;
      _clearPendingHostDisplayScale();
    }
    engine.switchDisplay(_sessionHandle, displayIndex);
    if (!remember) return;
    profile.displayIndex = displayIndex;
    profile.displayKey = _hostStatus.displays
        .where((d) => d.index == displayIndex)
        .firstOrNull
        ?.displayKey;
    _saveProfile();
    _emitToast(OsmiumI18n.current.switchingDisplay(displayIndex + 1));
  }

  void setHostDisplayScale(HostDisplayScaleDto selectedDisplay, int scale) {
    final display = hostDisplayScale;
    if (!canChangeHostDisplayScale ||
        display == null ||
        display.index != selectedDisplay.index ||
        display.token != selectedDisplay.token ||
        display.current == scale ||
        !display.options.contains(scale)) {
      return;
    }
    if (!engine.setHostDisplayScale(
      _sessionHandle,
      display.token,
      display.index,
      scale,
    )) {
      _emitToast(OsmiumI18n.current.hostDisplayScaleFailed);
      return;
    }
    _requestedHostDisplayScale = scale;
    _hostDisplayScaleTimeout = Timer(const Duration(seconds: 5), () {
      _clearPendingHostDisplayScale();
      if (!_disposed && !_cancelling && _phase == SessionPhase.streaming) {
        _emitToast(OsmiumI18n.current.hostDisplayScaleUnconfirmed);
      }
    });
    notifyListeners();
  }

  void _updateHostDisplayScale(Uint8List payload) {
    try {
      final json = jsonDecode(utf8.decode(payload));
      if (json is! Map<String, dynamic> || !json.containsKey('systemDisplay')) {
        return;
      }
      final next = HostDisplayScaleDto.tryFromJson(json['systemDisplay']);
      final previous = _hostDisplayScale;
      if (next?.index == previous?.index &&
          next?.token == previous?.token &&
          next?.current == previous?.current &&
          listEquals(next?.options, previous?.options)) {
        return;
      }
      _hostDisplayScale = next;
      if (next?.index != previous?.index ||
          next?.token != previous?.token ||
          next?.current == _requestedHostDisplayScale) {
        _clearPendingHostDisplayScale();
      }
      notifyListeners();
    } on FormatException {
      return;
    }
  }

  void _clearPendingHostDisplayScale() {
    _hostDisplayScaleTimeout?.cancel();
    _hostDisplayScaleTimeout = null;
    _requestedHostDisplayScale = null;
  }

  void toggleMute() {
    if (!audioAvailable) return;
    profile.audioMuted = !audioMuted;
    _saveProfile();
    engine.setAudioMute(_sessionHandle, audioMuted);
    notifyListeners();
  }

  /// Controller-side volume of the host's sound. Moving the slider while
  /// muted also unmutes, otherwise the change would not be audible.
  void setAudioVolume(double volume) {
    if (!audioAvailable) return;
    final next = volume.clamp(0.0, 1.0).toDouble();
    final changed = (next - audioVolume).abs() >= 0.005;
    if (!changed && !audioMuted) return;
    profile.audioVolume = next;
    engine.setAudioVolume(_sessionHandle, next);
    if (audioMuted && next > 0.005) {
      profile.audioMuted = false;
      engine.setAudioMute(_sessionHandle, false);
    }
    _saveProfile();
    notifyListeners();
  }

  bool get supportsInputBackendSelection =>
      !viewOnlyLocked && !_viewOnly && engine.supportsInputBackendSelection;

  bool get supportsHidMaestro => engine.supportsHidMaestro;

  void selectInputBackend(RemoteInputBackend backend) {
    final input = _hostStatus.inputBackend;
    if (!supportsInputBackendSelection ||
        _sessionHandle == null ||
        _cancelling ||
        input == null ||
        _hostStatus.extendedDisplay ||
        input.selected == backend) {
      return;
    }
    if (backend != RemoteInputBackend.user) {
      if (!input.allowed || input.restricted) return;
      if (backend == RemoteInputBackend.usbIp && !input.installed) return;
      if (backend == RemoteInputBackend.hidMaestro &&
          (!supportsHidMaestro || input.hidMaestroAvailable != true)) {
        return;
      }
    }
    _releasePhysicalKeys();
    _releaseMouseButtons();
    for (final pending in _tapKeyReleases.values) {
      pending.cancel();
    }
    _tapKeyReleases.clear();
    engine.setInputBackend(_sessionHandle, backend);
  }

  void toggleVirtualSpeaker() {
    if (viewOnlyLocked) return;
    _virtualSpeaker = !_virtualSpeaker;
    profile.virtualSpeaker = _virtualSpeaker;
    _saveProfile();
    _syncVirtualAudio();
    notifyListeners();
  }

  void _syncVirtualAudio() {
    engine.setVirtualAudio(
      _sessionHandle,
      virtualSpeaker: _virtualSpeaker,
      virtualMic: _micEnabled,
    );
  }

  Future<void> toggleMicPassthrough() async {
    final session = _sessionHandle;
    final mode = _hostStatus.micMode;
    if (!canUseMic) return;
    if (_micEnabled) {
      _stopMic();
    } else {
      final epoch = _connectEpoch;
      final generation = ++_micGeneration;
      bool stale() =>
          _isStale(epoch) ||
          _sessionHandle != session ||
          !canUseMic ||
          generation != _micGeneration;
      final granted = isHarmonyOS
          ? await HarmonyPlatform.requestMicrophone()
          : (await Permission.microphone.request()).isGranted;
      if (stale()) return;
      if (!granted) {
        _emitToast(OsmiumI18n.current.grantMicrophoneAccess);
        return;
      }
      final ready = await platformBridge.setMicrophoneAudioSession(true);
      if (stale()) {
        if (ready && !_micEnabled) {
          unawaited(platformBridge.setMicrophoneAudioSession(false));
        }
        return;
      }
      if (!ready || !engine.setMicCaptureEnabled(session, true)) {
        if (ready) unawaited(platformBridge.setMicrophoneAudioSession(false));
        _emitToast(OsmiumI18n.current.canTStartTheMicrophone);
        return;
      }
      _micEnabled = true;
      _syncVirtualAudio();
    }
    if (mode == HostMicMode.virtualInput ||
        (!_micEnabled && profile.micEnabled == true)) {
      profile.micEnabled = _micEnabled;
      _saveProfile();
    }
    notifyListeners();
  }

  void _stopMic() {
    // Cancel pending starts even if control resumes before permission returns.
    _micGeneration++;
    if (!_micEnabled) return;
    _micEnabled = false;
    engine.setMicCaptureEnabled(_sessionHandle, false);
    _syncVirtualAudio();
    unawaited(platformBridge.setMicrophoneAudioSession(false));
  }

  Future<void> _keepAwake(bool enabled) => isHarmonyOS
      ? HarmonyPlatform.keepAwake(enabled)
      : WakelockPlus.toggle(enable: enabled);

  Future<void> togglePointerCapture() async {
    final next = !_pointerCaptureActive;
    if (next && (viewOnlyLocked || _hostStatus.requiresSecureDesktopInput)) return;
    final ok = await platformBridge.setPointerCapture(next);
    if (_disposed || _sessionHandle == null) return;
    // Both platforms report the actual lock through NativePointerCaptureEvent.
    if ((Platform.isIOS || isHarmonyOS) && next && !ok) {
      _emitToast(OsmiumI18n.current.connectAnExternalMouseThatSupportsCapture);
    }
  }

  void _setPointerCaptureActive(bool active) {
    if (_pointerCaptureActive == active) return;
    _pointerCaptureActive = active;
    _capturedMouseRemainderX = 0;
    _capturedMouseRemainderY = 0;
    _externalScrollRemainder = Offset.zero;
    _syncMouseMode();
    notifyListeners();
  }

  static ({int mouseMode, bool hideHostCursor, bool hideOnSecureDesktop})
  resolveMouseModeCommand({
    required ControlMode controlMode,
    required bool pointerCaptureActive,
    required bool viewOnly,
    required bool isExtendedDisplay,
    required bool showsControllerCursor,
  }) {
    final mouseMode = pointerCaptureActive ? 1 : 0;
    if (pointerCaptureActive || viewOnly || isExtendedDisplay) {
      return (
        mouseMode: mouseMode,
        hideHostCursor: false,
        hideOnSecureDesktop: false,
      );
    }
    if (controlMode == ControlMode.precisionMouse) {
      return (
        mouseMode: mouseMode,
        hideHostCursor: showsControllerCursor,
        hideOnSecureDesktop: false,
      );
    }
    return (
      mouseMode: mouseMode,
      hideHostCursor: true,
      hideOnSecureDesktop: true,
    );
  }

  void _syncMouseMode({bool force = false}) {
    final session = _sessionHandle;
    if (session == null || _cancelling || viewOnlyLocked) return;
    final resolved = resolveMouseModeCommand(
      controlMode: _settings.controlMode,
      pointerCaptureActive: _pointerCaptureActive,
      viewOnly: _viewOnly,
      isExtendedDisplay: isExtendedDisplay,
      showsControllerCursor: showsControllerCursor,
    );
    final hideMode = !resolved.hideHostCursor
        ? 0
        : (resolved.hideOnSecureDesktop ? 2 : 1);
    final command = (resolved.mouseMode, hideMode);
    if (!force && _lastMouseMode == command) return;
    _lastMouseMode = command;
    engine.setMouseMode(
      session,
      mouseMode: resolved.mouseMode,
      hideHostCursor: resolved.hideHostCursor,
      hideOnSecureDesktop: resolved.hideOnSecureDesktop,
    );
  }

  /// Stops (or resumes) sending input while keeping the picture live.
  void toggleViewOnly() {
    if (viewOnlyLocked) return;
    if (!_viewOnly) {
      _stopMic();
      setPhysicalKeyboardActive(false);
      _releaseMouseButtons();
      for (final index in _connectedGamepads) {
        engine.sendGamepad(
          _sessionHandle,
          controllerIndex: index,
          connected: true,
          buttonsMask: 0,
          leftTrigger: 0,
          rightTrigger: 0,
          leftThumbX: 0,
          leftThumbY: 0,
          rightThumbX: 0,
          rightThumbY: 0,
        );
      }
      _connectedGamepads.clear();
    }
    _viewOnly = !_viewOnly;
    _sendAuxFeatureConfig();
    _externalScrollRemainder = Offset.zero;
    _syncMouseMode();
    notifyListeners();
  }

  Future<void> _applyStreamOrientation(int mode) {
    _streamOrientationMode = mode;
    return platformBridge.setOrientationLock(_terminalVisible ? 1 : (_layoutEditorLandscape ? 2 : mode));
  }

  Future<void> setLayoutEditorLandscape(bool landscape) async {
    if (_layoutEditorLandscape == landscape) return;
    _layoutEditorLandscape = landscape;
    if (_phase == SessionPhase.streaming && !_cancelling && !_disposed) {
      await _applyStreamOrientation(_streamOrientationMode);
    }
  }

  Future<void> cycleOrientation() async {
    if (_phase != SessionPhase.streaming || _cancelling) return;
    _orientationMode = (_orientationMode + 1) % 3;
    profile.orientationMode = _orientationMode;
    _saveProfile();
    await _applyStreamOrientation(_orientationMode);
    if (!_disposed) notifyListeners();
  }

  bool get canTogglePrivacyScreen {
    final status = _hostStatus;
    return !_viewOnly &&
        status.allowPrivacyScreen &&
        (!status.requiresSecureDesktopInput || status.privacyScreenActive);
  }

  void togglePrivacyScreen() {
    if (!canTogglePrivacyScreen) return;
    final enable = !_hostStatus.privacyScreenActive;
    profile.privacyScreen = enable;
    _saveProfile();
    // Wire SystemActionId values shared with the Windows host.
    sendSystemAction(enable ? 6 : 7);
  }

  /// Re-applies the last session's choices once video flows: the host's
  /// privacy screen needs an active capture.
  void _restoreProfile() {
    if (_profileRestored || !_hasReceivedFirstFrame || _sessionHandle == null) {
      return;
    }
    _profileRestored = true;
    if (isExtendedDisplay) return;
    final preferred = profile.displayIndex;
    final displays = _hostStatus.displays;
    if (preferred != null && preferred >= 0 && displays.isNotEmpty) {
      final key = profile.displayKey;
      final match = key == null
          ? displays.where((d) => d.index == preferred).firstOrNull
          : displays.where((d) => d.displayKey == key).singleOrNull;
      final target = match ??
          displays.where((d) => d.isPrimary).firstOrNull ??
          displays.first;
      if (target.index != _hostStatus.activeDisplayIndex) {
        switchDisplay(target.index, remember: false);
      }
    }
    if (profile.privacyScreen == true &&
        canTogglePrivacyScreen &&
        !_hostStatus.privacyScreenActive) {
      sendSystemAction(6);
    }
    final speaker = profile.virtualSpeaker;
    if (speaker != null && speaker != _virtualSpeaker) toggleVirtualSpeaker();
    if (_micGeneration == _micGenerationAtConnect &&
        _hostStatus.micMode == HostMicMode.virtualInput &&
        profile.micEnabled == true &&
        !_micEnabled) {
      unawaited(toggleMicPassthrough());
    }
  }

  void sendSystemAction(int action) {
    if (viewOnlyLocked) return;
    engine.sendSystemAction(_sessionHandle, action);
  }

  Future<void> _rebindSurfaceForRecovery() async {
    final session = _sessionHandle;
    final epoch = _connectEpoch;
    if (_isStale(epoch) || session == null) return;
    final handleId = await platformBridge.rebindSurface();
    if (_isStale(epoch) || _sessionHandle != session) return;
    _sessionDebugLog?.record('surface_rebind', {'success': handleId != 0});
    if (handleId == 0) return;
    _surfaceHandleId = handleId;
    engine.updateSurface(session, handleId);
  }

  void requestIdr() {
    if (_sessionHandle == null) return;
    _sessionDebugLog?.record('manual_video_refresh');
    if (_surfaceHandleId == 0) {
      unawaited(_rebindSurfaceForRecovery());
    }
    engine.requestIdr(_sessionHandle);
  }

  void _sendAuxFeatureConfig() {
    if (_lanChannel != null && !_sessionEstablished) return;
    _auxChannel?.sendFeatureConfig(
      signOutAfterSession: _canSendSignOut && signOutAfterSession,
      sharedClipboard: !_viewOnly && _settings.sharedClipboardEnabled,
      fileTransfer: !_viewOnly && _lanChannel == null && _settings.fileTransferEnabled,
      requestDesktopWallpaper: !_viewOnlyLocked && _lanChannel != null && onDesktopWallpaperReceived != null,
      clipboardInlineMb: _settings.clipboardInlineMb,
    );
  }

  Future<void> _watchLocalClipboard(AuxTransferChannel channel) async {
    if (_checkingClipboard || _disposed || _cancelling || _viewOnly ||
        !identical(_auxChannel, channel)) {
      return;
    }
    bool ready() => _hasReceivedFirstFrame &&
        channel.clipboardSharingActive && channel.peerSupportsRawClipboard;
    if (!_settings.sharedClipboardEnabled || (_hasReceivedFirstFrame && !ready())) {
      _observedClipboardRevision = null;
      return;
    }
    if (_observedClipboardRevision != null && !ready()) return;

    _checkingClipboard = true;
    try {
      final generation = _clipboardGeneration;
      final revision = await platformBridge.clipboardRevision();
      if (revision == null ||
          generation != _clipboardGeneration ||
          !identical(_auxChannel, channel) ||
          !_settings.sharedClipboardEnabled) {
        return;
      }
      final previous = _observedClipboardRevision;
      if (previous == null || ready()) _observedClipboardRevision = revision;
      if (previous != null && previous != revision && ready()) {
        unawaited(_pushLocalClipboard(automatic: true));
      }
    } on Exception {
      // A native clipboard is only readable while the system grants this window access.
    } finally {
      _checkingClipboard = false;
    }
  }

  Future<void> pushLocalClipboard() => _pushLocalClipboard();

  Future<void> _pushLocalClipboard({bool automatic = false}) async {
    final channel = _auxChannel;
    if (_viewOnly || channel == null || !_settings.sharedClipboardEnabled) return;
    if (!channel.clipboardSharingActive) {
      if (!automatic) _setClipboardStatus(ClipboardTransferPhase.disabled);
      return;
    }
    if (!channel.peerSupportsRawClipboard) {
      if (!automatic) _setClipboardStatus(ClipboardTransferPhase.failed);
      return;
    }
    final copiedAt = DateTime.now().millisecondsSinceEpoch;
    final generation = ++_clipboardGeneration;
    if (!automatic) {
      channel.replaceLocalClipboardSelection();
      _setClipboardStatus(ClipboardTransferPhase.syncing);
    }
    bool isCurrent() =>
        !_disposed &&
        generation == _clipboardGeneration &&
        identical(_auxChannel, channel) &&
        channel.clipboardSharingActive &&
        channel.peerSupportsRawClipboard;
    try {
      final content = await platformBridge.readLocalClipboardContent(
        maxBytes: channel.clipboardLimitBytes,
      );
      if (!isCurrent()) return;
      if (content?['tooLarge'] == true) {
        _setClipboardStatus(ClipboardTransferPhase.tooLarge);
        return;
      }
      final revision = content?['revision'];
      if (content == null || revision is! int || content['formats'] is! Map) {
        if (!automatic || _clipboardStatus == ClipboardTransferPhase.syncing) {
          _setClipboardStatus(ClipboardTransferPhase.failed);
        }
        return;
      }
      _observedClipboardRevision = revision;
      if (automatic) {
        channel.replaceLocalClipboardSelection();
        _setClipboardStatus(ClipboardTransferPhase.syncing);
      }
      final sent = await channel.sendClipboardSnapshot(
        content,
        isCurrent,
        copiedAt: copiedAt,
        revision: revision,
        ownsClipboard: () async =>
            await platformBridge.clipboardRevision() == revision,
      );
      if (!sent &&
          isCurrent() &&
          _clipboardStatus == ClipboardTransferPhase.syncing) {
        _setClipboardStatus(ClipboardTransferPhase.failed);
      }
    } on Exception {
      if (isCurrent() && (!automatic || _clipboardStatus == ClipboardTransferPhase.syncing)) {
        _setClipboardStatus(ClipboardTransferPhase.failed);
      }
    }
  }

  bool get canSendFiles =>
      !_viewOnly && !_cancelling && _auxChannel?.canSendFile == true;

  Future<bool> sendFile(File file, {String? fileName}) async {
    if (!canSendFiles) return false;
    return _auxChannel!.sendFile(file, fileName: fileName);
  }

  bool sendFileBytes(Uint8List bytes, String fileName) {
    if (!canSendFiles) return false;
    return _auxChannel!.sendFileBytes(bytes, fileName);
  }

  /// Starts one port mapping rule; null means the tunnel is listening.
  Future<String?> startPortMapping(PortMappingRule rule) async {
    if (viewOnlyLocked) return OsmiumI18n.current.viewOnly;
    final client = _portMapping;
    if (client == null) return OsmiumI18n.current.theRemoteSessionEnded;
    return client.start(rule);
  }

  void stopPortMapping(String ruleId) => _portMapping?.stop(ruleId);

  bool isPortMappingEnabled(String ruleId) =>
      !viewOnlyLocked && (_portMapping?.isEnabled(ruleId) ?? false);

  Future<void> disconnect({
    bool notifySignaling = true,
    bool resetState = true,
  }) async {
    if (resetState || notifySignaling || _disposed) {
      _recovery.reset();
      _resumeAttempts = 0;
      _resumeMappings = const [];
    }
    _cancelling = true;
    await _cleanupNative(notifySignaling: notifySignaling);
    if (resetState && !_disposed) {
      _phase = SessionPhase.idle;
      _statusText = '';
      _errorMessage = null;
      notifyListeners();
    }
  }

  void _stopRelayCountdown() {
    _relayCountdown?.cancel();
    _relayCountdown = null;
  }

  Future<void> _cleanupNative({required bool notifySignaling}) {
    _cancelDisplaySwitch();
    _pinAutofill?.stop();
    setPhysicalKeyboardActive(false);
    _stopRelayCountdown();
    if (notifySignaling) _sendSessionEnd('CLIENT_CLOSED', failed: false);
    final pending = _cleanupFuture;
    if (pending != null) return pending;
    if (_hasReceivedFirstFrame) {
      unawaited(platformBridge.setRemotePlayback(_sessionId, active: false));
    }
    final debugLog = _sessionDebugLog;
    _sessionDebugLog = null;
    if (debugLog != null) {
      final session = _sessionHandle;
      if (session != null) {
        _recordDebugSample(debugLog, engine.getStats(session), force: true);
      }
      debugLog.record('session_closed', {'phase': _phase.name});
    }
    final savedLog = debugLog?.close();
    return _cleanupFuture = _releaseNative().whenComplete(() async {
      try {
        await savedLog;
      } finally {
        _cleanupFuture = null;
      }
    });
  }

  Future<void> _releaseNative() async {
    _floatingActive = false;
    _floatingDrag = false;
    _lanChannel?.close();
    _lanChannel = null;
    _stopMic();
    _clipboardWatch?.cancel();
    _clipboardWatch = null;
    _clipboardHintTimer?.cancel();
    _clipboardHintTimer = null;
    _clipboardGeneration++;
    unawaited(platformBridge.cancelPendingClipboardWrite());
    _clipboardStatus = ClipboardTransferPhase.idle;
    _portMapping?.dispose();
    _portMapping = null;
    _auxChannel?.dispose();
    _auxChannel = null;

    final textureId = _textureId;
    final clearFrameRate = textureId == null
        ? null
        : platformBridge.setVideoFrameRate(textureId: textureId, fps: 0);
    final restoreOrientation = platformBridge.setOrientationLock(0);
    _eventPollTimer?.cancel();
    _eventPollTimer = null;
    _clearSuperScreenRequest();
    _hostDisplayScale = null;
    _clearPendingHostDisplayScale();
    _textFocusTimer?.cancel();
    _textFocusTimer = null;
    _textFocusAnswered = false;
    _textFocus = HostTextFocus.none;
    _remoteCursorShape = 32512;
    _lastMouseMode = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _mainlandP2pTimer?.cancel();
    _mainlandP2pTimer = null;
    _videoCommunityRelay?.close();
    _videoCommunityRelay = null;
    _sessionRelayToken = null;
    _relayPreferred = false;
    _directUpgradeOff = false;
    _upgradeStunHost = null;
    _upgradeStunPort = 0;
    _leavingRelay = false;
    _relaySwitchPending = false;
    _relayBound.clear();
    _relayPumpTimer?.cancel();
    _relayPumpTimer = null;
    _relaySilenceTimer?.cancel();
    _relaySilenceTimer = null;
    _videoRouteTimer?.cancel();
    _videoRouteTimer = null;
    _videoRelayLocation = '';

    await _nativeInputSub?.cancel();
    _nativeInputSub = null;
    await _sessionEndSub?.cancel();
    _sessionEndSub = null;
    await _relayBitrateSub?.cancel();
    _relayBitrateSub = null;
    await _sessionEstablishedSub?.cancel();
    _sessionEstablishedSub = null;
    await _auxFilesSub?.cancel();
    _auxFilesSub = null;
    await _auxWallpaperSub?.cancel();
    _auxWallpaperSub = null;
    await _auxProgressSub?.cancel();
    _auxProgressSub = null;

    // An Android capture request can still be pending when the stream ends.
    if (_pointerCaptureActive || (Platform.isAndroid && _sessionHandle != null)) {
      _pointerCaptureActive = false;
      await platformBridge.setPointerCapture(false);
    }
    _externalScrollRemainder = Offset.zero;

    _releaseMouseButtons();
    _connectedGamepads.clear();
    for (final release in _tapKeyReleases.values) {
      release.cancel();
    }
    _tapKeyReleases.clear();
    if (_sessionHandle != null) {
      inkBoard.stop();
      engine.stopSession(_sessionHandle);
      _sessionHandle = null;
    }

    try {
      await _relayWs?.close().timeout(const Duration(seconds: 1));
    } catch (_) {}
    _relayWs = null;

    final transport = _transportHandle;
    _transportHandle = null;
    if (transport != null) {
      // An Isolate.run FFI call may still hold this transport. Defer the
      // destroy until it returns; _runTransportOp performs it from its finally.
      if (_nativeOpsInFlight.contains(transport.address)) {
        _deferredTransportDestroy[transport.address] = transport;
      } else {
        engine.destroyTransport(transport);
      }
    }

    if (_keyPair != null) {
      engine.destroyKeyPair(_keyPair!.handle);
      _keyPair = null;
    }

    if (textureId != null) {
      _textureId = null;
      _surfaceHandleId = 0;
      await platformBridge.destroySurface(textureId);
    }

    await restoreOrientation;
    await clearFrameRate;
    await platformBridge.setImmersiveMode(false);
    try {
      await _keepAwake(false);
    } catch (_) {}
  }

  @override
  void dispose() {
    inkBoard.dispose();
    _disposed = true;
    _displaySwitch.dispose();
    unawaited(_defaultNetwork?.cancel());
    disconnect(notifySignaling: true, resetState: false);
    super.dispose();
  }
}

class _TimeoutSentinel {
  const _TimeoutSentinel();
}

class _SignalingLostSentinel {
  const _SignalingLostSentinel();
}


import 'dart:async';
import 'package:osmium_network/remote_ink.dart';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:osmium_network/feedback.dart';
import 'package:osmium_network/https_channel.dart';
import 'package:flutter/foundation.dart';
import 'package:osmium_network/lan_channel.dart';
import 'package:osmium_network/lan_client.dart';
import 'package:osmium_network/lan_network.dart';
import 'package:osmium_network/mainland_p2p_monitor.dart';
import 'package:osmium_network/session_recovery.dart';

import '../../core/strings.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/input/hid_key_map.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/gamepad_mapping.dart';
import '../../core/models/host_status.dart';
import '../../core/models/osmium_settings.dart';
import '../../core/models/remote_session_profile.dart';
import '../engine/osmium_engine.dart';
import '../engine/platform_bridge.dart';
import '../network/lan_media.dart';
import 'gamepad_mouse.dart';
import '../signaling/signaling_client.dart';
import 'aux_channel.dart';
import 'community_relay_connection.dart';
import 'host_session_controller.dart';
import 'lock_pin.dart';
import 'relay_packets.dart';
import 'session_clipboard.dart';
import 'standalone_file_channel.dart';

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
    this.fileTransferOnly = false,
    this.targetOsVersion = '',
    this.extendedDisplayWidth = 0,
    this.extendedDisplayHeight = 0,
    this.extendedDisplayRefreshRate = 0,
    this.extendedDisplayInviteId = '',
  });

  final String targetDeviceId;
  final String targetDeviceName;
  final QuickLaunchAppDto? quickLaunch;
  final LanPeer? lanPeer;
  final String accessCode;
  final bool sameAccount;
  final bool viewOnly;
  final bool openTerminal;
  final bool extendedDisplay;
  final bool fileTransferOnly;
  final String targetOsVersion;
  final int extendedDisplayWidth;
  final int extendedDisplayHeight;
  final int extendedDisplayRefreshRate;
  final String extendedDisplayInviteId;
}

/// Runs one FFI call that owns a native transport. Production defers it to a
/// worker isolate; tests run it inline against a fake engine.
typedef TransportOpRunner = Future<T> Function<T>(
  int transportAddr,
  FutureOr<T> Function() op,
);

/// Runs a transport-independent FFI call (STUN gather / socket bind).
typedef EngineOpRunner = Future<T> Function<T>(FutureOr<T> Function() op);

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

(bool, int, String) Function() _connectPeerOp(
  OsmiumEngine Function() engineFactory,
  int transportAddr,
  Uint8List sessionToken,
  String peerCandidatesJson,
  int timeoutMs,
) => () {
  final res = engineFactory().connectPeerP2P(
    transport: Pointer<Void>.fromAddress(transportAddr),
    sessionToken16: sessionToken,
    peerCandidatesJson: peerCandidatesJson,
    timeoutMs: timeoutMs,
  );
  return (res.success, res.route, res.endpoint);
};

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

String get _accountRequiredText => appStrings.accountRequiredForSession;
String get _captchaRequiredText => appStrings.dailySessionLimit;

/// Mirrors Windows `P2PCoordinator.FormatReject` (zh-CN strings).
String formatConnectReject(
  ConnectRejectEvent rej, {
  String targetOsVersion = '',
  bool fileTransferOnly = false,
}) {
  final remoteDisabled = fileTransferOnly
      ? appStrings.enableTargetFileTransfer
      : appStrings.targetDeviceHasDisabledRemoteControl;
  final code = rej.code.trim().toUpperCase();
  if (int.tryParse(code) == OsmiumErrorCode.versionUnsupported ||
      code == 'VERSION_INCOMPATIBLE' ||
      code == 'VERSION_UNSUPPORTED' ||
      rej.reason.trim().toUpperCase() == 'VERSION_INCOMPATIBLE') {
    return appStrings.incompatibleRemoteVersions;
  }
  switch (int.tryParse(code)) {
    case OsmiumErrorCode.accountAuthRequired:
      return _accountRequiredText;
    case OsmiumErrorCode.accountLocked:
      return appStrings.accountLockedHint;
    case OsmiumErrorCode.blacklistedByHost:
      return appStrings.blacklistedByHost;
    case OsmiumErrorCode.captchaRequired:
      return _captchaRequiredText;
    case OsmiumErrorCode.connectCooldown:
      final waitSeconds = max(1, (max(1000, rej.cooldownMs) / 1000).ceil());
      return appStrings.reconnectCooldown(waitSeconds);
    case OsmiumErrorCode.deviceOffline:
      return appStrings.theTargetDeviceIsCurrentlyOffline;
    case OsmiumErrorCode.remoteDisabled:
      return remoteDisabled;
    case OsmiumErrorCode.selfConnect:
      return appStrings.cannotConnectToThisDeviceItself;
    case OsmiumErrorCode.reverseSession:
      return reverseSessionMessage;
    case OsmiumErrorCode.rateLimited:
      return appStrings.tooManyRequestsPleaseTryAgainShortly;
  }

  // Host-originated string codes; the host sends English reasons.
  switch (code) {
    case 'REMOTE_DISABLED':
      return remoteDisabled;
    case 'FILE_TRANSFER_DISABLED':
    case 'FILE_TRANSFER_NOT_ALLOWED':
      final platform = targetOsVersion.trim().toLowerCase();
      if (platform.contains('windows')) {
        return appStrings.enableWindowsFileTransfer;
      }
      if (platform.startsWith('mac') || platform.startsWith('os x')) {
        return appStrings.onTheMacHostChooseAFolderUnder;
      }
      return appStrings.hostTransferPermissionHint;
    case 'FILE_TRANSFER_P2P_REQUIRED':
      return fileWorkspaceP2pFailure;
    case 'FILE_TRANSFER_UNSUPPORTED':
      return appStrings.theDeviceDidNotAcceptTheFileChannel;
    case 'ENCRYPTION_MISMATCH':
      return appStrings.hostEncryptionMismatch;
    case 'INVALID_ACCESS_CODE':
      return appStrings.incorrectAccessCode;
    case 'HOST_BUSY':
      return appStrings.targetAlreadyControlled;
    case 'USER_DECLINED':
      return appStrings.theOtherSideDeclinedThisConnection;
    case 'APPROVAL_TIMEOUT':
      return appStrings.peerResponseTimeout;
    case 'VIRTUAL_DISPLAY_DRIVER_UNAVAILABLE':
      return appStrings.virtualDisplayRequirements;
    case 'VIRTUAL_DISPLAY_PLUG_FAILED':
      return appStrings.virtualDisplayCreationFailed;
    case 'EXTENDED_DISPLAY_SAME_ACCOUNT_REQUIRED':
      return appStrings.extendedDisplaySameAccount;
    case 'EXTENDED_DISPLAY_UNSUPPORTED_PLATFORM':
      return appStrings.thisDeviceDoesNotSupportWirelessDisplays;
    case 'HOST_START_FAILED':
      return appStrings.couldNotStartTheExtendedDisplayStream;
  }

  if (rej.reason.trim().isNotEmpty) return rej.reason.trim();
  return rej.code.trim().isEmpty ? appStrings.theHostDeclinedTheConnection : appStrings.connectionRejectedReason(rej.code.trim());
}

class RemoteSessionController extends ChangeNotifier {
  RemoteSessionController({
    required this.engine,
    required this.platformBridge,
    required this.signaling,
    required OsmiumSettings initialSettings,
    this._host,
    this.feedbackJournal,
    RemoteSessionProfile? profile,
    this.onProfileChanged,
    this.solveCaptcha,
    this.refreshAuthToken,
    this.recoveryToken,
    this.onDesktopWallpaperReceived,
    this.isSessionFocused,
    this.isClipboardLocked,
    this.lockPinStore,
    OsmiumEngine Function()? isolateEngineFactory,
    TransportOpRunner? transportOpRunner,
    EngineOpRunner? engineOpRunner,
  }) : _settings = initialSettings.forDecoder,
       profile = profile ?? RemoteSessionProfile(),
       _isolateEngineFactory = isolateEngineFactory ?? OsmiumEngine.new,
       _transportOpRunner = transportOpRunner ?? _defaultTransportOpRunner,
       _engineOpRunner = engineOpRunner ?? _defaultEngineOpRunner;

  final OsmiumEngine engine;
  final PlatformBridge platformBridge;
  final SignalingClient signaling;
  final HostSessionController? _host;
  final FeedbackJournal? Function()? feedbackJournal;
  FeedbackJournal? _feedback;
  VoidCallback? _releaseControllerSession;

  final ConnectCaptchaSolver? solveCaptcha;
  final Future<String?> Function()? refreshAuthToken;
  final Future<String?> Function()? recoveryToken;
  final bool Function()? isSessionFocused;
  final bool Function()? isClipboardLocked;
  final LockPinStore? lockPinStore;
  LockPinAutofill? _pinAutofill;

  bool get canConfigureLockPin =>
      _pinAutofill != null &&
      lockPinStore?.current == true &&
      _phase == SessionPhase.streaming &&
      !_cancelling &&
      !_disposed &&
      !_viewOnly &&
      !isExtendedDisplay &&
      _hostStatus.lockPinSupported;

  void cancelLockPin() => _pinAutofill?.cancelPending();
  final void Function(String deviceId, Uint8List wallpaperBytes)?
  onDesktopWallpaperReceived;
  final OsmiumEngine Function() _isolateEngineFactory;
  final TransportOpRunner _transportOpRunner;
  final EngineOpRunner _engineOpRunner;

  OsmiumSettings _settings;
  OsmiumSettings get settings => _settings;

  /// Choices from earlier sessions with this host; updated as the user changes them.
  final RemoteSessionProfile profile;
  final void Function(RemoteSessionProfile profile)? onProfileChanged;
  bool _profileRestored = false;

  void _saveProfile() => onProfileChanged?.call(profile);

  bool get _canSendSignOut =>
      !isExtendedDisplay && !_viewOnlyLocked &&
      (_mappingEncrypted || _lanChannel != null) &&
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
    _publishAuxSettings();
    notifyListeners();
  }

  RemoteOsdLayout get osdLayout => profile.osdLayout ?? const RemoteOsdLayout();

  void updateOsdLayout(RemoteOsdLayout next) {
    final normalized = next.isEmpty ? null : next;
    if (profile.osdLayout == normalized) return;
    profile.osdLayout = normalized;
    _saveProfile();
    notifyListeners();
  }

  void resetOsdLayout() => updateOsdLayout(const RemoteOsdLayout());

  SessionPhase _phase = SessionPhase.idle;
  SessionPhase get phase => _phase;

  String _statusText = '';
  String get statusText =>
      reconnecting && recoverySeconds > 0 ? '$_statusText  ${recoverySeconds}s' : _statusText;
  Timer? _relayCountdown;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  AccountChallengeInfo? _pendingCaptcha;
  AccountChallengeInfo? get pendingCaptcha => _pendingCaptcha;

  final _recovery = SessionRecovery();
  bool get reconnecting => _recovery.active && !_hasReceivedFirstFrame;
  int get recoverySeconds => _recovery.elapsedSeconds;
  int _attemptNetwork = 0;
  int _resumeAttempts = 0;

  SessionConnectRequest? _request;
  SessionConnectRequest? get request => _request;
  bool get isExtendedDisplay =>
      _request?.extendedDisplay == true || _hostStatus.extendedDisplay;

  static ({int width, int height, int refreshRate})
  resolveNativeExtendedDisplaySpec() {
    try {
      final views = PlatformDispatcher.instance.views;
      if (views.isNotEmpty) {
        final view = views.first;
        final display = view.display;
        final dpr = display.devicePixelRatio > 0
            ? display.devicePixelRatio
            : (view.devicePixelRatio > 0 ? view.devicePixelRatio : 1.0);
        final rawSize =
            (display.size.width > 0 && display.size.height > 0)
                ? display.size
                : view.physicalSize;
        final logicalW = (rawSize.width / dpr).round();
        final logicalH = (rawSize.height / dpr).round();
        if (logicalW > 0 && logicalH > 0) {
          final w = logicalW.clamp(320, OsmiumConstants.maxStreamWidth) & ~1;
          final h = logicalH.clamp(320, OsmiumConstants.maxStreamHeight) & ~1;
          final hz = display.refreshRate > 0
              ? display.refreshRate.round().clamp(30, OsmiumConstants.maxStreamFps)
              : 60;
          final size = OsmiumConstants.fitDecoderResolution(w, h);
          return (width: size.$1, height: size.$2, refreshRate: hz);
        }
      }
    } catch (_) {}
    return (width: 1920, height: 1080, refreshRate: 60);
  }

  String _sessionId = '';
  LanChannel? _lanChannel;
  String _hostName = '';
  String get hostName =>
      _hostName.isNotEmpty ? _hostName : (_request?.targetDeviceName ?? '');

  int? _textureId;
  int? get textureId => _textureId;
  NativeVideoGeometryEvent? _videoGeometry;
  NativeVideoGeometryEvent? get videoGeometry => _videoGeometry;


  int _surfaceHandleId = 0;

  SessionStatsSnapshot _stats = const SessionStatsSnapshot();
  SessionStatsSnapshot get stats => _stats;
  final _osdAverager = SessionStatsAverager();
  SessionStatsSnapshot _osdStats = const SessionStatsSnapshot();
  SessionStatsSnapshot get osdStats => _osdStats;
  bool _weakNetwork = false;
  bool get weakNetwork =>
      _phase == SessionPhase.streaming && _hasReceivedFirstFrame && _weakNetwork;

  HostSessionStatusDto _hostStatus = const HostSessionStatusDto();
  ({int requested, int max})? _shownWindowsFpsLimit;
  HostSessionStatusDto get hostStatus => _hostStatus;

  HostSystemDisplayDto? _systemDisplay;
  HostSystemDisplayDto? get systemDisplay => _systemDisplay;

  static const Duration virtualDisplayRequestTimeout = Duration(seconds: 20);
  int _nextVirtualDisplayRequest = 0;
  int _pendingVirtualDisplayRequest = 0;
  Timer? _virtualDisplayTimeoutTimer;

  HostSessionVirtualDisplayDto? get sessionVirtualDisplay =>
      (_viewOnly || isExtendedDisplay) ? null : _hostStatus.sessionVirtualDisplay;

  bool get isViewingSessionVirtualDisplay =>
      _hostStatus.isViewingSessionVirtualDisplay;

  bool get sessionVirtualDisplayPending => _pendingVirtualDisplayRequest != 0;

  bool get hasSuperScreen =>
      !viewOnlyLocked && _request?.sameAccount == true && _request?.lanPeer == null &&
      sessionVirtualDisplay?.canOfferSuperScreen == true;

  bool get canUseSessionVirtualDisplay =>
      !_viewOnly &&
      !isExtendedDisplay &&
      _phase == SessionPhase.streaming &&
      _sessionHandle != null &&
      _hostStatus.sessionVirtualDisplay != null &&
      !_hostStatus.requiresSecureDesktopInput &&
      _pendingVirtualDisplayRequest == 0;

  bool get canChangeHostDisplay {
    final d = _systemDisplay;
    return d != null &&
        d.isValid &&
        !_viewOnly &&
        !isExtendedDisplay &&
        (!isViewingSessionVirtualDisplay || sessionVirtualDisplay?.exclusive == true) &&
        _phase == SessionPhase.streaming &&
        _sessionHandle != null &&
        d.index == _hostStatus.activeDisplayIndex &&
        !_hostStatus.requiresSecureDesktopInput;
  }

  HostTextFocus _textFocus = HostTextFocus.none;
  HostTextFocus get textFocus => _textFocus;
  bool _textFocusAnswered = false;
  Timer? _textFocusTimer;

  int _remoteCursorShape = 32512;
  int get remoteCursorShape => _remoteCursorShape;

  bool _audioMuted = false;
  int _audioVolumePercent = 100;
  int _volumeBeforeMute = 100;
  bool _windowFocused = true;
  bool _hiddenByBossKey = false;
  bool get audioMuted => _audioMuted;
  bool get hiddenByBossKey => _hiddenByBossKey;
  int get audioVolumePercent => _audioMuted ? 0 : _audioVolumePercent;

  void setBossKeyHidden(bool hidden) {
    if (_hiddenByBossKey == hidden) return;
    _hiddenByBossKey = hidden;
    if (hidden) {
      _resetGamepadMouse();
      releaseHeldInput();
      if (_pointerCaptureActive) {
        _smartMouseCaptured = false;
        _pointerCaptureActive = false;
        unawaited(platformBridge.setPointerCapture(false));
        _syncMouseMode();
      }
    }
    _updateAudioMute();
    notifyListeners();
  }

  void setWindowFocused(bool focused) {
    if (_windowFocused == focused) return;
    _windowFocused = focused;
    if (!focused) {
      _resetGamepadMouse();
      if (_smartMouseCaptured && _pointerCaptureActive) {
        _smartMouseCaptured = false;
        unawaited(_setSmartPointerCapture(false));
      }
    } else if (_settings.smartMouse) {
      _applySmartMouse(_hostStatus);
    }
    if (_settings.muteOnFocusLoss) _updateAudioMute();
  }

  void _updateAudioMute() {
    final muted =
        _audioMuted ||
        _hiddenByBossKey ||
        (_settings.muteOnFocusLoss && !_windowFocused);
    engine.setAudioMute(_sessionHandle, muted);
    engine.setAudioVolume(
      _sessionHandle,
      muted ? 0.0 : _audioVolumePercent / 100.0,
    );
  }

  bool _virtualSpeaker = false;
  bool _speakerPreferenceApplied = false;
  bool get virtualSpeaker => _virtualSpeaker;
  bool get canToggleVirtualSpeaker =>
      !isExtendedDisplay &&
      !viewOnly &&
      hostStatus.inputAllowed &&
      hostStatus.supportsSpeakerToggle;

  bool _micEnabled = false;
  int _micGeneration = 0;
  int _micGenerationAtConnect = 0;
  bool get micEnabled => _micEnabled;
  bool get canUseMic =>
      !isExtendedDisplay &&
      !_viewOnly &&
      !viewOnlyLocked &&
      !_cancelling &&
      _sessionHandle != null &&
      _hostStatus.supportsMic;
  bool get canSendFiles => !_viewOnly && _auxChannel?.canSendFile == true;

  bool _pointerCaptureActive = false;
  bool get pointerCaptureActive => _pointerCaptureActive;
  bool _smartMouseCaptured = false;
  bool _smartMouseManualPause = false;
  int _lastSmartMouseSeq = 0;
  bool get smartMouseEnabled => _settings.smartMouse;

  bool _viewOnly = false;
  bool get viewOnly => _viewOnly;

  // Only a new handshake can restore a denied input grant.
  bool _viewOnlyLocked = false;
  bool get viewOnlyLocked => _viewOnlyLocked || !_hostStatus.inputAllowed;

  AuxTransferProgressEvent? _lastTransferProgress;
  AuxTransferProgressEvent? get lastTransferProgress => _lastTransferProgress;

  String? lastReceivedFile;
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
  final _relayBound = <int>{};
  HttpsChannel? _relayWs;
  Timer? _relayPumpTimer;
  Timer? _relaySilenceTimer;
  Timer? _videoRouteTimer;
  bool get _isVideoOnRelay => engine.getTransportRoute(_transportHandle) == 4;
  String _videoRelayLocation = '';
  String get videoRelayLocation => _videoRelayLocation;
  Timer? _eventPollTimer;
  Timer? _statsTimer;
  Timer? _mainlandP2pTimer;
  bool _relaySwitchPending = false;
  void Function()? _refreshRelayProbe;
  Timer? _firstFrameTimer;

  bool _mappingEncrypted=false;
  AuxTransferChannel? get mappingChannel =>
      _mappingEncrypted && _phase==SessionPhase.streaming && _hasReceivedFirstFrame &&
      !_viewOnly && !_cancelling && !_disposed ? _auxChannel : null;
  AuxTransferChannel? get shellChannel =>
      (_mappingEncrypted || (_lanChannel != null && _sessionEstablished)) &&
      !isExtendedDisplay && _phase == SessionPhase.streaming && _hasReceivedFirstFrame &&
      !_viewOnly && !_cancelling && !_disposed ? _auxChannel : null;
  bool get mappingRelay=>_transportHandle!=null && _isVideoOnRelay;
  AuxTransferChannel? _auxChannel;
  StreamSubscription<NativeInputEvent>? _nativeInputSub;
  final _gamepads = <int, NativeGamepadEvent>{};
  final _startTaps = <int, Timer>{};
  late final _gamepadMouse = GamepadMouse(
    onActivate: (index) => _sendGamepad(index, _gamepads[index], neutral: true),
    move: sendRelativeMouse,
    button: (button, down) =>
        sendMouseButton(_settings.swapMouseButtons ? 4 - button : button, down),
    scroll: (dx, dy) {
      final sign = _settings.reverseScroll ? -1 : 1;
      sendMouseWheel(dx: dx * sign, dy: dy * sign);
    },
  );
  StreamSubscription<(String, String)>? _sessionEndSub;
  StreamSubscription<String>? _relayBitrateSub;
  StreamSubscription<String>? _sessionEstablishedSub;
  SessionClipboard? _clipboard;
  SessionClipboard? get clipboard =>
      _hasReceivedFirstFrame && !_viewOnly && !_cancelling ? _clipboard : null;
  bool get clipboardSharingPaused => !_settings.shareClipboard;
  // Focus only decides whether the local host should pause its own watcher.
  // Every enabled controller session can sync locally originated copies.
  bool get watchesLocalClipboard => canPushClipboard && isSessionFocused?.call() == true;
  bool get _canShareClipboard =>
      _hasReceivedFirstFrame && !_viewOnly && !_cancelling && _settings.shareClipboard &&
      (_lanChannel == null || _sessionEstablished) &&
      _host?.windowLocked != true && isClipboardLocked?.call() != true;
  bool get canPushClipboard => _canShareClipboard && _auxChannel?.canSendClipboard == true;
  StreamSubscription<List<String>>? _auxFilesSub;
  StandaloneFileChannel? _standaloneFileChannel;
  AuxTransferChannel? get standaloneWorkspace => _standaloneFileChannel?.aux;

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

  void _emitToast(String msg) {
    _toastMessage = msg;
    notifyListeners();
  }

  void _showWindowsFpsLimitNotice() {
    if (!_hasReceivedFirstFrame) return;
    final limit = _hostStatus.windowsFpsLimit;
    if (limit == null ||
        (!isExtendedDisplay && limit.requested != _settings.desiredFps)) {
      _shownWindowsFpsLimit = null;
      return;
    }
    if (limit == _shownWindowsFpsLimit) return;
    _shownWindowsFpsLimit = limit;
    _emitToast(
      appStrings.windowsFrameRateLimit(limit.requested, limit.max),
    );
  }

  void showQuickLaunchProgress(String title, String stage, {bool failed = false}) {
    if (_disposed) return;
    _errorMessage = failed ? stage : null;
    _setPhase(failed ? SessionPhase.failed : SessionPhase.idle, failed ? stage : '$title\n$stage');
  }

  void _setPhase(SessionPhase next, String label) {
    if (_disposed) return;
    if (next != SessionPhase.connectingRelay) _stopRelayCountdown();
    _phase = next;
    if (next == SessionPhase.streaming) _feedback?.mark(5);
    _statusText = label;
    notifyListeners();
  }

  Future<void> connect(SessionConnectRequest req, {required String ltoken}) async {
    _recovery.reset();
    _resumeAttempts = 0;
    final host = _host;
    if (!req.fileTransferOnly && host != null && _releaseControllerSession == null) {
      final release = host.reserveControllerSession(req.targetDeviceId);
      if (release == null) {
        _fail(reverseSessionMessage);
        return;
      }
      _releaseControllerSession = release;
    }

    try {
      await _connect(req, ltoken: ltoken, captchaRetried: false, authRetried: false);
    } finally {
      if (_phase != SessionPhase.streaming && !_recovery.active) _clearControllerSession();
    }
  }

  void _clearControllerSession() {
    _releaseControllerSession?.call();
    _releaseControllerSession = null;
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
    _feedback?.finish();
    _feedback = req.fileTransferOnly ? null : feedbackJournal?.call();
    _attemptNetwork = _recovery.revision;
    _recovery.watch(_networkChanged);
    var relayOnly = !req.fileTransferOnly && _settings.relayOnly;
    final allowRecoveryRelay = relayOnly || !_recovery.recoveringLan;
    _cancelling = false;
    _request = req;
    _hostName = req.targetDeviceName;
    _viewOnly = req.viewOnly;
    _viewOnlyLocked = req.viewOnly;
    _hostStatus = const HostSessionStatusDto();
    _systemDisplay = null;
    _pendingVirtualDisplayRequest = 0;
    _virtualDisplayTimeoutTimer?.cancel();
    _virtualDisplayTimeoutTimer = null;
    _shownWindowsFpsLimit = null;
    _virtualSpeaker = false;
    _speakerPreferenceApplied = false;
    _errorMessage = null;
    _pendingCaptcha = null;
    _hasReceivedFirstFrame = false;
    _profileRestored = false;
    _micGenerationAtConnect = _micGeneration;
    _requestSubmitted = false;
    _signalingEndSent = false;
    _sessionConfirmed = false;
    _sessionEstablished = false;
    _reliableAuxTransport = false;
    _relayAttempts = 0;

    bool aborted() => _isStale(epoch);

    if (!engine.isAvailable) {
      _fail(appStrings.couldNotLoadTheNativeEngine);
      return;
    }
    if (!req.fileTransferOnly && _settings.codecPref == VideoCodecPref.av1 && !engine.supportsAv1) {
      _fail(appStrings.av1HardwareUnsupported);
      return;
    }

    if (req.lanPeer case final peer?) {
      await _connectLan(epoch, peer);
      return;
    }

    final ready = await signaling.ensureConnectedAndResponsive(
      timeout: const Duration(seconds: 7),
    );
    if (aborted()) return;
    if (!ready || signaling.state != SignalingConnectionState.connected) {
      _fail(appStrings.signalingUnavailable, transient: true);
      return;
    }

    if (req.fileTransferOnly && (!req.sameAccount || req.extendedDisplay || req.viewOnly)) {
      _fail(appStrings.standaloneTransfersRequireTheSameAccount);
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
      _fail(req.fileTransferOnly ? appStrings.signInToTheSameAccountToEnable : _accountRequiredText);
      return;
    }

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

    _setPhase(SessionPhase.requesting, appStrings.contactingTheHost);

    // Step 1: Generate ephemeral ECDH P-256 keypair
    _keyPair = engine.generateKeyPair();
    if (_keyPair == null) {
      _fail(appStrings.keyGenerationFailed);
      return;
    }

    // Set up signaling listeners scoped to this run's sessionId.
    final challengeComp = Completer<ConnectChallengeEvent>();
    final bridgeComp = Completer<BridgeReadyEvent>();
    final relayFallbackComp = Completer<RelayFallbackEvent>();
    final rejectComp = Completer<ConnectRejectEvent>();
    final wsLostComp = Completer<void>();
    _sessionEndSub = signaling.sessionEndedStream.listen((event) {
      if (event.$1 != sid || aborted()) return;
      final route = engine.getTransportRoute(_transportHandle);
      if (req.fileTransferOnly && event.$2 == 'NETWORK_PATH_LOST' && _retryNetwork()) return;
      if (event.$2 == SignalingClient.peerOfflineReason) {
        if (_phase == SessionPhase.streaming && route >= 1 && route <= 3) return;
        if (_recovery.active || _phase == SessionPhase.streaming || _attemptNetwork != _recovery.revision) {
          _signalingEndSent = true;
          _fail(appStrings.targetOffline, transient: true);
          if (!wsLostComp.isCompleted) wsLostComp.complete();
          return;
        }
      }
      _handleRemoteEnded(event.$2, fromSignaling: true);
      if (!wsLostComp.isCompleted) wsLostComp.complete();
    });

    final subs = <StreamSubscription<dynamic>>[
      signaling.stateStream.listen((s) {
        if (s != SignalingConnectionState.connected &&
            !wsLostComp.isCompleted) {
          wsLostComp.complete();
        }
      }),
      signaling.challengeStream.listen((e) {
        if (e.sessionId == sid && !challengeComp.isCompleted) {
          challengeComp.complete(e);
        }
      }),
      signaling.bridgeReadyStream.listen((e) {
        if (e.sessionId == sid && !bridgeComp.isCompleted) {
          bridgeComp.complete(e);
        }
      }),
      if (!req.fileTransferOnly) signaling.relayFallbackStream.listen((e) {
        if (e.sessionId == sid &&
            e.channel != 'audio' &&
            !relayFallbackComp.isCompleted) {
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

    Future<T?> awaitOrReject<T>(
      Future<T> target,
      Duration timeout, {
      bool allowCaptchaRetry = false,
      bool allowAuthRetry = false,
    }) async {
      final result = await Future.any<Object?>([
        target,
        rejectComp.future,
        wsLostComp.future.then((_) => const _SignalingLostSentinel()),
        Future<Object?>.delayed(timeout, () => const _TimeoutSentinel()),
      ]);
      if (aborted()) return null;
      if (result is _SignalingLostSentinel) {
        _fail(appStrings.signalingDisconnectedPleaseTryAgain, transient: true);
        return null;
      }
      if (result is ConnectRejectEvent) {
        final numericCode = int.tryParse(result.code.trim());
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
        _fail(formatConnectReject(
          result,
          targetOsVersion: req.targetOsVersion,
          fileTransferOnly: req.fileTransferOnly,
        ));
        return null;
      }
      if (result is _TimeoutSentinel) {
        _fail(appStrings.targetConnectionTimeout, transient: true);
        return null;
      }
      return result as T;
    }

    Timer? bridgeRetry;
    Future<(int, String)?>? preTransportFuture;
    Future<NativeSurfaceInfo?>? preSurfaceFuture;
    DerivedSessionMaterial? derivedMaterial;
    try {
      final engineFactory = _isolateEngineFactory;
      final enableIpv6Direct = _settings.enableIpv6Direct;
      engine.setNatPunchConservative(_settings.conservativeNatPunch);
      final override = _settings.stunPortOverride;
      final (preStunHost, preStunPort) = signaling.stunEndpoint(
        relayOnly: relayOnly,
        portOverride: override,
      );

      final nativeExtSpec = req.extendedDisplay
          ? resolveNativeExtendedDisplaySpec()
          : null;
      final requestedWidth = req.extendedDisplay
          ? ((req.extendedDisplayWidth > 0
                    ? req.extendedDisplayWidth
                    : nativeExtSpec!.width)
                .clamp(320, OsmiumConstants.maxStreamWidth) &
              ~1)
          : 0;
      final requestedHeight = req.extendedDisplay
          ? ((req.extendedDisplayHeight > 0
                    ? req.extendedDisplayHeight
                    : nativeExtSpec!.height)
                .clamp(320, OsmiumConstants.maxStreamHeight) &
              ~1)
          : 0;
      final (extWidth, extHeight) = req.extendedDisplay
          ? OsmiumConstants.fitDecoderResolution(requestedWidth, requestedHeight)
          : (0, 0);
      final extRefreshHz = req.extendedDisplay
          ? (req.extendedDisplayRefreshRate > 0
                  ? req.extendedDisplayRefreshRate
                  : nativeExtSpec!.refreshRate)
              .clamp(30, OsmiumConstants.maxStreamFps)
          : 0;
      final effectiveSettings = req.extendedDisplay
          ? _settings.copyWith(
              desiredWidth: extWidth,
              desiredHeight: extHeight,
              desiredFps: extRefreshHz,
              enableAudio: false,
            )
          : _settings;

      preTransportFuture = _engineOpRunner<(int, String)?>(
        _createTransportOp(engineFactory, preStunHost, preStunPort, enableIpv6Direct),
      );

      final encrypted = req.fileTransferOnly || signaling.encryptionRequired || _settings.enableEncryption;
      final reqSent = signaling.sendConnectRequest(
        sessionId: sid,
        targetDeviceId: req.targetDeviceId,
        clientPublicKeyBase64: _keyPair!.publicKeyBase64,
        enableEncryption: encrypted,
        ltoken: ltoken,
        sameAccountConnect: req.sameAccount || req.extendedDisplay,
        viewOnly: req.viewOnly,
        relayOnly: relayOnly,
        fastP2pRecovery: !req.fileTransferOnly && !relayOnly && allowRecoveryRelay,
        extendedDisplay: req.extendedDisplay,
        fileTransferOnly: req.fileTransferOnly,
        extendedDisplaySpec: req.extendedDisplay
            ? <String, dynamic>{
                'width': extWidth,
                'height': extHeight,
                'refreshRate': extRefreshHz,
                if (!_recovery.active && req.extendedDisplayInviteId.isNotEmpty)
                  'inviteId': req.extendedDisplayInviteId,
              }
            : null,
      );
      _requestSubmitted = reqSent;
      if (!reqSent) {
        _fail(appStrings.signalingDisconnectedPleaseTryAgain, transient: true);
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
      if (!req.fileTransferOnly && !req.extendedDisplay) {
        _viewOnlyLocked = req.viewOnly || challenge.viewOnly;
        _viewOnly = _viewOnlyLocked;
      }
      final encodedNonce = challenge.hostChallengeNonceBase64;
      final fileChallenge = encodedNonce.startsWith(fileWorkspaceChallengePrefix);
      if (req.fileTransferOnly && challenge.relayOnly) {
        _fail(fileWorkspaceP2pFailure);
        return;
      }
      if (fileChallenge != req.fileTransferOnly ||
          (req.fileTransferOnly &&
              (challenge.sameAccountAuthSecret?.trim().isNotEmpty != true ||
                  DeviceIdentity.normalizeDeviceId(challenge.hostDeviceId) !=
                      DeviceIdentity.normalizeDeviceId(req.targetDeviceId)))) {
        _fail(appStrings.theDeviceDidNotAcceptTheFileChannel);
        return;
      }

      if (challenge.hostName.isNotEmpty) {
        _hostName = challenge.hostName;
      }

      // Windows rejects any host/controller encryption mismatch before ECDH.
      if (challenge.enableEncryption != encrypted) {
        _fail(appStrings.sessionEncryptionMismatch);
        return;
      }

      // Step 4: Derive ECDH + HKDF-SHA256 AES key & HMAC auth tag
      _setPhase(SessionPhase.authenticating, appStrings.verifyingTheSecurityKey);
      if (challenge.relayOnly && !allowRecoveryRelay) {
        _fail(appStrings.networkInterrupted, transient: true);
        return;
      }
      relayOnly = relayOnly || challenge.relayOnly;
      final peerPubBytes = base64Decode(challenge.hostPublicKeyBase64);
      final nonceBytes = base64Decode(fileChallenge
          ? encodedNonce.substring(fileWorkspaceChallengePrefix.length)
          : encodedNonce);
      final effectiveCode =
          (req.sameAccount &&
              (challenge.sameAccountAuthSecret?.isNotEmpty ?? false))
          ? challenge.sameAccountAuthSecret!
          : DeviceIdentity.normalizeAccessCode(req.accessCode);
      if (effectiveCode.trim().isEmpty) {
        _fail(appStrings.invalidAccessCode);
        return;
      }

      final material = derivedMaterial = engine.deriveSessionMaterial(
        keyHandle: _keyPair!.handle,
        peerPubSpkiDer: peerPubBytes,
        sessionToken16: sessionToken,
        challengeNonce: nonceBytes,
        accessCode: fileChallenge ? "$fileWorkspaceChallengePrefix$effectiveCode" : effectiveCode,
      );
      engine.destroyKeyPair(_keyPair!.handle);
      _keyPair = null;

      if (material == null) {
        _fail(appStrings.keyNegotiationFailed);
        return;
      }

      final store = lockPinStore;
      if (store != null &&
          store.current &&
          req.sameAccount &&
          req.targetDeviceId.isNotEmpty &&
          store.deviceId == req.targetDeviceId &&
          !req.extendedDisplay &&
          !req.fileTransferOnly &&
          !_viewOnly &&
          (challenge.sameAccountAuthSecret?.isNotEmpty ?? false) &&
          engine.supportsLockPin) {
        _pinAutofill = LockPinAutofill(
          store,
          () => canConfigureLockPin && _windowFocused,
          () => sendSystemAction(8),
          (readyAt, pin) =>
              _hostStatus.lockPinReadyAt == readyAt &&
              _hostStatus.screenLocked &&
              _hostStatus.secureDesktopActive &&
              engine.sendLockPin(_sessionHandle, readyAt, pin),
          _emitToast,
        );
      }

      // Step 5: Claim speculatively pre-gathered UDP transport & STUN candidates, then piggyback
      // directly inside connect_auth for a 2-RTT handshake (zero extra version/bridge RTTs).
      _setPhase(SessionPhase.negotiatingTransport, appStrings.probingForADirectConnection);
      final stunHost = challenge.stunHost.isNotEmpty
          ? challenge.stunHost
          : signaling.advertisedStunHost;
      final stunPort = challenge.stunPort > 0
          ? challenge.stunPort
          : signaling.advertisedStunPort;

      Future<(int, String)?> claimProbe(Future<(int, String)?> probe) async {
        try {
          final res = relayOnly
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

      var transportRes = await claimProbe(preTransportFuture);
      preTransportFuture = null;

      if (!relayOnly &&
          override == 0 &&
          !aborted() &&
          transportRes != null &&
          !transportRes.$2.contains('"srflx"') &&
          (stunHost.toLowerCase() != preStunHost?.toLowerCase() ||
              stunPort != preStunPort)) {
        engine.destroyTransport(Pointer<Void>.fromAddress(transportRes.$1));
        transportRes = await claimProbe(
          _engineOpRunner<(int, String)?>(
            _createTransportOp(engineFactory, stunHost, stunPort, enableIpv6Direct),
          ),
        );
      }

      if (transportRes == null) {
        if (!aborted()) _fail(appStrings.failedToInitializeTheTransport, transient: true);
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

      final authSent = signaling.sendConnectAuth(
        sessionId: sid,
        targetDeviceId: req.targetDeviceId,
        fileWorkspace: req.fileTransferOnly,
        authTagBase64: (challenge.boundAuth || req.fileTransferOnly)
            ? base64Encode(material.bindSignalingAuthTag())
            : material.authTagBase64,
        candidatesJson: relayOnly ? '[]' : localCandidatesJson,
      );
      if (!authSent) {
        _fail(appStrings.signalingDisconnectedPleaseTryAgain, transient: true);
        return;
      }

      bridgeRetry = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!aborted() && !bridgeComp.isCompleted) {
          signaling.sendBridgeCandidates(
            sessionId: sid,
            candidatesJson: relayOnly ? '[]' : localCandidatesJson,
            independentAudio: false,
            fileWorkspace: req.fileTransferOnly,
          );
        }
      });
      final bridge = await awaitOrReject(
        bridgeComp.future,
        const Duration(seconds: 18),
      );
      bridgeRetry.cancel();
      bridgeRetry = null;
      if (bridge == null || aborted()) return;

      final qualityHint = bridge.p2pQualityHint ?? MainlandP2pMonitor.unclassified;
      if (!req.fileTransferOnly && !relayOnly) {
        engine.mainlandP2pMonitor?.configure(transportPtr, qualityHint);
      }
      engine.setTransportPunchHint(
        transport: transportPtr,
        punchDelayMs: bridge.punchDelayMs,
        samePublicNetwork: bridge.samePublicNetwork,
      );
      final peerCandidates = bridge.candidatesJson.trim();
      final skipDirectVideo =
          relayOnly || peerCandidates.isEmpty || peerCandidates == '[]';
      const maxDirectAttempts = 2;
      Future<bool> tryDirectVideo() async {
        var p2p = (false, 0, '');
        for (
          var attempt = 1;
          !skipDirectVideo && attempt <= maxDirectAttempts;
          attempt++
        ) {
          if (aborted()) return false;
          _setPhase(
            SessionPhase.negotiatingTransport,
            attempt == 1
                ? appStrings.establishingADirectConnection
                : appStrings.directConnectionRetry(attempt, maxDirectAttempts),
          );
          if (attempt > 1) {
            signaling.sendBridgeCandidates(
              sessionId: sid,
              candidatesJson: localCandidatesJson,
              independentAudio: false,
              fileWorkspace: req.fileTransferOnly,
            );
          }
          final attemptStartMs = DateTime.now().millisecondsSinceEpoch;
          p2p = await _runTransportOp(
            transportAddr,
            _connectPeerOp(
              engineFactory,
              transportAddr,
              sessionToken,
              peerCandidates,
              1800,
            ),
          );
          if (aborted()) return false;
          if (p2p.$1) break;
          final elapsedMs =
              DateTime.now().millisecondsSinceEpoch - attemptStartMs;
          if (elapsedMs < 200 || (allowRecoveryRelay && relayFallbackComp.isCompleted)) break;
        }

        if (aborted()) return false;
        return p2p.$1;
      }

      if (req.fileTransferOnly) {
        if (!engine.setTransportKey(transportPtr, material.aesKey32) ||
            !engine.setTransportEncryption(transportPtr, true)) {
          _fail(appStrings.cannotEstablishAnEncryptedFileChannel);
          return;
        }
      } else {
        engine.configureTransportCrypto(
          transport: transportPtr,
          aesKey32: material.aesKey32,
          enabled: challenge.enableEncryption,
        );
      }


      bool relayTimedOut = false;
      final directFailure = appStrings.directP2PConnectionFailed;
      String connectionFailure() {
        final relayFailure = relayTimedOut ? appStrings.cloudRelayConnectionTimedOut : appStrings.couldNotConnectToCloudRelay;
        return skipDirectVideo ? relayFailure : appStrings.directAndRelayFailed(directFailure, relayFailure);
      }

      bool fastP2pAuth() => bridge.mainlandP2p && !req.fileTransferOnly && !relayOnly &&
          engine.getTransportRoute(transportPtr) == 3;

      Future<bool> switchToRelay() async {
        if (!allowRecoveryRelay || engine.getTransportRoute(transportPtr) == 1) return false;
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
            final countdown = appStrings.timeoutCountdown(seconds);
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
            RelayWaitPhase.allocating => appStrings.requestingCloudRelay,
            RelayWaitPhase.queued => appStrings.relayQueuePosition(queue!.position, queue.total),
            RelayWaitPhase.peer => appStrings.waitingForRelayPeer,
            _ => appStrings.connectingToTheCloudRelay,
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

        if (!relayFallbackComp.isCompleted) {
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
        if (aborted() || route.routeId.isEmpty || route.relayToken.isEmpty) {
          return false;
        }
        final relayOk = await _openVideoRelay(route, sessionToken, aborted, progress: reportWait);
        if (aborted() || !relayOk) return false;
        _relayAttempts++;
        return true;
      }

      void configureUpgrade() => engine.configureTransportP2pUpgrade(
        transport: _transportHandle!,
        enabled: !req.fileTransferOnly && !relayOnly,
        stunHost: relayOnly ? null : stunHost,
        stunPort: relayOnly ? 0 : stunPort,
        initialDelayMs: 1000,
        intervalMs: 15000,
      );
      configureUpgrade();
      _refreshRelayProbe = !req.fileTransferOnly && !relayOnly ? configureUpgrade : null;

      if (!req.fileTransferOnly) {
        preSurfaceFuture = platformBridge.createSurface(
          width: effectiveSettings.desiredWidth,
          height: effectiveSettings.desiredHeight,
        );
        preSurfaceFuture.ignore();
      }

      var usedRelay = false;
      final punched = await tryDirectVideo();
      if (aborted()) return;
      if (req.fileTransferOnly &&
          (!punched || !StandaloneFileChannel.isP2pRoute(engine.getTransportRoute(transportPtr)))) {
        _fail(fileWorkspaceP2pFailure, transient: _recovery.active || _attemptNetwork != _recovery.revision);
        return;
      }
      if (!punched) {
        usedRelay = await switchToRelay();
        if (aborted()) return;
        if (!usedRelay) {
          _fail(connectionFailure(), transient: true);
          return;
        }
      }

      if (aborted()) return;

      if (req.fileTransferOnly) {
        _setPhase(SessionPhase.authenticating, appStrings.authenticatingFileChannel);
      } else {
        _setPhase(SessionPhase.startingStream, appStrings.startingHardwareLowLatencyDecoding);
      }

      engine.setTransportKcpEnabled(
        transport: _transportHandle!,
        enabled: !req.fileTransferOnly && bridge.kcpEnabled && !usedRelay,
      );

      OsmiumSettings authSettingsFor(bool relay) {
        final limit = signaling.relayBitrateLimitKbps(sid);
        return relay && effectiveSettings.streamBitrateKbps > limit
            ? effectiveSettings.copyWith(
                autoBitrate: false,
                desiredBitrateKbps: limit,
              )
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
              relay ? 10000 : (allowRecoveryRelay && relayFallbackComp.isCompleted ? 2500 : 5000),
            ),
          );

      var authOutcome = await authenticate(relay: usedRelay);
      if (aborted()) return;

      if (!req.fileTransferOnly && authOutcome.$1 == 0 && !usedRelay && _relayAttempts == 0 &&
          allowRecoveryRelay && engine.getTransportRoute(transportPtr) != 1) {
        if (await switchToRelay()) {
          usedRelay = true;
          engine.setTransportKcpEnabled(
            transport: _transportHandle!,
            enabled: false,
          );
          if (!aborted()) {
            _setPhase(SessionPhase.authenticating, appStrings.verifyingTheSecurityKey);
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
          req.fileTransferOnly && authOutcome.$1 == 0
              ? fileWorkspaceP2pFailure
              : authOutcome.$2.isNotEmpty ? authOutcome.$2 : appStrings.streamAuthenticationFailed,
          transient: authOutcome.$1 == 0,
        );
        return;
      }

      if (req.fileTransferOnly) {
        material.aesKey32.fillRange(0, material.aesKey32.length, 0);
        material.authTag32.fillRange(0, material.authTag32.length, 0);
        final ready = Completer<bool>();
        final fileChannel = _standaloneFileChannel = StandaloneFileChannel(
          isHost: false,
          send: (type, bytes) => engine.sendTransportPacket(transportPtr, type, bytes),
          receive: (limit) => engine.receiveTransportPacket(transportPtr, limit, 0),
          allowed: () => !aborted(),
          route: () => engine.getTransportRoute(transportPtr),
          onPeerReady: () => ready.complete(true),
        );
        fileChannel.start();
        if (!await Future.any([ready.future, fileChannel.ended.then((_) => false)])) {
          if (!aborted()) _fail(fileWorkspaceP2pFailure, transient: fileChannel.interrupted);
          return;
        }
        if (aborted()) return;
        unawaited(fileChannel.ended.then((_) {
          if (identical(_standaloneFileChannel, fileChannel) && !aborted()) {
            if (fileChannel.interrupted && _retryNetwork()) return;
            _handleRemoteEnded(appStrings.fileTransferDisconnected);
          }
        }));
        _hasReceivedFirstFrame = true;
        _setPhase(SessionPhase.streaming, appStrings.fileChannelConnected);
        if (_recovery.active) {
          Future<void>.delayed(const Duration(seconds: 30), () {
            if (!aborted() && identical(_standaloneFileChannel, fileChannel)) _recovery.stableFileChannel();
          });
        }
        return;
      }

      // Step 12: Claim the pre-created Flutter texture & start native streaming session
      final surface = await preSurfaceFuture;
      preSurfaceFuture = null;
      if (surface == null || surface.textureId < 0 || aborted()) {
        if (surface != null) {
          unawaited(platformBridge.destroySurface());
        }
        if (!aborted()) _fail(appStrings.failedToInitializeTheVideoCanvas, transient: _resumeAttempts++ < 2);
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
        _fail(appStrings.failedToStartTheDecoder, transient: _resumeAttempts++ < 2);
        return;
      }
      if (aborted()) return;
      _recovery.observeVideoRoute(engine.getTransportRoute(transportPtr));
      if (usedRelay) _watchVideoRoute(epoch, _transportHandle!);
      if (!relayOnly && !req.fileTransferOnly &&
          engine.getTransportRoute(transportPtr) != 1) {
        _mainlandP2pTimer?.cancel();
        _mainlandP2pTimer = engine.mainlandP2pMonitor?.watch(
          transportPtr,
          active: () => !aborted() && _transportHandle == transportPtr && _sessionHandle != null &&
              _phase == SessionPhase.streaming && _recovery.visible && _stats.sessionActive &&
              !_settings.relayOnly && (_stats.transportRoute == 2 || _stats.transportRoute == 3) &&
              engine.getTransportRoute(transportPtr) == _stats.transportRoute,
          recover: (reason, stillNeeded) =>
              _recoverMainlandP2p(epoch, transportPtr, sessionToken, reason.name, stillNeeded),
        );
      }

      material.aesKey32.fillRange(0, material.aesKey32.length, 0);
      material.authTag32.fillRange(0, material.authTag32.length, 0);

      // Step 13: Wire Aux / events / stats / native inputs. `session_confirm`
      // is sent from the first-frame callback (red line: the host must not
      // consider the session agreed before it has pushed real video).
      _mappingEncrypted = encrypted && !req.extendedDisplay;
      _setupRuntimePipelines();
      _firstFrameTimer = Timer(const Duration(seconds: 15), () {
        if (!aborted() && !_hasReceivedFirstFrame) {
          if (_recovery.visible && !_recoverStream()) _fail(appStrings.noVideoReceived);
        }
      });

      _setPhase(
        SessionPhase.streaming,
        req.extendedDisplay ? appStrings.wirelessExtendedDisplayConnected : appStrings.connected,
      );
    } catch (e) {
      if (!aborted()) {
        _fail(appStrings.connectionException(e), transient: e is SocketException || e is TimeoutException);
      }
    } finally {
      final derived = derivedMaterial;
      if (derived != null) {
        derived.aesKey32.fillRange(0, derived.aesKey32.length, 0);
        derived.authTag32.fillRange(0, derived.authTag32.length, 0);
      }
      bridgeRetry?.cancel();
      if (preTransportFuture != null) {
        final orphanTransport = preTransportFuture;
        unawaited(
          orphanTransport
              .then((res) {
                if (res != null) {
                  engine.destroyTransport(Pointer<Void>.fromAddress(res.$1));
                }
              })
              .catchError((_) {}),
        );
      }
      if (preSurfaceFuture != null) {
        final orphanSurface = preSurfaceFuture;
        unawaited(
          orphanSurface
              .then((surf) {
                if (surf != null && _textureId == null) {
                  unawaited(platformBridge.destroySurface());
                }
              })
              .catchError((_) {}),
        );
      }
      for (final s in subs) {
        await s.cancel();
      }
    }
  }

  Future<void> _connectLan(int epoch, LanPeer peer) async {
    bool aborted() => _isStale(epoch);
    _sessionId = 'lan:${LanNetwork.hex(LanNetwork.randomBytes(16))}';
    _setPhase(SessionPhase.negotiatingTransport,
        _recovery.active ? appStrings.lanWaiting : appStrings.lanConnecting);
    try {
      final link = await LanClient.instance.openSession(
        peer,
        recovering: _recovery.active ? () => !aborted() : null,
      );
      if (aborted()) {
        link.close();
        return;
      }
      _lanChannel = link;
      final (transport, port) = LanMedia.create(link.localIp);
      _transportHandle = transport;
      await link.send(LanMessage.connect, [port >> 8, port & 255]);
      final offer = await link.expect(LanMessage.mediaOffer, size: 34, seconds: 45);
      Uint8List? tag;
      try {
        if (aborted()) return;
        tag = LanMedia.connect(transport, link.remoteIp, ByteData.sublistView(offer).getUint16(0),
            Uint8List.sublistView(offer, 2));
        _setPhase(SessionPhase.authenticating, appStrings.lanVerifying);
        final result = await _runTransportOp(transport.address,
            _authenticateOp(_isolateEngineFactory, transport.address, tag, _settings, 4000));
        if (aborted()) return;
        if (result.$1 != 1) throw LanError.media;
      } finally {
        tag?.fillRange(0, 32, 0);
        offer.fillRange(0, offer.length, 0);
      }
      _setPhase(SessionPhase.startingStream, appStrings.startingVideoDecoder);
      final surface = await platformBridge.createSurface(
        width: _settings.desiredWidth,
        height: _settings.desiredHeight,
      );
      if (aborted()) {
        if (surface != null) await platformBridge.destroySurface();
        return;
      }
      if (surface == null || surface.textureId < 0) throw LanError.media;
      _textureId = surface.textureId;
      _surfaceHandleId = surface.surfaceHandleId;
      _sessionHandle = engine.startSession(
        transport: transport,
        surfaceHandleId: _surfaceHandleId,
        settings: _settings,
      );
      if (_sessionHandle == null) throw LanError.media;
      _setupRuntimePipelines();
      _setPhase(SessionPhase.streaming, appStrings.lanConnected);
      await link.expect(LanMessage.established, seconds: 45);
      if (aborted()) return;
      _sessionEstablished = true;
      _publishAuxSettings();
      notifyListeners();
      if (aborted()) return;
      unawaited(_monitorLan(link));
      try {
        await LanClient.instance.rememberAddress(LanPeer(
          peer.fingerprint, peer.name, LanNetwork.addressOf(link.remoteIp).address, link.remotePort,
        ));
      } on LanError catch (error) {
        if (error != LanError.storage) rethrow;
        if (!aborted()) _emitToast(lanErrorText(error));
      }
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
    _handleRemoteEnded(appStrings.lanDisconnected);
  }

  Future<void> _sendLanReady(LanChannel channel) async {
    try {
      await channel.send(LanMessage.ready);
    } catch (_) {
      if (_lanChannel == channel && !_recoverStream()) {
        _handleRemoteEnded(appStrings.lanDisconnected);
      }
    }
  }

  Future<void> _retryAfterAuthRefresh(
    SessionConnectRequest req,
    bool captchaRetried,
    int epoch,
  ) async {
    _setPhase(SessionPhase.requesting, appStrings.refreshingSignInState);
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
      _fail(appStrings.securityCheckCancelled);
      return;
    }
    await _connect(
      req,
      ltoken: ltoken,
      captchaRetried: true,
      authRetried: authRetried,
    );
  }

  Uri _buildRelayUri({
    required String relayPath,
    required String sessionId,
    required String relayToken,
    String? routeId,
  }) => buildRelayUri(signaling.serverUrl, relayPath, sessionId, relayToken, routeId: routeId);

  Future<void> _recoverMainlandP2p(
    int epoch,
    Pointer<Void> transport,
    Uint8List sessionToken,
    String reason,
    bool Function() stillNeeded,
  ) async {
    final sid = _sessionId.toUpperCase();
    bool aborted() => _isStale(epoch) || _transportHandle != transport || _sessionHandle == null;
    if (sid.isEmpty || _relaySwitchPending || aborted() || !stillNeeded()) return;
    _relaySwitchPending = true;
    StreamSubscription<RelayFallbackEvent>? subscription;
    final elapsed = Stopwatch()..start();
    try {
      final state = engine.preferRecoveryRelay(transport, true);
      if (state != 1 || !stillNeeded()) return;
      if (!signaling.canRequestRelay &&
          !await signaling.ensureConnectedAndResponsive(timeout: const Duration(milliseconds: 600))) {
        return;
      }
      if (!stillNeeded()) return;
      final offer = Completer<RelayFallbackEvent>();
      subscription = signaling.relayFallbackStream.listen((route) {
        if (route.sessionId.toUpperCase() == sid && route.channel == 'video' && !offer.isCompleted) {
          offer.complete(route);
        }
      });
      final allocation = signaling.waitForRelayAllocation(
        offer.future,
        sessionId: sid,
        channel: 'video',
        cancelled: () => !stillNeeded(),
      );
      signaling.sendRelayFallback(sessionId: sid, qualityFallback: true);
      final route = await allocation;
      if (!stillNeeded() || route.unavailable || route.routeId.isEmpty || route.relayToken.isEmpty) return;
      await _openVideoRelay(route, sessionToken, aborted, canOpen: stillNeeded);
    } catch (error) {
      if (!aborted() && stillNeeded()) debugPrint('[OsmiumRelay] Live switch failed: ${error.runtimeType}');
    } finally {
      if (subscription != null) unawaited(subscription.cancel());
      if (!aborted()) {
        engine.preferRecoveryRelay(transport, false);
        _relaySwitchPending = false;
        final switched = _isVideoOnRelay;
        debugPrint('[OsmiumRelay] $reason switched=$switched elapsedMs=${elapsed.elapsedMilliseconds}');
        if (switched) {
          _watchVideoRoute(epoch, transport);
          engine.requestIdr(_sessionHandle);
        }
      }
    }
  }

  Future<bool> _openVideoRelay(
    RelayFallbackEvent route,
    Uint8List sessionToken,
    bool Function() aborted, {
    RelayWaitSink? progress,
    bool Function()? canOpen,
  }) async {
    _videoCommunityRelay?.close();
    final connection = _videoCommunityRelay = CommunityRelayConnection(
      signaling,
      (offer, cancelled, lost, commit, beforeProof) => _connectCloudRelay(
        sessionId: offer.sessionId,
        relayPath: offer.relayPath,
        relayToken: offer.relayToken,
        sessionToken: sessionToken,
        aborted: () => aborted() || cancelled(),
        connectionLost: lost,
        allocation: offer,
        commit: commit,
        beforeProof: beforeProof,
      ),
      (defer) {
        _relayPumpTimer?.cancel();
        _relaySilenceTimer?.cancel();
        _videoRelayLocation = '';
        final socket = _relayWs;
        _relayWs = null;
        closeRelaySocket(socket, defer);
      },
    );
    final relayOk = await connection.start(route, progress: progress, canOpen: canOpen);
    if (!relayOk && identical(_videoCommunityRelay, connection)) {
      _videoCommunityRelay = null;
      connection.close();
    }
    return relayOk;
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
    bool Function()? beforeProof,
  }) async {
    Uri? relayUri;
    HttpsChannel? opened;
    try {
      final targetUri = _buildRelayUri(
        relayPath: relayPath,
        sessionId: sessionId,
        relayToken: relayToken,
        routeId: allocation?.routeId,
      );
      relayUri = targetUri;

      final headers = relayAdmissionHeaders(allocation, relayToken);
      Future<HttpsChannel> openSocket() => signaling.connectSocket(targetUri, headers: headers);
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
        if ((!_relayBound.contains(transportAddr) || beforeProof != null || _isVideoOnRelay) &&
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
      // Media may arrive before `relay_peer_ready` (or on a route that omits it).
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
                  (lastAckBytes == 0 ||
                      now - lastAckMs >= 20 ||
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

      const peerTimeout = Duration(seconds: 12);
      if (!peerReady.isCompleted) {
        reportRelayWait(progress, RelayWaitPhase.peer,
            deadlineMs: relayNowMs + peerTimeout.inMilliseconds);
      }
      final ready = await peerReady.future.timeout(peerTimeout, onTimeout: () {
        if (beforeProof != null || aborted() || !identical(_relayWs, ws)) {
          peerReady.complete(false);
          return false;
        }
        // Keep the socket open when the peer is still finishing direct
        // attempts or high-RTT signaling instead of dropping the route at 12s.
        debugPrint('[OsmiumRelay] peer not ready after 12s; keeping route open');
        mediaAllowed = true;
        final bound = bindNative();
        peerReady.complete(bound);
        return bound;
      });
      if (!ready || aborted() || !identical(_relayWs, ws)) {
        if (!ready && !aborted()) {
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
            final idleLimitMs = mediaStarted ? 4000 : 15000;
            if (mediaAllowed &&
                ackClock.elapsedMilliseconds - lastRxMs >= idleLimitMs) {
              timer.cancel();
              debugPrint(
                '[OsmiumRelay] silent for >= ${idleLimitMs}ms; requesting replacement route',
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
      if (!aborted()) _logRelayFailure('connect', relayUri, sessionId, e);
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
    final batch = pollRelayBatch(engine, transport);
    if (batch != null) {
      try {
        ws.add(batch);
      } catch (_) {}
    }
  }

  void _publishAuxSettings() {
    if (_lanChannel != null && !_sessionEstablished) return;
    _auxChannel?.sendFeatureConfig(
      signOutAfterSession: _canSendSignOut && signOutAfterSession,
      sharedClipboard: !_viewOnly && _settings.shareClipboard,
      fileTransfer: !_viewOnly && _settings.shareClipboardFiles,
      direction: _settings.fileTransferDirection,
      clipboardInlineLimitBytes: _settings.clipboardInlineLimitBytes,
    );
  }

  void _setupRuntimePipelines() {
    _clipboard?.dispose();
    _auxChannel?.dispose();
    final aux = _auxChannel = AuxTransferChannel(
      clipboardOnly: _lanChannel != null,
      sendRaw: (bytes) => engine.sendAuxData(_sessionHandle, bytes),
      reliableUnderlyingTransport: _reliableAuxTransport,
    );
    aux.onSignOutAcknowledged = () {
      if (!_disposed && !_cancelling && identical(_auxChannel, aux)) notifyListeners();
    };
    _clipboard = SessionClipboard(
      platform: platformBridge,
      channel: aux,
      canShare: () => _canShareClipboard,
      canWatch: () => true,
      onChanged: () {
        if (!_disposed && !_cancelling && identical(_auxChannel, aux)) {
          notifyListeners();
        }
      },
    );

    _publishAuxSettings();
    _auxFilesSub = aux.filesReceivedStream.listen((paths) {
      if (_viewOnly ||
          _cancelling ||
          !_settings.shareClipboardFiles ||
          _settings.fileTransferDirection ==
              FileTransferDirection.controllerToHost) {
        return;
      }
      lastReceivedFile = paths.firstOrNull;
      _emitToast(appStrings.receivedFilesCount(paths.length));
    });

    _auxWallpaperSub = _auxChannel!.desktopWallpaperStream.listen((bytes) {
      final targetId = _request?.targetDeviceId;
      if (targetId != null && targetId.isNotEmpty && bytes.isNotEmpty) {
        onDesktopWallpaperReceived?.call(targetId, bytes);
      }
    });

    _auxProgressSub = _auxChannel!.progressStream.listen((p) {
      _lastTransferProgress = p;
      notifyListeners();
    });

    _nativeInputSub?.cancel();
    _updateAudioMute();
    _nativeInputSub = platformBridge.events.listen(_handleNativeInput);
    if (_settings.captureSystemKeys && !_viewOnly) {
      unawaited(platformBridge.setSystemKeyCapture(true));
    }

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
              final actionChanged = next.lastAction.isNotEmpty &&
                  ((next.lastActionSeq > 0 &&
                          next.lastActionSeq != prev.lastActionSeq) ||
                      next.lastAction != prev.lastAction);
              final sizeChanged =
                  next.streamWidth != prev.streamWidth ||
                  next.streamHeight != prev.streamHeight;
              // An explicit start before the first status already allows playback.
              if (next.extendedDisplay != prev.extendedDisplay ||
                  (next.micMode != prev.micMode &&
                      (prev.micMode != HostMicMode.unknown ||
                          next.micMode == HostMicMode.unavailable))) {
                _stopMic();
              }
              _hostStatus = next;
              inkBoard.setDisplay(next.activeDisplayIndex);
              if (next.systemDisplay != null &&
                  next.systemDisplay != _systemDisplay) {
                _systemDisplay = next.systemDisplay;
              }
              _observeSessionVirtualDisplayStatus(prev, next);
              final oldScreen = prev.sessionVirtualDisplay;
              final screen = next.sessionVirtualDisplay;
              if ((oldScreen?.exclusive == true || screen?.exclusive == true) &&
                  (oldScreen?.exclusive != screen?.exclusive || oldScreen?.width != screen?.width ||
                   oldScreen?.height != screen?.height || oldScreen?.refreshRate != screen?.refreshRate)) {
                _sendVideoParams(onRelay: _isVideoOnRelay);
              }
              if (!next.inputAllowed && _request?.extendedDisplay == false) {
                _viewOnlyLocked = true;
              }
              if (actionChanged) {
                if (next.lastAction == 'VIRTUAL_SPEAKER_ROUTE_FAILED') {
                  _emitToast(appStrings.muteHostFailed);
                } else if (next.lastAction == 'VIRTUAL_AUDIO_ATTACH_FAILED') {
                  _emitToast(appStrings.virtualAudioAttachFailed);
                } else if (next.lastAction == 'AUDIO_DRIVER_UNAVAILABLE') {
                  _emitToast(appStrings.hostVirtualAudioDriverIsUnavailable);
                } else if (next.lastAction == 'DISPLAY_SETTING_UPDATED') {
                  _emitToast(appStrings.hostDisplayUpdated);
                } else if (next.lastAction == 'DISPLAY_SETTING_FAILED') {
                  _emitToast(appStrings.hostDisplayFailed);
                }
              }
              if (next.requiresSecureDesktopInput && _pointerCaptureActive) {
                releaseHeldInput();
                unawaited(togglePointerCapture());
              }
              if (next.requiresSecureDesktopInput != prev.requiresSecureDesktopInput ||
                  next.inputAllowed != prev.inputAllowed) {
                _syncMouseMode();
              }
              _applySmartMouse(next);
              if (next.lockPinSupported) _pinAutofill?.update(next);
              if (!next.inputAllowed && !_viewOnly) {
                releaseHeldInput();
                _viewOnly = true;
                _publishAuxSettings();
                if (_pointerCaptureActive) unawaited(togglePointerCapture());
                if (_settings.captureSystemKeys) {
                  unawaited(platformBridge.setSystemKeyCapture(false));
                }
                for (final pad in _gamepads.keys) {
                  _sendGamepad(pad, null);
                }
              }
              _virtualSpeaker = next.virtualSpeakerActive;
              if (_micEnabled && prev.micMode == HostMicMode.unknown && next.supportsVirtualMic) {
                _setVirtualSpeaker(_virtualSpeaker);
              }
              final wantSpeaker =
                  profile.virtualSpeaker ??
                  (_settings.enableAudio && _settings.muteHostSpeakers
                      ? true
                      : null);
              if (!_speakerPreferenceApplied &&
                  wantSpeaker != null &&
                  canToggleVirtualSpeaker) {
                _speakerPreferenceApplied = true;
                if (_virtualSpeaker != wantSpeaker) {
                  _setVirtualSpeaker(wantSpeaker);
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
            final previous = (canSendFiles, canPushClipboard);
            _auxChannel?.handleIncomingPacket(ev.payload);
            if (previous != (canSendFiles, canPushClipboard)) notifyListeners();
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
            _handleRemoteEnded(reason.isNotEmpty ? reason : appStrings.connectionLost);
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
          case 10: // HostDisplaySettings
            try {
              final map =
                  jsonDecode(utf8.decode(ev.payload)) as Map<String, dynamic>;
              final parsed = HostSystemDisplayDto.fromEnvelopeJson(map);
              if (parsed != _systemDisplay) {
                _systemDisplay = parsed;
                notifyListeners();
              }
            } catch (_) {}
            break;
        }
      }
    });

    // Poll stats every 300ms
    _statsTimer?.cancel();
    _weakNetwork = false;
    final networkClock = Stopwatch()..start();
    int? networkChangeSince;
    var lastNetworkSampleAt = 0;
    var lastNetworkRoute = 0;
    _recovery.beginMedia();
    _statsTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (_sessionHandle == null || _disposed) return;
      final next = engine.getStats(_sessionHandle);
      _feedback?.sample(next.transportRoute, loss: next.packetLossPercent,
          rttMs: next.rttMs, fps: next.fps, bitrateKbps: next.bitrateKbps);
      if (next.sessionActive && _recovery.needsRestart(
          _sessionHandle, next.transportRoute, _hasReceivedFirstFrame,
          switching: _relaySwitchPending)) {
        if (!_recoverStream() && !_cancelling) _fail(appStrings.networkInterrupted);
        return;
      }
      if (next.firstFrameRendered && !_hasReceivedFirstFrame) {
        _onFirstFrameRendered();
      }
      final enteredYuv420Fallback =
          next.yuv420FallbackActive && !_stats.yuv420FallbackActive;
      _stats = next.withTransport(
        next.transportRoute == 4 ? _videoRelayLocation : '',
        _request?.lanPeer == null ? signaling.httpProtocol : null,
        _relayWs?.readyState == HttpsChannel.open ? _relayWs?.protocol : null,
      );
      _osdStats = _osdAverager.add(_stats);
      if (enteredYuv420Fallback && _settings.enableYuv444) {
        _emitToast(appStrings.yuv444FallbackToast);
      }
      final now = networkClock.elapsedMilliseconds;
      final hasNetworkData = _phase == SessionPhase.streaming &&
          _hasReceivedFirstFrame && next.sessionActive &&
          next.transportRoute > 0;
      if (!hasNetworkData || next.transportRoute != lastNetworkRoute ||
          now - lastNetworkSampleAt > 1500) {
        _weakNetwork = false;
        networkChangeSince = null;
      }
      lastNetworkRoute = next.transportRoute;
      lastNetworkSampleAt = now;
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

  void _watchVideoRoute(int epoch, Pointer<Void> transport) {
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
        // Authentication started on relay, even if the first poll sees direct.
        if (onRelay != (lastOnRelay ?? true)) statusAtSwitch = _hostStatus;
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

  void _handleNativeInput(NativeInputEvent event) {
    if (_sessionHandle == null) return;
    switch (event) {
      case NativeVideoGeometryEvent(:final textureId, :final generation, :final width, :final height):
        if (textureId == _textureId && width > 0 && height > 0 &&
            (_videoGeometry?.textureId != textureId || _videoGeometry?.generation != generation)) {
          _videoGeometry = event;
          notifyListeners();
        }
        break;
      case NativeSurfaceChangedEvent(:final surfaceHandleId):
        _surfaceHandleId = surfaceHandleId;
        engine.updateSurface(_sessionHandle, surfaceHandleId);
        if (surfaceHandleId != 0) {
          engine.requestIdr(_sessionHandle);
        }
        break;
      case NativePointerDeltaEvent(:final dx, :final dy):
        if (!_viewOnly) {
          engine.sendMouseMove(_sessionHandle, absolute: false, x: dx, y: dy);
        }
        break;
      case NativePointerButtonEvent(:final button, :final isDown):
        if (!_viewOnly) {
          final mapped = _settings.swapMouseButtons
              ? (button == 1 ? 3 : (button == 3 ? 1 : button))
              : button;
          engine.sendMouseButton(
            _sessionHandle,
            button: mapped,
            isDown: isDown,
          );
        }
        break;
      case NativePointerWheelEvent(:final dx, :final dy):
        if (!_viewOnly) {
          engine.sendMouseWheel(_sessionHandle, dx: dx, dy: dy);
        }
        break;
      case NativePointerCaptureLostEvent():
        if (_pointerCaptureActive) {
          if (_smartMouseCaptured) _smartMouseManualPause = true;
          _smartMouseCaptured = false;
          _pointerCaptureActive = false;
          releaseHeldInput();
          _syncMouseMode();
          notifyListeners();
        }
        break;
      case NativeBossKeyEvent(:final hidden):
        setBossKeyHidden(hidden);
        break;
      case NativeSystemKeyEvent(:final usage, :final isDown):
        sendHidKey(usage, isDown);
        break;
      case NativeGamepadEvent():
        _handleGamepad(event);
        break;
    }
  }

  void _handleGamepad(NativeGamepadEvent event) {
    final index = event.controllerIndex;
    final previous = _gamepads[index];
    if (event.connected) {
      _gamepads[index] = event;
    } else {
      _gamepads.remove(index);
      _startTaps.remove(index)?.cancel();
    }
    if (_viewOnly || _cancelling) return;
    if (_settings.gamepadMouse &&
        _windowFocused &&
        (index == 0 || _settings.multiController)) {
      final input = _gamepadMouse.update(
        event,
        startWasDown: (previous?.buttonsMask ?? 0) & GamepadMouse.start != 0,
      );
      switch (input) {
        case GamepadMouseInput.mouse:
          return;
        case GamepadMouseInput.holdStart:
          _startTaps.remove(index)?.cancel();
          _sendGamepad(index, event, suppressStart: true);
          return;
        case GamepadMouseInput.tapStart:
          _startTaps[index] = Timer(const Duration(milliseconds: 32), () {
            _startTaps.remove(index);
            _sendGamepad(index, _gamepads[index]);
          });
        case GamepadMouseInput.gamepad:
          break;
      }
    }
    _sendGamepad(index, _gamepads[index]);
  }

  void _resetGamepadMouse() {
    _gamepadMouse.reset();
    final taps = _startTaps.keys.toList();
    for (final index in taps) {
      _startTaps.remove(index)?.cancel();
      _sendGamepad(index, _gamepads[index], neutral: true);
    }
  }

  void _sendGamepad(
    int index,
    NativeGamepadEvent? state, {
    bool suppressStart = false,
    bool neutral = false,
  }) {
    if (state != null && (_viewOnly || (index != 0 && !_settings.multiController))) {
      return;
    }
    var buttons = state?.buttonsMask ?? 0;
    if (suppressStart) buttons &= ~GamepadMouse.start;
    if (_startTaps.containsKey(index)) buttons |= GamepadMouse.start;
    final (
      mask,
      lx,
      ly,
      rx,
      ry,
      lt,
      rt,
    ) = GamepadMapping(_settings.bindingsForGamepad(state?.profile ?? ''))
        .apply(
          mask: neutral ? 0 : buttons,
          lx: neutral ? 0 : state?.leftThumbX ?? 0,
          ly: neutral ? 0 : state?.leftThumbY ?? 0,
          rx: neutral ? 0 : state?.rightThumbX ?? 0,
          ry: neutral ? 0 : state?.rightThumbY ?? 0,
          lt: neutral ? 0 : state?.leftTrigger ?? 0,
          rt: neutral ? 0 : state?.rightTrigger ?? 0,
        );
    // Windows sends SDL stick coordinates, where positive Y points down.
    engine.sendGamepad(
      _sessionHandle,
      controllerIndex: index,
      connected: state != null,
      buttonsMask: mask,
      leftTrigger: lt,
      rightTrigger: rt,
      leftThumbX: lx,
      leftThumbY: -ly,
      rightThumbX: rx,
      rightThumbY: -ry,
    );
  }

  /// Sent only after the first decoded frame, mirroring Windows
  /// `_clientStartedDelegate -> ConfirmClientSessionAsync`.
  /// Asks the host to report text focus, repeating until it answers: the
  /// request can be lost, and hosts that predate it never answer at all.
  void _requestTextFocus() {
    _textFocusTimer?.cancel();
    if (_viewOnlyLocked) return;
    var tries = 1;
    engine.setTextFocusTracking(_sessionHandle, true);
    _textFocusTimer = Timer.periodic(const Duration(seconds: 2), (timer) {
      if (_disposed || _viewOnlyLocked || _textFocusAnswered || tries >= 5) {
        timer.cancel();
        return;
      }
      tries++;
      engine.setTextFocusTracking(_sessionHandle, true);
    });
  }

  void _onFirstFrameRendered() {
    if (!_hasReceivedFirstFrame) _feedback?.mark(19);
    _hasReceivedFirstFrame = true;
    _restoreAfterReconnect();
    if (_hostStatus.lockPinSupported) _pinAutofill?.update(_hostStatus);
    _firstFrameTimer?.cancel();
    _confirmSessionAfterFirstFrame();
    _requestTextFocus();
    _syncMouseMode();
    _showWindowsFpsLimitNotice();
  }

  void _confirmSessionAfterFirstFrame() {
    if (_disposed || _sessionConfirmed) return;
    final sid = _sessionId;
    if (sid.isEmpty) return;
    _sessionConfirmed = true;
    if (_lanChannel case final channel?) {
      unawaited(_sendLanReady(channel));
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
      return appStrings.hostEndedTheSession;
    }
    if (trimmed == 'HOST_CAPTURE_INIT_FAILED') {
      return appStrings.hostScreenCaptureInitializationFailed;
    }
    if (trimmed == 'HOST_VIDEO_STALLED') {
      return appStrings.hostEncoderStopped;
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
          ? appStrings.hardwareEncoderUnavailable
          : appStrings.hostEncoderUnavailable(c);
    }
    if (trimmed.startsWith('HOST_ENCODER_UNSUPPORTED')) {
      final c = codecArg(trimmed);
      return c.isEmpty
          ? appStrings.unsupportedEncoderConfig
          : appStrings.hostCodecUnsupported(c);
    }
    if (trimmed.startsWith('HOST_ENCODER_INIT_FAILED')) {
      final c = codecArg(trimmed);
      return c.isEmpty
          ? appStrings.hostVideoEncoderInitializationFailed
          : appStrings.hostEncoderInitFailed(c);
    }
    return trimmed;
  }

  void _networkChanged() {
    if (_disposed || _request == null) return;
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
          if (_isVideoOnRelay && !_relaySwitchPending) _refreshRelayProbe?.call();
        }
      } else if (_attemptNetwork != revision && _request?.lanPeer == null &&
          (_phase == SessionPhase.negotiatingTransport || _phase == SessionPhase.connectingRelay)) {
        _retryNetwork();
      }
    });
  }

  void setSessionVisible(bool visible) {
    if (_disposed || _recovery.visible == visible) return;
    _recovery.setVisible(visible);
    if (!visible) {
      engine.releaseHeldInput(_sessionHandle, includeKeys: true);
      return;
    }
    _networkChanged();
    if (_sessionHandle == null || _cancelling) return;
    _updateAudioMute();
    engine.requestIdr(_sessionHandle);
    _publishAuxSettings();
  }

  void _restoreAfterReconnect() {
    _resumeAttempts = 0;
    if (!_recovery.active) return;
    _updateAudioMute();
    _sendVideoParams(onRelay: _isVideoOnRelay, keepSizeAndFps: true);
    _publishAuxSettings();
  }

  bool _recoverStream() {
    if (_disposed || _cancelling || _phase != SessionPhase.streaming ||
        _sessionHandle == null || _request?.fileTransferOnly == true) {
      return false;
    }
    if (!_hasReceivedFirstFrame && ++_resumeAttempts > 3) return false;
    return _retryNetwork();
  }

  bool _retryNetwork({int cooldownMs = 0}) {
    final req = _request;
    if (_disposed || _cancelling || req == null) return false;
    final paired = req.lanPeer != null;
    if (paired && !_sessionEstablished && !_recovery.active) return false;
    final wait = _recovery.nextDelay(
      cooldownMs: cooldownMs,
      paired: paired,
      canResume: !paired && !req.fileTransferOnly && _sessionEstablished && _hasReceivedFirstFrame
          ? () => signaling.canRequestRelay
          : null,
    );
    if (wait == null) return false;
    final generation = _recovery.generation;
    if (_sessionHandle != null) {
      engine.releaseHeldInput(_sessionHandle, includeKeys: true);
    }
    _cancelling = true;
    _recovery.markInterrupted(_sessionHandle, () {
      if (!_disposed && reconnecting) notifyListeners();
    });
    _sendSessionEnd('NETWORK_PATH_LOST', failed: true);
    _feedback?.mark(9);
    final release = _cleanupNative(notifySignaling: false);
    _hasReceivedFirstFrame = false;
    _stats = const SessionStatsSnapshot();
    _osdStats = const SessionStatsSnapshot();
    _osdAverager.reset();
    _weakNetwork = false;
    _setPhase(SessionPhase.requesting, paired
        ? appStrings.lanWaiting
        : appStrings.networkReconnecting);
    unawaited(_reconnect(req, generation, release, wait));
    return true;
  }

  Future<void> _reconnect(SessionConnectRequest req, int generation,
      Future<void> release, Duration wait) async {
    try {
      await release;
      final ready = await _recovery.wait(generation, wait, paired: req.lanPeer != null);
      if (_disposed || _recovery.generation != generation) return;
      if (!ready) {
        _cancelling = false;
        _fail(appStrings.networkInterrupted);
        return;
      }
      await _connect(req, ltoken: '', captchaRetried: false, afterCleanup: true);
    } catch (_) {
      if (_disposed || _recovery.generation != generation) return;
      _cancelling = false;
      _fail(req.lanPeer != null ? lanErrorText(LanError.unavailable) : appStrings.signalingUnavailable);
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
    if (fromSignaling) {
      _signalingEndSent = true;
    } else {
      _sendSessionEnd(reason, failed: true);
    }
    _feedback?.mark(reason == 'Client connection timed out' ? 7 : 8);
    unawaited(_cleanupNative(notifySignaling: false));
    _clearControllerSession();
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
    _feedback?.mark(18);
    _sendSessionEnd(message, failed: true);
    unawaited(_cleanupNative(notifySignaling: false));
    _clearControllerSession();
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
    engine.sendMouseButton(_sessionHandle, button: button, isDown: isDown);
  }

  void sendMouseClick(int button) {
    if (_viewOnly || _sessionHandle == null) return;
    sendMouseButton(button, true);
    Future.delayed(const Duration(milliseconds: 24), () {
      sendMouseButton(button, false);
    });
  }

  void sendMouseWheel({int dx = 0, int dy = 0}) {
    if (_viewOnly || _sessionHandle == null) return;
    engine.sendMouseWheel(_sessionHandle, dx: dx, dy: dy);
  }

  int _touchSeq = 0;

  /// Native Windows touch; only for hosts reporting
  /// [HostSessionStatusDto.touchInput].
  void sendTouch(List<TouchContact> contacts) {
    if (_viewOnly || _sessionHandle == null) return;
    _touchSeq = (_touchSeq + 1) & 0xFFFF;
    engine.sendTouch(_sessionHandle, seq: _touchSeq, contacts: contacts);
  }

  void sendKey(WinKeySpec key, bool isDown) {
    if (_viewOnly || _sessionHandle == null) return;
    if (isDown) _pinAutofill?.cancelPending();
    engine.sendKey(
      _sessionHandle,
      vk: key.vk,
      scan: key.scan,
      isDown: isDown,
      isExtended: key.isExtended,
    );
  }

  /// Physical Mac key (USB HID usage) to the matching Windows key.
  void sendHidKey(int usage, bool isDown) {
    final spec = HidKeyMap.lookup(usage, command: _settings.commandKeyMapping);
    if (spec != null) sendKey(spec, isDown);
  }

  /// Releases everything the host may still think is held, e.g. after the
  /// window loses focus mid-chord.
  void releaseHeldInput() {
    if (_viewOnly && _viewOnlyLocked) return;
    _resetGamepadMouse();
    if (_sessionHandle == null) return;
    engine.releaseHeldInput(_sessionHandle, includeKeys: true);
  }

  void tapKey(WinKeySpec key) {
    sendKey(key, true);
    Future.delayed(const Duration(milliseconds: 25), () => sendKey(key, false));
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
    _pinAutofill?.cancelPending();
    engine.sendUnicodeText(_sessionHandle, text);
  }

  void applySettings(OsmiumSettings next, {bool updateVideo = false}) {
    if (_settings.captureSystemKeys != next.captureSystemKeys &&
        _sessionHandle != null) {
      unawaited(
        platformBridge.setSystemKeyCapture(
          next.captureSystemKeys && !_viewOnly,
        ),
      );
    }
    final auxChanged =
        _settings.shareClipboard != next.shareClipboard ||
        _settings.clipboardInlineLimitBytes != next.clipboardInlineLimitBytes ||
        _settings.shareClipboardFiles != next.shareClipboardFiles ||
        _settings.fileTransferDirection != next.fileTransferDirection;
    final multiControllerChanged =
        _settings.multiController != next.multiController;
    final focusMuteChanged = _settings.muteOnFocusLoss != next.muteOnFocusLoss;
    final absoluteMouseChanged =
        _settings.absoluteMouse != next.absoluteMouse ||
        _settings.smartMouse != next.smartMouse;
    if (_settings.smartMouse && !next.smartMouse) {
      _smartMouseManualPause = false;
      if (_smartMouseCaptured && _pointerCaptureActive) {
        _smartMouseCaptured = false;
        unawaited(_setSmartPointerCapture(false));
      }
    }
    if (_settings.gamepadMouse != next.gamepadMouse ||
        multiControllerChanged ||
        _settings.swapMouseButtons != next.swapMouseButtons) {
      _resetGamepadMouse();
    }
    _settings = next.forDecoder;
    if (focusMuteChanged) _updateAudioMute();
    if (absoluteMouseChanged) _syncMouseMode();
    if (auxChanged) _publishAuxSettings();
    if (multiControllerChanged && !_viewOnly) {
      for (final pad in _gamepads.entries.where((entry) => entry.key != 0)) {
        _sendGamepad(pad.key, next.multiController ? pad.value : null);
      }
    }
    if (updateVideo) _sendVideoParams(onRelay: _isVideoOnRelay);
    notifyListeners();
  }

  void _sendVideoParams({required bool onRelay, bool keepSizeAndFps = false}) {
    final session = _sessionHandle;
    if (session == null) return;
    final screen = _hostStatus.sessionVirtualDisplay;
    final settings = screen != null && screen.exclusive && screen.exists
        ? _settings.copyWith(desiredWidth: screen.width, desiredHeight: screen.height,
            desiredFps: screen.refreshRate)
        : _settings;
    final preserve = keepSizeAndFps || screen?.exclusive == true;
    engine.updateVideoParams(
      session,
      width: preserve ? -1 : settings.desiredWidth,
      height: preserve ? -1 : settings.desiredHeight,
      fps: preserve ? 0 : settings.desiredFps,
      bitrateKbps: onRelay
          ? settings.streamBitrateKbps.clamp(
              1,
              signaling.relayBitrateLimitKbps(_sessionId),
            )
          : settings.streamBitrateKbps,
      hdr: !Platform.isLinux && settings.enableHdr,
      yuv444: settings.enableYuv444,
    );
  }

  void switchDisplay(int displayIndex) =>
      _switchDisplay(displayIndex, remember: true);

  void _switchDisplay(int displayIndex, {required bool remember}) {
    if (_sessionHandle == null || isExtendedDisplay) return;
    engine.switchDisplay(_sessionHandle, displayIndex);
    if (!remember) return;
    profile.displayIndex = displayIndex;
    profile.displayKey = _hostStatus.displays
        .where((d) => d.index == displayIndex)
        .firstOrNull
        ?.displayKey;
    _saveProfile();
    _emitToast(appStrings.switchingDisplay(displayIndex + 1));
  }

  bool setHostDisplaySetting(HostDisplaySetting setting, int value) {
    final display = _systemDisplay;
    if (!canChangeHostDisplay || display == null) return false;
    return engine.setHostDisplaySetting(
      _sessionHandle,
      displayToken: display.token,
      displayIndex: display.index,
      setting: setting,
      value: value,
    );
  }

  bool requestSessionVirtualDisplay({
    required int width,
    required int height,
    required int refreshRate,
    bool exclusive = false,
  }) {
    final display = sessionVirtualDisplay;
    if (display == null ||
        (exclusive ? !hasSuperScreen : (!display.standardSupported || display.exclusive))) {
      return false;
    }
    final removing = width == 0 && height == 0 && refreshRate == 0;
    if (!canUseSessionVirtualDisplay &&
        !(removing && display.exclusive && _sessionHandle != null &&
          _phase == SessionPhase.streaming && !sessionVirtualDisplayPending)) {
      return false;
    }
    if (!removing) {
      if (exclusive && !HostSessionVirtualDisplayDto.isValidSuperMode(width, height, refreshRate)) {
        _emitToast(appStrings.superScreenInvalid);
        return false;
      }
      if (_hostStatus.sessionVirtualDisplay?.ready != true) {
        _emitToast(appStrings.virtualDisplayDriverRequired);
        return false;
      }
      if (!HostSessionVirtualDisplayDto.isValidMode(
        width,
        height,
        refreshRate,
      )) {
        _emitToast(appStrings.virtualDisplayInvalidMode);
        return false;
      }
    } else if (_hostStatus.sessionVirtualDisplay?.exists != true) {
      return false;
    }

    var reqId = (_nextVirtualDisplayRequest + 1) & 0xFFFFFFFF;
    if (reqId == 0) reqId = 1;
    _nextVirtualDisplayRequest = reqId;
    final sent = engine.setSessionVirtualDisplay(
      _sessionHandle,
      requestId: reqId,
      exclusive: exclusive,
      width: width,
      height: height,
      refreshRate: refreshRate,
    );
    if (!sent) {
      _emitToast(appStrings.virtualDisplayFailed);
      return false;
    }
    _pendingVirtualDisplayRequest = reqId;
    _virtualDisplayTimeoutTimer?.cancel();
    _virtualDisplayTimeoutTimer = Timer(virtualDisplayRequestTimeout, () {
      if (_disposed || _pendingVirtualDisplayRequest != reqId) return;
      _pendingVirtualDisplayRequest = 0;
      _virtualDisplayTimeoutTimer = null;
      if (_phase == SessionPhase.streaming) {
        _emitToast(appStrings.virtualDisplayTimedOut);
      }
      notifyListeners();
    });
    _emitToast(
      removing
          ? appStrings.virtualDisplayRemoving
          : appStrings.virtualDisplayApplying,
    );
    notifyListeners();
    return true;
  }

  bool removeSessionVirtualDisplay() =>
      requestSessionVirtualDisplay(width: 0, height: 0, refreshRate: 0,
          exclusive: sessionVirtualDisplay?.exclusive == true);

  void _observeSessionVirtualDisplayStatus(
    HostSessionStatusDto prev,
    HostSessionStatusDto next,
  ) {
    final display = next.sessionVirtualDisplay;
    final streamFailed =
        display?.streamFailed == true &&
        prev.sessionVirtualDisplay?.streamFailed != true;
    if (streamFailed) {
      _emitToast(appStrings.virtualDisplayStreamFailed);
    }

    if (_pendingVirtualDisplayRequest == 0) return;
    if (display == null) {
      _pendingVirtualDisplayRequest = 0;
      _virtualDisplayTimeoutTimer?.cancel();
      _virtualDisplayTimeoutTimer = null;
      _emitToast(appStrings.virtualDisplayRestricted);
      return;
    }
    if (display.requestId != _pendingVirtualDisplayRequest) return;
    _pendingVirtualDisplayRequest = 0;
    _virtualDisplayTimeoutTimer?.cancel();
    _virtualDisplayTimeoutTimer = null;
    if (display.result == SessionVirtualDisplayResult.created &&
        display.streamFailed) {
      return;
    }
    final message = switch (display.result) {
      SessionVirtualDisplayResult.created => appStrings.virtualDisplayReady(
        display.width,
        display.height,
        display.refreshRate,
      ),
      SessionVirtualDisplayResult.removed => appStrings.virtualDisplayRemoved,
      SessionVirtualDisplayResult.invalidMode =>
        appStrings.virtualDisplayInvalidMode,
      SessionVirtualDisplayResult.driverUnavailable =>
        appStrings.virtualDisplayDriverRequired,
      SessionVirtualDisplayResult.restricted =>
        appStrings.virtualDisplayRestricted,
      _ => appStrings.virtualDisplayFailed,
    };
    _emitToast(message);
  }

  void toggleMute() {
    if (isExtendedDisplay) return;
    _audioMuted = !_audioMuted;
    if (_audioMuted) {
      if (_audioVolumePercent > 0) _volumeBeforeMute = _audioVolumePercent;
    } else if (_audioVolumePercent == 0) {
      _audioVolumePercent = _volumeBeforeMute > 0 ? _volumeBeforeMute : 100;
    }
    profile.audioMuted = _audioMuted;
    profile.audioVolume = _audioMuted ? 0 : _audioVolumePercent;
    _saveProfile();
    _updateAudioMute();
    notifyListeners();
  }

  void setAudioVolumePercent(int percent) {
    if (isExtendedDisplay) return;
    final clamped = percent.clamp(0, 100);
    _audioVolumePercent = clamped;
    if (clamped > 0) _volumeBeforeMute = clamped;
    _audioMuted = clamped == 0;
    profile.audioMuted = _audioMuted;
    profile.audioVolume = clamped;
    _saveProfile();
    _updateAudioMute();
    notifyListeners();
  }

  void toggleVirtualSpeaker() {
    if (!canToggleVirtualSpeaker) return;
    _speakerPreferenceApplied = true;
    _setVirtualSpeaker(!_virtualSpeaker);
    profile.virtualSpeaker = _virtualSpeaker;
    _saveProfile();
    notifyListeners();
  }

  void _setVirtualSpeaker(bool enabled) {
    _virtualSpeaker = enabled;
    engine.setVirtualAudio(
      _sessionHandle,
      virtualSpeaker: enabled,
      virtualMic: _micEnabled,
    );
  }

  Future<void> toggleMicPassthrough() async {
    if (!canUseMic) return;
    final enabled = !_micEnabled;
    if (enabled) {
      final session = _sessionHandle;
      final generation = ++_micGeneration;
      final granted = await platformBridge.requestMicrophonePermission();
      if (!canUseMic || _sessionHandle != session || _disposed ||
          generation != _micGeneration) {
        return;
      }
      if (!granted) {
        _emitToast(appStrings.grantMicrophoneAccess);
        return;
      }
    }
    if (!_setMic(enabled)) {
      _emitToast(appStrings.canTStartTheMicrophone);
      return;
    }
    if (_hostStatus.supportsVirtualMic ||
        (!enabled && profile.micEnabled == true)) {
      profile.micEnabled = enabled;
      _saveProfile();
    }
    notifyListeners();
  }

  void _stopMic() {
    _micGeneration++;
    if (_micEnabled) _setMic(false);
  }

  bool _setMic(bool enabled) {
    if (!engine.setMicCaptureEnabled(_sessionHandle, enabled)) return false;
    _micEnabled = enabled;
    if (_hostStatus.supportsVirtualMic ||
        (_hostStatus.micMode == HostMicMode.unknown && _hostStatus.platform == 'windows')) {
      engine.setVirtualAudio(
        _sessionHandle,
        virtualSpeaker: _virtualSpeaker,
        virtualMic: enabled,
      );
    }
    return true;
  }

  bool get _shouldHideHostCursor =>
      !_pointerCaptureActive &&
      !_viewOnly &&
      _settings.absoluteMouse &&
      !_hostStatus.requiresSecureDesktopInput;

  void _syncMouseMode() {
    final sess = _sessionHandle;
    if (sess == null || _viewOnlyLocked) return;
    final mode = _settings.smartMouse
        ? 2
        : (_pointerCaptureActive ? 1 : 0);
    engine.setMouseMode(
      sess,
      mouseMode: mode,
      hideHostCursor: _shouldHideHostCursor,
    );
  }

  void _applySmartMouse(HostSessionStatusDto status) {
    if (!_settings.smartMouse ||
        _viewOnly ||
        _viewOnlyLocked ||
        isExtendedDisplay ||
        status.requiresSecureDesktopInput) {
      return;
    }
    final smart = status.smartMouse;
    if (smart == null || smart.sequence < _lastSmartMouseSeq) return;
    _lastSmartMouseSeq = smart.sequence;
    if (smart.displayIndex >= 0 &&
        smart.displayIndex != status.activeDisplayIndex) {
      return;
    }
    final wantsRelative =
        smart.mode == SmartMouseMode.relative ||
        (smart.visibility == SmartMouseVisibility.hidden &&
            smart.mode != SmartMouseMode.absolute);
    if (!wantsRelative) {
      _smartMouseManualPause = false;
      if (_smartMouseCaptured && _pointerCaptureActive) {
        _smartMouseCaptured = false;
        unawaited(_setSmartPointerCapture(false));
      }
      return;
    }
    if (_windowFocused && !_pointerCaptureActive && !_smartMouseManualPause) {
      unawaited(_setSmartPointerCapture(true));
    }
  }

  Future<void> _setSmartPointerCapture(bool enable) async {
    if (_disposed || _cancelling) return;
    if (enable && (_viewOnly || _hostStatus.requiresSecureDesktopInput || !_windowFocused)) {
      return;
    }
    final ok = await platformBridge.setPointerCapture(enable);
    if (_disposed || _cancelling) return;
    if (enable && ok) {
      _pointerCaptureActive = true;
      _smartMouseCaptured = true;
    } else if (!enable) {
      _pointerCaptureActive = false;
      _smartMouseCaptured = false;
    }
    _syncMouseMode();
    notifyListeners();
  }

  Future<void> togglePointerCapture() async {
    final next = !_pointerCaptureActive;
    if (next && (_viewOnly || _hostStatus.requiresSecureDesktopInput)) return;
    final ok = await platformBridge.setPointerCapture(next);
    if (ok && next && (_viewOnly || _cancelling || _disposed)) {
      await platformBridge.setPointerCapture(false);
      return;
    }
    _smartMouseCaptured = false;
    _smartMouseManualPause = !next && _settings.smartMouse;
    _pointerCaptureActive = ok;
    _syncMouseMode();
    notifyListeners();
  }

  /// Stops (or resumes) sending input while keeping the picture live.
  void toggleViewOnly() {
    if (viewOnlyLocked) return;
    _viewOnly = !_viewOnly;
    _publishAuxSettings();
    if (_viewOnly) {
      _stopMic();
      releaseHeldInput();
    }
    _syncMouseMode();
    if (_settings.captureSystemKeys) {
      unawaited(platformBridge.setSystemKeyCapture(!_viewOnly));
    }
    for (final pad in _gamepads.entries) {
      _sendGamepad(pad.key, _viewOnly ? null : pad.value);
    }
    notifyListeners();
  }

  bool get canTogglePrivacyScreen {
    if (isExtendedDisplay) return false;
    final status = hostStatus;
    return !viewOnly &&
        status.inputAllowed &&
        status.allowPrivacyScreen &&
        (!status.requiresSecureDesktopInput || status.privacyScreenActive);
  }

  void togglePrivacyScreen() {
    if (!canTogglePrivacyScreen) return;
    final enable = !hostStatus.privacyScreenActive;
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
        _switchDisplay(target.index, remember: false);
      }
    }
    if (profile.privacyScreen == true &&
        canTogglePrivacyScreen &&
        !_hostStatus.privacyScreenActive) {
      sendSystemAction(6);
    }
    if (profile.audioVolume != null) {
      final restored = profile.audioVolume!.clamp(0, 100);
      _audioVolumePercent = restored > 0 ? restored : 100;
      _volumeBeforeMute = _audioVolumePercent;
      _audioMuted = restored == 0 || profile.audioMuted == true;
      _updateAudioMute();
    } else if (profile.audioMuted == true && !_audioMuted) {
      toggleMute();
    }
    // Only a known virtual input can be restored without a deliberate start.
    if (_micGeneration == _micGenerationAtConnect &&
        profile.micEnabled == true &&
        !_micEnabled &&
        _hostStatus.supportsVirtualMic) {
      unawaited(toggleMicPassthrough());
    }
  }

  void sendSystemAction(int action) {
    if (_viewOnly || isExtendedDisplay) return;
    engine.sendSystemAction(_sessionHandle, action);
  }

  Future<void> _rebindSurfaceForRecovery() async {
    if (_disposed || _sessionHandle == null) return;
    final handleId = await platformBridge.rebindSurface();
    if (_disposed || _sessionHandle == null || handleId == 0) return;
    _surfaceHandleId = handleId;
    engine.updateSurface(_sessionHandle, handleId);
  }

  void requestIdr() {
    if (_sessionHandle == null) return;
    if (_surfaceHandleId == 0) {
      unawaited(_rebindSurfaceForRecovery());
    }
    engine.requestIdr(_sessionHandle);
  }

  Future<void> pushLocalClipboard() async {
    if (!canPushClipboard) return;
    final clipboard = _clipboard;
    final sent = await clipboard?.push();
    if (identical(_clipboard, clipboard) && !_viewOnly) {
      _emitToast(sent == true ? appStrings.sentToRemoteClipboard : appStrings.remoteClipboardUnchanged);
    }
  }

  Future<void> sendFiles(List<String> paths) async {
    if (canSendFiles && !_cancelling) await _auxChannel?.sendFiles(paths);
  }

  Future<void> disconnect({
    bool notifySignaling = true,
    bool resetState = true,
  }) async {
    if (resetState || notifySignaling || _disposed) {
      _pinAutofill?.stop();
      _pinAutofill = null;
      _recovery.reset();
      _resumeAttempts = 0;
    }
    _cancelling = true;
    try {
      await _cleanupNative(notifySignaling: notifySignaling);
    } finally {
      if (resetState || notifySignaling || _disposed) _clearControllerSession();
    }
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
    _feedback?.finish();
    _feedback = null;
    _stopRelayCountdown();
    if (notifySignaling) _sendSessionEnd('CLIENT_CLOSED', failed: false);
    return _cleanupFuture ??= _releaseNative().whenComplete(() {
      _cleanupFuture = null;
    });
  }

  Future<void> _releaseNative() async {
    _lanChannel?.close();
    _lanChannel = null;
    _standaloneFileChannel?.close();
    _standaloneFileChannel = null;
    _resetGamepadMouse();
    _clipboard?.dispose();
    _clipboard = null;
    _stopMic();
    _eventPollTimer?.cancel();
    _eventPollTimer = null;
    _textFocusTimer?.cancel();
    _textFocusTimer = null;
    _textFocusAnswered = false;
    _textFocus = HostTextFocus.none;
    _remoteCursorShape = 32512;
    _systemDisplay = null;
    _pendingVirtualDisplayRequest = 0;
    _virtualDisplayTimeoutTimer?.cancel();
    _virtualDisplayTimeoutTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _mainlandP2pTimer?.cancel();
    _mainlandP2pTimer = null;
    _relaySwitchPending = false;
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
    _videoCommunityRelay?.close();
    _videoCommunityRelay = null;
    _relayBound.clear();
    _relayPumpTimer?.cancel();
    _relayPumpTimer = null;
    _relaySilenceTimer?.cancel();
    _relaySilenceTimer = null;
    _videoRouteTimer?.cancel();
    _videoRouteTimer = null;
    _videoRelayLocation = '';

    if (_nativeInputSub != null) {
      await platformBridge.setSystemKeyCapture(false);
    }
    await _nativeInputSub?.cancel();
    _nativeInputSub = null;
    _gamepads.clear();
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

    _auxChannel?.dispose();
    _auxChannel = null;

    if (_pointerCaptureActive) {
      _pointerCaptureActive = false;
      await platformBridge.setPointerCapture(false);
    }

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
    _refreshRelayProbe = null;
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

    if (_textureId != null) {
      _textureId = null;
      _videoGeometry = null;
      _surfaceHandleId = 0;
      await platformBridge.destroySurface();
    }
  }

  @override
  void dispose() {
    inkBoard.dispose();
    _disposed = true;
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

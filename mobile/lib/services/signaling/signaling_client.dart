import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:osmium_network/https_channel.dart';
import 'package:osmium_network/mainland_p2p_monitor.dart';
import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/services/signaling/reconnect_window.dart';
import 'package:osmium_network/relay_probe.dart';
import 'package:osmium_network/route_ipv4.dart';
import 'package:osmium_network/socket_timeout.dart';

enum RelayWaitPhase { allocating, queued, connecting, peer, timedOut }

typedef RelayWait = ({RelayWaitPhase phase, int? deadlineMs, RelayQueueStatus? queue});
typedef RelayWaitSink = void Function(RelayWait);

final _relayClock = Stopwatch()..start();
int get relayNowMs => _relayClock.elapsedMilliseconds;

void reportRelayWait(RelayWaitSink? progress, RelayWaitPhase phase, {
  int? deadlineMs,
  RelayQueueStatus? queue,
}) => progress?.call((phase: phase, deadlineMs: deadlineMs, queue: queue));

enum SignalingConnectionState { disconnected, connecting, connected }

class ConnectChallengeEvent {
  const ConnectChallengeEvent({
    required this.sessionId,
    required this.hostDeviceId,
    required this.hostName,
    required this.hostPublicKeyBase64,
    required this.hostChallengeNonceBase64,
    required this.enableEncryption,
    this.relayOnly = false,
    this.viewOnly = false,
    this.boundAuth = false,
    this.sameAccountAuthSecret,
    required this.stunHost,
    required this.stunPort,
  });

  final String sessionId;
  final String hostDeviceId;
  final String hostName;
  final String hostPublicKeyBase64;
  final String hostChallengeNonceBase64;
  final bool enableEncryption;
  final bool relayOnly;
  final bool viewOnly;
  final bool boundAuth;
  final String? sameAccountAuthSecret;
  final String stunHost;
  final int stunPort;
}

class BridgeReadyEvent {
  const BridgeReadyEvent({
    required this.sessionId,
    required this.peerDeviceId,
    required this.candidatesJson,
    this.audioCandidatesJson = '[]',
    required this.stunHost,
    required this.stunPort,
    required this.relayToken,
    required this.relayPath,
    this.audioRelayToken = '',
    this.audioRelayPath = '/relay-audio',
    this.kcpEnabled = false,
    this.samePublicNetwork = false,
    this.p2pQualityHint,
    this.punchDelayMs = 0,
  });

  final String sessionId;
  final String peerDeviceId;
  final String candidatesJson;
  final String audioCandidatesJson;
  final String stunHost;
  final int stunPort;
  final String relayToken;
  final String relayPath;
  final String audioRelayToken;
  final String audioRelayPath;
  final bool kcpEnabled;
  final bool samePublicNetwork;
  final int? p2pQualityHint;
  bool get mainlandP2p => p2pQualityHint != null &&
      p2pQualityHint != MainlandP2pMonitor.unclassified;
  final int punchDelayMs;
}

typedef RelayQueueStatus = ({String sessionId, String channel, int position, int total});

class RelayNodeInfo {
  const RelayNodeInfo({
    this.label = '',
    this.location = '',
    this.isp = '',
    this.address = '',
  });

  final String label;
  final String location;
  final String isp;
  final String address;

  static RelayNodeInfo? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    String read(String key) =>
        (raw[key] is String ? raw[key] as String : '').trim();
    final parts = <String>[];
    for (final key in const ['region', 'city']) {
      final v = read(key);
      if (v.isNotEmpty &&
          !parts.any((p) => p.toLowerCase() == v.toLowerCase())) {
        parts.add(v);
      }
    }
    final location = parts.isNotEmpty ? parts.join(' | ') : read('country');
    return RelayNodeInfo(
      label: read('label'),
      location: location,
      isp: read('isp'),
      address: read('address'),
    );
  }
}

class RelayFallbackEvent {
  const RelayFallbackEvent({
    this.routeId = '',
    this.unavailable = false,
    this.replacement = false,
    this.bitrateKbps,
    required this.sessionId,
    this.channel = 'video',
    required this.relayToken,
    required this.relayPath,
    this.audioRelayToken = '',
    this.audioRelayPath = '/relay-audio',
    this.node,
  });

  final String routeId;
  final bool unavailable;
  final bool replacement;
  final int? bitrateKbps;
  final String sessionId;
  final String channel;
  final String relayToken;
  final String relayPath;
  final String audioRelayToken;
  final String audioRelayPath;
  final RelayNodeInfo? node;
}

class ConnectRejectEvent {
  const ConnectRejectEvent({
    required this.sessionId,
    required this.code,
    required this.reason,
    this.cooldownMs = 0,
    this.challenge,
  });

  final String sessionId;
  final String code;
  final String reason;
  final int cooldownMs;
  final AccountChallengeInfo? challenge;
}

class QuickLaunchStartResponseEvent {
  const QuickLaunchStartResponseEvent({
    required this.requestId,
    required this.hostDeviceId,
    required this.status,
    required this.ok,
    required this.code,
    required this.reason,
    this.pid = 0,
  });

  final String requestId;
  final String hostDeviceId;
  final String status;
  final bool ok;
  final int code;
  final String reason;
  final int pid;
}

class ExtendedDisplayInviteEvent {
  const ExtendedDisplayInviteEvent({
    required this.inviteId,
    required this.hostDeviceId,
    required this.hostDeviceName,
    this.hostUserName = '',
  });

  final String inviteId;
  final String hostDeviceId;
  final String hostDeviceName;
  final String hostUserName;
}

typedef DeviceListOwner = ({String userId, int generation});

typedef SignalingDial = Future<SignalingSocket> Function(String url, {required bool poll});
typedef SignalingTrace = void Function(String stage, Map<String, Object?> data);

Future<SignalingSocket> _openSignal(String url, {required bool poll}) =>
    connectSignalingSocket(url, poll ? const Duration(seconds: 3) : const Duration(seconds: 5),
        version: OsmiumConstants.protocolVersion, pollOnly: poll,
        // _Opening owns the poll fallback, including late background dials.
        retryStreamTimeout: false);

// Only race unregistered transports. A delayed handshake must never register
// a second copy of the device or replace an already selected connection.
class _Opening {
  _Opening(this.dial, this.url);
  final SignalingDial dial;
  final String url;
  final result = Completer<SignalingSocket>();
  int _pending = 0;
  bool polling = false;

  Future<void> start({required bool poll}) async {
    if (result.isCompleted || polling) return;
    polling = poll;
    _pending++;
    try {
      final socket = await dial(url, poll: poll);
      if (result.isCompleted) {
        socket.close(1006).ignore();
      } else {
        result.complete(socket);
      }
    } catch (error, stack) {
      if (_pending == 1 && !result.isCompleted) result.completeError(error, stack);
    } finally {
      _pending--;
    }
  }
}

class SignalingClient {
  SignalingClient() : _dial = _openSignal, _routeIpv4 = RouteIpv4Resolver(OsmiumConstants.protocolVersion);
  SignalingClient.forTesting(this._dial) : _routeIpv4 = null;

  static const _relayTransportCaps = [
    'kcp-v1',
    'community-relay-v2',
    'community-relay-wss-v1',
    'community-relay-queue',
    'community-relay-quality-v1',
    'community-relay-path-v1',
    'community-relay-overlap-v1',
  ];

  /// session_end reason when the server tore the session down only because the
  /// peer's signaling socket dropped; a direct media path may still be alive.
  static const peerOfflineReason = 'PEER_SIGNALING_OFFLINE';

  /// Consecutive failures before the server counts as unreachable; Windows
  /// `SignalingClient.OfflineFailureThreshold`.
  static const int offlineFailureThreshold = 3;

  final SignalingDial _dial;
  final RouteIpv4Resolver? _routeIpv4;
  SignalingSocket? _ws;
  _Opening? _opening;
  final _stageClock = Stopwatch();
  final _activityAge = Stopwatch();
  final _checks = <void Function(String)>{};
  int _foregroundChecks = 0;
  bool _fastRetryUsed = false;
  String? _firstRegisterReply;
  int? _firstRegisterReplyMs;
  int _rejections = 0;
  String? _connectionError;
  String? get connectionError => _connectionError;
  int? _registrationError;
  int? get registrationError => _registrationError;
  bool get registrationStopped => _registrationError == OsmiumErrorCode.versionUnsupported ||
      _registrationError == OsmiumErrorCode.invalidDeviceId;
  final _clientAge = Stopwatch()..start();
  late final reconnectWindow = ReconnectWindow(() => _clientAge.elapsedMilliseconds);
  Map<String, Object> _lastRejection = const {};
  Timer? _stageTimer;
  String? get httpProtocol => _ws?.readyState == HttpsChannel.open ? _ws?.protocol : null;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  Timer? _registerTimer;
  Timer? _probeTimer;
  bool _running = false;
  bool _connecting = false;
  bool _registered = false;
  bool _accountAuthenticated = false;
  String? _authenticatedUserId;
  bool _awaitingPong = false;
  int _socketEpoch = 0;
  int _reconnectAttempt = 0;
  int _failures = 0;
  int _lastSignalingRttMs = 0;
  DateTime _lastPingSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  String _serverUrl = OsmiumConstants.defaultSignalingUrl;
  String _deviceId = '';
  bool _supportsSessionEndAck = false;
  final _liveSessions = <String, (String, String)>{};
  final _pendingConfirms = <String>{};
  final _pendingSessionEnds = <String, ({
    Map<String, dynamic> payload,
    String server,
    String device,
    DateTime expiresAt,
  })>{};
  String _deviceSecret = '';
  String _pendingFallbackDeviceSecret = '';
  String _instanceId = DeviceIdentity.generateDeviceSecret().substring(0, 24);
  bool _installationInstance = false;
  String _deviceName = 'Osmium Mobile';
  String _ltoken = '';
  String _registeredLtoken = '';

  bool encryptionRequired = false;
  String advertisedStunHost = 'osmium.fufu.skin';
  int advertisedStunPort = 3478;
  SignalingConnectionState _state = SignalingConnectionState.disconnected;

  SignalingConnectionState get state => _state;
  String get serverUrl => _serverUrl;

  final _stateCtrl = StreamController<SignalingConnectionState>.broadcast();
  DeviceListOwner? Function()? deviceListOwner;
  final _devicesCtrl =
      StreamController<(DeviceListOwner, List<AccountDeviceDto>)>.broadcast();
  final _challengeCtrl = StreamController<ConnectChallengeEvent>.broadcast();
  final _authVerifiedCtrl = StreamController<String>.broadcast();
  final _bridgeReadyCtrl = StreamController<BridgeReadyEvent>.broadcast();
  final _avatarReviewChanges = StreamController<void>.broadcast();
  final _phoneSignInRequests = StreamController<void>.broadcast();
  final _messageCenterChanges = StreamController<Map<String, dynamic>>.broadcast();
  final _relayBitrateCtrl = StreamController<String>.broadcast();
  Stream<String> get relayBitrateStream => _relayBitrateCtrl.stream;
  bool _guestControllerPolicy = false;
  bool get guestControllerEnabled =>
      state == SignalingConnectionState.connected && _guestControllerPolicy;
  final _relayChannels = <String, int>{};
  final _relayBitrates = <String, (String, int)>{};
  final _relayLossReports = <String, int>{};
  final _relayFailures = <(String, String, String), (String, int)>{};
  final _relayClock = Stopwatch()..start();
  final _relayQueueCtrl = StreamController<RelayQueueStatus>.broadcast();
  Stream<RelayQueueStatus> get relayQueueStream => _relayQueueCtrl.stream;
  final _relayFallbackCtrl = StreamController<RelayFallbackEvent>.broadcast();
  final _rejectCtrl = StreamController<ConnectRejectEvent>.broadcast();
  final _sessionEndedCtrl = StreamController<(String, String)>.broadcast();
  final _sessionEstablishedCtrl = StreamController<String>.broadcast();
  final _cooldownCtrl = StreamController<int>.broadcast();
  final _unreachableCtrl = StreamController<void>.broadcast();
  final _quickLaunchSyncCtrl = StreamController<void>.broadcast();
  final _quickLaunchStartResCtrl =
      StreamController<QuickLaunchStartResponseEvent>.broadcast();
  final _extendedDisplayInviteCtrl =
      StreamController<ExtendedDisplayInviteEvent>.broadcast();
  final _deviceIdReassignedCtrl = StreamController<(String, String?)>.broadcast();
  final _accountAuthCtrl = StreamController<bool>.broadcast();
  final _accountRevokedCtrl = StreamController<String>.broadcast();

  Stream<SignalingConnectionState> get stateStream => _stateCtrl.stream;
  Stream<List<AccountDeviceDto>> get accountDevicesStream => _devicesCtrl.stream
      .where((event) => event.$1 == deviceListOwner?.call())
      .map((event) => event.$2);
  Stream<bool> get accountAuthStatusStream => _accountAuthCtrl.stream;
  Stream<String> get accountRevokedStream => _accountRevokedCtrl.stream;
  bool get canRequestRelay => _registered && _state == SignalingConnectionState.connected &&
      _ws?.readyState == HttpsChannel.open;
  bool get isAccountAuthenticated => _registered && _accountAuthenticated;
  Stream<ConnectChallengeEvent> get challengeStream => _challengeCtrl.stream;
  Stream<String> get authVerifiedStream => _authVerifiedCtrl.stream;
  Stream<BridgeReadyEvent> get bridgeReadyStream => _bridgeReadyCtrl.stream;
  Stream<void> get avatarReviewChanges => _avatarReviewChanges.stream;
  Stream<void> get phoneSignInRequests => _phoneSignInRequests.stream;
  Stream<Map<String, dynamic>> get messageCenterChanges => _messageCenterChanges.stream;
  Stream<RelayFallbackEvent> get relayFallbackStream =>
      _relayFallbackCtrl.stream;
  Stream<ConnectRejectEvent> get rejectStream => _rejectCtrl.stream;
  Stream<(String, String)> get sessionEndedStream => _sessionEndedCtrl.stream;
  Stream<String> get sessionEstablishedStream => _sessionEstablishedCtrl.stream;
  Stream<int> get cooldownStream => _cooldownCtrl.stream;
  Stream<void> get quickLaunchSyncStream => _quickLaunchSyncCtrl.stream;
  Stream<QuickLaunchStartResponseEvent> get quickLaunchStartResponseStream =>
      _quickLaunchStartResCtrl.stream;
  Stream<ExtendedDisplayInviteEvent> get extendedDisplayInviteStream =>
      _extendedDisplayInviteCtrl.stream;
  Stream<(String, String?)> get deviceIdReassignedStream =>
      _deviceIdReassignedCtrl.stream;

  /// Fires once per failure streak, when [offlineFailureThreshold]
  /// consecutive attempts have failed without a `registered` reply.
  Stream<void> get unreachableStream => _unreachableCtrl.stream;

  static String normalizeServerUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return OsmiumConstants.defaultSignalingUrl;
    }
    return httpsServerUrl(raw);
  }

  /// Normalizes a user-entered custom server override; returns empty string
  /// when blank or identical to the official default signaling origin.
  static String normalizeServerOverride(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    final normalized = normalizeServerUrl(trimmed);
    if (normalized.toLowerCase() ==
        OsmiumConstants.defaultSignalingUrl.toLowerCase()) {
      return '';
    }
    return normalized;
  }

  static bool isValidServerOverride(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return true;
    final normalized = normalizeServerUrl(trimmed);
    final uri = Uri.tryParse(normalized);
    return uri != null &&
        uri.isScheme('https') && uri.userInfo.isEmpty && !uri.hasQuery &&
        uri.host.isNotEmpty &&
        !uri.hasFragment;
  }

  static String apiBaseUrlFromSignaling(String? raw) =>
      isValidServerOverride(raw) ? normalizeServerUrl(raw) : OsmiumConstants.defaultApiBaseUrl;

  void updateServerUrl(String? raw) {
    final next = normalizeServerUrl(raw);
    if (next == _serverUrl) return;
    _serverUrl = next;
    reconnectWindow.clear();
    _clearRejections();
    final host = Uri.tryParse(next)?.host ?? '';
    if (host.isNotEmpty) {
      advertisedStunHost = host;
    }
    if (!_running) return;
    _socketEpoch += 1;
    _connecting = false;
    _registered = false;
    _accountAuthenticated = false;
    _awaitingPong = false;
    _reconnectAttempt = 0;
    _failures = 0;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    _registerTimer?.cancel();
    _probeTimer?.cancel();
    _detachAndCloseSocket(_ws);
    _setState(SignalingConnectionState.disconnected);
    _connect();
  }

  void start({
    String serverUrl = OsmiumConstants.defaultSignalingUrl,
    required String deviceId,
    required String deviceName,
    String deviceSecret = '',
    String? ltoken,
    String? instanceId,
  }) {
    _serverUrl = normalizeServerUrl(serverUrl);
    final host = Uri.tryParse(_serverUrl)?.host ?? '';
    if (host.isNotEmpty) {
      advertisedStunHost = host;
    }
    _deviceId = DeviceIdentity.normalizeDeviceId(deviceId);
    _deviceSecret = deviceSecret.trim();
    if (instanceId != null && RegExp(r'^[a-zA-Z0-9_-]{24}$').hasMatch(instanceId)) {
      _instanceId = instanceId;
      _installationInstance = true;
    }
    _deviceName = deviceName;
    _ltoken = ltoken ?? '';
    _running = true;
    _connectionError = null;
    _reconnectAttempt = 0;
    _failures = 0;
    _connect();
  }

  void updateDeviceIdentity({
    required String deviceId,
    String? deviceSecret,
  }) {
    final normalized = DeviceIdentity.normalizeDeviceId(deviceId);
    if (normalized.length < 6 || normalized.length > 12) return;
    final idChanged = normalized != _deviceId;
    if (idChanged) reconnectWindow.clear();
    _deviceId = normalized;
    if (deviceSecret != null && deviceSecret.trim().length >= 16) {
      _deviceSecret = deviceSecret.trim();
    }
    if (idChanged && _registrationError != null &&
        _registrationError != OsmiumErrorCode.rateLimited) {
      _clearRejections();
      retryNow();
    }
    if (idChanged && _registered) {
      _accountAuthenticated = false;
      _pendingFallbackDeviceSecret = DeviceIdentity.generateDeviceSecret();
      _registeredLtoken = _ltoken;
      sendJson({
        'type': 'register',
        'deviceId': _deviceId,
        'deviceSecret': _deviceSecret,
        'fallbackDeviceSecret': _pendingFallbackDeviceSecret,
        'instanceId': _instanceId,
        'supportsDeviceIdReassign': true,
        'deviceName': _deviceName,
        'allowRemote': false,
        'clientVersion': OsmiumConstants.protocolVersion,
        'osVersion': mobilePlatformName,
        'ltoken': _ltoken,
      });
    }
  }

  void retryNow() {
    if (!_running || _connecting || _registrationError != null) return;
    _reconnectAttempt = 0;
    _failures = 0;
    if (_state != SignalingConnectionState.disconnected) return;
    _connect();
  }

  void _notifyChecks(String stage) {
    for (final check in _checks.toList()) {
      check(stage);
    }
  }

  // A slow event-stream opener can coexist with one ordinary HTTPS poll.
  // After a register has been sent, close that socket before trying another.
  void _watchForegroundStage() {
    if (_foregroundChecks == 0 || _stageTimer?.isActive == true ||
        _registered || (_fastRetryUsed && _opening == null)) {
      return;
    }
    final opening = _opening;
    final socket = _ws;
    if (opening == null && socket == null) return;
    final epoch = _socketEpoch;
    final budget = opening != null ? 1200 : (3 * _lastSignalingRttMs).clamp(1600, 2600);
    _stageTimer = Timer(Duration(milliseconds: max(0, budget - _stageClock.elapsedMilliseconds)), () {
      if (!_running || epoch != _socketEpoch || _registered ||
          _foregroundChecks == 0 || (_fastRetryUsed && opening == null)) {
        return;
      }
      if (opening != null && identical(_opening, opening) && !opening.polling) {
        _notifyChecks('poll_fallback');
        unawaited(opening.start(poll: true));
      } else if (socket != null && identical(_ws, socket)) {
        _notifyChecks('register_timeout');
        _forceReconnectSocket(socket);
      }
    });
  }

  void ensureAlive({bool forceProbe = false}) {
    if (!_running || _connecting || _registrationError != null) return;
    final ws = _ws;
    if (ws == null || ws.readyState != HttpsChannel.open ||
        _state == SignalingConnectionState.disconnected) {
      _reconnectTimer?.cancel();
      _connect();
      return;
    }
    // A registration response itself proves liveness. Do not keep extending
    // an outstanding probe when resume and network callbacks arrive together.
    if (!forceProbe || !_registered || _probeTimer?.isActive == true) return;
    final epoch = _socketEpoch;
    final sentAt = DateTime.now();
    if (!sendJson({'type': 'ping', 'clientTs': sentAt.millisecondsSinceEpoch})) {
      _notifyChecks('probe_send_failed');
      _forceReconnectSocket(ws);
      return;
    }
    _awaitingPong = true;
    _lastPingSentAt = sentAt;
    final budget = (3 * _lastSignalingRttMs).clamp(900, 2000);
    _probeTimer = Timer(Duration(milliseconds: budget), () {
      if (!_running || !identical(_ws, ws) || epoch != _socketEpoch) return;
      _notifyChecks('probe_timeout');
      _forceReconnectSocket(ws);
    });
    _notifyChecks('probe_sent');
  }

  Future<bool> ensureConnectedAndResponsive({
    Duration timeout = const Duration(seconds: 4),
    bool foreground = false,
    SignalingTrace? trace,
  }) {
    final clock = Stopwatch()..start();
    void report(String stage) => trace?.call(stage, {
      'waitMs': clock.elapsedMilliseconds,
      'state': _state.name,
      'registered': _registered,
      'probing': _probeTimer?.isActive == true,
      'activityAgeMs': _activityAge.isRunning ? _activityAge.elapsedMilliseconds : null,
      'stageMs': _stageClock.elapsedMilliseconds,
      'clientAgeMs': _clientAge.elapsedMilliseconds,
      'installationInstance': _installationInstance,
      'registerFirstReply': ?_firstRegisterReply,
      'registerFirstReplyMs': ?_firstRegisterReplyMs,
      if (_registrationError != null) ..._lastRejection
      else if (stage == 'start' && _lastRejection.isNotEmpty)
        'previousRegisterRejection': _lastRejection,
      if (_ws case final HttpsChannel channel) ...channel.signalingDiagnostics,
      'protocol': httpProtocol,
      'retry': _reconnectAttempt,
      'rttMs': _lastSignalingRttMs,
    });
    report('start');
    if (!_running) return Future.value(false);
    if (_registrationError != null) {
      report('register_blocked');
      return Future.value(false);
    }
    if (canRequestRelay && !_awaitingPong && _probeTimer?.isActive != true &&
        _activityAge.elapsed < const Duration(seconds: 8)) {
      report('cached');
      return Future.value(true);
    }
    if (timeout <= Duration.zero) return Future.value(false);

    // One deadline per caller. A short relay check can leave without
    // cancelling another caller's probe or leaking a stream subscription.
    final done = Completer<bool>();
    late final Timer deadline;
    void check(String stage) {
      report(stage);
      final ready = (stage == 'registered' || stage == 'probe_reply') && canRequestRelay;
      if (!ready && stage != 'timeout' && stage != 'stopped' &&
          stage != 'register_rejected') {
        return;
      }
      if (!_checks.remove(check)) return;
      deadline.cancel();
      if (foreground && --_foregroundChecks == 0) _stageTimer?.cancel();
      done.complete(ready);
    }
    _checks.add(check);
    if (foreground && _foregroundChecks++ == 0) _fastRetryUsed = false;
    deadline = Timer(timeout, () => check('timeout'));
    ensureAlive(forceProbe: true);
    _watchForegroundStage();
    return done.future;
  }

  void _detachAndCloseSocket(SignalingSocket? ws, {int? code}) {
    if (ws == null) return;
    if (identical(_ws, ws)) {
      _ws = null;
    }
    try {
      ws.close(code);
    } catch (_) {}
  }

  void _handleSocketLost(SignalingSocket ws, {Object? error}) {
    if (!identical(_ws, ws)) return;
    final protocol = ws.protocol;
    if (!_registered) _notifyChecks('register_disconnected');
    _detachAndCloseSocket(ws);
    _scheduleReconnect(failedProtocol: protocol, error: error);
  }

  void _forceReconnectSocket(SignalingSocket ws) {
    if (!identical(_ws, ws)) return;
    _socketEpoch += 1;
    _connecting = false;
    // Reconnect signaling without ending an established direct session.
    final protocol = ws.protocol;
    _detachAndCloseSocket(ws, code: 4100);
    _scheduleReconnect(immediate: true, failedProtocol: protocol);
  }

  void stop() {
    _running = false;
    reconnectWindow.clear();
    _clearRejections();
    _stageTimer?.cancel();
    _opening = null;
    _connecting = false;
    _socketEpoch += 1;
    _registered = false;
    _accountAuthenticated = false;
    _awaitingPong = false;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    _registerTimer?.cancel();
    _probeTimer?.cancel();
    _detachAndCloseSocket(_ws);
    _setState(SignalingConnectionState.disconnected);
    _notifyChecks('stopped');
  }

  void updateAuthToken(String? ltoken) {
    final next = ltoken ?? '';
    if (next == _ltoken &&
        _registered &&
        (next.isEmpty
            ? !_accountAuthenticated
            : (_accountAuthenticated && next == _registeredLtoken))) {
      return;
    }
    final changed = _ltoken != next;
    if (next.isEmpty || (_authenticatedUserId != null &&
        _authenticatedUserId != deviceListOwner?.call()?.userId)) {
      _accountAuthenticated = false;
      _authenticatedUserId = null;
    }
    _ltoken = next;
    if (changed && _registrationError == OsmiumErrorCode.forbidden) {
      _clearRejections();
      retryNow();
    }
    if (_registered) {
      _registeredLtoken = next;
      sendJson({'type': 'auth_update', 'ltoken': next});
    }
  }

  void updateDeviceName(String deviceName) {
    _deviceName = deviceName;
    if (_registered) {
      sendJson({
        'type': 'update_status',
        'allowRemote': false,
        'deviceName': _deviceName,
      });
    }
  }

  void _setState(SignalingConnectionState next) {
    if (_state != next) {
      _state = next;
      _stateCtrl.add(next);
    }
  }

  Future<void> _connect({bool poll = false}) async {
    if (!_running || _connecting || _registrationError != null) return;
    unawaited(_routeIpv4?.refresh(reconnect: true));
    _connecting = true;
    final epoch = ++_socketEpoch;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    _registerTimer?.cancel();
    _probeTimer?.cancel();
    _stageTimer?.cancel();
    _detachAndCloseSocket(_ws);
    _registered = false;
    _accountAuthenticated = false;
    _awaitingPong = false;
    _firstRegisterReply = null;
    _firstRegisterReplyMs = null;
    _setState(SignalingConnectionState.connecting);

    try {
      _stageClock..reset()..start();
      final opening = _opening = _Opening(_dial, _serverUrl);
      _notifyChecks(poll ? 'poll_open' : 'dial');
      unawaited(opening.start(poll: poll));
      _watchForegroundStage();
      final ws = await opening.result.future;
      if (!_running || epoch != _socketEpoch) {
        try {
          await ws.close(1006);
        } catch (_) {}
        return;
      }
      _opening = null;
      _stageTimer?.cancel();
      _ws = ws;
      _connecting = false;
      _notifyChecks('opened');
      _stageClock..reset()..start();
      _awaitingPong = false;

      _registeredLtoken = _ltoken;
      _pendingFallbackDeviceSecret = DeviceIdentity.generateDeviceSecret();
      final sent = sendJson({
        'type': 'register',
        'deviceId': _deviceId,
        'deviceSecret': _deviceSecret,
        'fallbackDeviceSecret': _pendingFallbackDeviceSecret,
        'instanceId': _instanceId,
        'supportsDeviceIdReassign': true,
        'deviceName': _deviceName,
        'allowRemote': false,
        'clientVersion': OsmiumConstants.protocolVersion,
        'osVersion': mobilePlatformName,
        'ltoken': _ltoken,
      });

      if (!sent || ws.readyState != HttpsChannel.open) {
        _notifyChecks('register_send_failed');
        _handleSocketLost(ws);
        return;
      }
      _notifyChecks('register_sent');
      _watchForegroundStage();
      _registerTimer = Timer(const Duration(seconds: 5), () {
        if (!_registered && identical(_ws, ws) && epoch == _socketEpoch) {
          _notifyChecks('register_timeout');
          _forceReconnectSocket(ws);
        }
      });

      _heartbeatTimer = Timer.periodic(const Duration(seconds: 10), (_) {
        if (!identical(_ws, ws) || epoch != _socketEpoch) return;
        if (ws.readyState != HttpsChannel.open) {
          _forceReconnectSocket(ws);
          return;
        }
        final now = DateTime.now();
        if (_awaitingPong && now.difference(_lastPingSentAt).inSeconds >= 12) {
          _forceReconnectSocket(ws);
          return;
        }
        final sessions = _liveSessionIds();
        if (sessions.isEmpty && !_awaitingPong && now.difference(_lastPingSentAt).inSeconds < 19) return;
        final pingPayload = <String, dynamic>{
          'type': 'ping',
          'clientTs': now.millisecondsSinceEpoch,
          if (_lastSignalingRttMs > 0) 'rttMs': _lastSignalingRttMs,
          'sessionIds': sessions,
        };
        _flushSessionEnds();
        if (sendJson(pingPayload)) {
          if (!_awaitingPong) {
            _awaitingPong = true;
            _lastPingSentAt = now;
          }
        } else {
          _forceReconnectSocket(ws);
        }
      });

      ws.listen(
        (raw) {
          if (!identical(_ws, ws) || epoch != _socketEpoch) return;
          _onMessage(raw);
        },
        onError: (Object error) {
          if (!identical(_ws, ws) || epoch != _socketEpoch) return;
          _handleSocketLost(ws, error: error);
        },
        onDone: () {
          if (!identical(_ws, ws) || epoch != _socketEpoch) return;
          _handleSocketLost(ws);
        },
        cancelOnError: true,
      );
    } catch (error) {
      if (epoch == _socketEpoch) {
        _notifyChecks(error is TimeoutException ? 'dial_timeout' : 'dial_failed');
        _connecting = false;
        // A background open may time out without a foreground race. Start
        // its poll here so it cannot outlive stop(), a winner or a URL change.
        if (error is TimeoutException && _opening?.polling == false) {
          _notifyChecks('poll_fallback');
          unawaited(_connect(poll: true));
          return;
        }
        _scheduleReconnect(
          failedProtocol: _opening?.polling == true ? 'HTTP/1.1' : null,
          error: error,
        );
      }
    } finally {
      if (epoch == _socketEpoch) {
        _connecting = false;
      }
    }
  }

  void _scheduleReconnect({
    bool immediate = false,
    String? failedProtocol,
    Object? error,
  }) {
    _opening = null;
    _stageTimer?.cancel();
    _heartbeatTimer?.cancel();
    _registerTimer?.cancel();
    _probeTimer?.cancel();
    _registered = false;
    _accountAuthenticated = false;
    _awaitingPong = false;
    _detachAndCloseSocket(_ws);
    if (!_running) {
      _setState(SignalingConnectionState.disconnected);
      return;
    }
    _setState(SignalingConnectionState.disconnected);
    _notifyChecks('disconnected');
    if (_registrationError != null) return;
    if (_foregroundChecks > 0 && !_fastRetryUsed) {
      _fastRetryUsed = true;
      _reconnectTimer?.cancel();
      _notifyChecks('fast_reconnect');
      // A stalled HTTP/1.1 poll should retry normal transport selection
      // (including HTTP/3 when available), not force another poll.
      _reconnectTimer = Timer(const Duration(milliseconds: 100),
          () => _connect(poll: failedProtocol != 'HTTP/1.1'));
      return;
    }
    if (immediate) {
      _reconnectAttempt = 0;
      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(const Duration(milliseconds: 250), _connect);
      return;
    }
    _failures++;
    if (_failures >= offlineFailureThreshold) {
      _connectionError = error?.toString() ?? OsmiumI18n.current.serverUnreachableTitle;
    }
    if (_failures == offlineFailureThreshold) _unreachableCtrl.add(null);
    _reconnectAttempt++;
    final delayMs = (1500 * _reconnectAttempt).clamp(1500, 12000);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(milliseconds: delayMs), _connect);
  }

  bool _relayPathProbeRunning = false;
  int _nextRelayPathProbeAt = 0;

  void _requestRelayPathProbe({bool immediate = false}) {
    final now = _relayClock.elapsedMilliseconds;
    if (!immediate && now < _nextRelayPathProbeAt) return;
    _nextRelayPathProbeAt = now + 35000 + Random().nextInt(10001);
    final ws = _ws;
    unawaited(_routeIpv4?.refresh().then((_) {
      if (ws != null && identical(_ws, ws) && _registered) {
        sendJson({'type': 'relay_path_request', 'transportCaps': _relayTransportCaps});
      }
    }));
  }


  Future<void> _replyRelayPathProbe(Map<String, dynamic> message) async {
    final ws = _ws;
    final probeId = message['probeId'];
    final candidates = message['candidates'];
    if (_relayPathProbeRunning || ws == null ||
        probeId is! String || probeId.length != 36 ||
        candidates is! List || candidates.isEmpty || candidates.length > 3) {
      return;
    }
    _relayPathProbeRunning = true;
    try {
      // Allow more time for TCP, TLS and the ping on cellular networks.
      const timeout = Duration(milliseconds: 4000);
      final results = await Future.wait(
        candidates.map((candidate) => measureRelayPath(candidate, timeout)),
      );
      if (identical(_ws, ws)) {
        sendJson({
          'type': 'relay_path_result',
          'probeId': probeId,
          'results': results,
        });
      }
    } finally {
      _relayPathProbeRunning = false;
    }
  }

  bool sendJson(Map<String, dynamic> payload) {
    final ws = _ws;
    if (ws == null || ws.readyState != HttpsChannel.open) return false;
    try {
      ws.add(jsonEncode(_routeIpv4?.attach(payload) ?? payload));
      return true;
    } catch (_) {
      return false;
    }
  }

  void _clearRejections() {
    _connectionError = null;
    _registrationError = null;
    _rejections = 0;
    _lastRejection = const {};
  }

  // An unscoped error before registration is a server reply. Racing another
  // transport cannot resolve a device conflict or a rate limit.
  void _rejectRegistration(Map<String, dynamic> message) {
    final code = int.tryParse(message['code'].toString());
    final error = code != null && code > 0 && code < 10000 ? code : -1;
    _registrationError = error;
    final reason = message['message'] ?? message['reason'];
    _connectionError = [
      if (reason is String && reason.trim().isNotEmpty) reason,
      if (error > 0) OsmiumI18n.current.connectionDeclinedWithCode(error),
      if (error < 0 && (reason is! String || reason.trim().isEmpty))
        OsmiumI18n.current.signalingIsnTAvailableTryAgainShortly,
    ].join('\n');
    _rejections++;
    final terminal = registrationStopped;
    var retryMs = min(30000, 2000 << min(_rejections - 1, 4));
    if (error == OsmiumErrorCode.rateLimited) retryMs = max(retryMs, 10000);
    if (error == OsmiumErrorCode.forbidden) retryMs = max(retryMs, 30000);
    for (final key in const ['retryAfterMs', 'cooldownRemainingMs', 'remainingMs', 'cooldownMs']) {
      final hint = int.tryParse(message[key].toString());
      if (hint != null) retryMs = max(retryMs, hint.clamp(0, 86400000));
    }
    _stageClock.stop();
    _lastRejection = {
      'registerErrorCode': error,
      'atClientAgeMs': _clientAge.elapsedMilliseconds,
      'registerErrorProtocol': ?httpProtocol,
      'registerErrorMs': _stageClock.elapsedMilliseconds,
      'registerRetryMs': terminal ? 0 : retryMs,
      'registerRejectCount': _rejections,
    };
    _notifyChecks('register_rejected');
    _reconnectTimer?.cancel();
    _scheduleReconnect();
    if (!_running || terminal) return;
    _reconnectTimer = Timer(Duration(milliseconds: retryMs), () {
      _registrationError = null;
      _connect();
    });
  }

  void _onMessage(dynamic raw) {
    final now = DateTime.now();
    if (raw is! String) return;
    Map<String, dynamic> root;
    try {
      root = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final type = (root['type'] ?? '').toString();
    if (type.isEmpty) return;
    if (!_registered && _firstRegisterReply == null) {
      _firstRegisterReplyMs = _stageClock.elapsedMilliseconds;
      _firstRegisterReply = switch (type) {
        'registered' || 'service_policy' || 'error' || 'pong' || 'replaced' => type,
        _ => 'other',
      };
    }
    _activityAge..reset()..start();
    _awaitingPong = false;
    if (_probeTimer?.isActive == true) {
      _probeTimer?.cancel();
      _notifyChecks('probe_reply');
    }
    switch (type) {
      case 'pong':
        if (state == SignalingConnectionState.connected) _requestRelayPathProbe();
        final clientTs = (root['clientTs'] as num?)?.toInt();
        if (clientTs != null && clientTs > 0) {
          final sample = now.millisecondsSinceEpoch - clientTs;
          if (sample >= 1 && sample <= 5000) _lastSignalingRttMs = sample;
        }
        break;

      case 'avatar_review_changed':
        _avatarReviewChanges.add(null);
        break;
      case 'phone_approval_requested':
        _phoneSignInRequests.add(null);
        break;
      case 'message_center_changed':
        _messageCenterChanges.add(root);
        break;

      case 'service_policy':
        _guestControllerPolicy = root['guestControllerEnabled'] == true;
        _stateCtrl.add(state);
        break;

      case 'registered':
        _requestRelayPathProbe(immediate: true);
        _guestControllerPolicy = root['guestControllerEnabled'] == true;
        encryptionRequired = root['encryptionRequired'] == true;
        final assignedId = DeviceIdentity.normalizeDeviceId(
          (root['deviceId'] ?? '').toString(),
        );
        final reassigned = root['deviceIdReassigned'] == true;
        final useFallbackSecret = root['useFallbackSecret'] == true;
        if (assignedId.length >= 6 &&
            assignedId.length <= 12 &&
            (reassigned || assignedId != _deviceId)) {
          String? rotatedSecret;
          _deviceId = assignedId;
          if (useFallbackSecret && _pendingFallbackDeviceSecret.length >= 16) {
            _deviceSecret = _pendingFallbackDeviceSecret;
            rotatedSecret = _deviceSecret;
          }
          _deviceIdReassignedCtrl.add((_deviceId, rotatedSecret));
        }
        _registered = true;
        _connectionError = null;
        _rejections = 0;
        _reconnectAttempt = 0;
        _stageTimer?.cancel();
        _stageClock.stop();
        _supportsSessionEndAck = root['sessionEndAck'] == true;
        _flushSessionEnds();
        final sessionIds = _liveSessionIds();
        if (sessionIds.isNotEmpty) {
          sendJson({'type': 'ping', 'sessionIds': sessionIds});
          for (final sid in sessionIds.where(_pendingConfirms.contains)) {
            sendJson({'type': 'session_confirm', 'sessionId': sid});
          }
        }
        _authenticatedUserId = root['userId']?.toString();
        _accountAuthenticated = _ltoken.isNotEmpty &&
            root['accountAuthenticated'] == true &&
            (_authenticatedUserId == null || deviceListOwner == null ||
                _authenticatedUserId == deviceListOwner!()?.userId);
        _failures = 0;
        _registerTimer?.cancel();
        if (root['stunHost'] is String &&
            (root['stunHost'] as String).isNotEmpty) {
          advertisedStunHost = root['stunHost'] as String;
        }
        if (root['stunPort'] is num) {
          advertisedStunPort = (root['stunPort'] as num).toInt();
        }
        if (root.containsKey('cooldownRemainingMs') || reassigned) {
          reconnectWindow.update(ReconnectWindow.hint(root), authoritative: true);
        }
        _cooldownCtrl.add(reconnectWindow.remainingMs);
        if (_ltoken != _registeredLtoken) {
          _registeredLtoken = _ltoken;
          sendJson({'type': 'auth_update', 'ltoken': _ltoken});
        }
        _setState(SignalingConnectionState.connected);
        _notifyChecks('registered');
        _accountAuthCtrl.add(_accountAuthenticated);
        break;

      case 'auth_updated':
        _authenticatedUserId = root['userId']?.toString();
        _accountAuthenticated = _ltoken.isNotEmpty &&
            root['accountAuthenticated'] == true &&
            (_authenticatedUserId == null || deviceListOwner == null ||
                _authenticatedUserId == deviceListOwner!()?.userId);
        _accountAuthCtrl.add(_accountAuthenticated);
        break;

      case 'account_revoked':
        final userId = root['userId']?.toString() ?? _authenticatedUserId;
        if (userId == null || userId.isEmpty || userId != _authenticatedUserId) break;
        _accountAuthenticated = false;
        _authenticatedUserId = null;
        _accountRevokedCtrl.add(userId);
        break;

      case 'account_devices_sync':
        final owner = deviceListOwner?.call();
        if (_ltoken.isEmpty || owner == null || root['userId'] != owner.userId) {
          break;
        }
        final list = AccountDeviceDto.tryParseList(root['devices']);
        if (list != null) {
          _accountAuthenticated = true;
          _devicesCtrl.add((owner, list));
        }
        break;

      case 'connect_challenge':
        _challengeCtrl.add(
          ConnectChallengeEvent(
            sessionId: (root['sessionId'] ?? '').toString(),
            hostDeviceId: (root['hostDeviceId'] ?? '').toString(),
            hostName: (root['hostName'] ?? 'Osmium Host').toString(),
            hostPublicKeyBase64: (root['hostPublicKey'] ?? '').toString(),
            hostChallengeNonceBase64: (root['hostChallengeNonce'] ?? '')
                .toString(),
            enableEncryption: root['enableEncryption'] != false,
            relayOnly: root['relayOnly'] == true,
            viewOnly: root['viewOnly'] == true,
            boundAuth: root['boundAuth'] == true,
            sameAccountAuthSecret: root['sameAccountAuthSecret'] as String?,
            stunHost: (root['stunHost'] as String?)?.isNotEmpty == true
                ? root['stunHost'] as String
                : advertisedStunHost,
            stunPort: (root['stunPort'] as num?)?.toInt() ?? advertisedStunPort,
          ),
        );
        break;

      case 'connect_auth_verified':
        _authVerifiedCtrl.add((root['sessionId'] ?? '').toString());
        break;

      case 'bridge_ready':
        final cands = root['candidates'];
        final audioCands = root['audioCandidates'];
        _bridgeReadyCtrl.add(
          BridgeReadyEvent(
            sessionId: (root['sessionId'] ?? '').toString(),
            peerDeviceId: (root['peerDeviceId'] ?? '').toString(),
            candidatesJson: cands != null ? jsonEncode(cands) : '[]',
            audioCandidatesJson: audioCands != null
                ? jsonEncode(audioCands)
                : '[]',
            stunHost: (root['stunHost'] as String?)?.isNotEmpty == true
                ? root['stunHost'] as String
                : advertisedStunHost,
            stunPort: (root['stunPort'] as num?)?.toInt() ?? advertisedStunPort,
            relayToken: (root['relayToken'] ?? '').toString(),
            relayPath: (root['relayPath'] as String?)?.isNotEmpty == true
                ? root['relayPath'] as String
                : '/relay',
            audioRelayToken: (root['audioRelayToken'] ?? '').toString(),
            audioRelayPath:
                (root['audioRelayPath'] as String?)?.isNotEmpty == true
                ? root['audioRelayPath'] as String
                : '/relay-audio',
            kcpEnabled: root['kcpEnabled'] == true,
            samePublicNetwork: root['samePublicNetwork'] == true,
            p2pQualityHint: MainlandP2pMonitor.hintFromBridge(root),
            punchDelayMs: ((root['punchDelayMs'] as num?)?.toInt() ?? 0)
                .clamp(0, 300),
          ),
        );
        break;

      case 'relay_auth_result':
        final check = _relayProofChecks[(
          (root['sessionId'] ?? '').toString().toUpperCase(),
          (root['channel'] ?? '').toString(),
          (root['routeId'] ?? '').toString(),
        )];
        if (check != null && !check.isCompleted) check.complete(root['ok'] == true);
        break;

      case 'relay_quota':
        _setRelayBitrate(
          (root['sessionId'] ?? '').toString(),
          (root['routeId'] ?? '').toString(),
          root['bitrateKbps'],
        );
        break;

      case 'relay_queue':
        final sid = (root['sessionId'] ?? '').toString().toUpperCase();
        final channel = root['channel'];
        final position = root['position'];
        final total = root['total'];
        if (sid.length == 32 && (channel == 'video' || channel == 'audio') &&
            position is int && total is int && position >= 1 &&
            total >= position && total <= 1000 && _holdRelayChannel(sid, channel as String)) {
          final now = DateTime.now();
          final status = (sessionId: sid, channel: channel, position: position, total: total);
          _relayQueues.removeWhere((_, entry) => now.difference(entry.$2).inSeconds >= 135);
          if (_relayQueues.length < 256) _relayQueues['$sid:$channel'] = (status, now);
          _relayQueueCtrl.add(status);
        }
        break;

      case 'relay_path_probe':
        unawaited(_replyRelayPathProbe(root));
        break;
      case 'relay_diagnosis_request':
        final sessionId = root['sessionId'];
        final channel = root['channel'];
        final routeId = root['routeId'];
        if (sessionId is String && channel is String && routeId is String) {
          final report = _relayFailures.remove((sessionId, channel, routeId));
          if (report != null && _relayClock.elapsedMilliseconds - report.$2 < 30000) {
            sendJson({
              'type': 'relay_route_status',
              'sessionId': sessionId,
              'channel': channel,
              'routeId': routeId,
              'status': 'diagnosis',
              'reason': report.$1,
            });
          }
        }
        break;

      case 'relay_switch_commit':
        final session = root['sessionId'];
        final channel = root['channel'];
        final route = root['routeId'];
        if (session is String && channel is String && route is String) {
          final commit = _relaySwitchCommits[(session.toUpperCase(), channel, route)];
          if (commit != null && !commit.isCompleted) commit.complete(true);
        }
        break;

      case 'relay_fallback':
        final allocation = RelayFallbackEvent(
          sessionId: (root['sessionId'] ?? '').toString(),
          channel: (root['channel'] as String?)?.isNotEmpty == true
              ? root['channel'] as String
              : 'video',
          relayToken: (root['relayToken'] ?? '').toString(),
          relayPath: (root['relayPath'] as String?)?.isNotEmpty == true
              ? root['relayPath'] as String
              : '/relay',
          audioRelayToken: (root['audioRelayToken'] ?? '').toString(),
          audioRelayPath:
              (root['audioRelayPath'] as String?)?.isNotEmpty == true
              ? root['audioRelayPath'] as String
              : '/relay-audio',
          routeId: (root['routeId'] ?? '').toString(),
          unavailable: root['unavailable'] == true,
          replacement: root['replacement'] == true,
          bitrateKbps: root['bitrateKbps'] is int ? root['bitrateKbps'] as int : null,
          node: RelayNodeInfo.fromJson(root['relayNode'] ?? root['node']),
        );
        if (!allocation.replacement &&
            (allocation.routeId.isNotEmpty || allocation.unavailable)) {
          _relayQueues.remove(_routeKey(allocation));
          if (allocation.unavailable) {
            _releaseRelayChannel(allocation.sessionId, allocation.channel);
          } else if (!_holdRelayChannel(allocation.sessionId, allocation.channel)) {
            _relayFallbackCtrl.add(RelayFallbackEvent(
              sessionId: allocation.sessionId, channel: allocation.channel,
              unavailable: true, relayToken: '', relayPath: '',
            ));
            break;
          }
          _rememberRelayRoute(allocation);
        }
        _relayFallbackCtrl.add(allocation);
        break;

      case 'connect_reject':
        final cooldown = ReconnectWindow.hint(root);
        if (int.tryParse(root['code'].toString()) == OsmiumErrorCode.connectCooldown) {
          reconnectWindow.update(cooldown);
        }
        AccountChallengeInfo? challenge;
        if (root['challenge'] is Map<String, dynamic>) {
          challenge = AccountChallengeInfo.fromJson(
            root['challenge'] as Map<String, dynamic>,
          );
        }
        _rejectCtrl.add(
          ConnectRejectEvent(
            sessionId: (root['sessionId'] ?? '').toString(),
            code: (root['code'] ?? '').toString(),
            reason: (root['reason'] ?? '').toString(),
            cooldownMs: cooldown,
            challenge: challenge,
          ),
        );
        break;

      case 'connect_cooldown':
        reconnectWindow.update(ReconnectWindow.hint(root));
        _cooldownCtrl.add(reconnectWindow.remainingMs);
        break;

      case 'error':
        // Windows maps session-scoped `error` messages onto the connect
        // rejection path, which unblocks the in-flight handshake immediately.
        final sid = (root['sessionId'] ?? '').toString();
        if (!_registered && sid.isEmpty) {
          _rejectRegistration(root);
          return;
        }
        if (sid.isNotEmpty) {
          final cooldown = ReconnectWindow.hint(root);
          if (int.tryParse(root['code'].toString()) == OsmiumErrorCode.connectCooldown) {
            reconnectWindow.update(cooldown);
          }
          _rejectCtrl.add(
            ConnectRejectEvent(
              sessionId: sid,
              cooldownMs: cooldown,
              code: (root['code'] ?? 'INTERNAL_ERROR').toString(),
              reason: (root['message'] ?? root['reason'] ?? '').toString(),
            ),
          );
        }
        break;

      case 'session_end':
        reconnectWindow.update(ReconnectWindow.hint(root));
        final sid = (root['sessionId'] ?? '').toString();
        final endedSid = sid.toUpperCase();
        _liveSessions.remove(sid);
        _pendingConfirms.remove(sid);
        _pendingSessionEnds.remove(sid);
        _relayQueues.remove('$endedSid:video');
        _relayQueues.remove('$endedSid:audio');
        _releaseRelayChannel(endedSid);
        _sessionEndedCtrl.add((
          sid,
          root['peerOffline'] == true
              ? peerOfflineReason
              : (root['reason'] ?? OsmiumI18n.current.sessionEnded).toString(),
        ));
        break;

      case 'session_end_ack':
        _pendingSessionEnds.remove(root['sessionId']);
        break;

      case 'session_established': {
        final sessionId = (root['sessionId'] ?? '').toString();
        if (sessionId.isEmpty || _pendingSessionEnds.containsKey(sessionId)) break;
        _liveSessions[sessionId] = (_serverUrl, _deviceId);
        _pendingConfirms.remove(sessionId);
        _sessionEstablishedCtrl.add(sessionId);
        break;
      }

      case 'quick_launch_apps_sync':
        _quickLaunchSyncCtrl.add(null);
        break;

      case 'quick_launch_browse_res':
        _quickLaunchBrowseResCtrl.add(QuickLaunchBrowseResult.fromJson(root));
        break;

      case 'quick_launch_validate_res':
        _quickLaunchValidateResCtrl.add(
          QuickLaunchValidateResult.fromJson(root),
        );
        break;

      case 'quick_launch_start_res':
        _quickLaunchStartResCtrl.add(
          QuickLaunchStartResponseEvent(
            requestId: (root['requestId'] ?? '').toString(),
            hostDeviceId: (root['hostDeviceId'] ?? '').toString(),
            status: (root['status'] ?? '').toString(),
            ok: root['ok'] == true,
            code: (root['code'] as num?)?.toInt() ?? 0,
            reason: (root['reason'] ?? '').toString(),
            pid: (root['pid'] as num?)?.toInt() ?? 0,
          ),
        );
        break;

      case 'extended_display_invite':
        final inviteId = (root['inviteId'] ?? '').toString().trim();
        final hostId = DeviceIdentity.normalizeDeviceId(
          (root['hostDeviceId'] ?? '').toString(),
        );
        if (inviteId.isNotEmpty && hostId.isNotEmpty) {
          _extendedDisplayInviteCtrl.add(
            ExtendedDisplayInviteEvent(
              inviteId: inviteId,
              hostDeviceId: hostId,
              hostDeviceName: (root['hostDeviceName'] ?? hostId).toString(),
              hostUserName: (root['hostUserName'] ?? '').toString(),
            ),
          );
        }
        break;
    }
  }

  bool sendConnectRequest({
    required String sessionId,
    required String targetDeviceId,
    required String clientPublicKeyBase64,
    required bool enableEncryption,
    required String ltoken,
    required bool sameAccountConnect,
    required bool viewOnly,
    bool relayOnly = false,
    bool fastP2pRecovery = false,
    bool extendedDisplay = false,
    Map<String, dynamic>? extendedDisplaySpec,
  }) {
    final payload = <String, dynamic>{
      'type': 'connect_request',
      'sessionId': sessionId,
      'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
      'clientName': _deviceName,
      'clientPublicKey': clientPublicKeyBase64,
      'boundAuth': true,
      'enableEncryption': enableEncryption,
      if (relayOnly) 'relayOnly': true,
      if (fastP2pRecovery) 'fastP2pRecovery': true,
      'ltoken': ltoken.isNotEmpty ? ltoken : _ltoken,
      'sameAccountConnect': sameAccountConnect,
      'requestedProfile': const {'audioMuxOnly': true},
      'viewOnly': viewOnly,
      'candidates': const <dynamic>[],
    };
    if (extendedDisplay) {
      payload['extendedDisplay'] = true;
      if (extendedDisplaySpec != null) {
        payload['extendedDisplaySpec'] = extendedDisplaySpec;
      }
    }
    return sendJson(payload);
  }

  bool sendExtendedDisplayInviteReply({
    required String inviteId,
    required String hostDeviceId,
    required bool accepted,
    String reason = '',
    Map<String, dynamic>? displaySpec,
  }) {
    final payload = <String, dynamic>{
      'type': 'extended_display_invite_reply',
      'inviteId': inviteId,
      'hostDeviceId': DeviceIdentity.normalizeDeviceId(hostDeviceId),
      'accepted': accepted,
      if (reason.isNotEmpty) 'reason': reason,
      'displaySpec': ?displaySpec,
    };
    return sendJson(payload);
  }

  bool sendConnectAuth({
    required String sessionId,
    required String targetDeviceId,
    required String authTagBase64,
    String? candidatesJson,
    String? audioCandidatesJson,
  }) {
    final payload = <String, dynamic>{
      'type': 'connect_auth',
      'sessionId': sessionId,
      'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
      'authTag': authTagBase64,
    };
    if (candidatesJson != null) {
      dynamic parsed = const <dynamic>[];
      try {
        parsed = jsonDecode(candidatesJson);
      } catch (_) {}
      dynamic parsedAudio = const <dynamic>[];
      try {
        parsedAudio = jsonDecode(audioCandidatesJson ?? '[]');
      } catch (_) {}
      payload['candidates'] = parsed;
      payload['audioCandidates'] = parsedAudio;
      payload['transportCaps'] = _relayTransportCaps;
    }
    return sendJson(payload);
  }

  void sendBridgeCandidates({
    required String sessionId,
    required String candidatesJson,
    String audioCandidatesJson = '[]',
  }) {
    dynamic parsed = const <dynamic>[];
    try {
      parsed = jsonDecode(candidatesJson);
    } catch (_) {}
    dynamic parsedAudio = const <dynamic>[];
    try {
      parsedAudio = jsonDecode(audioCandidatesJson);
    } catch (_) {}
    sendJson({
      'type': 'bridge_candidates',
      'sessionId': sessionId,
      'candidates': parsed,
      'audioCandidates': parsedAudio,
      'transportCaps': _relayTransportCaps,
    });
  }

  int? relayBitrateQuotaKbps(String sessionId) =>
      _relayBitrates[sessionId.toUpperCase()]?.$2;

  int relayBitrateLimitKbps(String sessionId) =>
      relayBitrateQuotaKbps(sessionId) ?? 16000;

  void _setRelayBitrate(String sessionId, String route, Object? kbps, {bool initial = false}) {
    if (sessionId.length != 32 || route.isEmpty || kbps is! int || kbps < 1 || kbps > 100000) return;
    final key = sessionId.toUpperCase();
    final previous = _relayBitrates[key];
    if ((!initial && previous?.$1 != route) || previous == (route, kbps)) return;
    _relayBitrates[key] = (route, kbps);
    _relayBitrateCtrl.add(key);
  }

  bool _holdRelayChannel(String sessionId, String channel) {
    if (sessionId.length != 32) return false;
    final key = sessionId.toUpperCase();
    final previous = _relayChannels[key];
    if (previous == null && _relayChannels.length >= 10) return false;
    _relayChannels[key] = (previous ?? 0) | (channel == 'audio' ? 2 : 1);
    return true;
  }

  void _releaseRelayChannel(String sessionId, [String? channel]) {
    final key = sessionId.toUpperCase();
    final previous = _relayChannels[key] ?? 0;
    final remaining = channel == 'audio' ? previous & ~2 : channel == 'video' ? previous & ~1 : 0;
    if (remaining == 0) {
      _relayChannels.remove(key);
    } else {
      _relayChannels[key] = remaining;
    }
    if (channel != 'audio') {
      _relayBitrates.remove(key);
      _relayLossReports.remove(key);
    }
  }

  final _relayQueues = <String, (RelayQueueStatus, DateTime)>{};

  Future<RelayFallbackEvent> waitForRelayAllocation(
    Future<RelayFallbackEvent> offer, {
    required String sessionId,
    required String channel,
    required bool Function() cancelled,
    RelayWaitSink? progress,
  }) {
    final sid = sessionId.toUpperCase();
    final result = Completer<RelayFallbackEvent>();
    var queued = false;

    void finishWaiting({bool timedOut = false}) {
      if (result.isCompleted) return;
      if (timedOut) reportRelayWait(progress, RelayWaitPhase.timedOut);
      result.completeError(TimeoutException('Relay allocation did not complete'));
    }

    var deadlineMs = 0;
    Timer startDeadline(Duration limit) {
      deadlineMs = relayNowMs + limit.inMilliseconds;
      return Timer(limit, () => finishWaiting(timedOut: true));
    }

    var deadline = startDeadline(const Duration(seconds: 12));
    reportRelayWait(progress, RelayWaitPhase.allocating, deadlineMs: deadlineMs);
    void observe(RelayQueueStatus status) {
      if (status.sessionId != sid || status.channel != channel || result.isCompleted) return;
      if (!queued) {
        queued = true;
        deadline.cancel();
        deadline = startDeadline(const Duration(seconds: 135));
      }
      reportRelayWait(progress, RelayWaitPhase.queued, deadlineMs: deadlineMs, queue: status);
    }

    final queue = relayQueueStream.listen(observe);
    final ended = sessionEndedStream.listen((event) {
      if (event.$1.toUpperCase() == sid) finishWaiting();
    });
    final poll = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (cancelled()) finishWaiting();
    });
    final latest = _relayQueues['$sid:$channel'];
    if (latest != null && DateTime.now().difference(latest.$2).inSeconds < 135) observe(latest.$1);
    unawaited(offer.then<void>((route) {
      if (!result.isCompleted) result.complete(route);
    }, onError: (Object error, StackTrace stack) {
      if (!result.isCompleted) result.completeError(error, stack);
    }));
    return result.future.whenComplete(() {
      deadline.cancel();
      poll.cancel();
      unawaited(queue.cancel());
      unawaited(ended.cancel());
    });
  }

  final _relayRoutes = <String, (RelayFallbackEvent, DateTime)>{};
  final _relaySwitchCommits = <(String, String, String), Completer<bool>>{};

  String _routeKey(RelayFallbackEvent route) =>
      '${route.sessionId.toUpperCase()}:${route.channel}';

  void _rememberRelayRoute(RelayFallbackEvent route) {
    if (route.channel == 'video' && route.bitrateKbps != null) {
      _setRelayBitrate(route.sessionId, route.routeId, route.bitrateKbps, initial: true);
    }
    final now = DateTime.now();
    _relayRoutes.removeWhere((_, entry) => now.difference(entry.$2).inSeconds >= 60);
    final key = _routeKey(route);
    if (_relayRoutes.containsKey(key) || _relayRoutes.length < 256) {
      _relayRoutes[key] = (route, now);
    }
  }

  Future<bool> waitForRelaySwitchCommit(RelayFallbackEvent route) async {
    final key = (route.sessionId.toUpperCase(), route.channel, route.routeId);
    if (_relaySwitchCommits.containsKey(key)) return false;
    final commit = _relaySwitchCommits[key] = Completer<bool>();
    try {
      sendRelayRouteStatus(route, 'prepared');
      return await commit.future.timeout(const Duration(seconds: 7), onTimeout: () => false);
    } finally {
      _relaySwitchCommits.remove(key);
    }
  }

  void activatePreparedRelay(RelayFallbackEvent route) => _rememberRelayRoute(route);

  RelayFallbackEvent latestRelayRoute(RelayFallbackEvent route) {
    final current = _relayRoutes[_routeKey(route)];
    if (current != null &&
        DateTime.now().difference(current.$2).inSeconds < 60) {
      return current.$1;
    }
    return route;
  }

  final _relayProofChecks = <(String, String, String), Completer<bool>>{};

  Future<bool> verifyRelayProof(RelayFallbackEvent route, String proof) async {
    if (Uri.tryParse(_serverUrl)?.scheme != 'https') return false;
    final key = (route.sessionId.toUpperCase(), route.channel, route.routeId);
    if (_relayProofChecks.containsKey(key)) return false;
    final check = _relayProofChecks[key] = Completer<bool>();
    try {
      if (!sendJson({
        'type': 'relay_auth_verify',
        'sessionId': route.sessionId,
        'channel': route.channel,
        'routeId': route.routeId,
        'proof': proof,
      })) {
        return false;
      }
      return await check.future.timeout(const Duration(seconds: 15), onTimeout: () => false);
    } finally {
      _relayProofChecks.remove(key);
    }
  }

  void sendRelayRouteStatus(RelayFallbackEvent route, String status, {String? reason}) {
    if (status == 'failed' && reason != null) {
      final now = _relayClock.elapsedMilliseconds;
      _relayFailures.removeWhere((_, report) => now - report.$2 >= 30000);
      if (_relayFailures.length < 256) {
        _relayFailures.putIfAbsent(
          (route.sessionId, route.channel, route.routeId), () => (reason, now),
        );
      }
    }
    sendJson({
      'type': 'relay_route_status',
      'sessionId': route.sessionId,
      'channel': route.channel,
      'routeId': route.routeId,
      'status': status,
    });
  }

  void reportRelayLoss(String sessionId, double loss) {
    final key = sessionId.toUpperCase();
    final route = _relayBitrates[key];
    if (route == null || !loss.isFinite) return;
    final now = _relayClock.elapsedMilliseconds;
    final previous = _relayLossReports[key];
    if (previous != null && now - previous < 2000) return;
    _relayLossReports[key] = now;
    sendJson({
      'type': 'relay_route_status',
      'sessionId': sessionId,
      'channel': 'video',
      'routeId': route.$1,
      'status': 'quality',
      'loss': loss.clamp(0, 100),
    });
  }

  bool sendRelayFallback({
    required String sessionId,
    String channel = 'video',
    bool qualityFallback = false,
  }) {
    final held = _holdRelayChannel(sessionId, channel);
    if (held && sendJson({
      'type': 'relay_fallback',
      'sessionId': sessionId,
      'channel': channel,
      if (qualityFallback) 'qualityFallback': true,
    })) {
      return true;
    }
    if (held) _releaseRelayChannel(sessionId, channel);
    _relayFallbackCtrl.add(RelayFallbackEvent(sessionId: sessionId, channel: channel,
      relayToken: '', relayPath: '', unavailable: true));
    return false;
  }

  void sendSessionConfirm({required String sessionId}) {
    if (sessionId.isEmpty || _pendingSessionEnds.containsKey(sessionId)) return;
    if (!_liveSessions.containsKey(sessionId)) _pendingConfirms.add(sessionId);
    _liveSessions[sessionId] = (_serverUrl, _deviceId);
    if (!_registered) return;
    sendJson({'type': 'session_confirm', 'sessionId': sessionId});
  }

  void sendSessionEnd({
    required String sessionId,
    required String targetDeviceId,
    required String reason,
    bool failed = false,
  }) {
    if (sessionId.isEmpty) return;
    if (!failed && _liveSessions[sessionId] == (_serverUrl, _deviceId)) {
      reconnectWindow.ended(DeviceIdentity.normalizeDeviceId(targetDeviceId));
    }
    _releaseRelayChannel(sessionId);
    _liveSessions.remove(sessionId);
    _pendingConfirms.remove(sessionId);
    if (_pendingSessionEnds.length >= 128 &&
        !_pendingSessionEnds.containsKey(sessionId)) {
      _pendingSessionEnds.remove(_pendingSessionEnds.keys.first);
    }
    _pendingSessionEnds.putIfAbsent(sessionId, () => (
      payload: {
        'type': 'session_end',
        'sessionId': sessionId,
        'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
        'reason': reason,
        'role': 'client',
        'failed': failed,
      },
      server: _serverUrl,
      device: _deviceId,
      expiresAt: DateTime.now().add(const Duration(minutes: 2)),
    ));
    _flushSessionEnds();
  }

  List<String> _liveSessionIds() {
    _liveSessions.removeWhere((_, scope) => scope != (_serverUrl, _deviceId));
    _pendingConfirms.retainWhere(_liveSessions.containsKey);
    return _liveSessions.keys.take(64).toList(growable: false);
  }

  void _flushSessionEnds() {
    final now = DateTime.now();
    _pendingSessionEnds.removeWhere((_, notice) =>
        notice.server != _serverUrl || notice.device != _deviceId ||
        !now.isBefore(notice.expiresAt));
    if (!_registered) return;
    for (final entry in _pendingSessionEnds.entries.toList(growable: false)) {
      final sent = sendJson({
        ...entry.value.payload,
        'ack': _supportsSessionEndAck,
      });
      if (!sent) break;
      if (!_supportsSessionEndAck) _pendingSessionEnds.remove(entry.key);
    }
  }

  void sendForceDisconnect(AccountDeviceDto device) {
    if (device.activeSessionId == null || device.controllerDeviceId == null) return;
    sendJson({
      'type': 'account_force_disconnect',
      'targetHostDeviceId': DeviceIdentity.normalizeDeviceId(device.deviceId),
      'expectedSessionId': device.activeSessionId,
      'expectedControllerDeviceId': device.controllerDeviceId,
      'expectedControllerUserId': device.controllerUserId ?? '',
    });
  }

  bool sendQuickLaunchStart({
    required String requestId,
    required String targetDeviceId,
    required String appId,
    required String exePath,
    required String appName,
    String? steamMode,
    String? steamAction,
  }) {
    return sendJson({
      'type': 'quick_launch_start_req',
      'requestId': requestId,
      'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
      'appId': appId,
      'exePath': exePath,
      'appName': appName,
      'steamMode': ?steamMode,
      'steamAction': ?steamAction,
    });
  }

  bool sendQuickLaunchCancel({
    required String requestId,
    required String targetDeviceId,
  }) {
    return sendJson({
      'type': 'quick_launch_cancel',
      'requestId': requestId,
      'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
    });
  }

  final _quickLaunchBrowseResCtrl =
      StreamController<QuickLaunchBrowseResult>.broadcast();
  final _quickLaunchValidateResCtrl =
      StreamController<QuickLaunchValidateResult>.broadcast();

  Stream<QuickLaunchBrowseResult> get quickLaunchBrowseResponseStream =>
      _quickLaunchBrowseResCtrl.stream;
  Stream<QuickLaunchValidateResult> get quickLaunchValidateResponseStream =>
      _quickLaunchValidateResCtrl.stream;

  bool sendQuickLaunchBrowseRequest({
    required String requestId,
    required String targetDeviceId,
    required String path,
  }) {
    if (!isAccountAuthenticated) return false;
    return sendJson({
      'type': 'quick_launch_browse_req',
      'requestId': requestId,
      'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
      'path': path,
    });
  }

  bool sendQuickLaunchValidateRequest({
    required String requestId,
    required String targetDeviceId,
    required String path,
  }) {
    if (!isAccountAuthenticated) return false;
    return sendJson({
      'type': 'quick_launch_validate_req',
      'requestId': requestId,
      'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
      'path': path,
    });
  }

  void dispose() {
    stop();
    for (final commit in _relaySwitchCommits.values) {
      if (!commit.isCompleted) commit.complete(false);
    }
    _stateCtrl.close();
    _devicesCtrl.close();
    _challengeCtrl.close();
    _authVerifiedCtrl.close();
    _bridgeReadyCtrl.close();
    _avatarReviewChanges.close();
    _phoneSignInRequests.close();
    _messageCenterChanges.close();
    _relayFallbackCtrl.close();
    _relayQueueCtrl.close();
    _relayBitrateCtrl.close();
    _rejectCtrl.close();
    _sessionEndedCtrl.close();
    _sessionEstablishedCtrl.close();
    _cooldownCtrl.close();
    _unreachableCtrl.close();
    _quickLaunchSyncCtrl.close();
    _quickLaunchStartResCtrl.close();
    _quickLaunchBrowseResCtrl.close();
    _quickLaunchValidateResCtrl.close();
    _extendedDisplayInviteCtrl.close();
    _deviceIdReassignedCtrl.close();
    _accountAuthCtrl.close();
    _accountRevokedCtrl.close();
  }
}

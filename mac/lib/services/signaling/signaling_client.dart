import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:osmium_network/https_channel.dart';
import 'package:osmium_network/mainland_p2p_monitor.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:osmium_network/relay_probe.dart';
import 'package:osmium_network/route_ipv4.dart';
import 'package:osmium_network/socket_timeout.dart';

import '../../core/strings.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import 'local_proxy_policy.dart';

enum RelayWaitPhase { allocating, queued, connecting, peer, timedOut }

typedef RelayWait = ({RelayWaitPhase phase, int? deadlineMs, RelayQueueStatus? queue});
typedef RelayWaitSink = void Function(RelayWait);

final _relayClock = Stopwatch()..start();
int get relayNowMs => _relayClock.elapsedMilliseconds;

void reportRelayWait(RelayWaitSink? progress, RelayWaitPhase phase, {
  int? deadlineMs,
  RelayQueueStatus? queue,
}) => progress?.call((phase: phase, deadlineMs: deadlineMs, queue: queue));

enum PeerSessionResult { applied, changed, failed, unconfirmed }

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
    this.separateAudioNegotiated = false,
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
  final bool separateAudioNegotiated;
  final bool samePublicNetwork;
  final int? p2pQualityHint;
  bool get mainlandP2p => p2pQualityHint != null &&
      p2pQualityHint != MainlandP2pMonitor.unclassified;
  final int punchDelayMs;
}

class ExtendedDisplaySpec {
  const ExtendedDisplaySpec({
    this.width = 1920,
    this.height = 1080,
    this.refreshRate = 60,
    this.physicalWidthMm = 0,
    this.physicalHeightMm = 0,
    this.inviteId = '',
  });

  final int width;
  final int height;
  final int refreshRate;
  final int physicalWidthMm;
  final int physicalHeightMm;
  final String inviteId;

  static ExtendedDisplaySpec? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    int readInt(String key, int fallback) {
      final v = raw[key];
      return v is num ? v.toInt() : fallback;
    }

    final rawHz = raw['refreshRate'] is num
        ? (raw['refreshRate'] as num).toInt()
        : readInt('refreshHz', 60);
    return ExtendedDisplaySpec(
      width: readInt('width', 1920).clamp(320, OsmiumConstants.maxStreamWidth) & ~1,
      height: readInt('height', 1080).clamp(320, OsmiumConstants.maxStreamHeight) & ~1,
      refreshRate: rawHz.clamp(30, OsmiumConstants.maxStreamFps),
      physicalWidthMm: readInt('physicalWidthMm', 0).clamp(0, 1500),
      physicalHeightMm: readInt('physicalHeightMm', 0).clamp(0, 1000),
      inviteId: (raw['inviteId'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'width': width.clamp(320, OsmiumConstants.maxStreamWidth) & ~1,
    'height': height.clamp(320, OsmiumConstants.maxStreamHeight) & ~1,
    'refreshRate': refreshRate.clamp(30, OsmiumConstants.maxStreamFps),
    if (physicalWidthMm > 0)
      'physicalWidthMm': physicalWidthMm.clamp(0, 1500),
    if (physicalHeightMm > 0)
      'physicalHeightMm': physicalHeightMm.clamp(0, 1000),
    if (inviteId.isNotEmpty) 'inviteId': inviteId,
  };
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

class ExtendedDisplayInviteReplyEvent {
  const ExtendedDisplayInviteReplyEvent({
    required this.inviteId,
    required this.targetDeviceId,
    this.targetDeviceName = '',
    required this.accepted,
    this.code = '',
    this.reason = '',
    this.displaySpec,
  });

  final String inviteId;
  final String targetDeviceId;
  final String targetDeviceName;
  final bool accepted;
  final String code;
  final String reason;
  final ExtendedDisplaySpec? displaySpec;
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
    final location = parts.isNotEmpty ? parts.join(' · ') : read('country');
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

// The existing signaling protocol forwards the peer profile and challenge.
const fileWorkspacePurpose = 'file-workspace-v1';
const fileWorkspaceChallengePrefix = '$fileWorkspacePurpose:';
String get fileWorkspaceP2pFailure => appStrings.fileDirectConnectionFailed;

bool isFileWorkspaceRequest(Map<String, dynamic> message) {
  final profile = message['requestedProfile'];
  return profile is Map && profile['purpose'] == fileWorkspacePurpose;
}

class IncomingConnectEvent {
  IncomingConnectEvent(Map<String, dynamic> json)
    : sessionId = (json['sessionId'] as String? ?? '').toUpperCase(),
      clientId = DeviceIdentity.normalizeDeviceId(
        json['clientDeviceId'] as String? ?? '',
      ),
      clientName = json['clientName'] as String? ?? appStrings.remoteDevice,
      controllerUserId = json['controllerUserId'] as String?,
      controllerUserName = json['controllerUserName'] as String?,
      controllerDeviceName = json['controllerDeviceName'] as String?,
      hostDisplayName = json['hostDisplayName'] as String?,
      observedClientIp = json['observedClientIp'] as String? ?? '',
      sameAccountVerified = json['sameAccountVerified'] == true,
      clientPublicKey = json['clientPublicKey'] as String? ?? '',
      fileTransferOnly = isFileWorkspaceRequest(json),
      audioMuxOnly = json['requestedProfile'] is Map &&
          json['requestedProfile']['audioMuxOnly'] == true,
      encrypted = isFileWorkspaceRequest(json)
          ? json['enableEncryption'] == true : json['enableEncryption'] != false,
      encryptionRequired = json['encryptionRequired'] == true,
      sameAccountSecret = json['sameAccountVerified'] == true
          ? json['sameAccountAuthSecret'] as String?
          : null,
      viewOnly = json['viewOnlyRequested'] == true,
      webRtc = json['webrtcRequested'] == true,
      relayOnly = json['relayOnly'] == true,
      extendedDisplay = json['extendedDisplay'] == true,
      extendedDisplaySpec = ExtendedDisplaySpec.fromJson(
        json['extendedDisplaySpec'],
      ),
      stunHost = json['stunHost'] as String? ?? '',
      stunPort = (json['stunPort'] as num?)?.toInt() ?? 0;

  final String sessionId, clientId, clientName, clientPublicKey;
  final String? controllerUserId, controllerUserName, controllerDeviceName;
  final String? hostDisplayName;
  final String observedClientIp;
  final bool encryptionRequired;
  final bool encrypted, viewOnly, webRtc, sameAccountVerified;
  final bool audioMuxOnly;
  final bool fileTransferOnly;
  final bool relayOnly;
  final bool extendedDisplay;
  final ExtendedDisplaySpec? extendedDisplaySpec;
  final String? sameAccountSecret;
  final String stunHost;
  final int stunPort;
}

typedef DeviceListOwner = ({String userId, int generation});

class SignalingClient {
  SignalingClient() : _windowSend = null, _windowEnsure = null;

  /// A macOS session window uses the main window's registered socket.
  SignalingClient.sessionWindow({
    required bool Function(Map<String, dynamic>) send,
    required Future<bool> Function(Duration) ensureConnected,
  }) : _windowSend = send, _windowEnsure = ensureConnected;

  final bool Function(Map<String, dynamic>)? _windowSend;
  final Future<bool> Function(Duration)? _windowEnsure;
  bool Function(String sessionId, String message)? forwardSessionWindowMessage;
  bool Function(String sessionId, String message)? forwardFileWindowMessage;

  Map<String, Object> get sessionWindowState => {
    'state': _state.index,
    'deviceName': _deviceName,
    'serverUrl': _serverUrl,
    'encryptionRequired': encryptionRequired,
    'accountAuthenticated': isAccountAuthenticated,
    'stunHost': advertisedStunHost,
    'stunPort': advertisedStunPort,
  };

  void updateSessionWindowState(Map<String, dynamic> state) {
    _serverUrl = state['serverUrl'] as String;
    _deviceName = state['deviceName'] as String;
    encryptionRequired = state['encryptionRequired'] as bool;
    advertisedStunHost = state['stunHost'] as String;
    advertisedStunPort = state['stunPort'] as int;
    final connection = SignalingConnectionState.values[state['state'] as int];
    _registered = connection == SignalingConnectionState.connected;
    final authenticated = state['accountAuthenticated'] == true;
    if (_accountAuthenticated != authenticated) {
      _accountAuthenticated = authenticated;
      _accountAuthCtrl.add(authenticated);
    }
    _setState(connection);
  }

  void receiveSessionWindowMessage(String message) => _onMessage(message);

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

  final proxy = LocalProxyPolicy();
  Future<HttpsChannel> connectSocket(Uri uri, {Map<String, dynamic>? headers}) =>
      HttpsChannel.connect(uri.toString(), headers: headers, customClient: proxy.createClient(), allowHttp3: proxy.findProxy(uri) == 'DIRECT');

  final _routeIpv4 = RouteIpv4Resolver(OsmiumConstants.protocolVersion);
  HttpsChannel? _ws;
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
  DateTime _lastServerActivityAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPingSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  String _serverUrl = OsmiumConstants.defaultSignalingUrl;
  String _deviceId = '';
  bool _supportsSessionEndAck = false;
  bool _peerSessionActions = false;
  bool get supportsPeerSessionActions => _registered && _peerSessionActions;
  final _liveSessions = <String, (String, String)>{};
  final _pendingSessionEnds = <String, ({
    Map<String, dynamic> payload,
    String server,
    String device,
    DateTime expiresAt,
  })>{};
  String _deviceSecret = '';
  String _pendingFallbackDeviceSecret = '';
  final String _instanceId = DeviceIdentity.generateDeviceSecret().substring(
    0,
    24,
  );
  String _deviceName = 'Mac';
  bool hostInputAllowed = false;
  bool _allowRemote = false;
  bool _allowStandaloneFiles = false;
  String _ltoken = '';
  String _registeredLtoken = '';

  bool encryptionRequired = false;
  String advertisedStunHost = 'osmium.fufu.skin';
  int advertisedStunPort = 3478;
  SignalingConnectionState _state = SignalingConnectionState.disconnected;

  SignalingConnectionState get state => _state;
  String get serverUrl => _serverUrl;

  (String?, int) stunEndpoint({
    required bool relayOnly,
    required int portOverride,
  }) {
    if (relayOnly) return (null, 0);
    if (portOverride > 0 && portOverride <= 65535) {
      final host = Uri.tryParse(serverUrl)?.host ?? '';
      return (host.isNotEmpty ? host : advertisedStunHost, portOverride);
    }
    return (advertisedStunHost, advertisedStunPort);
  }

  final _stateCtrl = StreamController<SignalingConnectionState>.broadcast();
  DeviceListOwner? Function()? deviceListOwner;
  final _devicesCtrl =
      StreamController<(DeviceListOwner, List<AccountDeviceDto>)>.broadcast();
  final _incomingCtrl = StreamController<IncomingConnectEvent>.broadcast();
  final _hostAuthCtrl = StreamController<(String, String, String, bool)>.broadcast();
  Stream<IncomingConnectEvent> get incomingConnectStream =>
      _incomingCtrl.stream;
  Stream<(String, String, String, bool)> get hostAuthStream => _hostAuthCtrl.stream;
  final _challengeCtrl = StreamController<ConnectChallengeEvent>.broadcast();
  final _authVerifiedCtrl = StreamController<String>.broadcast();
  final _bridgeReadyCtrl = StreamController<BridgeReadyEvent>.broadcast();
  final _avatarReviewChanges = StreamController<void>.broadcast();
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
  final _extendedDisplayInviteReplyCtrl =
      StreamController<ExtendedDisplayInviteReplyEvent>.broadcast();
  final _deviceIdReassignedCtrl =
      StreamController<(String, String?)>.broadcast();
  final _accountAuthCtrl = StreamController<bool>.broadcast();
  final _accountRevokedCtrl = StreamController<String>.broadcast();
  final _activityCtrl = StreamController<DateTime>.broadcast();
  final _hostCommandCtrl = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get hostCommandStream => _hostCommandCtrl.stream;
  bool _allowQuickLaunch = false;
  bool _allowRemotePower = false;
  List<String> _wolMacs = const [];
  List<String> _wolBroadcasts = const [];

  Map<String, Object> get _powerProfile => {
    'allowRemotePower': _allowRemotePower,
    'wolReady': _allowRemotePower && _wolMacs.isNotEmpty,
    'wolMacs': _allowRemotePower ? _wolMacs : const <String>[],
    'wolBroadcasts': _allowRemotePower ? _wolBroadcasts : const <String>[],
  };

  Stream<SignalingConnectionState> get stateStream => _stateCtrl.stream;
  Stream<List<AccountDeviceDto>> get accountDevicesStream => _devicesCtrl.stream
      .where((event) => event.$1 == deviceListOwner?.call())
      .map((event) => event.$2);
  Stream<bool> get accountAuthStatusStream => _accountAuthCtrl.stream;
  Stream<String> get accountRevokedStream => _accountRevokedCtrl.stream;
  bool get canRequestRelay => _registered && _state == SignalingConnectionState.connected &&
      (_windowSend != null || _ws?.readyState == HttpsChannel.open);
  bool get isAccountAuthenticated => _registered && _accountAuthenticated;
  Stream<ConnectChallengeEvent> get challengeStream => _challengeCtrl.stream;
  Stream<String> get authVerifiedStream => _authVerifiedCtrl.stream;
  Stream<BridgeReadyEvent> get bridgeReadyStream => _bridgeReadyCtrl.stream;
  Stream<void> get avatarReviewChanges => _avatarReviewChanges.stream;
  Stream<Map<String, dynamic>> get messageCenterChanges => _messageCenterChanges.stream;
  Stream<RelayFallbackEvent> get relayFallbackStream =>
      _relayFallbackCtrl.stream;
  Stream<ConnectRejectEvent> get rejectStream => _rejectCtrl.stream;
  Stream<(String, String)> get sessionEndedStream => _sessionEndedCtrl.stream;
  Stream<String> get sessionEstablishedStream => _sessionEstablishedCtrl.stream;
  Stream<int> get cooldownStream => _cooldownCtrl.stream;

  final _cooldownClock = Stopwatch()..start();
  int _cooldownUntilMs = 0;

  int get remainingConnectCooldownMs =>
      (_cooldownUntilMs - _cooldownClock.elapsedMilliseconds).clamp(
        0,
        0x7fffffff,
      );

  void _updateConnectCooldown(int ms, {bool clear = false}) {
    if (ms > 0) {
      _cooldownUntilMs = _cooldownClock.elapsedMilliseconds + ms;
    } else if (clear) {
      _cooldownUntilMs = 0;
    } else {
      return;
    }
    _cooldownCtrl.add(ms > 0 ? ms : 0);
  }

  Stream<void> get quickLaunchSyncStream => _quickLaunchSyncCtrl.stream;
  Stream<QuickLaunchStartResponseEvent> get quickLaunchStartResponseStream =>
      _quickLaunchStartResCtrl.stream;
  Stream<ExtendedDisplayInviteEvent> get extendedDisplayInviteStream =>
      _extendedDisplayInviteCtrl.stream;
  Stream<ExtendedDisplayInviteReplyEvent>
  get extendedDisplayInviteReplyStream =>
      _extendedDisplayInviteReplyCtrl.stream;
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
  }) {
    _serverUrl = normalizeServerUrl(serverUrl);
    final host = Uri.tryParse(_serverUrl)?.host ?? '';
    if (host.isNotEmpty) {
      advertisedStunHost = host;
    }
    _deviceId = DeviceIdentity.normalizeDeviceId(deviceId);
    _deviceSecret = deviceSecret.trim();
    _deviceName = deviceName;
    _ltoken = ltoken ?? '';
    _running = true;
    _reconnectAttempt = 0;
    _failures = 0;
    _connect();
  }

  void updateDeviceIdentity({required String deviceId, String? deviceSecret}) {
    final normalized = DeviceIdentity.normalizeDeviceId(deviceId);
    if (normalized.length < 6 || normalized.length > 12) return;
    final idChanged = normalized != _deviceId;
    _deviceId = normalized;
    if (deviceSecret != null && deviceSecret.trim().length >= 16) {
      _deviceSecret = deviceSecret.trim();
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
        'allowInput': _allowRemote && hostInputAllowed,
        'allowRemote': _allowRemote,
        'allowStandaloneFiles': _allowStandaloneFiles,
        'allowQuickLaunch': _allowQuickLaunch,
        'powerProfile': _powerProfile,
        'clientVersion': OsmiumConstants.protocolVersion,
        'osVersion': OsmiumConstants.osVersion,
        'ltoken': _ltoken,
      });
    }
  }

  void retryNow() {
    if (!_running || _connecting) return;
    _reconnectAttempt = 0;
    _failures = 0;
    if (_state != SignalingConnectionState.disconnected) return;
    _connect();
  }

  void ensureAlive({bool forceProbe = false}) {
    if (!_running || _connecting) return;
    final ws = _ws;
    if (ws == null ||
        ws.readyState != HttpsChannel.open ||
        _state == SignalingConnectionState.disconnected) {
      _reconnectTimer?.cancel();
      _reconnectAttempt = 0;
      _connect();
      return;
    }
    if (!forceProbe) return;
    _probeTimer?.cancel();
    final probeEpoch = _socketEpoch;
    final sentAt = DateTime.now();
    final ok = sendJson({'type': 'ping'});
    if (!ok) {
      _forceReconnectSocket(ws);
      return;
    }
    if (!_awaitingPong) {
      _awaitingPong = true;
      _lastPingSentAt = sentAt;
    }
    _probeTimer = Timer(const Duration(milliseconds: 3500), () {
      if (!_running || !identical(_ws, ws) || probeEpoch != _socketEpoch) {
        return;
      }
      if (_lastServerActivityAt.isBefore(sentAt)) {
        _forceReconnectSocket(ws);
      }
    });
  }

  Future<bool> ensureConnectedAndResponsive({
    Duration timeout = const Duration(seconds: 7),
  }) async {
    if (_windowEnsure case final ensure?) return ensure(timeout);
    if (!_running) return false;
    final deadline = DateTime.now().add(timeout);
    final ws = _ws;
    if (_state == SignalingConnectionState.connected &&
        _registered &&
        ws != null &&
        ws.readyState == HttpsChannel.open) {
      if (DateTime.now().difference(_lastServerActivityAt).inSeconds < 8) {
        return true;
      }
      final probeEpoch = _socketEpoch;
      final sentAt = DateTime.now();
      if (sendJson({'type': 'ping'})) {
        if (!_awaitingPong) {
          _awaitingPong = true;
          _lastPingSentAt = sentAt;
        }
        try {
          await _activityCtrl.stream
              .firstWhere((t) => !t.isBefore(sentAt))
              .timeout(const Duration(milliseconds: 2500));
          if (identical(_ws, ws) &&
              probeEpoch == _socketEpoch &&
              _registered &&
              _state == SignalingConnectionState.connected) {
            return true;
          }
        } catch (_) {}
      }
      if (identical(_ws, ws) && probeEpoch == _socketEpoch) {
        _forceReconnectSocket(ws);
      }
    } else {
      ensureAlive();
    }
    if (_state == SignalingConnectionState.connected && _registered) {
      return true;
    }
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      return _state == SignalingConnectionState.connected && _registered;
    }
    try {
      await stateStream
          .firstWhere((s) => s == SignalingConnectionState.connected)
          .timeout(remaining);
    } catch (_) {}
    return _state == SignalingConnectionState.connected && _registered;
  }

  void _detachAndCloseSocket(HttpsChannel? ws, {int? code}) {
    if (ws == null) return;
    if (identical(_ws, ws)) {
      _ws = null;
    }
    try {
      ws.close(code);
    } catch (_) {}
  }

  void _handleSocketLost(HttpsChannel ws) {
    if (!identical(_ws, ws)) return;
    _detachAndCloseSocket(ws);
    _scheduleReconnect();
  }

  void _forceReconnectSocket(HttpsChannel ws) {
    if (!identical(_ws, ws)) return;
    _socketEpoch += 1;
    _connecting = false;
    // Reconnect signaling without ending an established direct session.
    _detachAndCloseSocket(ws, code: 4100);
    _scheduleReconnect(immediate: true);
  }

  void stop() {
    _running = false;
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
    if (next.isEmpty || (_authenticatedUserId != null &&
        _authenticatedUserId != deviceListOwner?.call()?.userId)) {
      _accountAuthenticated = false;
      _authenticatedUserId = null;
    }
    _ltoken = next;
    if (_registered) {
      _registeredLtoken = next;
      sendJson({'type': 'auth_update', 'ltoken': next});
    }
  }

  void updateDeviceName(String deviceName) {
    _deviceName = deviceName;
    _publishHostStatus();
  }

  void setHostAccess({required bool remote, required bool standaloneFiles}) {
    _allowRemote = remote;
    _allowStandaloneFiles = standaloneFiles;
    _publishHostStatus();
  }


  void setHostAccountActions({
    required bool quickLaunch,
    required bool remotePower,
    List<String> wolMacs = const [],
    List<String> wolBroadcasts = const [],
  }) {
    if (_allowQuickLaunch == quickLaunch &&
        _allowRemotePower == remotePower &&
        listEquals(_wolMacs, wolMacs) &&
        listEquals(_wolBroadcasts, wolBroadcasts)) {
      return;
    }
    _allowQuickLaunch = quickLaunch;
    _allowRemotePower = remotePower;
    _wolMacs = wolMacs;
    _wolBroadcasts = wolBroadcasts;
    _publishHostStatus();
  }

  void _publishHostStatus() {
    if (_registered) {
      sendJson({
        'type': 'update_status',
        'allowInput': _allowRemote && hostInputAllowed,
        'allowRemote': _allowRemote,
        'allowStandaloneFiles': _allowStandaloneFiles,
        'allowQuickLaunch': _allowQuickLaunch,
        'powerProfile': _powerProfile,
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

  Future<void> _connect() async {
    if (!_running || _connecting) return;
    unawaited(_routeIpv4.refresh(reconnect: true));
    _connecting = true;
    final epoch = ++_socketEpoch;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    _registerTimer?.cancel();
    _probeTimer?.cancel();
    _detachAndCloseSocket(_ws);
    _registered = false;
    _accountAuthenticated = false;
    _awaitingPong = false;
    _setState(SignalingConnectionState.connecting);

    try {
      final ws = await connectSignalingSocket(
        _serverUrl,
        const Duration(seconds: 5),
        version: OsmiumConstants.protocolVersion,
        findProxy: proxy.findProxy,
      );
      if (!_running || epoch != _socketEpoch) {
        try {
          await ws.close();
        } catch (_) {}
        return;
      }
      _ws = ws;
      _connecting = false;
      _reconnectAttempt = 0;
      _lastServerActivityAt = DateTime.now();
      _awaitingPong = false;

      _registeredLtoken = _ltoken;
      _pendingFallbackDeviceSecret = DeviceIdentity.generateDeviceSecret();
      sendJson({
        'type': 'register',
        'deviceId': _deviceId,
        'deviceSecret': _deviceSecret,
        'fallbackDeviceSecret': _pendingFallbackDeviceSecret,
        'instanceId': _instanceId,
        'supportsDeviceIdReassign': true,
        'deviceName': _deviceName,
        'allowInput': _allowRemote && hostInputAllowed,
        'allowRemote': _allowRemote,
        'allowStandaloneFiles': _allowStandaloneFiles,
        'allowQuickLaunch': _allowQuickLaunch,
        'powerProfile': _powerProfile,
        'clientVersion': OsmiumConstants.protocolVersion,
        'osVersion': OsmiumConstants.osVersion,
        'ltoken': _ltoken,
      });

      _registerTimer = Timer(const Duration(seconds: 5), () {
        if (!_registered && identical(_ws, ws) && epoch == _socketEpoch) {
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
        onError: (_) {
          if (!identical(_ws, ws) || epoch != _socketEpoch) return;
          _handleSocketLost(ws);
        },
        onDone: () {
          if (!identical(_ws, ws) || epoch != _socketEpoch) return;
          _handleSocketLost(ws);
        },
        cancelOnError: true,
      );
    } catch (_) {
      if (epoch == _socketEpoch) {
        _connecting = false;
        _scheduleReconnect();
      }
    } finally {
      if (epoch == _socketEpoch) {
        _connecting = false;
      }
    }
  }

  void _scheduleReconnect({bool immediate = false}) {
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
    if (immediate) {
      _reconnectAttempt = 0;
      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(const Duration(milliseconds: 250), _connect);
      return;
    }
    _failures++;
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
    unawaited(_routeIpv4.refresh().then((_) {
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
      const timeout = Duration(milliseconds: 1500);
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
    if (_windowSend case final send?) return send(payload);
    final ws = _ws;
    if (ws == null || ws.readyState != HttpsChannel.open) return false;
    try {
      ws.add(jsonEncode(_routeIpv4.attach(payload)));
      return true;
    } catch (_) {
      return false;
    }
  }

  void _onMessage(dynamic raw) {
    final now = DateTime.now();
    _lastServerActivityAt = now;
    _awaitingPong = false;
    _probeTimer?.cancel();
    if (!_activityCtrl.isClosed) {
      _activityCtrl.add(now);
    }
    if (raw is! String) return;
    Map<String, dynamic> root;
    try {
      root = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final type = (root['type'] ?? '').toString();
    final sid = root['sessionId'];
    if (sid is String &&
        (forwardFileWindowMessage?.call(sid, raw) == true ||
            forwardSessionWindowMessage?.call(sid, raw) == true) &&
        type != 'session_end' &&
        type != 'session_end_ack' &&
        type != 'session_established') {
      return;
    }
    switch (type) {
      case 'peer_session_result':
        _peerActions.remove(root['requestId'])?.complete(switch (root['status']) {
          'ok' => PeerSessionResult.applied,
          'changed' => PeerSessionResult.changed,
          _ => PeerSessionResult.failed,
        });
        break;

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
        _supportsSessionEndAck = root['sessionEndAck'] == true;
        _peerSessionActions = root['peerSessionActions'] == true;
        _flushSessionEnds();
        final sessionIds = _liveSessionIds();
        if (sessionIds.isNotEmpty) {
          sendJson({'type': 'ping', 'sessionIds': sessionIds});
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
        _updateConnectCooldown(
          (root['cooldownRemainingMs'] as num?)?.toInt() ?? 0,
          clear: true,
        );
        if (_ltoken != _registeredLtoken) {
          _registeredLtoken = _ltoken;
          sendJson({'type': 'auth_update', 'ltoken': _ltoken});
        }
        _publishHostStatus();
        _setState(SignalingConnectionState.connected);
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
        final rawDevices = root['devices'];
        if (rawDevices is List) {
          final list = rawDevices
              .whereType<Map<String, dynamic>>()
              .map(AccountDeviceDto.fromJson)
              .toList();
          _accountAuthenticated = true;
          _devicesCtrl.add((owner, list));
        }
        break;

      case 'incoming_connect':
        try {
          _incomingCtrl.add(IncomingConnectEvent(root));
        } on TypeError {
          // Ignore malformed messages.
        }
        break;

      case 'connect_auth':
        if (root['sessionId'] is String &&
            root['clientDeviceId'] is String &&
            root['authTag'] is String) {
          _hostAuthCtrl.add((
            (root['sessionId'] as String).toUpperCase(),
            DeviceIdentity.normalizeDeviceId(root['clientDeviceId'] as String),
            root['authTag'] as String,
            root['boundAuth'] == true,
          ));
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
            separateAudioNegotiated:
                root['transportCaps'] is List &&
                (root['transportCaps'] as List).contains('audio-sep-v2'),
            samePublicNetwork: root['samePublicNetwork'] == true,
            p2pQualityHint: MainlandP2pMonitor.hintFromBridge(root),
            punchDelayMs: ((root['punchDelayMs'] as num?)?.toInt() ?? 0)
                .clamp(0, 300),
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

      case 'extended_display_invite_reply':
        final replyInviteId = (root['inviteId'] ?? '').toString().trim();
        if (replyInviteId.isNotEmpty) {
          _extendedDisplayInviteReplyCtrl.add(
            ExtendedDisplayInviteReplyEvent(
              inviteId: replyInviteId,
              targetDeviceId: DeviceIdentity.normalizeDeviceId(
                (root['targetDeviceId'] ?? '').toString(),
              ),
              targetDeviceName: (root['targetDeviceName'] ?? '').toString(),
              accepted: root['accepted'] == true,
              code: (root['code'] ?? '').toString(),
              reason: (root['reason'] ?? '').toString(),
              displaySpec: ExtendedDisplaySpec.fromJson(root['displaySpec']),
            ),
          );
        }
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
            cooldownMs:
                (root['remainingMs'] as num?)?.toInt() ??
                (root['cooldownMs'] as num?)?.toInt() ??
                0,
            challenge: challenge,
          ),
        );
        break;

      case 'connect_cooldown':
        final ms =
            (root['remainingMs'] as num?)?.toInt() ??
            (root['cooldownMs'] as num?)?.toInt() ??
            0;
        _updateConnectCooldown(
          ms,
          clear: root['reason']?.toString().toUpperCase() == 'CLEARED',
        );
        break;

      case 'error':
        // Windows maps session-scoped `error` messages onto the connect
        // rejection path, which unblocks the in-flight handshake immediately.
        final sid = (root['sessionId'] ?? '').toString();
        if (sid.isNotEmpty) {
          _rejectCtrl.add(
            ConnectRejectEvent(
              sessionId: sid,
              code: (root['code'] ?? 'INTERNAL_ERROR').toString(),
              reason: (root['message'] ?? root['reason'] ?? '').toString(),
            ),
          );
        }
        break;

      case 'session_end':
        final sid = (root['sessionId'] ?? '').toString();
        final endedSid = sid.toUpperCase();
        _liveSessions.remove(sid);
        _pendingSessionEnds.remove(sid);
        _relayQueues.remove('$endedSid:video');
        _relayQueues.remove('$endedSid:audio');
        _releaseRelayChannel(endedSid);
        _sessionEndedCtrl.add((
          sid,
          root['peerOffline'] == true
              ? peerOfflineReason
              : (root['reason'] ?? appStrings.sessionEnded).toString(),
        ));
        break;

      case 'session_end_ack':
        _pendingSessionEnds.remove(root['sessionId']);
        break;

      case 'session_established': {
        final sessionId = (root['sessionId'] ?? '').toString();
        if (sessionId.isEmpty || _pendingSessionEnds.containsKey(sessionId)) break;
        _liveSessions[sessionId] = (_serverUrl, _deviceId);
        _sessionEstablishedCtrl.add(sessionId);
        break;
      }

      case 'power_command':
      case 'power_wol_relay':
      case 'quick_launch_browse_req':
      case 'quick_launch_validate_req':
      case 'quick_launch_start_req':
      case 'quick_launch_cancel':
        if (isAccountAuthenticated) _hostCommandCtrl.add(root);
        break;

      case 'quick_launch_apps_sync':
        _quickLaunchSyncCtrl.add(null);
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

      case 'quick_launch_browse_res':
        _quickLaunchBrowseResCtrl.add(QuickLaunchBrowseResult.fromJson(root));
        break;

      case 'quick_launch_validate_res':
        _quickLaunchValidateResCtrl.add(
          QuickLaunchValidateResult.fromJson(root),
        );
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
    bool fileTransferOnly = false,
    Map<String, dynamic>? extendedDisplaySpec,
  }) {
    if (fileTransferOnly &&
        (!isAccountAuthenticated || relayOnly ||
            !sameAccountConnect || !enableEncryption || viewOnly || extendedDisplay)) {
      return false;
    }
    final payload = <String, dynamic>{
      'type': 'connect_request',
      'sessionId': sessionId,
      'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
      'clientName': _deviceName,
      'clientPublicKey': clientPublicKeyBase64,
      'boundAuth': true,
      'requestedProfile': fileTransferOnly
          ? const {'purpose': fileWorkspacePurpose}
          : const {'audioMuxOnly': true},
      'enableEncryption': enableEncryption,
      if (relayOnly) 'relayOnly': true,
      if (fastP2pRecovery) 'fastP2pRecovery': true,
      'ltoken': ltoken.isNotEmpty ? ltoken : _ltoken,
      'sameAccountConnect': sameAccountConnect,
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

  bool sendExtendedDisplayInvite({
    required String inviteId,
    required String targetDeviceId,
    String? hostDeviceName,
  }) {
    final name = (hostDeviceName != null && hostDeviceName.trim().isNotEmpty)
        ? hostDeviceName.trim()
        : _deviceName;
    return sendJson({
      'type': 'extended_display_invite',
      'inviteId': inviteId,
      'targetDeviceId': DeviceIdentity.normalizeDeviceId(targetDeviceId),
      'hostDeviceName': name,
    });
  }

  bool sendExtendedDisplayInviteReply({
    required String inviteId,
    required String hostDeviceId,
    required bool accepted,
    String reason = '',
    Map<String, dynamic>? displaySpec,
  }) {
    return sendJson({
      'type': 'extended_display_invite_reply',
      'inviteId': inviteId,
      'hostDeviceId': DeviceIdentity.normalizeDeviceId(hostDeviceId),
      'accepted': accepted,
      if (reason.isNotEmpty) 'reason': reason,
      'displaySpec': ?displaySpec,
    });
  }

  bool sendConnectAuth({
    required String sessionId,
    required String targetDeviceId,
    required String authTagBase64,
    String? candidatesJson,
    String? audioCandidatesJson,
    bool fileWorkspace = false,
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
      payload['transportCaps'] = fileWorkspace ? const <String>[] : _relayTransportCaps;
    }
    return sendJson(payload);
  }

  bool sendConnectAuthVerified({
    required String sessionId,
    required String targetClientDeviceId,
    String? candidatesJson,
    String? audioCandidatesJson,
    bool fileWorkspace = false,
    bool independentAudio = true,
  }) {
    final payload = <String, dynamic>{
      'type': 'connect_auth_verified',
      'sessionId': sessionId,
      'targetClientDeviceId': DeviceIdentity.normalizeDeviceId(targetClientDeviceId),
      'hostVersion': OsmiumConstants.protocolVersion,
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
      payload['transportCaps'] = fileWorkspace
          ? const <String>[]
          : [..._relayTransportCaps, if (independentAudio) 'audio-sep-v2'];
    }
    return sendJson(payload);
  }

  void sendBridgeCandidates({
    required String sessionId,
    required String candidatesJson,
    String audioCandidatesJson = '[]',
    bool fileWorkspace = false,
    bool independentAudio = true,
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
      'transportCaps': fileWorkspace
          ? const <String>[]
          : [..._relayTransportCaps, if (independentAudio) 'audio-sep-v2'],
    });
  }

  int relayBitrateLimitKbps(String sessionId) =>
      _relayBitrates[sessionId.toUpperCase()]?.$2 ?? 16000;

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
    if (_windowSend != null) {
      sendJson({'type': 'session_confirm', 'sessionId': sessionId});
      return;
    }
    _liveSessions[sessionId] = (_serverUrl, _deviceId);
    if (!_registered) return;
    sendJson({'type': 'session_confirm', 'sessionId': sessionId});
  }

  void sendSessionEnd({
    required String sessionId,
    required String targetDeviceId,
    required String reason,
    bool failed = false,
    String role = 'client',
  }) {
    if (sessionId.isEmpty) return;
    _releaseRelayChannel(sessionId);
    if (_windowSend != null) {
      sendJson({'type': 'session_end', 'sessionId': sessionId, 'reason': reason, 'failed': failed});
      return;
    }
    _liveSessions.remove(sessionId);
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
        'role': role,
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

  int _peerActionId = 0;
  final _peerActions = <String, Completer<PeerSessionResult>>{};

  Future<PeerSessionResult> sendPeerSessionAction(
    AccountDeviceDto device, {
    required bool blacklist,
  }) async {
    // Older servers ignore the expected session.
    if (!supportsPeerSessionActions ||
        device.activeSessionId?.isNotEmpty != true ||
        device.controllerDeviceId?.isNotEmpty != true) {
      return PeerSessionResult.failed;
    }
    final id = (++_peerActionId).toString();
    final reply = _peerActions[id] = Completer<PeerSessionResult>();
    try {
      if (!sendJson({
        'type': blacklist ? 'account_blacklist_user' : 'account_force_disconnect',
        'requestId': id,
        'targetHostDeviceId': device.deviceId,
        'expectedSessionId': device.activeSessionId,
        'expectedControllerDeviceId': device.controllerDeviceId,
        'expectedControllerUserId': device.controllerUserId ?? '',
      })) {
        return PeerSessionResult.failed;
      }
      return await reply.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => PeerSessionResult.unconfirmed,
      );
    } finally {
      _peerActions.remove(id);
    }
  }

  void sendBlacklistUser(String targetHostDeviceId) {
    sendJson({
      'type': 'account_blacklist_user',
      'targetHostDeviceId': DeviceIdentity.normalizeDeviceId(
        targetHostDeviceId,
      ),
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
    if (!_registered) return false;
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
    if (!_registered) return false;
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
    _incomingCtrl.close();
    _hostAuthCtrl.close();
    _challengeCtrl.close();
    _authVerifiedCtrl.close();
    _bridgeReadyCtrl.close();
    _avatarReviewChanges.close();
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
    _extendedDisplayInviteReplyCtrl.close();
    _deviceIdReassignedCtrl.close();
    _accountAuthCtrl.close();
    _accountRevokedCtrl.close();
    _activityCtrl.close();
    _hostCommandCtrl.close();
  }
}

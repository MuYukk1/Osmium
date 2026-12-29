import 'dart:async';
import 'dart:convert';

import 'package:osmium_network/https_channel.dart';
import 'package:osmium_network/mainland_p2p_monitor.dart' show P2pRelayAdmission;
import 'package:osmium_network/socket_timeout.dart' show openVerifiedRelaySocket;
import 'package:osmium_mobile/services/signaling/signaling_client.dart';

export 'package:osmium_network/socket_timeout.dart' show openVerifiedRelaySocket;

typedef CommitRelay = Future<bool> Function(bool Function() canSwitch);

typedef OpenRelayRoute = Future<bool> Function(
  RelayFallbackEvent route,
  bool Function() cancelled,
  void Function(String reason) connectionLost,
  CommitRelay? commit,
  bool Function()? beforeProof,
);

/// Follows allocations while keeping the existing native transport and keys.
class CommunityRelayConnection {
  static const int recoveryTimeoutSeconds = 30;

  CommunityRelayConnection(this.signaling, this.open, this.closeSocket);
  final SignalingClient signaling;
  final OpenRelayRoute open;
  final void Function(bool defer) closeSocket;
  final _initial = Completer<bool>();
  P2pRelayAdmission? _admission;
  final _seen = <String>{};
  StreamSubscription<RelayFallbackEvent>? _subscription;
  StreamSubscription<RelayQueueStatus>? _queueSubscription;
  Timer? _deadline;
  Timer? _recoveryTimer;
  Timer? _recoveryDeadline;
  bool _queueDeadlineExtended = false;
  bool _wasConnected = false;
  bool _recovering = false;
  Object? _activeRoute, _pendingRoute;
  bool _closed = false;

  Future<bool> start(RelayFallbackEvent first, {RelayWaitSink? progress, bool Function()? canOpen}) {
    if (canOpen != null) _admission = P2pRelayAdmission(canOpen, close);
    var deadlineMs = 0;
    void armDeadline(Duration limit) {
      deadlineMs = relayNowMs + limit.inMilliseconds;
      _deadline?.cancel();
      _deadline = Timer(limit, () {
        if (!_initial.isCompleted) reportRelayWait(progress, RelayWaitPhase.timedOut);
        close();
      });
    }

    final sid = first.sessionId.toUpperCase();
    _subscription = signaling.relayFallbackStream.listen((route) {
      if (route.sessionId.toUpperCase() == sid && route.channel == first.channel &&
          _switch(route) && !_initial.isCompleted) {
        reportRelayWait(progress, RelayWaitPhase.connecting, deadlineMs: deadlineMs);
      }
    });
    _queueSubscription = signaling.relayQueueStream.listen((queue) {
      if (queue.sessionId != sid || queue.channel != first.channel ||
          _initial.isCompleted) {
        return;
      }
      if (!_queueDeadlineExtended) {
        _queueDeadlineExtended = true;
        armDeadline(const Duration(seconds: 135));
      }
      reportRelayWait(progress, RelayWaitPhase.queued, deadlineMs: deadlineMs, queue: queue);
    });
    armDeadline(const Duration(seconds: 40));
    reportRelayWait(progress, RelayWaitPhase.connecting, deadlineMs: deadlineMs);
    _switch(signaling.latestRelayRoute(first));
    return _initial.future;
  }

  void _stopRecovery() {
    _recovering = false;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _recoveryDeadline?.cancel();
    _recoveryDeadline = null;
  }

  void _startRecovery(RelayFallbackEvent failedRoute, String reason) {
    if (_closed || _recovering) return;
    _recovering = true;
    _recoveryDeadline?.cancel();
    _recoveryDeadline = Timer(
      const Duration(seconds: recoveryTimeoutSeconds),
      close,
    );
    void requestReplacement() {
      if (_closed || !_recovering) return;
      if (signaling.state == SignalingConnectionState.connected) {
        signaling.sendRelayRouteStatus(failedRoute, 'failed', reason: reason);
        signaling.sendRelayFallback(
          sessionId: failedRoute.sessionId,
          channel: failedRoute.channel,
        );
      }
    }

    requestReplacement();
    _recoveryTimer?.cancel();
    _recoveryTimer = Timer.periodic(
      const Duration(milliseconds: 2500),
      (_) => requestReplacement(),
    );
  }

  bool _switch(RelayFallbackEvent route) {
    if (_closed) return false;
    if (route.unavailable) {
      if (!_wasConnected) close();
      return false;
    }
    if (route.routeId.isEmpty || !_seen.add(route.routeId) || _admission?.watch() == false) return false;
    final attempt = Object();
    void activate() {
      _activeRoute = attempt;
      _pendingRoute = null;
      _stopRecovery();
      closeSocket(route.replacement);
    }

    if (route.replacement) {
      _pendingRoute = attempt;
    } else {
      activate();
    }
    bool cancelled() =>
        _closed || (attempt != _activeRoute && attempt != _pendingRoute);
    Future<bool> commit(bool Function() canSwitch) async {
      if (!await signaling.waitForRelaySwitchCommit(route)) return false;
      if (cancelled() || !canSwitch()) return false;
      activate();
      return true;
    }
    var lost = false;
    void failed(String reason) {
      if (cancelled() || lost || _admission?.watch() == false) return;
      lost = true;
      signaling.sendRelayRouteStatus(route, 'failed', reason: reason);
      if (_pendingRoute == attempt) {
        _pendingRoute = null;
      } else if (_wasConnected) {
        _startRecovery(route, reason);
      }
    }

    unawaited(() async {
      final audio = route.channel == 'audio';
      final endpoint = Uri.tryParse(
        audio ? route.audioRelayPath : route.relayPath,
      );
      bool ready = false;
      if (endpoint != null && endpoint.host.isNotEmpty &&
          (endpoint.isScheme('https') || endpoint.isScheme('wss')) &&
          endpoint.userInfo.isEmpty && !endpoint.hasFragment && !endpoint.hasQuery &&
          endpoint.path == (audio ? '/relay-audio' : '/relay')) {
        try {
          ready = await open(
            route, cancelled, failed, route.replacement ? commit : null, _admission?.beginVerification,
          );
        } catch (_) {}
      }
      if (cancelled()) return;
      if (!ready || lost) {
        failed('unknown');
        return;
      }
      _admission?.stop();
      _admission = null;
      _wasConnected = true;
      if (route.replacement) signaling.activatePreparedRelay(route);
      signaling.sendRelayRouteStatus(route, 'ready');
      _deadline?.cancel();
      if (!_initial.isCompleted) _initial.complete(true);
    }());
    return true;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _admission?.stop();
    _deadline?.cancel();
    _stopRecovery();
    unawaited(_subscription?.cancel());
    unawaited(_queueSubscription?.cancel());
    closeSocket(false);
    if (!_initial.isCompleted) _initial.complete(false);
  }
}

void closeRelaySocket(HttpsChannel? socket, bool defer) {
  if (socket == null) return;
  // Normally the server retires the old relay after both peers are ready.
  if (defer) {
    unawaited(socket.done.timeout(const Duration(seconds: 7), onTimeout: socket.close));
  } else {
    unawaited(socket.close());
  }
}

Future<HttpsChannel> openHttpsRelay(
  Uri endpoint,
  String? address,
  Future<HttpsChannel> Function() byHostname,
  Map<String, dynamic>? headers,
) => openVerifiedRelaySocket(
  endpoint,
  address,
  () => openRelaySocket(byHostname()),
  (client) => openRelaySocket(HttpsChannel.connect(
    endpoint.toString(),
    headers: headers,
    customClient: client,
    allowHttp3: true,
    address: address,
  )),
);

Future<HttpsChannel> openRelaySocket(
  Future<HttpsChannel> opening, {
  RelayWaitSink? progress,
}) async {
  const timeout = Duration(seconds: 8);
  var expired = false;
  try {
    final socket = opening.then((socket) {
      if (expired) unawaited(socket.close());
      return socket;
    }).timeout(timeout);
    reportRelayWait(progress, RelayWaitPhase.connecting,
        deadlineMs: relayNowMs + timeout.inMilliseconds);
    return await socket;
  } finally {
    expired = true;
  }
}

bool hasRelayAdmission(RelayFallbackEvent? route, String ticket) =>
    route != null && !route.unavailable && route.routeId.trim().isNotEmpty &&
    RegExp(r'^[0-9a-f]{64}$').hasMatch(ticket);

Map<String, dynamic> relayAdmissionHeaders(RelayFallbackEvent? route, String ticket) {
  if (!hasRelayAdmission(route, ticket)) {
    throw const FormatException('Invalid relay allocation');
  }
  return {'Authorization': 'Bearer $ticket'};
}

Future<({Stream<dynamic> stream, bool? flowControl})?> openRelayInbound(
  SignalingClient signaling,
  HttpsChannel socket,
  RelayFallbackEvent? route, {
  Future<bool> Function()? commit,
  bool Function()? beforeProof,
}) async {
  if (route == null || route.routeId.isEmpty) return null;
  final messages = StreamIterator<dynamic>(socket);
  var accepted = false;
  try {
    if (!await messages.moveNext().timeout(const Duration(seconds: 5))) {
      throw const FormatException('Missing relay proof');
    }
    final raw = messages.current;
    if (raw is! String || raw.length > 512) {
      throw const FormatException('Invalid relay proof');
    }
    final message = jsonDecode(raw) as Map<String, dynamic>;
    final proof = message['proof'];
    if (message['type'] != 'relay_auth_challenge' ||
        message['routeId'] != route.routeId ||
        proof is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(proof)) {
      throw const FormatException('Relay proof rejected');
    }
    if (beforeProof?.call() == false) return null;
    if (!await signaling.verifyRelayProof(route, proof)) {
      throw const FormatException('Relay proof rejected');
    }
    bool? flowControl;
    if (commit != null) {
      if (!await messages.moveNext().timeout(const Duration(seconds: 12))) return null;
      final ready = messages.current;
      if (ready is! String || ready.length > 512) return null;
      final status = jsonDecode(ready);
      if (status is! Map || status['type'] != 'relay_peer_ready') return null;
      if (status['routeId'] != route.routeId || !await commit()) return null;
      flowControl = status['flowControl'] == true;
    }
    accepted = true;
    return (stream: _relayMessages(messages), flowControl: flowControl);
  } finally {
    if (!accepted) {
      unawaited(socket.close());
      unawaited(messages.cancel());
    }
  }
}

Stream<dynamic> _relayMessages(StreamIterator<dynamic> messages) async* {
  try {
    while (await messages.moveNext()) {
      yield messages.current;
    }
  } finally {
    await messages.cancel();
  }
}

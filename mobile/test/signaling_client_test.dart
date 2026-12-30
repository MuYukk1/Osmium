import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mobile/services/signaling/signaling_client.dart';
import 'package:osmium_network/https_channel.dart';

class _Socket extends Stream<dynamic> implements SignalingSocket {
  _Socket(this.protocol);

  final _incoming = StreamController<dynamic>.broadcast();
  final sent = <String>[];
  int? closeCode;

  @override
  int get readyState => _incoming.isClosed ? 3 : HttpsChannel.open;

  @override
  final String protocol;
  String? registerInstance;

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _incoming.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void add(dynamic data) {
    if (_incoming.isClosed) throw StateError('Socket closed');
    final payload = jsonDecode(data as String);
    sent.add(payload['type'] as String);
    if (payload['type'] == 'register') registerInstance = payload['instanceId'] as String;
  }

  void reject(Object code, {String? sid, int? retryMs}) => _incoming.add(jsonEncode({
    'type': 'error', 'sessionId': sid, 'code': code, 'retryAfterMs': ?retryMs,
    'message': 'untrusted-sensitive-text',
  }));

  void reply(String type, {String? sid}) => _incoming.add(jsonEncode({
    'type': type,
    'sessionId': ?sid,
  }));

  @override
  Future<void> close([int? code, String? reason]) {
    closeCode ??= code;
    return _incoming.close();
  }
}

class _Check {
  final stages = <String>[];
  final traces = <String, Map<String, Object?>>{};
  bool? result;
}

class _Harness {
  _Harness(this.tester) {
    client.start(
      serverUrl: 'https://signaling.invalid',
      deviceId: '123456789',
      deviceName: 'test',
      instanceId: 'abcdefghijklmnopqrstuvwx',
    );
  }

  final WidgetTester tester;
  final polls = <bool>[];
  final openings = <Completer<SignalingSocket>>[];
  late final client = SignalingClient.forTesting((url, {required bool poll}) {
    polls.add(poll);
    final opening = Completer<SignalingSocket>();
    openings.add(opening);
    return opening.future;
  });

  Future<void> pump([int milliseconds = 0]) =>
      tester.pump(Duration(milliseconds: milliseconds));

  Future<_Socket> open(int index, {String protocol = 'test'}) async {
    final socket = _Socket(protocol);
    openings[index].complete(socket);
    await pump();
    return socket;
  }

  Future<_Socket> register(int index) async {
    final socket = await open(index);
    expect(socket.sent, ['register']);
    expect(client.canRequestRelay, isFalse);
    socket.reply('registered');
    await pump();
    expect(client.canRequestRelay, isTrue);
    return socket;
  }

  _Check check({int timeoutMs = 4000, bool foreground = true}) {
    final check = _Check();
    final result = client.ensureConnectedAndResponsive(
      timeout: Duration(milliseconds: timeoutMs),
      foreground: foreground,
      trace: (stage, data) {
        check.stages.add(stage);
        check.traces[stage] = data;
      },
    );
    unawaited(result.then<void>((value) => check.result = value));
    return check;
  }
}

void _test(String name, Future<void> Function(_Harness) body) {
  testWidgets(name, (tester) async {
    final h = _Harness(tester);
    try {
      await body(h);
    } finally {
      h.client.dispose();
      await h.pump();
    }
  });
}

void main() {
  _test('retain cooldown notices even when the old controller is gone', (h) async {
    final socket = await h.register(0);
    socket._incoming.add(jsonEncode({'type': 'connect_cooldown', 'remainingMs': 2210}));
    await h.pump();
    final window = h.client.reconnectWindow;
    expect(window.remainingMs, inInclusiveRange(1700, 2210));
    socket._incoming.add(jsonEncode({'type': 'connect_reject', 'code': '4005',
        'sessionId': 'rejected', 'remainingMs': 3000, 'cooldownMs': 9000}));
    await h.pump();
    expect(window.remainingMs, inInclusiveRange(2500, 3000));
    h.client.updateServerUrl('https://new.invalid');
    expect(window.remainingMs, 0);
  });

  _test('only a locally ended live host is eligible for busy recovery', (h) async {
    await h.register(0);
    const host = '123456789';
    h.client.sendSessionEnd(sessionId: 'failed', targetDeviceId: host, reason: 'failed', failed: true);
    expect(h.client.reconnectWindow.sinceEnd(host), isNull);
    h.client.sendSessionConfirm(sessionId: 'established');
    h.client.sendSessionEnd(sessionId: 'established', targetDeviceId: host, reason: 'test');
    expect(h.client.reconnectWindow.sinceEnd(host), isNotNull);
    expect(h.client.reconnectWindow.sinceEnd('987654321'), isNull);
    h.client.updateDeviceIdentity(deviceId: '234567891');
    expect(h.client.reconnectWindow.sinceEnd(host), isNull);
  });
  _test('one background stream timeout starts a single bounded poll', (h) async {
    h.openings.first.completeError(TimeoutException('no stream'));
    await h.pump();
    expect(h.polls, [false, true]);
    final check = h.check();
    await h.pump(1200);
    expect(h.polls, [false, true]);
    await h.register(1);
    expect(check.result, isTrue);
  });

  _test('a late timeout after stop cannot start an extra poll', (h) async {
    h.client.stop();
    h.openings.first.completeError(TimeoutException('stale'));
    await h.pump(5000);
    expect(h.polls, [false]);
  });

  _test('a stalled normal opener after a failed poll still races one fallback', (h) async {
    final check = h.check();
    await h.open(0, protocol: 'HTTP/1.1');
    await h.pump(1600);
    await h.pump(100);
    await h.pump(1200);
    expect(h.polls, [false, false, true]);
    await h.register(2);
    expect(check.result, isTrue);
    final late = await h.open(1);
    expect(late.sent, isEmpty);
    expect(late.closeCode, 1006);
  });

  for (final protocol in ['HTTP/1.1', 'HTTP/3']) {
    _test('a registration conflict on $protocol wakes waiters and backs off', (h) async {
      final first = h.check();
      final second = h.check(foreground: false, timeoutMs: 600);
      final socket = await h.open(0, protocol: protocol);
      expect(socket.registerInstance, 'abcdefghijklmnopqrstuvwx');
      socket.reject('4024');
      await h.pump();
      expect(first.result, isFalse);
      expect(second.result, isFalse);
      expect(first.stages.last, 'register_rejected');
      final data = first.traces['register_rejected']!;
      expect(data['registerFirstReply'], 'error');
      expect(data['registerErrorCode'], 4024);
      expect(data['registerErrorProtocol'], protocol);
      expect(data['installationInstance'], isTrue);
      expect(data.toString(), isNot(contains(socket.registerInstance!)));
      expect(data.toString(), isNot(contains('untrusted-sensitive-text')));
      expect(h.client.registrationError, 4024);
      expect(h.client.registrationStopped, isFalse);
      h.client.ensureAlive(forceProbe: true);
      h.client.retryNow();
      final blocked = h.check();
      await h.pump(1999);
      expect(blocked.result, isFalse);
      expect(blocked.stages.last, 'register_blocked');
      expect(h.polls, [false]);
      await h.pump(1);
      expect(h.polls, [false, false]);
      final next = await h.register(1);
      expect(next.registerInstance, socket.registerInstance);
      expect(h.client.registrationError, isNull);
    });

    _test('a stalled $protocol registration retries via the other transport', (h) async {
      final check = h.check();
      final socket = await h.open(0, protocol: protocol);
      socket.reply('service_policy');
      await h.pump();
      expect(check.result, isNull);
      await h.pump(1600);
      expect(check.traces['register_timeout']!['registerFirstReply'], 'service_policy');
      await h.pump(100);
      expect(h.polls, [false, protocol == 'HTTP/3']);
      await h.register(1);
      expect(check.result, isTrue);
    });
  }

  _test('honor a rate limit received before a foreground caller attaches', (h) async {
    final socket = await h.open(0);
    socket.reject(4001, retryMs: 15000);
    await h.pump();
    expect(h.client.registrationStopped, isFalse);
    final check = h.check();
    await h.pump(14999);
    expect(check.result, isFalse);
    expect(check.traces['start']!['registerRetryMs'], 15000);
    expect(h.polls, [false]);
    await h.pump(1);
    await h.register(1);
    expect(h.client.registrationError, isNull);
  });

  _test('unsupported version stops reconnecting until reconfigured', (h) async {
    final check = h.check();
    final socket = await h.open(0);
    socket.reject(4023);
    await h.pump();
    expect(h.client.registrationStopped, isTrue);
    expect(check.result, isFalse);
    await h.pump(60000);
    expect(h.polls, [false]);
    h.client.updateServerUrl('https://another.invalid');
    await h.register(1);
    expect(h.client.registrationError, isNull);
  });

  _test('scoped errors and errors after registration do not reject registration', (h) async {
    final check = h.check();
    final socket = await h.open(0);
    socket.reject(4024, sid: 'session');
    await h.pump();
    expect(check.result, isNull);
    socket.reply('registered');
    await h.pump();
    socket.reject(4001);
    await h.pump();
    expect(check.result, isTrue);
    expect(h.client.canRequestRelay, isTrue);
    expect(h.client.registrationError, isNull);
    expect(h.polls, [false]);
  });

  _test('recent registration is immediately usable without a ping', (h) async {
    final socket = await h.register(0);
    final check = h.check();
    await h.pump();
    expect(check.result, isTrue);
    expect(check.stages, ['start', 'cached']);
    expect(socket.sent, ['register']);
    expect(h.polls, [false]);
  });

  _test('a 600 ms caller can time out without cancelling a shared ping', (h) async {
    final socket = await h.register(0);
    h.client.ensureAlive(forceProbe: true);
    final foreground = h.check();
    final short = h.check(timeoutMs: 600, foreground: false);
    h.client.ensureAlive(forceProbe: true);
    await h.pump(599);
    expect(short.result, isNull);
    expect(foreground.result, isNull);
    expect(socket.sent, ['register', 'ping']);
    await h.pump(1);
    expect(short.result, isFalse);
    expect(foreground.result, isNull);
    socket.reply('pong');
    await h.pump();
    expect(foreground.result, isTrue);
    expect(foreground.stages.last, 'probe_reply');
    expect(short.stages.last, 'timeout');
    await h.pump(1000);
    expect(h.polls, [false]);
    expect(h.client.canRequestRelay, isTrue);
  });

  _test('an unanswered ping forces a new registration', (h) async {
    final socket = await h.register(0);
    h.client.ensureAlive(forceProbe: true);
    final check = h.check();
    await h.pump(899);
    expect(socket.readyState, HttpsChannel.open);
    await h.pump(1);
    expect(socket.closeCode, 4100);
    expect(h.client.canRequestRelay, isFalse);
    expect(check.stages, contains('probe_timeout'));
    await h.pump(100);
    expect(h.polls, [false, true]);
    expect(check.result, isNull);
    await h.register(1);
    expect(check.result, isTrue);
  });

  _test('a foreground check reconnects immediately after a disconnect', (h) async {
    final first = await h.register(0);
    unawaited(first.close());
    await h.pump();
    expect(h.client.state, SignalingConnectionState.disconnected);
    final check = h.check();
    expect(h.polls, [false, false]);
    final next = await h.open(1);
    expect(check.result, isNull);
    next.reply('registered');
    await h.pump();
    expect(check.result, isTrue);
    await h.pump(1600);
    expect(h.polls, [false, false]);
    expect(next.sent, ['register']);
  });

  _test('disconnect during a probe promptly wakes both callers on re-registration', (h) async {
    final socket = await h.register(0);
    h.client.ensureAlive(forceProbe: true);
    final first = h.check();
    final second = h.check(timeoutMs: 600, foreground: false);
    unawaited(socket.close());
    await h.pump();
    await h.pump(100);
    await h.register(1);
    expect(first.result, isTrue);
    expect(second.result, isTrue);
    expect(first.stages, isNot(contains('probe_timeout')));
    await h.pump(2000);
    expect(h.polls, [false, true]);
  });

  _test('only an unconfirmed live first frame is confirmed again after reconnect', (h) async {
    final socket = await h.register(0);
    unawaited(socket.close());
    await h.pump();
    h.client.sendSessionConfirm(sessionId: 'active');
    h.client.sendSessionConfirm(sessionId: 'ended');
    h.client.sendSessionEnd(sessionId: 'ended', targetDeviceId: '123456789', reason: 'test');
    h.check();
    final recovered = await h.register(1);
    expect(recovered.sent.where((s) => s == 'session_confirm'), hasLength(1));
    recovered.reply('session_established', sid: 'active');
    await h.pump();
    unawaited(recovered.close());
    await h.pump();
    h.check();
    final next = await h.register(2);
    expect(next.sent, isNot(contains('session_confirm')));
  });

  _test('one failed opener does not cancel its healthy competitor', (h) async {
    final check = h.check();
    await h.pump(1200);
    h.openings.first.completeError(TimeoutException('stalled'));
    await h.pump();
    expect(check.result, isNull);
    await h.register(1);
    expect(check.result, isTrue);
    expect(h.polls, [false, true]);
  });

  for (final winner in [0, 1]) {
    final label = winner == 0 ? 'original' : 'poll';
    _test('slow opening races one poll and registers only the $label winner', (h) async {
      final first = h.check();
      final second = h.check();
      await h.pump(1100);
      expect(h.polls, [false]);
      await h.pump(100);
      expect(h.polls, [false, true]);
      expect(first.stages, contains('poll_fallback'));
      final selected = await h.register(winner);
      final late = await h.open(1 - winner);
      expect(late.sent, isEmpty);
      expect(late.closeCode, 1006);
      expect(selected.sent, ['register']);
      expect(selected.readyState, HttpsChannel.open);
      expect(first.result, isTrue);
      expect(second.result, isTrue);
      await h.pump(5000);
      expect(h.polls, [false, true]);
      expect(h.client.canRequestRelay, isTrue);
    });
  }

  _test('a stalled registration is closed before the foreground retry', (h) async {
    final check = h.check();
    final first = await h.open(0);
    expect(first.sent, ['register']);
    await h.pump(1500);
    expect(first.readyState, HttpsChannel.open);
    await h.pump(100);
    expect(check.stages, contains('register_timeout'));
    expect(first.closeCode, 4100);
    expect(h.polls, [false]);
    await h.pump(100);
    expect(h.polls, [false, true]);
    await h.register(1);
    expect(check.result, isTrue);
    await h.pump(5000);
    expect(h.client.canRequestRelay, isTrue);
    expect(h.polls, [false, true]);
  });

  _test('stop releases waiters and rejects late sockets from either dial', (h) async {
    final first = h.check();
    final second = h.check(foreground: false);
    await h.pump(1200);
    expect(h.polls, [false, true]);
    h.client.stop();
    final stopped = h.check();
    await h.pump();
    expect(first.result, isFalse);
    expect(second.result, isFalse);
    expect(stopped.result, isFalse);
    expect(first.stages.last, 'stopped');
    for (final index in [1, 0]) {
      final late = await h.open(index);
      expect(late.sent, isEmpty);
      expect(late.closeCode, 1006);
    }
    await h.pump(6000);
    expect(h.client.state, SignalingConnectionState.disconnected);
    expect(h.polls, [false, true]);
  });

  _test('offline retries respect the original caller deadline', (h) async {
    final check = h.check(timeoutMs: 800);
    h.openings.first.completeError(StateError('offline'));
    await h.pump();
    await h.pump(100);
    expect(h.polls, [false, true]);
    h.openings.last.completeError(StateError('still offline'));
    await h.pump();
    await h.pump(699);
    expect(check.result, isNull);
    await h.pump(1);
    expect(check.result, isFalse);
    expect(check.stages.last, 'timeout');
    expect(check.stages.where((s) => s == 'fast_reconnect'), hasLength(1));
    expect(h.client.canRequestRelay, isFalse);
  });
}

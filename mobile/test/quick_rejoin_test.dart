import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/services/engine/osmium_engine.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/services/signaling/reconnect_window.dart';
import 'package:osmium_mobile/services/signaling/signaling_client.dart';
import 'package:osmium_network/https_channel.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

// Never invoke the platform wakelock service from this controller test.
class _WakeLock extends WakelockPlusWindowsPlugin {
  @override
  Future<void> toggle({required bool enable}) async {}
}

class _Engine implements OsmiumEngine {
  int keys = 0;
  final releasedKeys = <int>[];
  final releasedProbes = <int>[];

  @override
  bool get isAvailable => true;
  @override
  bool get supportsDirectRecovery => true;
  @override
  void setNatPunchConservative(bool enabled) {}
  @override
  void releaseMouseButtons(Pointer<Void>? session) {}
  @override
  NativeKeyPair generateKeyPair() => NativeKeyPair(
    handle: Pointer<Void>.fromAddress(++keys),
    publicKeySpkiDer: Uint8List.fromList([keys]),
  );

  @override
  void destroyKeyPair(Pointer<Void>? handle) =>
      releasedKeys.add(handle!.address);

  @override
  TransportCreationResult createTransport({
    required String? stunHost,
    required int stunPort,
    required bool enableIpv6Direct,
    bool interfaceOnly = false,
  }) => TransportCreationResult(
    handle: Pointer<Void>.fromAddress(100 + keys),
    candidatesJson: '[]',
  );

  @override
  void destroyTransport(Pointer<Void>? transport) =>
      releasedProbes.add(transport!.address);

  @override
  DerivedSessionMaterial deriveSessionMaterial({
    required Pointer<Void> keyHandle,
    required Uint8List peerPubSpkiDer,
    required Uint8List sessionToken16,
    required Uint8List challengeNonce,
    required String accessCode,
  }) =>
      DerivedSessionMaterial(aesKey32: Uint8List(32), authTag32: Uint8List(32));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Platform extends PlatformBridge {
  @override
  Future<({int width, int height})?> getDisplayPixelSize() async => null;
  @override
  Future<NativeDisplayMetrics?> getDisplayMetrics() async => null;
  @override
  Future<void> setImmersiveMode(bool enabled) async {}
  @override
  Future<void> setOrientationLock(int mode) async {}
  @override
  Future<void> cancelPendingClipboardWrite() async {}
}

class _Socket extends StreamView<dynamic> implements SignalingSocket {
  _Socket(this.incoming, this.now) : super(incoming.stream);

  final StreamController<dynamic> incoming;
  final int Function() now;
  final requestTimes = <int>[];
  final _writes = StreamController<String>.broadcast();
  final sent = <Map<String, dynamic>>[];

  List<Map<String, dynamic>> messages(String type) =>
      sent.where((m) => m['type'] == type).toList();
  List<Map<String, dynamic>> get requests => messages('connect_request');

  @override
  int get readyState => incoming.isClosed ? 3 : HttpsChannel.open;
  @override
  String get protocol => 'HTTP/1.1';
  @override
  void add(dynamic data) {
    final payload = jsonDecode(data as String) as Map<String, dynamic>;
    sent.add(payload);
    final type = payload['type'] as String;
    if (type == 'connect_request') requestTimes.add(now());
    _writes.add(type);
  }

  Future<void> untilSent(String type, {int count = 1}) async {
    if (messages(type).length >= count) return;
    await _writes.stream
        .firstWhere((event) => event == type && messages(type).length >= count)
        .timeout(const Duration(seconds: 2));
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    await _writes.close();
    await incoming.close();
  }

  void receive(String type, [Map<String, Object?> data = const {}]) =>
      incoming.add(jsonEncode({'type': type, ...data}));

  void reject(Object code, {int? retryMs, String? sid}) =>
      receive(code is int ? 'error' : 'connect_reject', {
        'code': code,
        'sessionId': sid ?? requests.last['sessionId'],
        'retryAfterMs': ?retryMs,
      });
}

// Drive real signaling parsing and serialization with an injected monotonic clock.
class _Signaling extends SignalingClient {
  _Signaling(_Socket socket, int Function() now)
    : _window = ReconnectWindow(now),
      super.forTesting((_, {required poll}) async => socket);
  final ReconnectWindow _window;
  @override
  ReconnectWindow get reconnectWindow => _window;
}

const _request = SessionConnectRequest(
  targetDeviceId: '987-654-321',
  targetDeviceName: 'Host',
  sameAccount: true,
  viewOnly: true,
);

class _Harness {
  final clock = Stopwatch()..start();
  int get now => clock.elapsedMilliseconds;
  late final socket = _Socket(StreamController<dynamic>.broadcast(), () => now);
  final engine = _Engine();
  late final signaling = _Signaling(socket, () => now);
  late final controller = RemoteSessionController(
    engine: engine,
    signaling: signaling,
    platformBridge: _Platform(),
    initialSettings: const OsmiumSettings(),
    isolateEngineFactory: () => engine,
    engineOpRunner: <T>(op) => Future<T>.sync(op),
  );

  Future<void> start() async {
    signaling.start(
      serverUrl: 'https://signaling.invalid',
      deviceId: '123456789',
      deviceName: 'Controller',
      instanceId: 'abcdefghijklmnopqrstuvwx',
    );
    await socket.untilSent('register');
    socket.receive('registered');
    await Future<void>.delayed(Duration.zero);
    expect(signaling.canRequestRelay, isTrue);
  }

  void endPrevious([String target = '987654321']) {
    signaling.sendSessionConfirm(sessionId: 'PREVIOUS');
    signaling.sendSessionEnd(
      sessionId: 'PREVIOUS',
      targetDeviceId: target,
      reason: 'CLIENT_CLOSED',
    );
  }

  Future<void> connect() =>
      controller.connect(_request, ltoken: 'test-account-token');
}

void _test(String name, Future<void> Function(_Harness h) body) {
  test(name, () async {
    final h = _Harness();
    final platform = wakelockPlusPlatformInstance;
    wakelockPlusPlatformInstance = _WakeLock();
    addTearDown(() => wakelockPlusPlatformInstance = platform);
    try {
      await h.start();
      await body(h);
    } finally {
      await h.controller.disconnect();
      h.controller.dispose();
      await Future<void>.delayed(Duration.zero);
      h.signaling.dispose();
    }
  }, timeout: const Timeout(Duration(seconds: 8)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final code in <Object>[4005, 'HOST_BUSY']) {
    _test(
      '$code retries once with a fresh handshake and the same permissions',
      (h) async {
        if (code == 'HOST_BUSY') h.endPrevious();
        final done = h.connect();
        await h.socket.untilSent('connect_request');
        final first = h.socket.requests.single;
        final wait = code == 4005 ? 425 : 350;
        final rejectedAt = h.now;
        h.socket.reject(code, retryMs: code == 4005 ? wait : null);
        await h.socket.untilSent('connect_request', count: 2);
        expect(
          h.socket.requestTimes.last - rejectedAt,
          greaterThanOrEqualTo(wait),
        );
        expect(h.engine.releasedProbes, [101]);
        expect(h.engine.releasedKeys, [1]);
        final next = h.socket.requests.last;
        expect(next['sessionId'], isNot(first['sessionId']));
        expect(next['clientPublicKey'], isNot(first['clientPublicKey']));
        expect(next, {
          ...first,
          'sessionId': next['sessionId'],
          'clientPublicKey': next['clientPublicKey'],
        });
        expect(next['ltoken'], 'test-account-token');
        expect(next['targetDeviceId'], '987654321');
        expect(next['sameAccountConnect'], isTrue);
        expect(next['viewOnly'], isTrue);
        expect(next['boundAuth'], isTrue);
        expect(next['enableEncryption'], isTrue);
        expect(h.controller.viewOnlyLocked, isTrue);
        expect(h.socket.messages('connect_auth'), isEmpty);

        // A late reply for the abandoned session cannot fail the replacement.
        h.socket.reject('USER_DECLINED', sid: first['sessionId'] as String);
        await Future<void>.delayed(Duration.zero);
        expect(h.controller.phase, SessionPhase.requesting);
        h.socket.reject(code);
        await done;
        expect(h.controller.phase, SessionPhase.failed);
        expect(h.socket.requests, hasLength(2));
        await h.controller.disconnect();
        expect(h.engine.releasedKeys, [1, 2]);
        expect(h.engine.releasedProbes, [101, 102]);
      },
    );
  }

  _test('disconnect during backoff cancels the new request', (h) async {
    final done = h.connect();
    await h.socket.untilSent('connect_request');
    h.socket.reject(4005, retryMs: 200);
    await Future<void>.delayed(Duration.zero);
    expect(h.engine.releasedProbes, [101]);
    await h.controller.disconnect();
    await done;
    expect(h.socket.requests, hasLength(1));
    expect(h.engine.releasedKeys, [1]);
    expect(h.controller.phase, SessionPhase.idle);
    expect(h.engine.keys, 1);
  });

  _test('late cooldown extension blocks request and probe creation', (h) async {
    h.socket.receive('connect_cooldown', {'remainingMs': 150});
    await Future<void>.delayed(Duration.zero);
    final done = h.connect();
    await Future<void>.delayed(Duration.zero);
    expect(h.engine.keys, 0);
    final extendedAt = h.now;
    h.socket.receive('connect_cooldown', {'remainingMs': 320});
    await h.socket.untilSent('connect_request');
    expect(
      h.socket.requestTimes.single - extendedAt,
      greaterThanOrEqualTo(320),
    );
    h.socket.reject('USER_DECLINED');
    await done;
    expect(h.controller.phase, SessionPhase.failed);
  });

  _test('HOST_BUSY on another host is a final rejection', (h) async {
    h.endPrevious('111222333');
    final done = h.connect();
    await h.socket.untilSent('connect_request');
    h.socket.reject('HOST_BUSY');
    await done;
    expect(h.controller.phase, SessionPhase.failed);
    expect(h.socket.requests, hasLength(1));
  });

  _test('a cooldown after the challenge cannot replay authorization', (
    h,
  ) async {
    final done = h.connect();
    await h.socket.untilSent('connect_request');
    h.socket.receive('connect_challenge', {
      'sessionId': h.socket.requests.single['sessionId'],
      'hostDeviceId': '987654321',
      'sameAccountAuthSecret': 'test-only',
      'viewOnly': true,
    });
    await h.socket.untilSent('connect_auth');
    h.socket.reject(4005, retryMs: 500);
    await done;
    expect(h.controller.phase, SessionPhase.failed);
    expect(h.socket.requests, hasLength(1));
    expect(h.socket.messages('connect_auth'), hasLength(1));
  });
}

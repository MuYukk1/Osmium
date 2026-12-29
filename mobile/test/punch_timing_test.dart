import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mobile/services/engine/osmium_engine.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';

class _ProbeEngine implements OsmiumEngine {
  int? connectedAddress;
  int reads = 0;
  bool unsupported = false;

  @override
  P2PConnectResult connectPeerP2P({
    required Pointer<Void> transport,
    required Uint8List sessionToken16,
    required String peerCandidatesJson,
    int timeoutMs = 4500,
  }) {
    connectedAddress = transport.address;
    return P2PConnectResult(
      success: timeoutMs > 0,
      route: timeoutMs > 0 ? 2 : 0,
      endpoint: 'private-endpoint',
    );
  }

  @override
  Map<String, int> readPunchTiming(Pointer<Void> transport) {
    reads++;
    if (unsupported || connectedAddress != transport.address) {
      throw UnsupportedError('timing unavailable');
    }
    return {'firstRxMs': 17, 'elapsedMs': 31};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('dispatch clock and numeric timing cross a real isolate', () async {
    final clock = Stopwatch()..start();
    final result = await Isolate.run(
      connectPeerOpForTesting(
        _ProbeEngine.new, 1, Uint8List(16), 'private-candidates', 1800, clock,
      ),
    );
    expect(result.connected, isTrue);
    expect(result.route, 2);
    final timing = result.timing!;
    expect(timing.keys, unorderedEquals([
      'dispatchToIsolateUs', 'engineLoadUs', 'ffiUs', 'native',
    ]));
    expect(timing['native'], {'firstRxMs': 17, 'elapsedMs': 31});
    var totalUs = 0;
    for (final field in ['dispatchToIsolateUs', 'engineLoadUs', 'ffiUs']) {
      final value = timing[field] as int;
      expect(value, greaterThanOrEqualTo(0));
      totalUs += value;
    }
    expect(totalUs, lessThanOrEqualTo(clock.elapsedMicroseconds));
    expect(result.endpoint, 'private-endpoint');
    expect(timing.toString(), isNot(contains('private-')));
  });

  test('disabled logging skips the native diagnostic entirely', () {
    final engine = _ProbeEngine();
    final result = connectPeerOpForTesting(
      () => engine, 1, Uint8List(16), '[]', 1800, null,
    )();
    expect(engine.reads, 0);
    expect(result.timing, isNull);
    expect(result.connected, isTrue);
  });

  test('automatic fallback can inspect a failed punch with logging off', () {
    final engine = _ProbeEngine();
    final success = connectPeerOpForTesting(
      () => engine, 1, Uint8List(16), '[]', 1800, null, inspectTimeout: true,
    )();
    expect(success.timing, isNull);
    expect(engine.reads, 0);
    final timeout = connectPeerOpForTesting(
      () => engine, 1, Uint8List(16), '[]', 0, null, inspectTimeout: true,
    )();
    expect(timeout.timing?.keys, ['native']);
    expect(engine.reads, 1);
  });

  test('timeouts are measured and unsupported timing never fails a probe', () {
    final engine = _ProbeEngine();
    final timeout = connectPeerOpForTesting(
      () => engine, 1, Uint8List(16), '[]', 0, Stopwatch()..start(),
    )();
    expect(timeout.connected, isFalse);
    expect(timeout.timing!['native'], isNotNull);
    expect(engine.reads, 1);
    engine.unsupported = true;
    final success = connectPeerOpForTesting(
      () => engine, 1, Uint8List(16), '[]', 1800, Stopwatch()..start(),
    )();
    expect(success.connected, isTrue);
    expect(success.timing!.containsKey('native'), isFalse);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mobile/services/signaling/reconnect_window.dart';

void main() {
  int now = 0;
  late ReconnectWindow window;
  setUp(() {
    now = 100;
    window = ReconnectWindow(() => now);
  });
  int? retry(
    String code, {
    String host = 'a',
    bool done = false,
    bool before = true,
    bool display = false,
    bool recovery = false,
  }) => window.retryDelay(
    target: host,
    code: code,
    alreadyRetried: done,
    beforeChallenge: before,
    extendedDisplay: display,
    recovering: recovery,
  );

  test('server remaining time has priority and expires monotonically', () {
    window.update(
      ReconnectWindow.hint({'remainingMs': '950', 'cooldownMs': 2000}),
    );
    now += 400;
    expect(window.remainingMs, 550);
    window.update(100);
    expect(retry('4005'), 550);
    now += 551;
    expect(window.remainingMs, 0);
    expect(retry('4005'), 350);
    window.update(8000);
    expect(retry('4005'), isNull);
    window.update(0, authoritative: true);
    expect(window.remainingMs, 0);
  });
  test('only retry a fresh busy reply for the same recently closed host', () {
    expect(retry('HOST_BUSY'), isNull);
    window.ended('a');
    now += 854;
    expect(retry('HOST_BUSY'), 350);
    expect(retry('HOST_BUSY', host: 'b'), isNull);
    window.update(505);
    expect(retry('HOST_BUSY'), 505);
    now += 5000;
    expect(retry('HOST_BUSY'), isNull);
    window.clear();
    expect(window.sinceEnd('a'), isNull);
  });
  test('no replay after challenge, recovery, invite, or a second refusal', () {
    window.ended('a');
    for (final code in ['HOST_BUSY', '4005']) {
      expect(retry(code, done: true), isNull);
      expect(retry(code, before: false), isNull);
      expect(retry(code, display: true), isNull);
      expect(retry(code, recovery: true), isNull);
    }
    for (final code in [
      '4001',
      '4024',
      'INVALID_ACCESS_CODE',
      'USER_DECLINED',
      '4006',
    ]) {
      expect(retry(code), isNull);
    }
  });
  test('server-provided strings are not written verbatim to diagnostics', () {
    expect(ReconnectWindow.diagnosticCode(' HOST_BUSY '), 'HOST_BUSY');
    expect(ReconnectWindow.diagnosticCode('4005'), '4005');
    expect(ReconnectWindow.diagnosticCode('bad-private-message'), 'OTHER');
    expect(ReconnectWindow.diagnosticCode('123456789'), 'OTHER');
    expect(
      ReconnectWindow.hint({'remainingMs': -1, 'retryAfterMs': '700'}),
      700,
    );
    expect(ReconnectWindow.hint({'cooldownMs': 'nan'}), 0);
  });
}

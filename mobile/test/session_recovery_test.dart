import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_network/session_recovery.dart';

void main() {
  testWidgets('resume wakes a waiter without invalidating the current network', (tester) async {
    final recovery = SessionRecovery();
    final revision = recovery.revision;
    recovery.setVisible(false);
    final ready = recovery.wait(recovery.generation, const Duration(seconds: 3), paired: false);
    recovery.setVisible(true, networkChanged: false);
    await tester.pump();
    expect(await ready, isTrue);
    expect(recovery.revision, revision);
    recovery.signalChange();
    expect(recovery.revision, revision + 1);
    recovery.reset();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('registration interrupts backoff and reset cancels previous wait', (tester) async {
    final recovery = SessionRecovery();
    Future<bool> wait() => recovery.wait(recovery.generation, recovery.nextDelay()!, paired: false);
    final first = wait();
    recovery.signalingReady();
    await tester.pump();
    expect(await first, isTrue);
    final previous = wait();
    recovery.reset();
    await tester.pump();
    expect(await previous, isFalse);
    await tester.pump(const Duration(seconds: 2));
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_network/session_recovery.dart';

void main() {
  testWidgets('an established stream needs registration, not just an interface', (tester) async {
    final recovery = SessionRecovery();
    var registered = false;
    var attempts = 0;
    Future<void> retry(Duration delay) async {
      if (await recovery.wait(recovery.generation, delay, paired: false)) attempts++;
    }

    final first = retry(recovery.nextDelay(canResume: () => registered)!);
    recovery.signalChange();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(attempts, 0);
    registered = true;
    await tester.pump(const Duration(seconds: 3));
    await first;
    expect(attempts, 1);

    registered = false;
    final second = retry(recovery.nextDelay()!);
    await tester.pump(const Duration(seconds: 2));
    expect(attempts, 1);
    recovery.reset();
    await tester.pump();
    await second;
    expect(attempts, 1);

    final fresh = retry(recovery.nextDelay()!);
    await tester.pump(const Duration(seconds: 3));
    await fresh;
    expect(attempts, 2);
    recovery.reset();
  });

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

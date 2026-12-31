import 'dart:async';

class MailDeliveryMonitor {
  Timer? _timer;
  int _generation = 0;
  String? _token;
  void Function()? onRejected;

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _token = null;
    _generation++;
  }

  void watch(
    Object? delivery, {
    required Future<String?> Function(String token) query,
    required bool Function() current,
  }) {
    if (delivery is! Map || onRejected == null) return;
    final token = delivery['token'];
    final seconds = delivery['expires_in'];
    if (token is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(token) ||
        token == _token ||
        seconds is! int ||
        seconds < 1 ||
        seconds > 600) {
      return;
    }
    cancel();
    _token = token;
    final generation = _generation;
    final watch = Stopwatch()..start();
    var delay = 1;
    bool active() =>
        generation == _generation &&
        watch.elapsed.inSeconds < seconds &&
        current();
    void schedule() {
      if (!active()) return;
      _timer = Timer(Duration(seconds: delay), () async {
        if (!active()) return;
        String? state;
        try {
          state = await query(token);
        } catch (_) {}
        if (!active()) return;
        if (state == 'rejected') {
          onRejected?.call();
          return;
        }
        if (state == 'closed' || state == 'expired') return;
        delay = delay >= 16 ? 30 : delay * 2;
        schedule();
      });
    }
    schedule();
  }
}

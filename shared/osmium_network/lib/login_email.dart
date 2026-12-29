import 'dart:async';

class LoginEmail {
  LoginEmail(this._onChange);

  final void Function() _onChange;
  Timer? _timer;
  bool selected = false;
  String? destination;
  int seconds = 0;

  void sent(Map<String, dynamic> data, String failure) {
    final address = data['masked_email'];
    if (data['purpose'] != 'login_second_factor' ||
        address is! String ||
        address.isEmpty) {
      throw FormatException(failure);
    }
    reset();
    destination = address;
    selected = true;
    final wait = (data['retry_after'] as num?)?.toInt() ?? 60;
    final delay = wait.clamp(60, 300);
    final elapsed = Stopwatch()..start();
    seconds = delay;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      seconds = (delay - elapsed.elapsed.inSeconds).clamp(0, delay);
      if (seconds == 0) timer.cancel();
      _onChange();
    });
    _onChange();
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    seconds = 0;
    destination = null;
    selected = false;
  }
}

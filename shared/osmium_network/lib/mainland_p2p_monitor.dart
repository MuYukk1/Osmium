import 'dart:async';
import 'dart:ffi';

enum P2pFailure {
  delayedAndLossy,
  repeatedLoss,
  highLatency,
  noPong,
  noVideo,
}

class MainlandP2pMonitor {
  static const unclassified = 32;

  static int? hintFromBridge(Map<dynamic, dynamic> message) {
    if (!message.containsKey('mainlandP2p')) return unclassified;
    if (message['mainlandP2p'] != true) return null;
    final hint = message['mainlandHint'];
    return hint is int && hint >= 0 && hint < unclassified ? hint : 0;
  }

  MainlandP2pMonitor._(DynamicLibrary lib)
    : configure = lib.lookupFunction<
        Void Function(Pointer<Void>, Int32),
        void Function(Pointer<Void>, int)
      >(
        'OsmiumMobile_ConfigureMainlandP2p',
      ),
      _failure = lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
        'OsmiumMobile_GetMainlandP2pFailure',
      );

  static MainlandP2pMonitor? tryLoad(DynamicLibrary lib) =>
      lib.providesSymbol('OsmiumMobile_ConfigureMainlandP2p') &&
          lib.providesSymbol('OsmiumMobile_GetMainlandP2pFailure')
      ? MainlandP2pMonitor._(lib)
      : null;

  final void Function(Pointer<Void>, int) configure;
  final int Function(Pointer<Void>) _failure;

  P2pFailure? failure(Pointer<Void>? transport) {
    if (transport == null || transport == nullptr) return null;
    final code = _failure(transport);
    return code > 0 && code <= P2pFailure.values.length ? P2pFailure.values[code - 1] : null;
  }

  Timer watch(
    Pointer<Void> transport, {
    required bool Function() active,
    required Future<void> Function(P2pFailure reason, bool Function() stillNeeded) recover,
  }) {
    final clock = Stopwatch()..start();
    var retryAt = 0;
    var pending = false;
    P2pFailure? currentFailure() {
      if (!active()) return null;
      return failure(transport);
    }

    return Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (pending) return;
      final reason = currentFailure();
      if (reason == null) {
        retryAt = 0;
        return;
      }
      if (clock.elapsedMilliseconds < retryAt) return;
      pending = true;
      bool stillNeeded() => timer.isActive && currentFailure() == reason;
      unawaited(
        recover(reason, stillNeeded).whenComplete(() {
          pending = false;
          retryAt = stillNeeded() ? clock.elapsedMilliseconds + 4000 : 0;
        }),
      );
    });
  }
}

final class P2pRelayAdmission {
  P2pRelayAdmission(this._stillNeeded, this._cancel);

  final bool Function() _stillNeeded;
  final void Function() _cancel;
  Timer? _watch;

  bool _check() {
    if (_stillNeeded()) return true;
    _cancel();
    return false;
  }

  bool watch() {
    if (!_check()) return false;
    _watch ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _check());
    return true;
  }

  bool beginVerification() {
    stop();
    return _check();
  }

  void stop() {
    _watch?.cancel();
    _watch = null;
  }
}

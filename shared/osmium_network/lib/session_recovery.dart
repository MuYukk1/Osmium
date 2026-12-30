import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'lan_channel.dart';
import 'lan_native.dart';
import 'lan_network.dart';

enum SessionRouteSelection { automatic, direct, relay }

class SessionRecovery {
  static const _budget = Duration(minutes: 3);
  static const _offlineLimit = Duration(minutes: 15);
  final _time = Stopwatch()..start();
  final _online = Stopwatch();
  final _offline = Stopwatch();
  bool Function()? _canResume;
  final _random = Random();
  int _attempt = 0;
  int _lanFailures = 0;
  int _generation = 0;
  int _since = 0;
  int _stableSince = 0;
  int _changedAt = -30000;
  int _mediaStart = 0;
  int _revision = 0;
  int _cooldownUntil = 0;
  bool _ready = true;
  Future<void> Function()? _inspect;
  bool _visible = true;
  String? _interfaces;
  Timer? _watch;
  Timer? _elapsed;
  Completer<void>? _wake;
  SessionRouteSelection routeSelection = SessionRouteSelection.automatic;
  bool get routePinned => routeSelection != SessionRouteSelection.automatic;
  String? _lanInterfaces;
  bool get recoveringLan {
    final lan = _lanInterfaces;
    return active && lan != null && (lan.isEmpty || (_interfaces?.isEmpty ?? true) || lan == _interfaces);
  }

  void observeVideoRoute(int route) {
    if (route == 1) {
      _lanInterfaces = _interfaces ?? '';
    } else if (route >= 2 && route <= 4) {
      _lanInterfaces = null;
    }
  }

  bool get active => _attempt != 0;
  bool get resumingStream => _canResume != null;
  bool get visible => _visible;
  int get generation => _generation;
  int get revision => _revision;
  int get elapsedSeconds => active ? (_time.elapsedMilliseconds - _since) ~/ 1000 : 0;
  bool get recentChange => _time.elapsedMilliseconds - _changedAt < 15000;
  bool get expired => active && (_online.elapsed >= _budget ||
      _time.elapsedMilliseconds - _since - _offline.elapsedMilliseconds >= _offlineLimit.inMilliseconds);

  void markInterrupted(Pointer<Void>? session, void Function() refresh) {
    if (session != null) LanNative.markInterrupted?.call(session);
    _elapsed ??= Timer.periodic(const Duration(seconds: 1), (_) => refresh());
  }

  void watch(void Function() probe) {
    if (_watch != null) return;
    final generation = _generation;
    var probing = false;
    Future<void> inspect() async {
      if (probing) return;
      probing = true;
      try {
        final interfaces = await NetworkInterface.list(includeLinkLocal: true);
        if (generation != _generation) return;
        final signature = [
          for (final network in interfaces)
            for (final ip in network.addresses)
              if (!ip.isLoopback && !ip.isLinkLocal)
                '${network.index}/${network.name}/${ip.address}',
        ]..sort();
        final key = signature.join(',');
        final changed = _interfaces != null && _interfaces != key;
        _interfaces = key;
        _ready = signature.isNotEmpty;
        if (changed) {
          signalChange();
          if (_ready) probe();
        }
      } on Exception {
        if (generation == _generation) _ready = true;
      } finally {
        probing = false;
      }
    }
    _inspect = inspect;
    _watch = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(inspect()));
    unawaited(inspect());
  }

  void signalChange() {
    _revision++;
    _changedAt = _time.elapsedMilliseconds;
    if (!_ready) unawaited(_inspect?.call());
    _wakeWaiter();
  }

  void _wakeWaiter() {
    if (_wake?.isCompleted == false) _wake!.complete();
  }

  // A registration on a replacement connection proves that signaling is
  // reachable even if the last interface sample was taken while offline.
  void signalingReady() {
    _ready = true;
    _wakeWaiter();
  }

  void setVisible(bool visible, {bool networkChanged = true}) {
    if (_visible == visible) return;
    _visible = visible;
    if (visible) {
      if (networkChanged) {
        signalChange();
      } else {
        _wakeWaiter();
      }
      _stableSince = 0;
      _mediaStart = _time.elapsedMilliseconds;
    }
  }

  void stableFileChannel() => _clearBudget();

  void beginMedia() {
    _mediaStart = _time.elapsedMilliseconds;
    _stableSince = 0;
  }

  bool needsRestart(Pointer<Void>? session, int route, bool firstFrame,
      {required bool switching}) {
    if (session == null || route < 1 || route > 4) return false;
    final now = _time.elapsedMilliseconds;
    final health = LanNative.pollRecovery?.call(session, _visible ? 1 : 0) ?? 0;
    final silent = LanNative.silenceMs?.call(session) ?? 0;
    if (firstFrame && silent < 500) observeVideoRoute(route);
    final age = now - _mediaStart;
    if (health & 24 != 0 && !switching) return true;
    if (!firstFrame && _visible && age >= 15000 && !switching) return true;
    final limit = route == 4 ? 32500 : switching ? 30000 :
        route == 1 ? 5000 : recentChange ? 7500 : 15000;
    if (silent >= limit && age >= limit) return true;
    if (silent > 1500 || health != 0 || !firstFrame) {
      _stableSince = 0;
    } else if (active) {
      if (_stableSince == 0) _stableSince = now;
      if (now - _stableSince >= 10000) _clearBudget();
    }
    return false;
  }

  static bool silent(Pointer<Void>? session) =>
      session != null && (LanNative.silenceMs?.call(session) ?? 0) >= 5000;

  static Future<bool> waitForInterruption(LanChannel channel) async {
    try {
      await channel.waitForClose();
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      return true;
    } catch (_) {
      if (channel.closed) return false;
    }
    return !channel.closed && !LanNetwork.interfaces().any(
      (net) => net.local == channel.localIp && net.reaches(channel.remoteIp),
    );
  }

  bool retryLanConnection(Object error) {
    if (!active) return false;
    if (error == LanError.address) return true;
    return (error is SocketException || error is TimeoutException ||
            error == LanError.media || error == LanError.busy) &&
        ++_lanFailures <= 3;
  }

  void _clearBudget() {
    _elapsed?.cancel();
    _elapsed = null;
    _attempt = 0;
    _lanFailures = 0;
    _cooldownUntil = 0;
    _online..stop()..reset();
    _offline..stop()..reset();
    _canResume = null;
  }

  void reset() {
    _generation++;
    _watch?.cancel();
    _watch = null;
    _inspect = null;
    _interfaces = null;
    _ready = true;
    _changedAt = -30000;
    if (_wake?.isCompleted == false) _wake!.complete();
    routeSelection = SessionRouteSelection.automatic;
    _lanInterfaces = null;
    _clearBudget();
  }

  Duration? nextDelay({int cooldownMs = 0, bool paired = false, bool Function()? canResume}) {
    if (!paired && (expired || cooldownMs >= _budget.inMilliseconds)) return null;
    if (!active) _since = _time.elapsedMilliseconds;
    // Keep the established session's gate across attempts that never reach a frame.
    _canResume ??= canResume;
    _online.stop();
    final delay = switch (_attempt++) {
      0 => 450,
      1 => 1100,
      2 => 2200,
      _ => 4400,
    };
    _cooldownUntil = max(_cooldownUntil, _time.elapsedMilliseconds + cooldownMs);
    return Duration(milliseconds: max(cooldownMs, delay + _random.nextInt(delay ~/ 4)));
  }

  Future<bool> wait(int generation, Duration delay, {required bool paired}) async {
    var wait = delay;
    while (_generation == generation && (paired || !expired)) {
      // A local address alone doesn't mean the signaling service is reachable.
      if (_canResume?.call() == false) _offline.start();
      final signal = _wake = Completer<void>();
      await Future.any([signal.future, Future<void>.delayed(wait)]);
      if (identical(_wake, signal)) _wake = null;
      if (_generation != generation) return false;
      final cooldown = _cooldownUntil - _time.elapsedMilliseconds;
      if (cooldown > 0) {
        wait = Duration(milliseconds: cooldown);
        continue;
      }
      if (paired || (_canResume?.call() ?? _ready)) {
        _offline.stop();
        if (!paired) _online.start();
        return paired || !expired;
      }
      wait = const Duration(seconds: 3);
    }
    return false;
  }
}

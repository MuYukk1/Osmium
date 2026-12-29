import 'dart:math';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';

/// The server's cooldown is scoped to a controller, even when a different
/// host is selected. Only the short HOST_BUSY grace is specific to a host.
class ReconnectWindow {
  ReconnectWindow(this._now);

  final int Function() _now;
  static const maxAutomaticWaitMs = 5000;
  int _until = 0;
  String _lastHost = '';
  int? _lastEnd;

  int get remainingMs => max(0, _until - _now());

  void clear() {
    _until = 0;
    _lastEnd = null;
    _lastHost = '';
  }

  void ended(String target) {
    _lastHost = target;
    _lastEnd = _now();
  }

  int? sinceEnd(String target) {
    if (target.isEmpty || target != _lastHost || _lastEnd == null) return null;
    return _now() - _lastEnd!;
  }

  static int hint(Map<String, dynamic> event) {
    for (final field in const [
      'remainingMs',
      'cooldownRemainingMs',
      'retryAfterMs',
      'cooldownMs',
    ]) {
      final value = int.tryParse(event[field].toString());
      if (value != null && value >= 0) return value.clamp(0, 86400000);
    }
    return 0;
  }

  void update(int remaining, {bool authoritative = false}) {
    final deadline = _now() + remaining.clamp(0, 86400000);
    _until = authoritative ? deadline : max(deadline, _until);
  }

  // Rebuild the handshake with a fresh session only if the first request was
  // rejected before a challenge. Never replay an authorization or an invite.
  int? retryDelay({
    required String target,
    required String code,
    required bool alreadyRetried,
    required bool beforeChallenge,
    required bool extendedDisplay,
    required bool recovering,
  }) {
    if (alreadyRetried || !beforeChallenge || extendedDisplay || recovering) {
      return null;
    }
    final remaining = remainingMs;
    if (remaining > maxAutomaticWaitMs) return null;
    if (int.tryParse(code) == OsmiumErrorCode.connectCooldown) {
      return remaining > 0 ? remaining : 350;
    }
    if (code == 'HOST_BUSY' && (sinceEnd(target) ?? 5001) <= 5000) {
      return max(remaining, 350);
    }
    return null;
  }

  static String diagnosticCode(String raw) {
    final code = raw.trim().toUpperCase();
    if (RegExp(r'^[0-9]{3,4}$').hasMatch(code)) return code;
    return switch (code) {
      'HOST_BUSY' ||
      'REMOTE_DISABLED' ||
      'INVALID_ACCESS_CODE' ||
      'USER_DECLINED' ||
      'TRANSPORT_ERROR' ||
      'ENCRYPTION_MISMATCH' ||
      'VERSION_UNSUPPORTED' ||
      'INTERNAL_ERROR' ||
      'HOST_START_FAILED' => code,
      _ => 'OTHER',
    };
  }
}

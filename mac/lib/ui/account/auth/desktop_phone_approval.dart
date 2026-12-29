import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:macos_ui/macos_ui.dart';

import '../../../core/models/device_identity.dart';
import '../../../core/strings.dart';
import '../../../services/account/account_service.dart';
import '../../theme/osmium_typography.dart';
import '../../widgets/osmium_card.dart';
import '../account_widgets.dart';

class DesktopPhoneApproval extends StatefulWidget {
  const DesktopPhoneApproval({
    super.key,
    required this.service,
    required this.token,
    required this.identity,
    required this.onReturn,
  });

  final AccountService service;
  final String token;
  final DeviceIdentity identity;
  final void Function(String? message) onReturn;

  @override
  State<DesktopPhoneApproval> createState() => _DesktopPhoneApprovalState();
}

class _DesktopPhoneApprovalState extends State<DesktopPhoneApproval> {
  String? _requestId;
  String _number = '';
  Timer? _timer;
  int _remaining = 0;
  bool _ended = false;

  bool get _active =>
      mounted &&
      !_ended &&
      !widget.service.isLoggedIn &&
      widget.service.supportsDeviceKeys &&
      widget.service.agreements.accepted;

  @override
  void initState() {
    super.initState();
    unawaited(_request());
  }

  void _stop() {
    _timer?.cancel();
    _ended = true;
    final id = _requestId;
    _requestId = null;
    if (id != null && !widget.service.isLoggedIn) {
      unawaited(
        widget.service.cancelApproval(widget.token, widget.identity, id),
      );
    }
  }

  void _finish(String? message) {
    if (!mounted || _ended) return;
    _stop();
    widget.onReturn(message);
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  Future<void> _request() async {
    final token = widget.token;
    final service = widget.service;
    final identity = widget.identity;
    try {
      final data = await service.startApproval(token, identity);
      final id = data['request_id'];
      if (id is! String || id.isEmpty) {
        throw FormatException(appStrings.factorFailed);
      }
      if (!_active) {
        await service.cancelApproval(token, identity, id);
        return;
      }
      _requestId = id;
      final number = data['code'];
      final seconds = (data['expires_in'] as num?)?.toInt() ?? 0;
      if (number is! String ||
          !RegExp(r'^\d{6}$').hasMatch(number) ||
          seconds < 1 ||
          seconds > 120) {
        throw FormatException(appStrings.factorFailed);
      }
      final elapsed = Stopwatch()..start();
      setState(() {
        _number = number;
        _remaining = seconds;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_active) return;
        final left = seconds - elapsed.elapsed.inSeconds;
        if (left <= 0) return _finish(appStrings.factorPhoneExpired);
        setState(() => _remaining = left);
      });
      int failures = 0;
      while (_active) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        if (!_active) return;
        String state;
        try {
          state = await service.checkApproval(
            token,
            identity,
            id,
            () => _active,
          );
        } catch (_) {
          if (!_active) return;
          if (++failures < 3) continue;
          rethrow;
        }
        if (state == 'accepted') {
          _requestId = null;
          _ended = true;
          _timer?.cancel();
          return;
        }
        if (!_active) return;
        if (state != 'pending') {
          _finish(
            state == 'denied'
                ? appStrings.factorPhoneDenied
                : appStrings.factorPhoneExpired,
          );
          return;
        }
        failures = 0;
      }
    } catch (error) {
      if (_active) {
        _finish(
          error is FormatException ? error.message : appStrings.factorFailed,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SettingsGroup(
      children: [
        AccountRow(
          icon: CupertinoIcons.device_phone_portrait,
          title: l.factorPhoneWaiting,
          caption: l.factorPhoneInstructions,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
          child: Column(
            spacing: 12,
            children: [
              if (_number.isEmpty)
                const ProgressCircle(radius: 10)
              else ...[
                OsmiumText(
                  _number,
                  style: const TextStyle(
                    fontSize: 32,
                    letterSpacing: 6,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                OsmiumText(
                  '${l.factorPhoneSeconds}  ${_remaining ~/ 60}:${(_remaining % 60).toString().padLeft(2, '0')}',
                ),
              ],
              OsmiumButton(
                controlSize: accountControlSize,
                secondary: true,
                onPressed: () => _finish(null),
                child: OsmiumText(l.hardwareKeyCancel),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

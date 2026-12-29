import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';

final phoneApprovalsProvider = Provider<PhoneApprovals>((ref) {
  final inbox = PhoneApprovals(
    ref.read(accountServiceProvider),
    ref.read(platformBridgeProvider),
    () => ref.read(appControllerProvider).identity,
  );
  ref.onDispose(inbox.detach);
  return inbox;
});

class PhoneApprovals {
  PhoneApprovals(this._account, this._platform, this._identity);
  final AccountService _account;
  final PlatformBridge _platform;
  final DeviceIdentity Function() _identity;
  static const _notice = 2147483636;

  BuildContext? _context;
  Timer? _refresh;
  Timer? _notificationTimer;
  String? _session;
  String? _notified;
  bool _foreground = true;
  bool _fetching = false;
  bool _showing = false;
  bool _retry = false;

  void attach(BuildContext context) {
    _context = context;
    _foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    accountChanged();
  }

  void detach() {
    _context = null;
    _session = null;
    _refresh?.cancel();
    _clearNotification();
  }

  bool _current(String? session) =>
      _context?.mounted == true &&
      session != null &&
      session == _session &&
      _account.session?.stoken == session &&
      _account.isLoggedIn &&
      _account.session?.locked == false &&
      _account.supportsDeviceKeys;

  void accountChanged() {
    if (_context == null) return;
    final user = _account.session;
    final session =
        _account.isLoggedIn &&
            user?.locked == false &&
            _account.supportsDeviceKeys
        ? user?.stoken
        : null;
    if (_session == session) return;
    _session = session;
    _clearNotification();
    setPaired(false);
    if (session != null && user?.twoFaEnabled == true) {
      unawaited(_checkPairing(session));
    }
  }

  Future<void> _checkPairing(String session) async {
    try {
      final status = await _account.phoneStatus();
      if (!_current(session)) return;
      setPaired(status['this_device'] == true);
      if (_refresh != null) await check();
    } catch (_) {
      if (_current(session)) {
        _refresh?.cancel();
        _refresh = Timer(
          const Duration(minutes: 1),
          () => _checkPairing(session),
        );
      }
    }
  }

  void setPaired(bool paired) {
    _refresh?.cancel();
    _refresh = null;
    if (!paired) {
      _clearNotification();
      return;
    }
    if (!_current(_session)) return;
    _refresh = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_foreground) unawaited(check());
    });
  }

  void setForeground(bool active) {
    _foreground = active;
    if (active && (_refresh != null || _notified != null)) unawaited(check());
  }

  void _clearNotification() {
    _notificationTimer?.cancel();
    if (_notified == null) return;
    _notified = null;
    unawaited(_platform.dismissMessageNotification(_notice).catchError((_) {}));
  }

  Future<void> check({bool manual = false}) async {
    final context = _context;
    final session = _session;
    if (context == null || !context.mounted || !_current(session) || _showing) {
      return;
    }
    if (_fetching) {
      _retry = true;
      return;
    }
    _fetching = true;
    final identity = _identity();
    try {
      final data = await _account.pendingApproval(identity);
      if (!_current(session) ||
          !context.mounted ||
          _identity().deviceId != identity.deviceId) {
        return;
      }
      final l = context.l10n;
      if (data['pending'] != true) {
        _clearNotification();
        if (manual && _foreground) showMiuixToast(context, l.factorPhoneNone);
        return;
      }
      final id = data['request_id'] as String;
      final seconds = (data['expires_in'] as int).clamp(0, 120);
      if (id.isEmpty || seconds == 0) return;
      if (!_foreground) {
        if (_notified != id) {
          _clearNotification();
          _notified = id;
          _notificationTimer = Timer(
            Duration(seconds: seconds),
            _clearNotification,
          );
          await _platform.postMessageNotification(
            _notice,
            l.factorPhoneTitle,
            l.factorPhoneAwaiting,
            l.messageCenter,
          );
        }
        return;
      }
      _clearNotification();
      _showing = true;
      final outcome = await showMiuixModalDialog<String>(
        context: context,
        title: l.factorPhoneRequest,
        summary: l.factorPhoneEnter,
        barrierDismissible: false,
        contentBuilder: (_) => _ApprovalPrompt(
          data: data,
          seconds: seconds,
          active: () =>
              _current(session) && _identity().deviceId == identity.deviceId,
          reply: (code) => _account.answerApproval(identity, id, code),
        ),
      );
      if (_current(session) && context.mounted && outcome != null) {
        showMiuixToast(context, outcome);
      }
    } catch (_) {
      if (manual && _current(session) && context.mounted) {
        showMiuixToast(context, context.l10n.factorFailed);
      }
    } finally {
      _showing = false;
      _fetching = false;
      if (_retry) {
        _retry = false;
        unawaited(check());
      }
    }
  }
}

class _ApprovalPrompt extends StatefulWidget {
  const _ApprovalPrompt({
    required this.data,
    required this.seconds,
    required this.active,
    required this.reply,
  });
  final Map<String, dynamic> data;
  final int seconds;
  final bool Function() active;
  final Future<bool> Function(String? code) reply;

  @override
  State<_ApprovalPrompt> createState() => _ApprovalPromptState();
}

class _ApprovalPromptState extends State<_ApprovalPrompt> {
  final _code = TextEditingController();
  late final DateTime _end;
  late final Timer _tick;
  late int _remaining;
  bool _sending = false;
  bool _closed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _remaining = widget.seconds;
    _end = DateTime.now().add(Duration(seconds: _remaining));
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _closed) return;
      if (!widget.active()) return _close(null);
      final remaining = (_end.difference(DateTime.now()).inMilliseconds / 1000)
          .ceil();
      if (remaining <= 0) return _close(context.l10n.factorPhoneExpired);
      setState(() => _remaining = remaining);
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    _code.dispose();
    super.dispose();
  }

  void _close(String? result) {
    if (!mounted || _closed) return;
    _closed = true;
    _tick.cancel();
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.pop(context, result);
    } else {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<void> _reply(bool approve) async {
    if (_closed ||
        _sending ||
        !widget.active() ||
        !_end.isAfter(DateTime.now()) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    if (approve && !RegExp(r'^\d{6}$').hasMatch(_code.text)) return;
    final l = context.l10n;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final result = await widget.reply(approve ? _code.text : null);
      if (mounted) _close(result ? l.factorPhoneApproved : l.factorPhoneDenied);
    } catch (e) {
      if (mounted && !_closed) {
        _code.clear();
        setState(() {
          _sending = false;
          _error = e is FormatException ? e.message : l.factorFailed;
        });
      }
    }
  }

  String _field(String key) => (widget.data[key] ?? '')
      .toString()
      .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '')
      .trim();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final method = switch (_field('method')) {
      'login' || 'password' => l.factorPassword,
      'recovery_login' => l.recoveryEmail,
      'passkey' => l.hardwareKeyTitle,
      'key' || 'login_key' => l.loginKey,
      'oauth_google' || 'google' => l.googleAccount,
      'oauth_apple' || 'apple' => l.appleAccount,
      'oauth_microsoft' || 'microsoft' => l.microsoftAccount,
      'oauth_github' || 'github' => l.githubAccount,
      _ => l.factorPhoneOther,
    };
    final valid = RegExp(r'^\d{6}$').hasMatch(_code.text);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        MiuixText(
          [
            l.factorPhoneDevice,
            _field('device_name'),
            _field('os_version'),
          ].where((s) => s.isNotEmpty).join(' - '),
        ),
        MiuixText([l.factorPhoneMethod, method].join(' - ')),
        if (_field('ip_hint').isNotEmpty)
          MiuixText([l.factorPhoneAddress, _field('ip_hint')].join(' - ')),
        MiuixText(
          '${l.factorPhoneSeconds}  ${_remaining ~/ 60}:${(_remaining % 60).toString().padLeft(2, '0')}',
        ),
        OsmiumTextField(
          controller: _code,
          enabled: !_sending,
          keyboardType: TextInputType.number,
          label: l.factorPhoneCode,
          onChanged: (_) => setState(() => _error = null),
        ),
        if (_error != null)
          MiuixText(_error!, color: MiuixTheme.of(context).colors.error),
        Row(
          spacing: 10,
          children: [
            Expanded(
              child: MiuixTextButton(
                l.factorPhoneReject,
                enabled: !_sending,
                onPressed: () => _reply(false),
              ),
            ),
            Expanded(
              child: MiuixTextButton(
                l.factorPhoneApprove,
                enabled: valid && !_sending,
                onPressed: () => _reply(true),
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

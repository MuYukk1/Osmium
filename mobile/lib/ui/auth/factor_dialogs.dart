import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/ui/auth/phone_approvals.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';

Future<int?> pickHardwareKey(BuildContext context, List<String> choices) =>
    showMiuixModalDialog<int>(
      context: context,
      title: context.l10n.hardwareKeyPick,
      contentBuilder: (dialog) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          for (int i = 0; i < choices.length; i++)
            MiuixTextButton(
              choices[i],
              onPressed: () => Navigator.pop(dialog, i),
            ),
          MiuixTextButton(
            context.l10n.actionCancel,
            onPressed: () => Navigator.pop(dialog),
          ),
        ],
      ),
    );

Future<bool> addHardwareKey(
  BuildContext context,
  AccountService service,
  String name,
) async {
  final strings = context.l10n;
  final user = service.session;
  if (user == null || !user.hasPassword) {
    await showMiuixAlertDialog(
      context: context,
      title: strings.hardwareKeyTitle,
      message: strings.factorPasswordNeeded,
    );
    return false;
  }
  final status = await service.phoneStatus();
  if (!context.mounted || service.session?.userId != user.userId) return false;
  final fields =
      await showMiuixModalDialog<({String name, String password, String code})>(
        context: context,
        title: strings.hardwareKeyCreate,
        summary: strings.hardwareKeyCreateHelp,
        contentBuilder: (_) =>
            _KeyFields(name: name, totp: status['two_fa_enabled'] == true),
      );
  if (fields == null ||
      !context.mounted ||
      service.session?.userId != user.userId) {
    return false;
  }
  await service.registerHardwareKey(
    name: fields.name,
    password: fields.password,
    code: fields.code,
  );
  if (!context.mounted || service.session?.userId != user.userId) return false;
  await showMiuixAlertDialog(
    context: context,
    title: strings.hardwareKeyTitle,
    message: strings.hardwareKeyAdded,
  );
  return true;
}

enum _ApprovalAction { pair, check, disable }

Future<void> manageApprovalPhone(
  BuildContext context,
  AccountService service,
  DeviceIdentity identity,
  PhoneApprovals inbox,
) async {
  final user = service.session;
  if (user == null || user.locked) return;
  final l = context.l10n;
  bool current() =>
      service.isLoggedIn &&
      service.session?.userId == user.userId &&
      service.session?.locked == false &&
      service.supportsDeviceKeys;
  final status = await service.phoneStatus();
  if (!context.mounted || !current()) return;
  if (status['two_fa_enabled'] != true) {
    if (!user.hasPassword) {
      await showMiuixAlertDialog(
        context: context,
        title: l.factorPhoneTitle,
        message: l.factorPasswordNeeded,
      );
      return;
    }
    final password = await showMiuixInputDialog(
      context: context,
      title: l.factorTotpSetup,
      summary: l.factorPhoneNeedsTotp,
      initialValue: '',
      hintText: l.factorPassword,
      obscureText: true,
      validator: (value) => value.isEmpty ? l.factorPassword : null,
    );
    if (!context.mounted ||
        !current() ||
        password == null ||
        password.isEmpty) {
      return;
    }
    final setup = await service.startPhoneAuthenticator(password);
    if (!context.mounted || !current()) return;
    final token = setup['setup_token'];
    final secret = setup['secret'];
    if (token is! String ||
        token.isEmpty ||
        secret is! String ||
        secret.isEmpty) {
      throw FormatException(l.factorFailed);
    }
    final code = await showMiuixModalDialog<String>(
      context: context,
      title: l.factorTotpSetup,
      summary: l.factorTotpHelp,
      contentBuilder: (_) => _SetupAuthenticator(secret: secret),
    );
    if (!context.mounted || !current() || code == null) return;
    await service.finishPhoneAuthenticator(token, code);
    if (!current()) return;
    await service.fetchAccountStatus();
    if (context.mounted && current()) {
      await showMiuixAlertDialog(
        context: context,
        title: l.factorTotpSetup,
        message: l.factorTotpReady,
      );
    }
    return;
  }

  final mine = status['this_device'] == true;
  final configured = status['configured'] == true;
  inbox.setPaired(mine);
  final pair = configured ? l.factorPhoneReplace : l.factorPhonePair;
  final action = await showMiuixModalDialog<_ApprovalAction>(
    context: context,
    title: l.factorPhoneTitle,
    summary: mine
        ? l.factorPhonePaired
        : configured
        ? l.factorPhonePairedElsewhere
        : l.factorPhoneNotPaired,
    contentBuilder: (dialog) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        MiuixTextButton(
          mine ? l.factorPhoneCheck : pair,
          colors: MiuixButtonDefaults.buttonColorsPrimary(dialog),
          onPressed: () => Navigator.pop(
            dialog,
            mine ? _ApprovalAction.check : _ApprovalAction.pair,
          ),
        ),
        if (configured)
          MiuixTextButton(
            l.factorPhoneDisable,
            onPressed: () => Navigator.pop(dialog, _ApprovalAction.disable),
          ),
        MiuixTextButton(l.actionCancel, onPressed: () => Navigator.pop(dialog)),
      ],
    ),
  );
  if (!context.mounted || !current() || action == null) return;
  if (action == _ApprovalAction.check) {
    await inbox.check(manual: true);
    return;
  }

  final enable = action == _ApprovalAction.pair;
  final code = await showMiuixInputDialog(
    context: context,
    title: enable ? pair : l.factorPhoneDisable,
    summary: l.factorOtp,
    hintText: l.str6DigitAuthenticatorCode,
    initialValue: '',
    keyboardType: TextInputType.number,
    validator: (value) => RegExp(r'^\d{6}$').hasMatch(value)
        ? null
        : l.enterThe6DigitAuthenticatorCode,
  );
  if (!context.mounted || !current() || code == null) return;
  final outcome = enable
      ? await service.enablePhone(identity, code)
      : await service.disablePhone(code);
  if (!current()) return;
  final paired = outcome['this_device'] == true;
  inbox.setPaired(paired);
  if (paired != enable) throw FormatException(l.factorFailed);
  if (context.mounted) {
    await showMiuixAlertDialog(
      context: context,
      title: l.factorPhoneTitle,
      message: paired ? l.factorPhonePaired : l.factorPhoneDisabled,
    );
  }
}

class _SetupAuthenticator extends StatefulWidget {
  const _SetupAuthenticator({required this.secret});
  final String secret;

  @override
  State<_SetupAuthenticator> createState() => _SetupAuthenticatorState();
}

class _SetupAuthenticatorState extends State<_SetupAuthenticator> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final valid = RegExp(r'^\d{6}$').hasMatch(_code.text);
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        SelectableText(widget.secret, textAlign: TextAlign.center),
        OsmiumTextField(
          controller: _code,
          label: l.factorOtp,
          keyboardType: TextInputType.number,
          onChanged: (_) => setState(() {}),
        ),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: MiuixTextButton(
                l.actionCancel,
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Expanded(
              child: MiuixTextButton(
                l.factorPhoneConfirm,
                enabled: valid,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                onPressed: () {
                  if (valid) Navigator.pop(context, _code.text);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _KeyFields extends StatefulWidget {
  const _KeyFields({required this.name, required this.totp});
  final String name;
  final bool totp;

  @override
  State<_KeyFields> createState() => _KeyFieldsState();
}

class _KeyFieldsState extends State<_KeyFields> {
  late final _name = TextEditingController(
    text: widget.name.length <= 40 ? widget.name : 'Osmium',
  );
  final _password = TextEditingController();
  final _code = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final valid =
        _name.text.trim().isNotEmpty &&
        _name.text.trim().length <= 40 &&
        _password.text.isNotEmpty &&
        (!widget.totp || RegExp(r'^\d{6}$').hasMatch(_code.text));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        OsmiumTextField(
          controller: _name,
          label: l.hardwareKeyLabel,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
        ),
        if (_name.text.trim().length > 40) MiuixText(l.hardwareKeyNameLimit),
        OsmiumTextField(
          controller: _password,
          label: l.factorPassword,
          obscureText: true,
          textInputAction: widget.totp
              ? TextInputAction.next
              : TextInputAction.done,
          onChanged: (_) => setState(() {}),
        ),
        if (widget.totp)
          OsmiumTextField(
            controller: _code,
            label: l.factorOtp,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
          ),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: MiuixTextButton(
                l.actionCancel,
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Expanded(
              child: MiuixTextButton(
                l.factorPhoneConfirm,
                enabled: valid,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                onPressed: () {
                  if (valid) {
                    Navigator.pop(context, (
                      name: _name.text.trim(),
                      password: _password.text,
                      code: _code.text,
                    ));
                  }
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

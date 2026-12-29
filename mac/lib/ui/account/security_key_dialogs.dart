import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_network/hardware_keys.dart';

import '../../core/models/device_identity.dart';
import '../../core/strings.dart';
import '../../services/account/account_service.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';

Future<String?> securityKeyPin(BuildContext context) async {
  if (!Platform.isLinux) return '';
  return showOsmiumTextInput(
    context,
    title: appStrings.hardwareKeyLinuxPin,
    helperText: appStrings.hardwareKeyLinuxHint,
    trim: false,
    obscure: true,
    maxLength: 63,
  );
}

Future<int?> chooseSecurityKey(BuildContext context, List<String> labels) =>
    showMacosSheet<int>(
      context: context,
      builder: (ctx) => OsmiumSheet(
        title: appStrings.hardwareKeyPick,
        actions: [
          OsmiumButton(
            controlSize: ControlSize.regular,
            secondary: true,
            onPressed: () => Navigator.pop(ctx),
            child: OsmiumText(appStrings.hardwareKeyCancel),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int i = 0; i < labels.length; i++)
              OsmiumButton(
                controlSize: ControlSize.regular,
                onPressed: () => Navigator.pop(ctx, i),
                child: OsmiumText(
                  labels[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ),
    );

Future<String?> _authenticator(BuildContext context, String title) =>
    showOsmiumTextInput(
      context,
      title: title,
      placeholder: appStrings.factorOtp,
      maxLength: 6,
      validate: (value) => RegExp(r'^\d{6}$').hasMatch(value)
          ? null
          : appStrings.pleaseEnterThe6DigitAuthenticatorCode,
    );

Future<void> createDesktopKey(
  BuildContext context,
  AccountService service,
  DeviceIdentity identity,
) async {
  final owner = service.session;
  if (owner == null || !owner.hasPassword) {
    throw FormatException(appStrings.linkEmailAndPasswordHint);
  }
  bool active() =>
      service.session?.userId == owner.userId &&
      service.isLoggedIn &&
      service.session?.locked == false &&
      service.supportsDeviceKeys;
  final status = await service.phoneStatus();
  if (!context.mounted || !active()) return;
  final label = await showOsmiumTextInput(
    context,
    title: appStrings.hardwareKeyCreate,
    initial: identity.deviceName.length <= 40 ? identity.deviceName : 'Osmium',
    placeholder: appStrings.hardwareKeyLabel,
    helperText: Platform.isLinux
        ? appStrings.hardwareKeyLinuxHint
        : appStrings.hardwareKeyCreateHelp,
    maxLength: 40,
    validate: (value) => value.isEmpty || value.length > 40
        ? appStrings.hardwareKeyNameLimit
        : null,
  );
  if (!context.mounted || !active() || label == null) return;
  final password = await showOsmiumTextInput(
    context,
    title: appStrings.factorPassword,
    trim: false,
    obscure: true,
  );
  if (!context.mounted || !active() || password == null || password.isEmpty) {
    return;
  }
  final otp = status['two_fa_enabled'] == true
      ? await _authenticator(context, appStrings.hardwareKeyCreate)
      : '';
  if (!context.mounted || !active() || otp == null) return;
  final pin = await securityKeyPin(context);
  if (!context.mounted || !active() || pin == null) return;
  try {
    await service.registerHardwareKey(
      name: label,
      password: password,
      code: otp,
      pin: pin,
    );
  } on HardwareKeyCancelled {
    return;
  } on FormatException catch (e) {
    if (e.message.isNotEmpty) rethrow;
    throw FormatException(appStrings.hardwareKeyFailed);
  } catch (_) {
    throw FormatException(
      Platform.isLinux
          ? appStrings.hardwareKeyLinuxFailed
          : appStrings.hardwareKeyFailed,
    );
  }
  if (context.mounted && active()) {
    OsmiumToast.show(context, appStrings.hardwareKeyAdded);
  }
}

Future<void> manageDesktopPhone(
  BuildContext context,
  AccountService service,
) async {
  final owner = service.session?.userId;
  bool active() =>
      owner != null && service.session?.userId == owner && service.isLoggedIn;
  final status = await service.phoneStatus();
  if (!context.mounted || !active()) return;
  if (status['configured'] != true) {
    OsmiumToast.show(context, appStrings.factorPhoneSetupOnMobile);
    return;
  }
  final code = await _authenticator(context, appStrings.factorPhoneDisable);
  if (!context.mounted || !active() || code == null) return;
  await service.disablePhone(code);
  if (context.mounted && active()) {
    OsmiumToast.show(context, appStrings.factorPhoneDisabled);
  }
}

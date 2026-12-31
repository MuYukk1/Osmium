import 'dart:async';
import 'dart:io';

import 'package:osmium_network/account_vault.dart';
import 'package:osmium_network/apple_authorization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:osmium_message_center/osmium_message_center.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/strings.dart';
import '../theme/osmium_typography.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../services/account/account_service.dart';
import '../../state/app_controller.dart';
import '../session/captcha_webview_page.dart';
import '../shell/shell_scope.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';
import 'account_widgets.dart';
import 'auth/account_auth_view.dart';
import 'avatar_crop_sheet.dart';
import 'security_key_dialogs.dart';
import 'touch_layout_manager_sheet.dart';

String get _pageTitle => appStrings.accountSecurity;

/// Mirrors the Windows AccountPage: top tabs, then profile / bindings /
/// security cards, the device list, and the two 30-day history lists.
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  static List<String> get _tabs => [
    appStrings.profileSecurity,
    appStrings.loggedInDevices,
    appStrings.loginHistoryPastYear,
    appStrings.remoteHistoryPastYear,
  ];

  int _tab = 0;
  Future<AccountApiResult<Map<String, dynamic>>>? _loginHistory;
  Future<AccountApiResult<Map<String, dynamic>>>? _remoteHistory;
  final _historyPages = <bool, List<String?>>{
    false: [null],
    true: [null],
  };
  List<AccountDeviceDto>? _devicePage;
  int _deviceOffset = 0;
  int? _deviceNextOffset;
  int? _deviceTotal;
  int _deviceMaximum = 1000;
  bool _loadingDevicePage = false;
  String? _visibleAccountId;
  Future<List<SavedAccount>>? _savedAccounts;
  bool _busy = false;
  final _name = TextEditingController();

  @override
  void initState() {
    super.initState();
    _name.text = ref.read(appControllerProvider).account?.username ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _select(int tab) {
    setState(() => _tab = tab);
    if (tab == 1) unawaited(_loadDevicePage());
    if (tab >= 2) _loadHistory(remote: tab == 3);
  }

  void _loadHistory({required bool remote, int direction = 0, String? next}) {
    final cursors = _historyPages[remote]!;
    if ((direction < 0 && cursors.length < 2) ||
        (direction > 0 && next == null)) {
      return;
    }
    final cursor = direction > 0
        ? next
        : direction < 0
        ? cursors[cursors.length - 2]
        : null;
    late final Future<AccountApiResult<Map<String, dynamic>>> future;
    future = ref
        .read(accountServiceProvider)
        .fetchAccountHistory(remote: remote, cursor: cursor)
        .then((result) {
          if (result.ok &&
              identical(remote ? _remoteHistory : _loginHistory, future)) {
            if (direction > 0) {
              cursors.add(cursor);
            } else if (direction < 0) {
              cursors.removeLast();
            } else {
              cursors
                ..clear()
                ..add(null);
            }
          }
          return result;
        });
    setState(() {
      if (remote) {
        _remoteHistory = future;
      } else {
        _loginHistory = future;
      }
    });
  }

  Future<void> _loadDevicePage([int offset = 0]) async {
    if (_loadingDevicePage) return;
    final service = ref.read(accountServiceProvider);
    final userId = service.session?.userId;
    setState(() => _loadingDevicePage = true);
    try {
      final result = await service.fetchDevicesPage(offset);
      if (!mounted || userId != service.session?.userId) return;
      final data = result.data;
      final devices = data?['devices'];
      if (!result.ok || data == null || devices is! List) return;
      setState(() {
        _devicePage = devices
            .whereType<Map<String, dynamic>>()
            .take(100)
            .map(AccountDeviceDto.fromJson)
            .toList();
        _deviceOffset = offset;
        _deviceNextOffset = data['next_offset'] as int?;
        _deviceTotal = data['total_devices'] as int?;
        _deviceMaximum = data['max_devices'] as int? ?? 1000;
      });
    } finally {
      if (mounted) setState(() => _loadingDevicePage = false);
    }
  }

  Widget _button(
    String label,
    VoidCallback? action, {
    bool primary = false,
    bool danger = false,
  }) => OsmiumButton(
    controlSize: accountControlSize,
    secondary: !primary,
    onPressed: _busy ? null : action,
    child: danger ? dangerLabel(label) : OsmiumText(label),
  );

  Future<void> _run(Future<void> Function() action) async {
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) OsmiumToast.show(context, e.message);
    } catch (_) {
      if (mounted) OsmiumToast.show(context, appStrings.actionFailedTryAgain);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _verify(
    AppController app,
    AccountApiResult<dynamic> result,
  ) async {
    if (!mounted) return false;
    if (result.needsCaptcha) {
      final verified = await Navigator.of(context).push<Map<String, dynamic>>(
        CupertinoPageRoute(
          builder: (_) => CaptchaWebViewPage(
            challenge: result.challenge!,
            accountService: app.accountService,
          ),
        ),
      );
      return verified != null && mounted;
    }
    if (!result.ok) {
      throw FormatException(
        result.httpStatusCode == 0
            ? appStrings.accountServiceUnavailable
            : result.message.isEmpty
            ? appStrings.operationFailed
            : result.message,
      );
    }
    return true;
  }

  Future<void> _changeAvatar(AppController app) => _run(() async {
    final bridge = ref.read(platformBridgeProvider);
    final picked = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = picked?.files.single.path;
    if (path == null || !mounted) return;
    final file = File(path);
    if (await file.length() > 20 * 1024 * 1024) {
      throw FormatException(appStrings.imagesMustBe20MbOrSmaller);
    }
    final rawBytes = await file.readAsBytes();
    if (!mounted) return;
    final croppedBytes = await showAvatarCropSheet(
      context,
      imageBytes: rawBytes,
    );
    if (croppedBytes == null || !mounted) return;
    final avatar = await bridge.compressAvatar(croppedBytes);
    if (!mounted) return;
    if (avatar == null) throw FormatException(appStrings.couldNotReadImage);
    await _verify(app, await app.updateAccountProfile(avatarData: avatar));
  });

  Future<void> _twoFa(AppController app, AccountSessionData account) =>
      _run(() async {
        final password = await showOsmiumTextInput(
          context,
          title: appStrings.confirmPasswordLabel,
          obscure: true,
          trim: false,
        );
        if (password == null || password.isEmpty || !mounted) return;
        final service = app.accountService;
        if (account.twoFaEnabled) {
          if (!await showOsmiumConfirm(
                context,
                title: appStrings.turnOffTwoStepVerification,
                destructive: true,
              ) ||
              !mounted) {
            return;
          }
          if (await _verify(app, await service.removeTwoFa(password))) {
            await app.refreshAccountProfile();
          }
          return;
        }
        final result = await service.startTwoFaSetup(password);
        if (!await _verify(app, result) || !mounted) return;
        final data = result.data;
        final token = data?['setup_token'];
        final secret = data?['secret'];
        final uri = data?['otpauth_uri'];
        if (token is! String || secret is! String || uri is! String) {
          throw FormatException(appStrings.couldNotGetTheTwoStepVerificationKey);
        }
        await showMacosSheet<void>(
          context: context,
          builder: (ctx) => OsmiumSheet(
            title: appStrings.setUpTwoStepVerification,
            width: 400,
            actions: [
              OsmiumButton(
                controlSize: ControlSize.large,
                onPressed: () => Navigator.of(ctx).pop(),
                child: OsmiumText(appStrings.actionContinue),
              ),
            ],
            child: Column(
              spacing: 12,
              children: [
                ColoredBox(
                  color: const Color(0xFFFFFFFF),
                  child: QrImageView(data: uri, size: 200),
                ),
                OsmiumButton(
                  controlSize: ControlSize.regular,
                  secondary: true,
                  child: OsmiumText(appStrings.copySetupKey),
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: secret)),
                ),
              ],
            ),
          ),
        );
        if (!mounted) return;
        final code = await showOsmiumTextInput(
          context,
          title: appStrings.enterTheCodeFromYourAuthenticator,
          maxLength: 6,
        );
        if (code != null &&
            code.isNotEmpty &&
            mounted &&
            await _verify(app, await service.finishTwoFaSetup(token, code))) {
          await app.refreshAccountProfile();
        }
      });

  Future<void> _email(
    AppController app,
    AccountSessionData account, {
    bool recovery = false,
  }) => _run(() async {
    final address = await showOsmiumTextInput(
      context,
      title: recovery ? appStrings.setRecoveryEmail : appStrings.setEmail,
      placeholder: appStrings.email,
    );
    if (!mounted || address == null) return;
    if (!address.contains('@')) throw FormatException(appStrings.enterAValidEmailAddress);
    String? password;
    if (account.hasPassword) {
      password = await showOsmiumTextInput(
        context,
        title: appStrings.confirmPasswordLabel,
        obscure: true,
        trim: false,
      );
      if (!mounted || password == null || password.isEmpty) return;
    }
    final sent = recovery
        ? await app.startBindRecoveryEmailSendCode(
            password: password ?? '',
            currentEmail: account.email,
            recoveryEmail: address,
          )
        : await app.startChangeEmailSendCode(
            password: password,
            currentEmail: account.email,
            newEmail: address,
          );
    if (!await _verify(app, sent) || !mounted) return;
    final code = await showOsmiumTextInput(
      context,
      title: appStrings.emailVerificationCode,
      helperText: context.l10n.emailCodeSpamHint,
      placeholder: address,
    );
    if (!mounted || code == null || code.isEmpty) return;
    final result = recovery
        ? await app.confirmBindRecoveryEmail(
            password: password ?? '',
            recoveryEmail: address,
            code: code,
          )
        : await app.confirmChangeEmail(
            password: password,
            newEmail: address,
            code: code,
          );
    if (await _verify(app, result)) await app.refreshAccountProfile();
  });

  Future<void> _removeRecovery(AppController app, AccountSessionData account) =>
      _run(() async {
        if (!await showOsmiumConfirm(
              context,
              title: appStrings.removeRecoveryEmail,
              destructive: true,
            ) ||
            !mounted) {
          return;
        }
        final password = await showOsmiumTextInput(
          context,
          title: appStrings.confirmPasswordLabel,
          obscure: true,
          trim: false,
        );
        if (!mounted || password == null || password.isEmpty) return;
        final sent = await app.startRemoveRecoveryEmailSendCode(
          password: password,
          confirmEmail: account.recoveryEmail,
        );
        if (!await _verify(app, sent) || !mounted) return;
        final code = await showOsmiumTextInput(
          context,
          title: appStrings.recoveryEmailCode,
          helperText: context.l10n.emailCodeSpamHint,
        );
        if (mounted && code != null && code.isNotEmpty) {
          await _verify(
            app,
            await app.confirmRemoveRecoveryEmail(
              password: password,
              code: code,
            ),
          );
        }
      });

  Future<void> _lock(AppController app, AccountSessionData account) =>
      _run(() async {
        final unlock = account.locked;
        final action = unlock ? appStrings.unlock : appStrings.lock;
        if (!await showOsmiumConfirm(
              context,
              title: appStrings.accountActionPrompt(action),
              confirmLabel: action,
              destructive: !unlock,
            ) ||
            !mounted) {
          return;
        }
        final service = app.accountService;
        if (!await _verify(
              app,
              await service.sendAccountLockCode(account.email, unlock: unlock),
            ) ||
            !mounted) {
          return;
        }
        final code = await showOsmiumTextInput(
          context,
          title: appStrings.emailVerificationCode,
          helperText: context.l10n.emailCodeSpamHint,
          placeholder: account.email,
        );
        if (mounted &&
            code != null &&
            code.isNotEmpty &&
            await _verify(
              app,
              await service.confirmAccountLock(code, unlock: unlock),
            )) {
          await app.refreshAccountProfile();
        }
      });

  Future<void> _blacklist(AppController app) => _run(() async {
    while (mounted) {
      final service = app.accountService;
      final result = await service.fetchBlacklist();
      if (!await _verify(app, result) || !mounted) return;
      final raw = result.data?['items'];
      final items = raw is List
          ? raw.whereType<Map<String, dynamic>>()
          : const <Map<String, dynamic>>[];
      final id = await showMacosSheet<String>(
        context: context,
        builder: (ctx) => OsmiumSheet(
          title: appStrings.blocklist,
          actions: [
            OsmiumButton(
              controlSize: ControlSize.regular,
              onPressed: () => Navigator.of(ctx).pop(),
              child: OsmiumText(appStrings.off),
            ),
          ],
          child: Column(
            children: [
              if (items.isEmpty) OsmiumText(appStrings.blocklistIsEmpty),
              for (final item in items)
                SettingsRow(
                  title:
                      '${item['blocked_username'] ?? item['blocked_user_id'] ?? '—'}',
                  trailing: OsmiumButton(
                    controlSize: ControlSize.regular,
                    secondary: true,
                    onPressed: item['blocked_user_id'] is String
                        ? () => Navigator.of(ctx).pop(item['blocked_user_id'])
                        : null,
                    child: OsmiumText(appStrings.actionRemove),
                  ),
                ),
            ],
          ),
        ),
      );
      if (id == null || id.isEmpty || !mounted) return;
      if (await showOsmiumConfirm(context, title: appStrings.removeFromBlocklist) && mounted) {
        await _verify(app, await service.removeBlacklistUser(id));
      }
    }
  });

  Future<void> _manageBinding(
    AppController app,
    String provider,
    String label,
    bool bound,
  ) => _run(() async {
    if (bound) {
      if (await showOsmiumConfirm(context, title: appStrings.unlinkAccountPrompt(label)) &&
          mounted) {
        await _verify(app, await app.unbindOAuthProvider(provider));
      }
      return;
    }
    final bridge = ref.read(platformBridgeProvider);
    final started = await app.startOAuthBind(provider);
    if (!await _verify(app, started) || !mounted) return;
    final data = started.data;
    if (data == null) throw FormatException(appStrings.couldNotStartLinking);
    final service = app.accountService;
    var completed = false;
    try {
      if (data.usesNativeApple) {
        final result = await service.authorizeNativeApple(
          data,
          stillActive: () => mounted && service.isLoggedIn,
        );
        if (!mounted || result == AppleAuthorizationResult.cancelled) return;
        if (result != AppleAuthorizationResult.submitted) {
          throw FormatException(appStrings.linkingIncomplete);
        }
      } else if (!await bridge.openExternalUrl(data.authorizeUrl)) {
        throw FormatException(appStrings.couldNotOpenBrowser);
      }
      final deadline = DateTime.now().add(
        Duration(seconds: data.expiresIn.clamp(15, 600)),
      );
      while (mounted && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(
          Duration(milliseconds: data.pollIntervalMs.clamp(1000, 5000)),
        );
        if (!mounted) return;
        final result = await service.pollOAuthStatus(
          pollUrl: data.pollUrl,
          pollSecret: data.pollSecret,
        );
        if (!mounted) return;
        if (result.ok && result.data?.state == 'completed') {
          completed = true;
          await app.refreshOAuthBindings();
          return;
        }
        if (result.isPending ||
            result.httpStatusCode == 0 ||
            result.data?.state == 'pending') {
          continue;
        }
        throw FormatException(
          result.message.isEmpty ? appStrings.linkingIncomplete : result.message,
        );
      }
      if (mounted) throw FormatException(appStrings.authorizationExpired);
    } finally {
      if (!completed) {
        unawaited(
          service.cancelOAuthLogin(
            state: data.state,
            pollSecret: data.pollSecret,
          ),
        );
      }
    }
  });

  Future<void> _setPassword(AppController app, AccountSessionData account) =>
      _run(() async {
        if (!await _verify(
              app,
              await app.startSetPasswordSendCode(confirmEmail: account.email),
            ) ||
            !mounted) {
          return;
        }
        final code = await showOsmiumTextInput(
          context,
          title: appStrings.emailVerificationCode,
          helperText: context.l10n.emailCodeSpamHint,
        );
        if (code == null || code.isEmpty || !mounted) return;
        final password = await showOsmiumTextInput(
          context,
          title: appStrings.setPassword,
          obscure: true,
          trim: false,
        );
        if (password == null || password.isEmpty || !mounted) return;
        final confirm = await showOsmiumTextInput(
          context,
          title: appStrings.confirmPassword,
          obscure: true,
          trim: false,
        );
        if (confirm == null || !mounted) return;
        if (password != confirm) throw FormatException(appStrings.passwordsDoNotMatch);
        if (await _verify(
          app,
          await app.confirmSetPassword(code: code, newPassword: password),
        )) {
          await app.refreshAccountProfile();
        }
      });

  Future<void> _keys(
    AppController app,
    AccountSessionData account,
  ) => _run(() async {
    final service = app.accountService;
    while (mounted) {
      final result = await service.fetchLoginKeys();
      if (!await _verify(app, result) || !mounted) return;
      LoginKeyItemDto? editing;
      final action = await showMacosSheet<String>(
        context: context,
        builder: (ctx) => OsmiumSheet(
          title: appStrings.loginKey,
          actions: [
            OsmiumButton(
              controlSize: ControlSize.regular,
              secondary: true,
              onPressed: () => Navigator.of(ctx).pop(),
              child: OsmiumText(appStrings.off),
            ),
            OsmiumButton(
              controlSize: ControlSize.regular,
              onPressed: account.hasEmail
                  ? () => Navigator.of(ctx).pop('')
                  : null,
              child: OsmiumText(appStrings.create),
            ),
          ],
          child: Column(
            children: [
              if (result.data?.keys.isEmpty != false) OsmiumText(appStrings.noLoginKeys),
              for (final key in result.data?.keys ?? const <LoginKeyItemDto>[])
                SettingsRow(
                  title: key.name,
                  caption: key.keyPrefix,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (key.keyPrefix == 'Passkey' && service.supportsDeviceKeys) ...[
                        OsmiumButton(
                          controlSize: ControlSize.regular,
                          secondary: true,
                          onPressed: () {
                            editing = key;
                            Navigator.of(ctx).pop(key.id);
                          },
                          child: OsmiumText(appStrings.rename),
                        ),
                        const SizedBox(width: 8),
                      ],
                      OsmiumButton(
                        controlSize: ControlSize.regular,
                        secondary: true,
                        onPressed: () => Navigator.of(ctx).pop(key.id),
                        child: OsmiumText(appStrings.revoke),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
      if (action == null || !mounted || service.session?.userId != account.userId) return;
      final item = editing;
      if (item != null) {
        final nextName = await showOsmiumTextInput(
          context,
          title: appStrings.rename,
          initial: item.name,
          placeholder: appStrings.hardwareKeyLabel,
          maxLength: 40,
          validate: (value) => value.trim().isEmpty || value.trim().length > 40
              ? appStrings.hardwareKeyNameLimit
              : null,
        );
        if (!mounted || service.session?.userId != account.userId) return;
        if (nextName != null && nextName.trim() != item.name) {
          await service.renameHardwareKey(item.id, nextName);
        }
        continue;
      }
      if (action.isNotEmpty) {
        if (await showOsmiumConfirm(
          context,
          title: appStrings.revokeLoginKey,
          destructive: true,
        )) {
          await _verify(app, await service.deleteLoginKey(action));
        }
        continue;
      }
      final name = await showOsmiumTextInput(
        context,
        title: appStrings.newLoginKey,
        placeholder: appStrings.name,
      );
      if (name == null || !mounted) continue;
      if (!await _verify(
            app,
            await service.startCreateLoginKeySendCode(
              confirmEmail: account.email,
            ),
          ) ||
          !mounted) {
        continue;
      }
      final code = await showOsmiumTextInput(
        context,
        title: appStrings.emailVerificationCode,
        helperText: context.l10n.emailCodeSpamHint,
      );
      if (code == null || code.isEmpty || !mounted) continue;
      final key = await service.createLoginKey(code: code, name: name);
      if (!await _verify(app, key) || !mounted || key.data == null) continue;
      await showMacosSheet<void>(
        context: context,
        builder: (ctx) => OsmiumSheet(
          title: appStrings.saveLoginKey,
          actions: [
            OsmiumButton(
              controlSize: ControlSize.regular,
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: key.data!.loginKey),
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: OsmiumText(appStrings.copyClose),
            ),
          ],
          child: OsmiumText(key.data!.loginKey),
        ),
      );
    }
  });

  Future<void> _saveName(AppController app) => _run(() async {
    final name = _name.text.trim();
    if (name.isEmpty) throw FormatException(appStrings.pleaseEnterAValidUsername);
    if (await _verify(app, await app.updateAccountProfile(username: name)) &&
        mounted) {
      OsmiumToast.show(context, appStrings.profileUpdated);
    }
  });

  Future<void> _power(
    AppController app,
    AccountDeviceDto device,
    String action,
    String label,
  ) => _run(() async {
    if (action != 'wake' &&
        !await showOsmiumConfirm(
          context,
          title: context.l10n.confirmTargetAction(label, device.displayName),
          confirmLabel: label,
          destructive: true,
        )) {
      return;
    }
    final res = await app.executeRemotePowerAction(device, action);
    if (mounted) {
      OsmiumToast.show(context, res.ok ? appStrings.remoteCommandSent(label) : res.message);
    }
  });

  void _openAccountPicker(AppController app) {
    setState(() => _savedAccounts = app.accountService.accounts.list());
  }

  Future<void> _changeAccount(AppController app, [SavedAccount? account]) =>
      _run(() async {
        final result = await app.changeAccount(
          userId: account?.expired == true ? null : account?.userId,
          allowed: () => mounted && !ShellScope.of(context).sessionOpen,
        );
        if (!mounted) return;
        if (result == AccountChange.done) {
          setState(() => _savedAccounts = null);
          return;
        }
        _openAccountPicker(app);
        OsmiumToast.show(context, switch (result) {
          AccountChange.expired => appStrings.accountPickerExpired,
          AccountChange.busy => appStrings.accountPickerBusy,
          _ => appStrings.accountPickerFailed,
        });
      });

  Future<void> _removeAccount(AppController app, SavedAccount row) =>
      _run(() async {
        if (!await showOsmiumConfirm(
          context,
          title: appStrings.accountPickerRemove,
          message: '${row.displayName}\n${appStrings.accountPickerForget}',
          confirmLabel: appStrings.accountPickerRemove,
          destructive: true,
        ) || !mounted) {
          return;
        }
        if (row.current) {
          if (!app.canChangeAccount || ShellScope.of(context).sessionOpen ||
              app.accountService.session?.userId != row.userId) {
            OsmiumToast.show(context, appStrings.accountPickerBusy);
            return;
          }
          await app.logout();
        } else {
          await app.accountService.accounts.forget(row.userId);
        }
        if (mounted) _openAccountPicker(app);
      });

  Widget _savedAccountRow(AppController app, SavedAccount row) {
    final bytes = decodeAvatarDataUri(row.avatar);
    final fallback = MacosIcon(
      CupertinoIcons.person_crop_circle,
      size: 24,
      color: OsmiumMacTheme.secondaryText(context),
    );
    final email = row.emailHint.isEmpty ? appStrings.accountPickerNoEmail : row.emailHint;
    return AccountRow(
      leading: bytes == null
          ? fallback
          : ClipOval(
              child: Image.memory(
                bytes,
                width: 24,
                height: 24,
                fit: BoxFit.cover,
                cacheWidth: 96,
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
      title: row.displayName,
      caption: row.expired ? '$email - ${appStrings.accountPickerExpired}' : email,
      trailing: AccountTrailing([
        if (row.current)
          OsmiumText(appStrings.accountPickerCurrent)
        else
          _button(appStrings.accountPickerSwitch, () => _changeAccount(app, row)),
        _button(
          appStrings.accountPickerRemove,
          () => _removeAccount(app, row),
          danger: true,
        ),
      ]),
    );
  }

  Widget _accountPicker(AppController app) => OsmiumPage(
    title: appStrings.accountPickerTitle,
    actions: [
      _button(appStrings.back, () => setState(() => _savedAccounts = null)),
      _button(appStrings.accountPickerAdd, () => _changeAccount(app), primary: true),
    ],
    children: [
      FutureBuilder<List<SavedAccount>>(
        future: _savedAccounts,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CupertinoActivityIndicator());
          }
          if (snapshot.hasError || snapshot.data!.isEmpty) {
            return OsmiumCard(
              child: OsmiumText(snapshot.hasError
                  ? appStrings.accountPickerFailed
                  : appStrings.accountPickerEmpty),
            );
          }
          return SettingsGroup(children: [
            for (final row in snapshot.data!) _savedAccountRow(app, row),
          ]);
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final account = app.account;
    final userId = app.isLoggedIn ? account?.userId : null;
    if (_visibleAccountId != userId) {
      _visibleAccountId = userId;
      _name.text = account?.username ?? '';
      _tab = 0;
      _loginHistory = null;
      _remoteHistory = null;
      for (final cursors in _historyPages.values) {
        cursors
          ..clear()
          ..add(null);
      }
      _devicePage = null;
      _deviceOffset = 0;
      _deviceNextOffset = null;
      _deviceTotal = null;
    }
    if (_savedAccounts != null) return _accountPicker(app);
    final accounts = _button(
      context.l10n.accountPickerTitle,
      () => _openAccountPicker(app),
    );
    if (!app.isLoggedIn || account == null) {
      return OsmiumPage(
        title: _pageTitle,
        actions: [accounts],
        children: [AccountAuthView()],
      );
    }
    ref.listen(
      appControllerProvider.select((a) => a.account?.username),
      (_, name) => _name.text = name ?? '',
    );
    return OsmiumPage(
      title: _pageTitle,
      actions: [accounts],
      spacing: 14,
      tabs: OsmiumTabs(labels: _tabs, selected: _tab, onChanged: _select),
      children: [
        switch (_tab) {
          0 => _profile(app, account),
          1 => _devices(app),
          _ => _history(app, remote: _tab == 3),
        },
      ],
    );
  }

  Widget _panel(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: children,
  );

  Widget _avatar(AccountSessionData account) {
    final data = account.avatarData ?? '';
    final bytes = data.length < 96000 ? Uri.tryParse(data)?.data : null;
    final fallback = MacosIcon(
      CupertinoIcons.person_fill,
      size: 18,
      color: OsmiumMacTheme.secondaryText(context),
    );
    final size = account.avatarReview.pending ? 54.0 : kOsmiumControlHeight;
    return AvatarReviewOverlay(
      review: account.avatarReview,
      label: context.l10n.inReview,
      child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: OsmiumMacTheme.divider(context),
        border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: bytes == null
          ? fallback
          : Image.memory(
              bytes.contentAsBytes(),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
      ),
    );
  }

  Widget _profile(AppController app, AccountSessionData account) {
    final host = app.host.streaming;
    final locked = account.locked;
    final complete = account.isProfileComplete;
    final canEdit = !host && !locked && complete;
    final hasRecovery =
        account.hasRecoveryEmail && account.recoveryEmail.isNotEmpty;
    VoidCallback? when(bool ok, VoidCallback action) => ok ? action : null;

    return _panel([
      if (!complete)
        OsmiumCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(
            spacing: 12,
            children: [
              const MacosIcon(
                CupertinoIcons.exclamationmark_triangle_fill,
                size: 17,
                color: OsmiumMacTheme.warning,
              ),
              OsmiumText(
                context.l10n.completeYourAccountSecuritySetup,
                style: MacosTheme.of(context).typography.body
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      SettingsGroup(
        children: [
          AccountRow(
            icon: CupertinoIcons.person_crop_circle,
            title: context.l10n.avatar,
            trailing: AccountTrailing(spacing: 12, [
              _avatar(account),
              _button(context.l10n.changeAvatar, when(canEdit && !account.avatarReview.pending, () => _changeAvatar(app))),
            ]),
          ),
          AccountRow(
            indent: true,
            title: context.l10n.username,
            trailing: AccountTrailing([
              SizedBox(
                width: 170,
                child: OsmiumField(
                  controller: _name,
                  enabled: canEdit && !_busy,
                  inputFormatters: [LengthLimitingTextInputFormatter(32)],
                  onSubmitted: (_) => _saveName(app),
                ),
              ),
              _button(
                context.l10n.generate,
                when(canEdit, () => _name.text = randomAccountUsername()),
              ),
              _button(
                context.l10n.actionSave,
                when(canEdit, () => _saveName(app)),
                primary: true,
              ),
            ]),
          ),
          AccountRow(
            indent: true,
            title: context.l10n.emailAddress,
            trailing: AccountTrailing(spacing: 10, [
              AccountStatus(account.hasEmail ? account.email : context.l10n.emailNotLinked),
              _button(
                account.hasEmail ? context.l10n.changeEmail : context.l10n.linkEmail,
                when(
                  !host && !locked && (!account.hasEmail || complete),
                  () => _email(app, account),
                ),
              ),
            ]),
          ),
          AccountRow(
            indent: true,
            title: context.l10n.recoveryEmail,
            trailing: AccountTrailing(spacing: 10, [
              AccountStatus(hasRecovery ? account.recoveryEmail : context.l10n.notSet),
              _button(
                hasRecovery ? context.l10n.extendedDisplayChange : context.l10n.add,
                when(canEdit, () => _email(app, account, recovery: true)),
              ),
              if (hasRecovery)
                _button(
                  context.l10n.actionRemove,
                  when(canEdit, () => _removeRecovery(app, account)),
                  danger: true,
                ),
            ]),
          ),
          if (!account.hasPassword)
            AccountRow(
              indent: true,
              title: context.l10n.loginPassword,
              trailing: _button(
                context.l10n.setPassword,
                when(
                  !host && !locked && account.hasEmail,
                  () => _setPassword(app, account),
                ),
                primary: true,
              ),
            ),
        ],
      ),
      ?_bindings(app, account, host),
      SettingsGroup(
        children: [
          AccountRow(
            icon: CupertinoIcons.lock_shield,
            title: context.l10n.accountSecurityLock,
            trailing: AccountTrailing(spacing: 10, [
              AccountStatus(locked ? context.l10n.locked : context.l10n.activeLabel),
              _button(
                context.l10n.refresh,
                when(!host, () => _run(app.refreshAccountProfile)),
              ),
              _button(
                locked ? context.l10n.unlockAccount : context.l10n.lockAccount,
                when(!host && account.hasEmail, () => _lock(app, account)),
              ),
            ]),
          ),
          AccountRow(
            indent: true,
            title: context.l10n.twoFactorAuthentication2Fa,
            trailing: AccountTrailing(spacing: 10, [
              AccountStatus(account.twoFaEnabled ? context.l10n.physicalKeyboardShortcutsEnabled : context.l10n.disabled),
              _button(
                account.twoFaEnabled ? context.l10n.remove2Fa : context.l10n.enable2Fa,
                when(
                  !host && !locked && account.hasPassword,
                  () => _twoFa(app, account),
                ),
              ),
            ]),
          ),
          if (app.accountService.supportsDeviceKeys) ...[
            AccountRow(
              indent: true,
              title: context.l10n.hardwareKeyTitle,
              trailing: _button(
                context.l10n.hardwareKeyCreate,
                when(!host && !locked && account.hasPassword,
                    () => _run(() => createDesktopKey(context, app.accountService, app.identity))),
              ),
            ),
            if (account.twoFaEnabled)
              AccountRow(
                indent: true,
                title: context.l10n.factorPhoneTitle,
                trailing: _button(
                  context.l10n.factorPhoneManage,
                  when(!host && !locked, () => _run(() => manageDesktopPhone(context, app.accountService))),
                ),
              ),
          ],
          AccountRow(
            indent: true,
            title: context.l10n.loginKey,
            trailing: _button(
              context.l10n.manageKeys,
              when(!host && !locked, () => _keys(app, account)),
            ),
          ),
          AccountRow(
            indent: true,
            title: context.l10n.remoteControlBlacklist,
            trailing: _button(context.l10n.manageBlacklist, when(!host, () => _blacklist(app))),
          ),
          AccountRow(
            indent: true,
            title: context.l10n.layoutsTitle,
            trailing: _button(
              context.l10n.layoutsManage,
              when(!host, () => _run(() => showTouchLayoutManagerSheet(context, app.accountService))),
            ),
          ),
          AccountRow(
            indent: true,
            title: context.l10n.sessionAccount,
            trailing: AccountTrailing([
              _button(
                context.l10n.signOut,
                when(
                  !host,
                  () => _run(() async {
                    if (await showOsmiumConfirm(
                      context,
                      title: appStrings.signOutOfThisAccount,
                    )) {
                      await app.logout();
                    }
                  }),
                ),
              ),
              _button(
                context.l10n.deleteAccount,
                when(
                  !host && !locked && account.hasPassword,
                  () => _deleteAccount(app),
                ),
                danger: true,
              ),
            ]),
          ),
        ],
      ),
    ]);
  }

  Future<void> _deleteAccount(AppController app) => _run(() async {
    if (!await showOsmiumConfirm(
          context,
          title: appStrings.permanentlyDeleteAccount,
          message: appStrings.thisActionCannotBeUndone,
          confirmLabel: appStrings.deleteAccount,
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    final password = await showOsmiumTextInput(
      context,
      title: appStrings.confirmPasswordLabel,
      obscure: true,
      trim: false,
    );
    if (password != null && password.isNotEmpty && mounted) {
      await _verify(app, await app.accountService.deleteAccount(password));
    }
  });

  /// "第三方平台绑定": hidden until bindings are loading, failed or known.
  Widget? _bindings(AppController app, AccountSessionData account, bool host) {
    final bindings = app.oauthBindings;
    final loading = app.oauthBindingsLoading;
    final failed = app.oauthBindingsFailed;
    if (bindings == null && !loading && !failed) return null;
    if (bindings != null && !bindings.hasAnyVisible) return null;
    return SettingsGroup(
      children: [
        AccountCardHeader(context.l10n.thirdPartySignInAccounts),
        if (bindings == null)
          AccountRow(
            title: failed ? context.l10n.linkedAccountsLoadFailed : context.l10n.loadingLinkedAccounts,
            trailing: failed
                ? _button(
                    context.l10n.actionRetry,
                    loading ? null : () => app.refreshOAuthBindings(),
                  )
                : const ProgressCircle(radius: 8),
          )
        else
          for (final (id, label) in [
            ('google', 'Google'),
            ('github', 'GitHub'),
            ('microsoft', 'Microsoft'),
            ('apple', 'Apple'),
            ('qq', 'QQ'),
            ('wechat', context.l10n.wechatLabel),
          ])
            if (bindings.isVisible(id))
              AccountRow(
                leading: AccountGlyphIcon(AccountGlyph.provider(id)!),
                title: label,
                caption: bindings.isBound(id) ? context.l10n.linked : context.l10n.notLinked,
                trailing: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 72),
                  child: _button(
                    bindings.isBound(id) ? context.l10n.unlink : context.l10n.link,
                    !host &&
                            !account.locked &&
                            (bindings.isBound(id) || bindings.isAvailable(id))
                        ? () => _manageBinding(
                            app,
                            id,
                            label,
                            bindings.isBound(id),
                          )
                        : null,
                  ),
                ),
              ),
      ],
    );
  }

  Widget _devices(AppController app) {
    final host = app.host.streaming;
    final complete = app.account?.isProfileComplete ?? false;
    final devices = _devicePage ?? app.accountDevices;
    return _panel([
      AccountRowCard(
        row: AccountRow(
          icon: CupertinoIcons.desktopcomputer,
          title: context.l10n.loggedInDevices,
          trailing: AccountTrailing(spacing: 10, [
            OsmiumText(
              '${_deviceTotal ?? devices.length} / $_deviceMaximum',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: OsmiumMacTheme.tabular,
              ),
            ),
            _button(
              context.l10n.refresh,
              _loadingDevicePage ? null : () => _loadDevicePage(),
            ),
          ]),
        ),
      ),
      if (_deviceOffset > 0 || _deviceNextOffset != null)
        AccountTrailing(spacing: 8, [
          _button(
            context.l10n.layoutExchangePrevious,
            _loadingDevicePage || _deviceOffset == 0
                ? null
                : () => _loadDevicePage(_deviceOffset - 100),
          ),
          _button(
            context.l10n.layoutExchangeMore,
            _loadingDevicePage || _deviceNextOffset == null
                ? null
                : () => _loadDevicePage(_deviceNextOffset!),
          ),
        ]),
      for (final d in devices.take(100)) _deviceCard(app, d, host, complete),
    ]);
  }

  Widget _deviceCard(
    AppController app,
    AccountDeviceDto d,
    bool host,
    bool complete,
  ) {
    final local = d.deviceId == app.identity.deviceId;
    final status = d.isBeingControlled
        ? context.l10n.inUse
        : d.isOnline
        ? context.l10n.online
        : context.l10n.offline;
    final inSidebar =
        d.supportsRemoteHost &&
        app.findAccountDevice(d.deviceId) != null &&
        app.settings.showSidebarDevices &&
        !app.settings.hiddenSidebarDeviceIds.contains(d.deviceId);
    final power = !local && d.isComputerDevice && d.allowRemotePower;
    final canPower = !host && complete;
    return AccountRowCard(
      onTap: inSidebar && !local
          ? () =>
                ShellScope.of(context)
                    .navigate(ShellDestination.peer(d.deviceId))
          : null,
      row: AccountRow(
        icon: CupertinoIcons.desktopcomputer,
        title:
            '${d.displayName} · ${DeviceIdentity.formatDeviceId(d.deviceId)}',
        caption: [
          status,
          if (d.osVersion.isNotEmpty) d.osVersion,
          d.lastIp.isEmpty ? '-' : d.lastIp,
        ].join(' · '),
        trailing: AccountTrailing([
          if (power && !d.isOnline)
            _button(
              context.l10n.wakeUpWol,
              canPower && d.wolMacs.isNotEmpty
                  ? () => _power(app, d, 'wake', context.l10n.wakeUpWol)
                  : null,
            ),
          if (power && d.isOnline) ...[
            _button(
              context.l10n.powerRestart,
              canPower ? () => _power(app, d, 'restart', context.l10n.powerRestart) : null,
            ),
            _button(
              context.l10n.shutDownLabel,
              canPower ? () => _power(app, d, 'shutdown', context.l10n.shutDownLabel) : null,
              danger: true,
            ),
          ],
          _button(context.l10n.rename, host ? null : () => _rename(app, d)),
          _button(context.l10n.removeDevice, host ? null : () => _remove(app, d)),
        ]),
      ),
    );
  }

  Future<void> _rename(AppController app, AccountDeviceDto d) => _run(() async {
    final name = await showOsmiumTextInput(
      context,
      title: appStrings.renameDevice,
      initial: d.displayName,
      maxLength: 32,
    );
    if (name == null || name.isEmpty || !mounted) return;
    if (!await app.renameRemoteDevice(d.deviceId, name)) {
      throw FormatException(appStrings.renameFailed);
    }
    if (mounted) OsmiumToast.show(context, appStrings.deviceNameUpdated);
  });

  Future<void> _remove(AppController app, AccountDeviceDto d) => _run(() async {
    if (await showOsmiumConfirm(
          context,
          title: appStrings.removeItemPrompt(d.displayName),
          confirmLabel: appStrings.removeDevice,
          destructive: true,
        ) &&
        !await app.removeRemoteDevice(d.deviceId)) {
      throw FormatException(appStrings.removalFailed);
    }
  });

  Widget _history(AppController app, {required bool remote}) {
    final future = remote ? _remoteHistory : _loginHistory;
    return _panel([
      AccountRowCard(
        row: AccountRow(
          icon: remote
              ? CupertinoIcons.arrow_right_arrow_left
              : CupertinoIcons.clock,
          title: _tabs[remote ? 3 : 2],
          trailing: _button(context.l10n.refresh, () => _loadHistory(remote: remote)),
        ),
      ),
      FutureBuilder(
        key: ValueKey(future),
        future: future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: ProgressCircle()),
            );
          }
          final result = snap.data;
          final raw = result?.data?['records'];
          final rows = raw is List
              ? raw.whereType<Map<String, dynamic>>().take(100).toList()
              : const <Map<String, dynamic>>[];
          final next = result?.data?['next_cursor'];
          final nextCursor =
              next is String && next.isNotEmpty && next.length <= 256
              ? next
              : null;
          final hasPrevious = _historyPages[remote]!.length > 1;
          if (result?.ok != true || rows.isEmpty) {
            return EmptyState(
              icon: remote
                  ? CupertinoIcons.arrow_right_arrow_left
                  : CupertinoIcons.clock,
              title: result?.ok != true
                  ? context.l10n.couldNotLoadHistory
                  : remote
                  ? context.l10n.noRemoteControlRecordsInThePastYear
                  : context.l10n.noLoginRecordsInThePastYear,
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              if (hasPrevious || nextCursor != null)
                AccountTrailing(spacing: 8, [
                  _button(
                    context.l10n.layoutExchangePrevious,
                    hasPrevious
                        ? () => _loadHistory(remote: remote, direction: -1)
                        : null,
                  ),
                  _button(
                    context.l10n.layoutExchangeMore,
                    nextCursor != null
                        ? () => _loadHistory(
                            remote: remote,
                            direction: 1,
                            next: nextCursor,
                          )
                        : null,
                  ),
                ]),
              for (final r in rows)
                remote ? _remoteRecord(app, r) : _loginRecord(app, r),
            ],
          );
        },
      ),
    ]);
  }

  String _deviceName(AppController app, Object? id, Object? name) {
    final known = app.findAccountDevice('${id ?? ''}')?.displayName;
    if (known != null && known.isNotEmpty) return known;
    final raw = '${name ?? ''}'.trim();
    return raw.isEmpty ? DeviceIdentity.formatDeviceId('${id ?? ''}') : raw;
  }

  static const _timeWidth = 136.0;

  Widget _loginRecord(AppController app, Map<String, dynamic> r) {
    final tag = switch (r['event_type']) {
      'qr_login' => context.l10n.qr,
      'qr_login_external' => context.l10n.externalQr,
      'oauth_google' => ' - Google',
      'oauth_github' => ' - GitHub',
      'oauth_microsoft' => ' - Microsoft',
      'oauth_apple' => ' - Apple',
      'oauth_qq' => ' - QQ',
      'oauth_wechat' => context.l10n.wechat,
      _ => '',
    };
    final ip = '${r['ip'] ?? ''}';
    final os = '${r['os_version'] ?? ''}';
    return AccountRowCard(
      row: AccountRow(
        indent: true,
        title:
            '${_deviceName(app, r['device_id'], r['device_name'])} · '
            '${DeviceIdentity.formatDeviceId('${r['device_id'] ?? ''}')}',
        trailing: AccountTrailing(spacing: 16, [
          AccountStatus(
            [if (ip.isNotEmpty) ip, if (os.isNotEmpty) os].join(' · ') + tag,
          ),
          AccountStatus(formatAccountTime(r['created_at']), width: _timeWidth),
        ]),
      ),
    );
  }

  Widget _remoteRecord(AppController app, Map<String, dynamic> r) {
    final host = '${r['role']}'.toLowerCase() == 'host';
    final same = r['same_account'] == true;
    final local = _deviceName(
      app,
      r['local_device_id'],
      r['local_device_name'],
    );
    final peerBase = same
        ? _deviceName(app, r['peer_device_id'], r['peer_device_name'])
        : '${r['peer_device_name'] ?? ''}';
    final peerUser = '${r['peer_user_name'] ?? ''}'.trim();
    final peer = !same && peerUser.isNotEmpty
        ? '$peerUser · $peerBase'
        : peerBase;
    final localId = DeviceIdentity.formatDeviceId(
      '${r['local_device_id'] ?? ''}',
    );
    final peerId = DeviceIdentity.formatDeviceId(
      '${r['peer_device_id'] ?? ''}',
    );
    final role = same
        ? context.l10n.sameAccount
        : host
        ? context.l10n.incoming
        : context.l10n.outgoing;
    final inProgress = r['in_progress'] == true;
    final ended = '${r['ended_at'] ?? ''}'.isNotEmpty;
    return AccountRowCard(
      row: AccountRow(
        indent: true,
        title: host ? '$peer → $local' : '$local → $peer',
        caption: [
          role,
          if (r['view_only'] == true) context.l10n.viewOnly,
          host ? '$peerId → $localId' : '$localId → $peerId',
        ].join(' · '),
        trailing: AccountTrailing(spacing: 16, [
          if (inProgress)
            AccountStatus(context.l10n.inProgress, color: OsmiumMacTheme.brand(context))
          else if (ended)
            AccountStatus(
              formatAccountDuration((r['duration_sec'] as num?)?.toInt() ?? 0),
            ),
          AccountStatus(formatAccountTime(r['started_at']), width: _timeWidth),
        ]),
      ),
    );
  }
}

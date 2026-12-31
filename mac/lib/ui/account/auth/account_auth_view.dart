import 'dart:async';
import 'dart:io';

import 'package:osmium_network/agreement_webview.dart';
import 'package:osmium_network/hardware_keys.dart';
import 'package:osmium_network/login_email.dart';

import 'package:osmium_network/apple_authorization.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_legal/osmium_legal.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/strings.dart';
import '../../theme/osmium_typography.dart';
import '../../../core/constants/osmium_constants.dart';
import '../../../core/models/account_models.dart';
import '../../../services/account/account_service.dart';
import '../../../state/app_controller.dart';
import '../../session/captcha_webview_page.dart';
import '../../theme/osmium_mac_theme.dart';
import '../../widgets/osmium_card.dart';
import '../../widgets/osmium_dialogs.dart';
import '../account_widgets.dart';
import '../security_key_dialogs.dart';
import 'desktop_phone_approval.dart';

enum _Mode { password, qr, key, register, reset }

/// Signed-out flow, mirroring the Windows AccountPage: a card listing the
/// sign-in modes plus third-party buttons, then a stepper and a wizard card
/// (rows + back / primary footer), or the QR card.
class AccountAuthView extends ConsumerStatefulWidget {
  const AccountAuthView({super.key});

  @override
  ConsumerState<AccountAuthView> createState() => _AccountAuthState();
}

class _AccountAuthState extends ConsumerState<AccountAuthView> {
  static List<String> get _modeTitles => [
    appStrings.signInLabel,
    appStrings.qrCodeSignIn,
    appStrings.signInWithLoginKey,
    appStrings.createAccount,
    appStrings.resetPassword,
  ];
  static const _fieldWidth = 260.0;
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  late final AccountService _service = ref.read(accountServiceProvider);
  late Future<AccountApiResult<OAuthProvidersData>> _providers;
  _Mode? _mode;
  int _step = 0;
  bool _registrationVerifyEmail = true;
  String? _twoFa;
  bool _canAskPhone = false;
  bool _waitingForPhone = false;
  late final _emailFactor = LoginEmail(() {
    if (mounted && _twoFa != null) setState(() {});
  });
  bool _busy = false;
  String? _message;
  String _recoveryToken = '';
  String _recoveryChannel = 'primary';
  Map<String, dynamic>? _qr;
  String _qrState = '';
  DateTime? _qrDeadline;
  OAuthStartData? _oauth;

  @override
  void initState() {
    super.initState();
    unawaited(_service.agreements.load());
    _service.agreements.addListener(_agreementsChanged);
    _providers = _service.fetchOAuthProviders();
  }

  void _agreementsChanged() {
    if (!mounted) return;
    if (!_service.agreements.accepted && _twoFa != null) {
      _select(null);
      return;
    }
    setState(() {});
  }

  void _stopQr() {
    final qr = _qr;
    _qr = null;
    if (qr != null && _qrState != 'confirmed') {
      unawaited(
        _service.cancelDesktopQr(
          qr['qr_id'] as String,
          qr['poll_secret'] as String,
        ),
      );
    }
  }

  void _stopOAuth() {
    final oauth = _oauth;
    _oauth = null;
    if (oauth != null) {
      unawaited(
        _service.cancelOAuthLogin(
          state: oauth.state,
          pollSecret: oauth.pollSecret,
        ),
      );
    }
  }

  @override
  void dispose() {
    _emailFactor.reset();
    _service.agreements.removeListener(_agreementsChanged);
    _service.agreements.clear();
    _stopQr();
    _stopOAuth();
    for (final field in [_email, _name, _code, _password, _confirm]) {
      field.dispose();
    }
    super.dispose();
  }

  void _select(_Mode? mode) {
    _stopQr();
    _emailFactor.reset();
    _waitingForPhone = _canAskPhone = false;
    setState(() {
      _mode = mode;
      _step = 0;
      _twoFa = _message = null;
      _recoveryToken = '';
      _password.clear();
      _confirm.clear();
      _code.clear();
      if (mode == _Mode.register && _name.text.trim().isEmpty) {
        _name.text = randomAccountUsername();
      }
    });
    if (mode == _Mode.qr) unawaited(_run(_beginQr));
  }

  void _back() {
    if (_twoFa != null || _step == 0) {
      _select(null);
    } else {
      setState(() {
        _step = _mode == _Mode.register && !_registrationVerifyEmail
            ? 0
            : _step - 1;
        _message = null;
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || (!_service.agreements.accepted && _mode != _Mode.reset)) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) _message = e.message;
    } catch (_) {
      if (mounted) _message = appStrings.actionFailedTryAgain;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _failure(AccountApiResult<dynamic> result) =>
      result.httpStatusCode == 0
      ? appStrings.accountServiceUnavailable
      : result.message.isEmpty
      ? appStrings.actionFailedTryAgain
      : result.message;

  Future<Map<String, dynamic>?> _captcha(AccountChallengeInfo challenge) =>
      Navigator.of(context).push<Map<String, dynamic>>(
        CupertinoPageRoute(
          builder: (_) => CaptchaWebViewPage(
            challenge: challenge,
            accountService: _service,
          ),
        ),
      );

  Future<void> _finish(AccountApiResult<AccountSessionData> result) async {
    if (!mounted || _service.isLoggedIn) return;
    var token = result.twoFaToken;
    if (result.needsCaptcha) {
      final verified = await _captcha(result.challenge!);
      if (!mounted || verified == null || _service.isLoggedIn) return;
      token = verified['two_fa_token']?.toString() ?? '';
    }
    if (token.isEmpty) throw FormatException(_failure(result));
    _enterTwoFa(token);
  }

  void _enterTwoFa(String token) {
    _emailFactor.reset();
    _twoFa = token;
    _waitingForPhone = _canAskPhone = false;
    _code.clear();
    _password.clear();
    if (_service.supportsDeviceKeys) unawaited(_phoneOptions(token));
  }

  Future<void> _phoneOptions(String token) async {
    try {
      final allowed = await _service.hasApprovalPhone(token, ref.read(appControllerProvider).identity);
      if (mounted && _twoFa == token && !_service.isLoggedIn) setState(() => _canAskPhone = allowed);
    } catch (_) {
      if (mounted && _twoFa == token) setState(() => _canAskPhone = false);
    }
  }

  Future<void> _sendFactorEmail() async {
    final token = _twoFa;
    if (token == null || _waitingForPhone || _emailFactor.seconds != 0) return;
    final data = await _service.sendFactorEmail(token, _captcha, () => mounted && token == _twoFa && !_waitingForPhone);
    if (!mounted || token != _twoFa || data == null) return;
    _emailFactor.sent(data, appStrings.factorFailed);
    _code.clear();
  }

  Future<void> _useHardwareKey() async {
    final identity = ref.read(appControllerProvider).identity;
    bool active() => mounted && _mode == _Mode.key && _twoFa == null && _busy;
    final pin = await securityKeyPin(context);
    if (!mounted || !active() || pin == null) return;
    try {
      final result = await _service.loginWithHardwareKey(
        identity: identity,
        pin: pin,
        active: active,
        choose: (labels) => active() ? chooseSecurityKey(context, labels) : Future<int?>.value(),
      );
      if (active()) await _finish(result);
    } on HardwareKeyMissing {
      throw FormatException(appStrings.hardwareKeyNoLocal);
    } on HardwareKeyCancelled {
      return;
    } on FormatException catch (error) {
      if (error.message.isNotEmpty) rethrow;
      throw FormatException(appStrings.hardwareKeyFailed);
    } catch (_) {
      throw FormatException(Platform.isLinux ? appStrings.hardwareKeyLinuxFailed : appStrings.hardwareKeyFailed);
    }
  }

  Future<bool> _verified(AccountApiResult<dynamic> result) async {
    if (!mounted) return false;
    if (result.needsCaptcha) {
      return await _captcha(result.challenge!) != null && mounted;
    }
    if (!result.ok) throw FormatException(_failure(result));
    return true;
  }

  String _validEmail() {
    final email = _email.text.trim();
    if (!email.contains('@')) throw FormatException(appStrings.pleaseEnterAValidEmailAddress);
    return email;
  }

  /// Sends the register / reset code; true once it is on its way.
  Future<bool> _sendCode() async {
    var email = _validEmail();
    if (_mode == _Mode.reset && _recoveryToken.isEmpty) {
      final result = await _service.lookupAccountRecovery(email);
      if (!mounted) return false;
      final recovery = result.data;
      if (!result.ok || recovery == null || recovery.channels.isEmpty) {
        throw FormatException(_failure(result));
      }
      final primary = recovery.channels.where((c) => !c.isRecovery).firstOrNull;
      final channel = primary ?? recovery.channels.first;
      if (channel.isRecovery) {
        final address = await showOsmiumTextInput(
          context,
          title: appStrings.confirmRecoveryEmail,
          placeholder: channel.masked,
        );
        if (!mounted || address == null) return false;
        if (!address.contains('@')) throw FormatException(appStrings.enterRecoveryEmail);
        _email.text = email = address;
      }
      _recoveryChannel = channel.channel;
      _recoveryToken = recovery.recoveryToken;
    }
    final result = _mode == _Mode.register
        ? await _service.startRegisterSendCode(email)
        : await _service.startResetPasswordSendCode(
            recoveryToken: _recoveryToken,
            channel: _recoveryChannel,
            confirmEmail: email,
          );
    if (!await _verified(result)) return false;
    _message = appStrings.verificationCodeSentTo(email);
    return true;
  }

  Future<void> _submit() => _run(() async {
    final identity = ref.read(appControllerProvider).identity;
    final mode = _mode;
    final code = _code.text.trim();
    if (_twoFa != null) {
      if (_waitingForPhone) return;
      final email = _emailFactor.selected;
      if (!RegExp(r'^\d{6}$').hasMatch(code)) {
        throw FormatException(email ? appStrings.enterThe6DigitEmailCode : appStrings.pleaseEnterThe6DigitAuthenticatorCode);
      }
      final token = _twoFa!;
      final result = await _service.verifyTwoFaLogin(twoFaToken: token, code: code, email: email);
      if (!mounted || token != _twoFa) return;
      if (result.code == OsmiumErrorCode.twoFaExpired) {
        _select(null);
        throw FormatException(_failure(result));
      }
      if (email && result.code == OsmiumErrorCode.twoFaInvalid) throw FormatException(appStrings.factorEmailWrong);
      await _finish(result);
      return;
    }
    if (mode == _Mode.key) {
      if (_password.text.trim().isEmpty) throw FormatException(appStrings.enterYourLoginKey);
      await _finish(
        await _service.loginWithKey(
          loginKey: _password.text,
          identity: identity,
        ),
      );
      return;
    }
    final email = _validEmail();
    if (mode == _Mode.password) {
      if (_step == 0) {
        _step = 1;
        return;
      }
      if (_password.text.isEmpty) throw FormatException(appStrings.enterPassword);
      await _finish(
        await _service.startLogin(
          email: email,
          password: _password.text,
          identity: identity,
        ),
      );
      return;
    }
    if (mode != _Mode.register && mode != _Mode.reset) return;
    switch (_step) {
      case 0:
        _recoveryToken = '';
        if (mode == _Mode.register) {
          final config = await _service.registrationConfig();
          if (!config.enabled) throw FormatException(appStrings.thisServerDoesnTAcceptSignUpsYet);
          _registrationVerifyEmail = config.verifyEmail;
          if (!config.verifyEmail) {
            _step = 2;
            return;
          }
        }
        if (await _sendCode()) _step = 1;
        return;
      case 1:
        if (code.isEmpty) throw FormatException(appStrings.enterThe6DigitEmailCode);
        _step = 2;
        return;
    }
    if (_password.text.isEmpty || _password.text != _confirm.text) {
      throw FormatException(appStrings.passwordsDoNotMatchLabel);
    }
    if (mode == _Mode.register) {
      await _finish(
        await _service.completeRegister(
          email: email,
          password: _password.text,
          code: code,
          username: _name.text.trim(),
          identity: identity,
        ),
      );
    } else {
      final result = await _service.confirmResetPassword(
        recoveryToken: _recoveryToken,
        channel: _recoveryChannel,
        confirmEmail: email,
        code: code,
        newPassword: _password.text,
      );
      if (await _verified(result)) {
        _select(_Mode.password);
        _step = 1;
        _message = appStrings.passwordResetSuccess;
      }
    }
  });

  Future<void> _beginQr() async {
    _stopQr();
    _qrState = '';
    final result = await _service.createDesktopQr(
      ref.read(appControllerProvider).identity,
    );
    final data = result.needsCaptcha && mounted
        ? await _captcha(result.challenge!)
        : result.data;
    if (data == null) {
      if (result.needsCaptcha) return;
      throw FormatException(_failure(result));
    }
    if (const [
      'qr_id',
      'poll_secret',
      'qr_url',
      'poll_url',
    ].any((key) => data[key] is! String || (data[key] as String).isEmpty)) {
      throw FormatException(appStrings.couldNotGenerateQrCode);
    }
    if (!mounted) {
      unawaited(
        _service.cancelDesktopQr(
          data['qr_id'] as String,
          data['poll_secret'] as String,
        ),
      );
      return;
    }
    final expiresAt = (data['expires_at'] as num?)?.toInt() ?? 0;
    final seconds = (data['expires_in'] as num?)?.toInt().clamp(30, 600) ?? 120;
    _qrDeadline = expiresAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(expiresAt)
        : DateTime.now().add(Duration(seconds: seconds));
    _qr = data;
    _qrState = 'pending';
    unawaited(
      _pollQr(
        data,
        Duration(
          milliseconds:
              (data['poll_interval_ms'] as num?)?.toInt().clamp(1000, 5000) ??
              1500,
        ),
      ),
    );
  }

  Future<void> _pollQr(Map<String, dynamic> qr, Duration interval) async {
    try {
      while (mounted && _qr == qr) {
        await Future<void>.delayed(interval);
        if (!mounted || _qr != qr) return;
        if (!DateTime.now().isBefore(_qrDeadline!)) {
          setState(() => _qrState = 'expired');
          return;
        }
        setState(() {});
        final result = await _service.pollDesktopQr(
          qr['poll_url'] as String,
          qr['poll_secret'] as String,
        );
        if (!mounted || _qr != qr) return;
        if (result.isPending || result.httpStatusCode == 0) continue;
        final data = result.data;
        if (!result.ok || data == null) throw FormatException(_failure(result));
        final status = data['state']?.toString() ?? 'pending';
        setState(() => _qrState = status);
        if (status == 'confirmed') {
          final session = data['session'];
          if (session is! Map<String, dynamic>) {
            throw FormatException(appStrings.missingLoginCredentials);
          }
          await _service.adoptDesktopQrSession(session);
          return;
        }
        if (status == 'expired' || status == 'cancelled') return;
      }
    } catch (_) {
      if (mounted && _qr == qr) setState(() => _message = appStrings.qrSignInFailedRefreshTheCode);
    }
  }

  Future<void> _oauthLogin(String provider) => _run(() async {
    final bridge = ref.read(platformBridgeProvider);
    final start = await _service.startOAuthLogin(
      provider: provider,
      identity: ref.read(appControllerProvider).identity,
    );
    final oauth = start.data;
    if (!start.ok || oauth == null) throw FormatException(_failure(start));
    if (!mounted) {
      await _service.cancelOAuthLogin(
        state: oauth.state,
        pollSecret: oauth.pollSecret,
      );
      return;
    }
    setState(() => _oauth = oauth);
    try {
      if (oauth.usesNativeApple) {
        final result = await _service.authorizeNativeApple(
          oauth,
          stillActive: () => mounted && _oauth == oauth,
        );
        if (!mounted || result == AppleAuthorizationResult.cancelled) return;
        if (result != AppleAuthorizationResult.submitted) {
          throw FormatException(appStrings.authorizationWasnTCompletedPleaseTryAgain);
        }
      } else if (!await bridge.openExternalUrl(oauth.authorizeUrl)) {
        throw FormatException(appStrings.couldNotOpenBrowser);
      }
      final until = DateTime.now().add(
        Duration(seconds: oauth.expiresIn.clamp(15, 600)),
      );
      while (mounted && _oauth == oauth && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(
          Duration(milliseconds: oauth.pollIntervalMs.clamp(1000, 5000)),
        );
        if (!mounted || _oauth != oauth) return;
        final result = await _service.pollOAuthStatus(
          pollUrl: oauth.pollUrl,
          pollSecret: oauth.pollSecret,
        );
        if (!mounted || _oauth != oauth || _service.isLoggedIn) return;
        final token = result.data?.twoFaToken ?? '';
        if (token.isNotEmpty) {
          _mode = _Mode.password;
          _enterTwoFa(token);
          return;
        }
        if (result.data?.state == 'pending' ||
            result.isPending ||
            result.httpStatusCode == 0) {
          continue;
        }
        throw FormatException(_failure(result));
      }
      if (mounted && _oauth == oauth) throw FormatException(appStrings.authorizationExpired);
    } finally {
      if (_oauth == oauth) {
        if (_service.isLoggedIn || _twoFa != null) {
          _oauth = null;
        } else {
          _stopOAuth();
        }
      }
    }
  });

  Widget _button(
    String label,
    VoidCallback? action, {
    bool primary = false,
    Widget? child,
  }) => OsmiumButton(
    controlSize: accountControlSize,
    secondary: !primary,
    onPressed: _busy ? null : action,
    child: child ?? OsmiumText(label),
  );

  Widget _field(
    TextEditingController text, {
    String? placeholder,
    bool secret = false,
    double width = _fieldWidth,
  }) => SizedBox(
    width: width,
    child: OsmiumField(
      controller: text,
      placeholder: placeholder,
      secret: secret,
      enabled: !_busy,
      onSubmitted: (_) => _submit(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ready = ref.watch(
      appControllerProvider.select((app) => app.initialized),
    );
    final mode = _mode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (mode == null || !_service.agreements.accepted)
          AgreementPanel(
            gate: _service.agreements,
            open: (document, title) => Platform.isLinux
                ? ref.read(platformBridgeProvider).openAgreementWebView(document, title)
                : openAgreementWebView(context, document, title),
            color: OsmiumMacTheme.brand(context),
            foreground: OsmiumMacTheme.secondaryText(context),
            busy: _busy,
          ),
        if (mode == null)
          _modeSelect(ready)
        else if (mode == _Mode.qr && _twoFa == null)
          _qrCard()
        else ...[
          if (_twoFa == null && mode != _Mode.key) _stepper(mode),
          _wizard(mode),
        ],
        if (_message case final message?)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: OsmiumText(message, style: accountLabel(context)),
          ),
      ],
    );
  }

  Widget _modeSelect(bool ready) {
    final chevron = MacosIcon(
      CupertinoIcons.chevron_right,
      size: 13,
      color: OsmiumMacTheme.secondaryText(context),
    );
    return FutureBuilder(
      future: _providers,
      builder: (context, snapshot) {
        final result = snapshot.data;
        final upgradeRequired =
            result?.code == OsmiumErrorCode.versionUnsupported;
        final canSignIn = ready && !_busy && !upgradeRequired && _service.agreements.accepted;
        final p = result?.data;
        final oauth = [
          if (p?.google == true) ('google', 'Google'),
          if (p?.github == true) ('github', 'GitHub'),
          if (p?.microsoft == true) ('microsoft', 'Microsoft'),
          if (p?.apple == true) ('apple', 'Apple'),
          if (p?.qq == true) ('qq', 'QQ'),
          if (p?.wechat == true) ('wechat', context.l10n.wechatLabel),
        ];
        return SettingsGroup(
          children: [
            if (result?.ok == false)
              AccountRow(
                leading: const MacosIcon(
                  CupertinoIcons.exclamationmark_triangle_fill,
                  size: 18,
                  color: OsmiumMacTheme.danger,
                ),
                title: upgradeRequired ? context.l10n.clientUpdateRequired : context.l10n.thirdPartySignInIsTemporarilyUnavailable,
                caption: upgradeRequired
                    ? result?.message
                    : context.l10n.alternateSignInHint,
                trailing: _button(
                  context.l10n.actionRetry,
                  snapshot.connectionState == ConnectionState.done
                      ? () {
                          final probe = _service.fetchOAuthProviders();
                          setState(() {
                            _providers = probe;
                          });
                        }
                      : null,
                ),
              ),
            for (final m in _Mode.values)
              AccountRow(
                icon: switch (m) {
                  _Mode.password => CupertinoIcons.person_crop_circle,
                  _Mode.qr => CupertinoIcons.qrcode,
                  _Mode.key => null,
                  _Mode.register => CupertinoIcons.person_badge_plus,
                  _Mode.reset => CupertinoIcons.lock_rotation,
                },
                leading: m == _Mode.key
                    ? const AccountGlyphIcon(AccountGlyph.key, size: 19)
                    : null,
                title: _modeTitles[m.index],
                trailing: chevron,
                onTap: canSignIn ? () => _select(m) : null,
              ),
            if (oauth.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    OsmiumText(
                      context.l10n.orContinueWith,
                      style: accountLabel(context)
                          .copyWith(fontWeight: FontWeight.w500),
                    ),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = (constraints.maxWidth / 150)
                            .floor()
                            .clamp(1, oauth.length);
                        final width = (constraints.maxWidth - 10 * (columns - 1)) / columns;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final (id, label) in oauth)
                              SizedBox(
                                width: width,
                                child: _button(
                                  label,
                                  canSignIn ? () => _oauthLogin(id) : null,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 8,
                                    children: [
                                      AccountGlyphIcon(AccountGlyph.provider(id)!, size: 16),
                                      Flexible(child: OsmiumText(label)),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            if (_oauth != null && !_oauth!.usesNativeApple)
              AccountRow(
                leading: const ProgressCircle(radius: 8),
                title: context.l10n.waitingForBrowserAuthorization,
                trailing: OsmiumButton(
                  controlSize: accountControlSize,
                  secondary: true,
                  onPressed: () => setState(_stopOAuth),
                  child: OsmiumText(context.l10n.actionCancel),
                ),
              ),
          ],
        );
      },
    );
  }

  List<String> _stepLabels(_Mode mode) => switch (mode) {
    _Mode.password => [appStrings.accountEmail, appStrings.passwordLabel],
    _Mode.register => [appStrings.accountEmail, appStrings.verification, appStrings.setPassword],
    _ => [appStrings.accountEmail, appStrings.verification, appStrings.newPasswordLabel],
  };

  Widget _stepper(_Mode mode) {
    final labels = _stepLabels(mode);
    final accent = OsmiumMacTheme.brand(context);
    final idle = OsmiumMacTheme.divider(context);
    final secondary = OsmiumMacTheme.secondaryText(context);
    return OsmiumCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0)
              Container(
                width: 28,
                height: 2,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: _step >= i ? accent : idle,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _step >= i ? accent : idle,
              ),
              child: _step > i
                  ? const MacosIcon(
                      CupertinoIcons.checkmark,
                      size: 12,
                      color: MacosColors.white,
                    )
                  : OsmiumText(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _step == i ? MacosColors.white : secondary,
                      ),
                    ),
            ),
            const SizedBox(width: 8),
            OsmiumText(
              labels[i],
              style: TextStyle(
                fontSize: 13,
                fontWeight: _step == i ? FontWeight.w600 : FontWeight.w400,
                color: _step == i ? null : secondary,
              ),
            ),
          ],
          const Spacer(),
          OsmiumText(
            context.l10n.stepProgress(_step + 1, labels.length),
            style: accountLabel(context),
          ),
        ],
      ),
    );
  }

  Widget _summary(IconData icon, String value, Widget action) => AccountRow(
    icon: icon,
    title: context.l10n.currentEmail,
    trailing: AccountTrailing(spacing: 10, [AccountStatus(value), action]),
  );

  Widget _wizard(_Mode mode) {
    final email = _email.text.trim();
    final setting = mode == _Mode.register || mode == _Mode.reset;
    final List<Widget> rows;
    final String primary;
    var last = true;
    if (_twoFa != null) {
      if (_waitingForPhone) {
        return DesktopPhoneApproval(
          key: ValueKey(_twoFa),
          service: _service,
          token: _twoFa!,
          identity: ref.read(appControllerProvider).identity,
          onReturn: (message) {
            if (!mounted) return;
            setState(() {
              _waitingForPhone = false;
              _message = message;
            });
          },
        );
      }
      final l = context.l10n;
      final cooldown = _emailFactor.seconds;
      final destination = _emailFactor.destination;
      rows = [
        AccountRow(
          icon: CupertinoIcons.lock_shield,
          title: _emailFactor.selected ? l.factorEmailCode : l.factorOtp,
          caption: _emailFactor.selected ? '${l.factorEmailSent} $destination\n${l.emailCodeSpamHint}' : null,
          trailing: _field(_code, placeholder: context.l10n.enter6DigitCode),
        ),
        if (destination != null)
          AccountRow(
            indent: true,
            title: _emailFactor.selected ? l.factorOtp : l.factorEmailCode,
            trailing: _button(_emailFactor.selected ? l.factorPhoneUseCode : l.factorEmailExisting, () {
              _code.clear();
              setState(() {
                _emailFactor.selected = !_emailFactor.selected;
                _message = null;
              });
            }),
          ),
        AccountRow(
          icon: CupertinoIcons.envelope,
          title: l.factorEmailCode,
          trailing: _button(
            cooldown > 0 ? '${l.factorEmailRetry} (${cooldown}s)' : destination == null ? l.factorEmailSend : l.factorEmailRetry,
            cooldown > 0 ? null : () => _run(_sendFactorEmail),
          ),
        ),
        if (_canAskPhone)
          AccountRow(
            icon: CupertinoIcons.device_phone_portrait,
            title: l.factorPhoneTitle,
            trailing: _button(l.factorPhoneSend, () {
              _code.clear();
              setState(() {
                _message = null;
                _waitingForPhone = true;
              });
            }),
          ),
      ];
      primary = context.l10n.verifySignIn;
    } else if (mode == _Mode.key) {
      rows = [
        if (_service.supportsDeviceKeys)
          AccountRow(
            icon: CupertinoIcons.lock_shield,
            title: context.l10n.hardwareKeyTitle,
            caption: Platform.isLinux ? appStrings.hardwareKeyLinuxHint : null,
            trailing: _button(context.l10n.hardwareKeySignIn, () => _run(_useHardwareKey)),
          ),
        AccountRow(
          leading: const AccountGlyphIcon(AccountGlyph.key, size: 19),
          title: context.l10n.loginKey,
          trailing: _field(
            _password,
            placeholder: context.l10n.enterLoginKeyStartingWithOsmk,
            secret: true,
          ),
        ),
      ];
      primary = context.l10n.signInNow;
    } else if (_step == 0) {
      rows = [
        AccountRow(
          icon: CupertinoIcons.envelope,
          title: context.l10n.emailAddress,
          trailing: _field(_email, placeholder: context.l10n.enterEmailAddress),
        ),
        if (mode == _Mode.register)
          AccountRow(
            indent: true,
            title: context.l10n.username,
            trailing: AccountTrailing([
              _field(_name, placeholder: context.l10n.autoGeneratedOrCustomUsername, width: 182),
              _button(
                context.l10n.generate,
                () => setState(() => _name.text = randomAccountUsername()),
              ),
            ]),
          ),
      ];
      primary = setting ? context.l10n.sendCodeAndContinue : context.l10n.continueLabel;
      last = false;
    } else if (setting && _step == 1) {
      rows = [
        _summary(
          CupertinoIcons.envelope,
          email,
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 96),
            child: _button(context.l10n.resend, () => _run(_sendCode)),
          ),
        ),
        AccountRow(
          indent: true,
          title: context.l10n.emailVerificationCode,
          trailing: _field(_code, placeholder: context.l10n.option6DigitVerificationCode),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: OsmiumText(context.l10n.emailCodeSpamHint, style: accountLabel(context)),
        ),
      ];
      primary = context.l10n.continueLabel;
      last = false;
    } else {
      final name = _name.text.trim();
      rows = [
        _summary(
          CupertinoIcons.person_crop_circle,
          mode == _Mode.register && name.isNotEmpty ? '$email · $name' : email,
          _button(context.l10n.change, () => setState(() => _step = 0)),
        ),
        AccountRow(
          indent: true,
          title: mode == _Mode.reset ? context.l10n.newPassword : context.l10n.password,
          trailing: _field(
            _password,
            placeholder: context.l10n.enterAtLeast8Characters,
            secret: true,
          ),
        ),
        if (setting)
          AccountRow(
            indent: true,
            title: context.l10n.confirmPassword,
            trailing: _field(
              _confirm,
              placeholder: context.l10n.reEnterPassword,
              secret: true,
            ),
          ),
      ];
      primary = switch (mode) {
        _Mode.register => context.l10n.registerSignIn,
        _Mode.reset => context.l10n.resetPasswordLabel,
        _ => context.l10n.signInNow,
      };
    }
    return SettingsGroup(
      children: [
        ...rows,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(
            spacing: 8,
            children: [
              _button(
                context.l10n.navigationBack,
                _back,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    MacosIcon(CupertinoIcons.chevron_left, size: 12),
                    OsmiumText(context.l10n.navigationBack),
                  ],
                ),
              ),
              const Spacer(),
              if (_busy) const ProgressCircle(radius: 9),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 128),
                child: _button(
                  primary,
                  _submit,
                  primary: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      OsmiumText(primary),
                      if (!last)
                        const MacosIcon(
                          CupertinoIcons.chevron_right,
                          size: 12,
                          color: MacosColors.white,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _qrCard() {
    final qr = _qr;
    final state = _qrState;
    final seconds = _qrDeadline == null
        ? 0
        : _qrDeadline!.difference(DateTime.now()).inSeconds.clamp(0, 600);
    final status = switch (state) {
      'pending' => context.l10n.scanWithOsmiumMobileApp,
      'scanned' => context.l10n.scannedCompleteVerificationOnPhone,
      'awaiting_confirm' => context.l10n.confirmSignInOnYourPhone,
      'expired' => context.l10n.qrCodeExpired,
      'cancelled' => context.l10n.signInCancelled,
      '' => '',
      _ => context.l10n.signingIn,
    };
    final ended = state == 'expired' || state == 'cancelled';
    final scanned = state == 'scanned' || state == 'awaiting_confirm';
    return SettingsGroup(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 22),
          child: Column(
            spacing: 16,
            children: [
              Container(
                width: 228,
                height: 228,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFFFF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: OsmiumMacTheme.divider(context)),
                ),
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.center,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (qr != null)
                      QrImageView(data: qr['qr_url'] as String, size: 208)
                    else
                      const ProgressCircle(radius: 14),
                    if (ended || scanned)
                      Positioned.fill(
                        child: ColoredBox(
                          color: const Color(0xEEFFFFFF),
                          child: Center(
                            child: ended
                                ? OsmiumButton(
                                    controlSize: accountControlSize,
                                    onPressed: _busy
                                        ? null
                                        : () => _run(_beginQr),
                                    child: OsmiumText(context.l10n.refreshLabel),
                                  )
                                : Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: OsmiumMacTheme.brand(context),
                                    ),
                                    child: const MacosIcon(
                                      CupertinoIcons.checkmark,
                                      size: 22,
                                      color: MacosColors.white,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  OsmiumText(
                    status,
                    style: TextStyle(
                      fontSize: 13,
                      color: OsmiumMacTheme.secondaryText(context),
                    ),
                  ),
                  if (state == 'pending')
                    OsmiumText(
                      '${seconds}s',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: OsmiumMacTheme.brand(context),
                        fontFeatures: OsmiumMacTheme.tabular,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(
            children: [
              _button(
                context.l10n.navigationBack,
                () => _select(null),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    MacosIcon(CupertinoIcons.chevron_left, size: 12),
                    OsmiumText(context.l10n.navigationBack),
                  ],
                ),
              ),
              const Spacer(),
              _button(context.l10n.refreshLabel, () => _run(_beginQr)),
            ],
          ),
        ),
      ],
    );
  }
}

import 'dart:async';

import 'package:osmium_network/agreement_webview.dart';
import 'package:osmium_network/hardware_keys.dart';
import 'package:osmium_network/login_email.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/ui/auth/account_picker.dart';
import 'package:osmium_mobile/ui/auth/factor_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_legal/osmium_legal.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/engine/harmony_platform.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/widgets/osmium_motion_widgets.dart';
import 'package:osmium_mobile/ui/widgets/social_brand_icons.dart';
import 'package:osmium_mobile/ui/auth/captcha_webview_page.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  late final _hasSavedAccounts = ref.read(appControllerProvider)
      .accountService.accounts.list().then((rows) => rows.any((row) => !row.current));
  bool _isRegister = false;
  bool _registrationVerifyEmail = true;
  bool _submitting = false;
  bool _sendingCode = false;
  bool _obscurePassword = true;
  int _codeCooldown = 0;
  Timer? _cooldownTimer;
  String? _error;

  bool _oauthBusy = false;
  bool _oauthDialogVisible = false;
  bool _oauthPolling = false;
  String _oauthProvider = '';
  OAuthStartData? _oauthSession;
  Timer? _oauthPollTimer;
  StreamSubscription<String>? _oauthDeepLinkSub;

  bool _checkingAuthApi = true;
  bool _authApiReachable = false;
  bool _authApiFailed = false;
  OAuthProvidersData _oauthProviders = const OAuthProvidersData();

  bool _loginKeyVisible = false;
  bool _loginKeySubmitting = false;
  bool _obscureLoginKey = true;
  String? _loginKeyError;

  bool _twoFaVisible = false;
  bool _twoFaSubmitting = false;
  late final _emailFactor = LoginEmail(() {
    if (mounted && _twoFaVisible) setState(() {});
  });
  String _twoFaToken = '';
  String? _twoFaError;

  bool _recoveryVisible = false;
  int _recoveryStep = 0;
  bool _recoverySubmitting = false;
  bool _recoverySendingCode = false;
  int _recoveryCooldown = 0;
  Timer? _recoveryCooldownTimer;
  String _recoveryToken = '';
  List<RecoveryChannelDto> _recoveryChannels = const [];
  int _recoveryChannelIdx = 0;
  bool _recoveryActionLogin = false;
  bool _obscureRecPwd = true;
  bool _obscureRecConfirmPwd = true;
  String? _recoveryError;

  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _loginKeyCtrl = TextEditingController();
  final _twoFaCtrl = TextEditingController();
  final _recoveryLookupCtrl = TextEditingController();
  final _recoveryConfirmEmailCtrl = TextEditingController();
  final _recoveryOtpCtrl = TextEditingController();
  final _recoveryNewPwdCtrl = TextEditingController();
  final _recoveryConfirmPwdCtrl = TextEditingController();

  late final _agreements = ref.read(accountServiceProvider).agreements;
  bool get _canLogin =>
      _authApiReachable && !_checkingAuthApi && _agreements.accepted;

  bool get _hasRequiredInput {
    final hasEmail = _emailCtrl.text.trim().isNotEmpty;
    final hasPassword = _passwordCtrl.text.isNotEmpty;
    if (!hasEmail || !hasPassword) return false;
    if (_isRegister &&
        _registrationVerifyEmail &&
        _codeCtrl.text.trim().isEmpty) {
      return false;
    }
    return true;
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    unawaited(_agreements.load());
    _agreements.addListener(_onFieldChanged);
    _emailCtrl.addListener(_onFieldChanged);
    _passwordCtrl.addListener(_onFieldChanged);
    _codeCtrl.addListener(_onFieldChanged);
    unawaited(_checkAuthAvailability());
  }

  @override
  void dispose() {
    _agreements.removeListener(_onFieldChanged);
    _agreements.clear();
    _emailCtrl.removeListener(_onFieldChanged);
    _passwordCtrl.removeListener(_onFieldChanged);
    _codeCtrl.removeListener(_onFieldChanged);
    _stopOAuthPolling(cancelRemote: true);
    _cooldownTimer?.cancel();
    _recoveryCooldownTimer?.cancel();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _usernameCtrl.dispose();
    _codeCtrl.dispose();
    _loginKeyCtrl.dispose();
    _emailFactor.reset();
    _twoFaCtrl.dispose();
    _recoveryLookupCtrl.dispose();
    _recoveryConfirmEmailCtrl.dispose();
    _recoveryOtpCtrl.dispose();
    _recoveryNewPwdCtrl.dispose();
    _recoveryConfirmPwdCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkAuthAvailability() async {
    setState(() {
      _checkingAuthApi = true;
      _authApiReachable = false;
      _authApiFailed = false;
      _oauthProviders = const OAuthProvidersData();
    });

    final account = ref.read(accountServiceProvider);
    var res = await account.fetchOAuthProviders();
    if (!mounted) return;
    if (isHarmonyOS && !res.ok && res.httpStatusCode == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      res = await account.fetchOAuthProviders();
      if (!mounted) return;
    }
    if (res.ok && res.data != null) {
      setState(() {
        _checkingAuthApi = false;
        _authApiReachable = true;
        _authApiFailed = false;
        _oauthProviders = res.data!;
      });
    } else {
      setState(() {
        _checkingAuthApi = false;
        _authApiReachable = false;
        _authApiFailed = true;
        _oauthProviders = const OAuthProvidersData();
      });
    }
  }

  String _oauthProviderLabel(String provider) {
    switch (provider) {
      case 'google':
        return 'Google';
      case 'github':
        return 'GitHub';
      case 'microsoft':
        return 'Microsoft';
      case 'apple':
        return 'Apple';
      case 'qq':
        return 'QQ';
      case 'wechat':
        return context.l10n.wechat;
      default:
        return provider;
    }
  }

  void _stopOAuthPolling({required bool cancelRemote}) {
    _oauthPollTimer?.cancel();
    _oauthPollTimer = null;
    _oauthDeepLinkSub?.cancel();
    _oauthDeepLinkSub = null;
    _oauthPolling = false;
    final sess = _oauthSession;
    _oauthSession = null;
    if (cancelRemote && sess != null) {
      unawaited(ref.read(accountServiceProvider).cancelNativeGoogle(sess));
      unawaited(
        ref
            .read(accountServiceProvider)
            .cancelOAuthLogin(state: sess.state, pollSecret: sess.pollSecret),
      );
    }
  }

  void _cancelOAuthFlow() {
    _stopOAuthPolling(cancelRemote: true);
    if (mounted) {
      setState(() {
        _oauthDialogVisible = false;
        _oauthBusy = false;
      });
    }
  }

  Future<void> _startOAuthLogin(String provider) async {
    if (!_canLogin ||
        !_oauthProviders.isAvailable(provider) ||
        _submitting ||
        _oauthBusy) {
      return;
    }
    OsmiumHaptics.selection();
    setState(() {
      _oauthBusy = true;
      _oauthProvider = provider;
      _error = null;
    });

    final app = ref.read(appControllerProvider);
    final accountSvc = ref.read(accountServiceProvider);
    final res = await accountSvc.startOAuthLogin(
      provider: provider,
      identity: app.identity,
    );
    if (!mounted) return;
    if (!res.ok || res.data == null ||
        (!res.data!.usesNativeApple && res.data!.authorizeUrl.isEmpty)) {
      setState(() {
        _oauthBusy = false;
        _error = res.message.isNotEmpty ? res.message : context.l10n.couldnTStartTheSignInPleaseTryAgain;
      });
      return;
    }

    final session = res.data!;
    _stopOAuthPolling(cancelRemote: false);
    _oauthSession = session;

    final outcome = await accountSvc.authorizeNative(
      session,
      stillActive: () => mounted && _oauthSession == session,
    );
    if (!mounted || _oauthSession != session) return;
    if (outcome != NativeOAuthResult.browser) {
      if (outcome != NativeOAuthResult.submitted) {
        _stopOAuthPolling(cancelRemote: true);
        setState(() {
          _oauthBusy = false;
          if (outcome == NativeOAuthResult.failed) {
            _error = context.l10n.signInAuthorizationWasnTCompletedPleaseTryAgain;
          }
        });
        return;
      }
      await _pollOAuthOnce();
      if (!mounted || _oauthSession != session) return;
      _stopOAuthPolling(cancelRemote: true);
      setState(() {
        _oauthBusy = false;
        _error = context.l10n.signInAuthorizationWasnTCompletedPleaseTryAgain;
      });
      return;
    }

    final bridge = ref.read(platformBridgeProvider);
    final opened = await bridge.openExternalUrl(session.authorizeUrl);
    if (!mounted) return;
    if (!opened) {
      _stopOAuthPolling(cancelRemote: true);
      setState(() {
        _oauthBusy = false;
        _error = context.l10n.couldnTOpenTheBrowserCheckYourDefaultBrowserSett;
      });
      return;
    }

    setState(() {
      _oauthDialogVisible = true;
    });

    _oauthDeepLinkSub = bridge.deepLinks.listen((link) {
      if (link.toLowerCase().startsWith('osmium://oauth-done')) {
        unawaited(_pollOAuthOnce());
      }
    });

    final intervalMs = session.pollIntervalMs.clamp(1000, 3000);
    _oauthPollTimer = Timer.periodic(
      Duration(milliseconds: intervalMs),
      (_) => unawaited(_pollOAuthOnce()),
    );
  }

  Future<void> _pollOAuthOnce() async {
    final session = _oauthSession;
    if (session == null || _oauthPolling || !mounted) return;
    _oauthPolling = true;
    try {
      final accountSvc = ref.read(accountServiceProvider);
      final res = await accountSvc.pollOAuthStatus(
        pollUrl: session.pollUrl,
        pollSecret: session.pollSecret,
      );
      if (!mounted || _oauthSession?.state != session.state) return;

      if (res.ok && res.data != null) {
        if (res.data!.state == 'two_fa_required' &&
            res.data!.twoFaToken.isNotEmpty) {
          final twoFaToken = res.data!.twoFaToken;
          _stopOAuthPolling(cancelRemote: false);
          setState(() {
            _oauthDialogVisible = false;
            _oauthBusy = false;
          });
          _openTwoFaDialog(twoFaToken);
          return;
        }
        if (res.data!.state == 'completed' && accountSvc.isLoggedIn) {
          _stopOAuthPolling(cancelRemote: false);
          setState(() {
            _oauthDialogVisible = false;
            _oauthBusy = false;
          });
          OsmiumHaptics.confirm();
          Navigator.of(context).pop(true);
        }
        return;
      }

      if (res.httpStatusCode > 0) {
        _stopOAuthPolling(cancelRemote: false);
        setState(() {
          _oauthDialogVisible = false;
          _oauthBusy = false;
          _error = res.message.isNotEmpty ? res.message : context.l10n.signInAuthorizationWasnTCompletedPleaseTryAgain;
        });
      }
    } finally {
      _oauthPolling = false;
    }
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _codeCooldown = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_codeCooldown <= 1) {
        timer.cancel();
        setState(() => _codeCooldown = 0);
      } else {
        setState(() => _codeCooldown -= 1);
      }
    });
  }

  Future<Map<String, dynamic>?> _runCaptcha(AccountChallengeInfo challenge) {
    final accountSvc = ref.read(accountServiceProvider);
    return Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => CaptchaWebViewPage(
          challenge: challenge,
          accountService: accountSvc,
        ),
      ),
    );
  }

  /// The captcha page only pops with data once the poll endpoint returned a
  /// terminal success and the account service persisted the session (or
  /// returned a 2FA challenge token).
  Future<void> _finishCaptchaSignIn(
    AccountChallengeInfo challenge,
    String fallbackError,
  ) async {
    final verified = await _runCaptcha(challenge);
    if (!mounted || verified == null) return;
    final twoFaToken = (verified['two_fa_token'] ?? '').toString().trim();
    if (twoFaToken.isNotEmpty) {
      _openTwoFaDialog(twoFaToken);
      return;
    }
    if (ref.read(accountServiceProvider).isLoggedIn) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = fallbackError);
    }
  }

  void _openTwoFaDialog(String token) {
    _emailFactor.reset();
    _twoFaCtrl.clear();
    _loginKeyCtrl.clear();
    setState(() {
      _twoFaToken = token;
      _twoFaError = null;
      _twoFaSubmitting = false;
      _twoFaVisible = true;
    });
  }

  void _dismissTwoFaDialog() {
    if (!_twoFaVisible || _twoFaSubmitting) return;
    _emailFactor.reset();
    _twoFaCtrl.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _twoFaVisible = false;
      _twoFaToken = '';
      _twoFaError = null;
    });
  }

  Future<void> _sendTwoFaEmail() async {
    if (_twoFaSubmitting || !_twoFaVisible || _twoFaToken.isEmpty || _emailFactor.seconds > 0) return;
    final token = _twoFaToken;
    bool current() => mounted && _twoFaVisible && _twoFaToken == token;
    FocusScope.of(context).unfocus();
    setState(() {
      _twoFaSubmitting = true;
      _twoFaError = null;
    });
    try {
      final data = await ref.read(accountServiceProvider).sendFactorEmail(token, _runCaptcha, current);
      if (!mounted || !current() || data == null) return;
      _emailFactor.sent(data, context.l10n.factorFailed);
      _twoFaCtrl.clear();
    } catch (error) {
      if (mounted && current()) {
        setState(() => _twoFaError = error is FormatException ? error.message : context.l10n.factorFailed);
      }
    } finally {
      if (current()) setState(() => _twoFaSubmitting = false);
    }
  }

  Future<void> _submitTwoFa() async {
    if (_twoFaSubmitting || _twoFaToken.isEmpty || !_twoFaVisible) return;
    final digits = _twoFaCtrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(digits)) {
      setState(() => _twoFaError = _emailFactor.selected
          ? context.l10n.enterThe6DigitEmailCode
          : context.l10n.enterThe6DigitAuthenticatorCode);
      return;
    }
    OsmiumHaptics.confirm();
    setState(() {
      _twoFaSubmitting = true;
      _twoFaError = null;
    });
    try {
      final accountSvc = ref.read(accountServiceProvider);
      final res = await accountSvc.verifyTwoFaLogin(
        twoFaToken: _twoFaToken,
        code: digits,
        email: _emailFactor.selected,
      );
      if (!mounted) return;
      if (res.needsCaptcha && res.challenge != null) {
        await _runCaptcha(res.challenge!);
        if (!mounted) return;
        if (accountSvc.isLoggedIn) {
          setState(() => _twoFaVisible = false);
          Navigator.of(context).pop(true);
        } else {
          _twoFaCtrl.clear();
        }
        return;
      }
      if (res.ok && accountSvc.isLoggedIn) {
        setState(() => _twoFaVisible = false);
        Navigator.of(context).pop(true);
        return;
      }
      if (res.code == OsmiumErrorCode.twoFaExpired) {
        _emailFactor.reset();
        FocusScope.of(context).unfocus();
        setState(() {
          _twoFaVisible = false;
          _twoFaToken = '';
          _twoFaError = null;
          _error = res.message.isNotEmpty ? res.message : context.l10n.twoStepVerificationTimedOutPleaseSignInAgain;
        });
        return;
      }
      setState(
        () => _twoFaError = _emailFactor.selected && res.code == OsmiumErrorCode.twoFaInvalid
            ? context.l10n.factorEmailWrong
            : res.message.isNotEmpty ? res.message : context.l10n.factorFailed,
      );
    } finally {
      if (mounted) setState(() => _twoFaSubmitting = false);
    }
  }

  void _openLoginKeyDialog() {
    if (!_canLogin || _submitting || _oauthBusy) return;
    OsmiumHaptics.selection();
    _loginKeyCtrl.clear();
    setState(() {
      _loginKeyError = null;
      _obscureLoginKey = true;
      _loginKeySubmitting = false;
      _loginKeyVisible = true;
    });
  }

  void _dismissLoginKeyDialog() {
    if (!_loginKeyVisible || _loginKeySubmitting) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loginKeyVisible = false;
      _loginKeyError = null;
    });
  }

  Future<void> _submitLoginKey({bool hardware = false}) async {
    if (_loginKeySubmitting || !_canLogin) return;
    final key = _loginKeyCtrl.text.trim();
    if (!hardware && key.isEmpty) {
      setState(() => _loginKeyError = context.l10n.enterYourLoginKey);
      return;
    }
    OsmiumHaptics.confirm();
    setState(() {
      _loginKeySubmitting = true;
      _loginKeyError = null;
    });
    try {
      final app = ref.read(appControllerProvider);
      final accountSvc = ref.read(accountServiceProvider);
      FocusScope.of(context).unfocus();
      final res = hardware
          ? await accountSvc.loginWithHardwareKey(
              identity: app.identity,
              active: () => mounted && _loginKeyVisible && _loginKeySubmitting,
              choose: (choices) => mounted ? pickHardwareKey(context, choices) : Future.value(),
            )
          : await accountSvc.loginWithKey(loginKey: key, identity: app.identity);
      if (!mounted) return;
      if (res.requiresTwoFa) {
        setState(() => _loginKeyVisible = false);
        _openTwoFaDialog(res.twoFaToken);
        return;
      }
      if (res.needsCaptcha && res.challenge != null) {
        final verified = await _runCaptcha(res.challenge!);
        if (!mounted || verified == null) return;
        final token = (verified['two_fa_token'] ?? '').toString().trim();
        if (token.isNotEmpty) {
          setState(() => _loginKeyVisible = false);
          _openTwoFaDialog(token);
          return;
        }
        if (accountSvc.isLoggedIn) {
          setState(() => _loginKeyVisible = false);
          Navigator.of(context).pop(true);
        }
        return;
      }
      if (res.ok && accountSvc.isLoggedIn) {
        setState(() => _loginKeyVisible = false);
        Navigator.of(context).pop(true);
        return;
      }
      setState(
        () => _loginKeyError = res.message.isNotEmpty
            ? res.message
            : context.l10n.theLoginKeyIsInvalidOrWasRemoved,
      );
    } on HardwareKeyCancelled {
      return;
    } on HardwareKeyMissing {
      if (mounted) setState(() => _loginKeyError = context.l10n.hardwareKeyNoLocal);
    } on FormatException catch (error) {
      if (mounted) setState(() => _loginKeyError = error.message);
    } catch (_) {
      if (mounted) setState(() => _loginKeyError = context.l10n.hardwareKeyFailed);
    } finally {
      if (mounted) setState(() => _loginKeySubmitting = false);
    }
  }

  void _openRecoveryDialog() {
    if (!_canLogin || _submitting || _oauthBusy) return;
    OsmiumHaptics.selection();
    _recoveryLookupCtrl.text = _emailCtrl.text.trim();
    _recoveryConfirmEmailCtrl.clear();
    _recoveryOtpCtrl.clear();
    _recoveryNewPwdCtrl.clear();
    _recoveryConfirmPwdCtrl.clear();
    setState(() {
      _recoveryStep = 0;
      _recoveryToken = '';
      _recoveryChannels = const [];
      _recoveryChannelIdx = 0;
      _recoveryActionLogin = false;
      _recoveryError = null;
      _recoverySubmitting = false;
      _recoverySendingCode = false;
      _obscureRecPwd = true;
      _obscureRecConfirmPwd = true;
      _recoveryVisible = true;
    });
  }

  void _dismissRecoveryDialog() {
    if (!_recoveryVisible || _recoverySubmitting || _recoverySendingCode) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _recoveryVisible = false;
      _recoveryError = null;
    });
  }

  void _startRecoveryCooldown() {
    _recoveryCooldownTimer?.cancel();
    setState(() => _recoveryCooldown = 60);
    _recoveryCooldownTimer = Timer.periodic(const Duration(seconds: 1), (
      timer,
    ) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_recoveryCooldown <= 1) {
        timer.cancel();
        setState(() => _recoveryCooldown = 0);
      } else {
        setState(() => _recoveryCooldown -= 1);
      }
    });
  }

  RecoveryChannelDto? get _selectedRecoveryChannel {
    if (_recoveryChannels.isEmpty) return null;
    final idx = _recoveryChannelIdx.clamp(0, _recoveryChannels.length - 1);
    return _recoveryChannels[idx];
  }

  Future<void> _submitRecoveryLookup() async {
    if (_recoverySubmitting) return;
    final email = _recoveryLookupCtrl.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _recoveryError = context.l10n.enterAValidEmailAddress);
      return;
    }
    setState(() {
      _recoverySubmitting = true;
      _recoveryError = null;
    });
    try {
      final res = await ref
          .read(accountServiceProvider)
          .lookupAccountRecovery(email);
      if (!mounted) return;
      if (!res.ok || res.data == null || res.data!.channels.isEmpty) {
        setState(
          () => _recoveryError = res.message.isNotEmpty ? res.message : context.l10n.lookupFailed,
        );
        return;
      }
      _recoveryConfirmEmailCtrl.clear();
      _recoveryOtpCtrl.clear();
      _recoveryNewPwdCtrl.clear();
      _recoveryConfirmPwdCtrl.clear();
      setState(() {
        _recoveryToken = res.data!.recoveryToken;
        _recoveryChannels = res.data!.channels;
        _recoveryChannelIdx = 0;
        _recoveryActionLogin = false;
        _recoveryStep = 1;
        _recoveryError = null;
      });
    } finally {
      if (mounted) setState(() => _recoverySubmitting = false);
    }
  }

  Future<void> _sendRecoveryCode({bool advanceOnSuccess = false}) async {
    if (_recoverySendingCode || _recoveryCooldown > 0) return;
    final ch = _selectedRecoveryChannel;
    if (ch == null || _recoveryToken.isEmpty) {
      setState(() {
        _recoveryStep = 0;
        _recoveryError = context.l10n.verificationExpiredPleaseTryAgain2;
      });
      return;
    }
    final confirmEmail = _recoveryConfirmEmailCtrl.text.trim();
    if (confirmEmail.isEmpty || !confirmEmail.contains('@')) {
      setState(() => _recoveryError = context.l10n.enterYourFullEmail);
      return;
    }
    final isLogin = ch.isRecovery && _recoveryActionLogin;
    setState(() {
      _recoverySendingCode = true;
      _recoveryError = null;
    });
    try {
      final accountSvc = ref.read(accountServiceProvider);
      final res = isLogin
          ? await accountSvc.startRecoveryLoginSendCode(
              recoveryToken: _recoveryToken,
              confirmEmail: confirmEmail,
            )
          : await accountSvc.startResetPasswordSendCode(
              recoveryToken: _recoveryToken,
              channel: ch.channel,
              confirmEmail: confirmEmail,
            );
      if (!mounted) return;
      if (res.needsCaptcha && res.challenge != null) {
        final verified = await _runCaptcha(res.challenge!);
        if (!mounted) return;
        if (verified != null) {
          _startRecoveryCooldown();
          if (advanceOnSuccess) {
            setState(() {
              _recoveryStep = 2;
              _recoveryError = null;
            });
          }
        }
        return;
      }
      if (res.ok || res.code == OsmiumErrorCode.otpCooldown) {
        _startRecoveryCooldown();
        if (advanceOnSuccess) {
          setState(() {
            _recoveryStep = 2;
            _recoveryError = null;
          });
        }
        return;
      }
      setState(() {
        _recoveryError = res.message.isNotEmpty ? res.message : context.l10n.couldnTSend;
        if (res.code == OsmiumErrorCode.recoverySessionExpired ||
            res.code == OsmiumErrorCode.emailConfirmTooManyAttempts) {
          _recoveryToken = '';
          _recoveryStep = 0;
        }
      });
    } finally {
      if (mounted) setState(() => _recoverySendingCode = false);
    }
  }

  Future<void> _submitRecoveryConfirm() async {
    if (_recoverySubmitting) return;
    final ch = _selectedRecoveryChannel;
    if (ch == null || _recoveryToken.isEmpty) {
      setState(() {
        _recoveryStep = 0;
        _recoveryError = context.l10n.verificationExpiredPleaseTryAgain2;
      });
      return;
    }
    final confirmEmail = _recoveryConfirmEmailCtrl.text.trim();
    final otp = _recoveryOtpCtrl.text.trim();
    if (otp.length != 6) {
      setState(() => _recoveryError = context.l10n.enterThe6DigitEmailCode);
      return;
    }
    final isLogin = ch.isRecovery && _recoveryActionLogin;
    if (!isLogin) {
      final pwd = _recoveryNewPwdCtrl.text;
      if (pwd.length < 8 || pwd.length > 128) {
        setState(() => _recoveryError = context.l10n.passwordMustBe8To128Characters);
        return;
      }
      if (pwd != _recoveryConfirmPwdCtrl.text) {
        setState(() => _recoveryError = context.l10n.thePasswordsDonTMatch);
        return;
      }
    }

    OsmiumHaptics.confirm();
    setState(() {
      _recoverySubmitting = true;
      _recoveryError = null;
    });
    try {
      final app = ref.read(appControllerProvider);
      final accountSvc = ref.read(accountServiceProvider);
      if (isLogin) {
        final res = await accountSvc.confirmRecoveryLogin(
          recoveryToken: _recoveryToken,
          confirmEmail: confirmEmail,
          code: otp,
          identity: app.identity,
        );
        if (!mounted) return;
        if (res.requiresTwoFa) {
          setState(() => _recoveryVisible = false);
          _openTwoFaDialog(res.twoFaToken);
          return;
        }
        if (res.ok && accountSvc.isLoggedIn) {
          setState(() => _recoveryVisible = false);
          Navigator.of(context).pop(true);
          return;
        }
        setState(() {
          _recoveryError = res.message.isNotEmpty ? res.message : context.l10n.signInFailed;
          if (res.code == OsmiumErrorCode.recoverySessionExpired) {
            _recoveryToken = '';
            _recoveryStep = 0;
          }
        });
      } else {
        final res = await accountSvc.confirmResetPassword(
          recoveryToken: _recoveryToken,
          channel: ch.channel,
          confirmEmail: confirmEmail,
          code: otp,
          newPassword: _recoveryNewPwdCtrl.text,
        );
        if (!mounted) return;
        if (res.ok) {
          FocusScope.of(context).unfocus();
          setState(() {
            _recoveryVisible = false;
            _error = null;
            _passwordCtrl.clear();
          });
          showMiuixToast(
            context,
            context.l10n.passwordResetSignInWithYourNewPassword,
          );
          return;
        }
        setState(() {
          _recoveryError = res.message.isNotEmpty ? res.message : context.l10n.passwordResetFailed;
          if (res.code == OsmiumErrorCode.recoverySessionExpired) {
            _recoveryToken = '';
            _recoveryStep = 0;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _recoverySubmitting = false);
    }
  }

  Future<void> _loadRegistrationPolicy() async {
    final config = await ref.read(accountServiceProvider).registrationConfig();
    if (!mounted || !_isRegister) return;
    setState(() {
      _registrationVerifyEmail = config.verifyEmail;
      if (!config.enabled) {
        _isRegister = false;
        _error = context.l10n.thisServerDoesnTAcceptSignUpsYet;
      }
    });
  }

  Future<void> _sendRegisterCode() async {
    if (!_canLogin) return;
    final email = _emailCtrl.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = context.l10n.enterAValidEmail);
      return;
    }
    setState(() {
      _sendingCode = true;
      _error = null;
    });
    try {
      final accountSvc = ref.read(accountServiceProvider);
      final res = await accountSvc.startRegisterSendCode(email);
      if (!mounted) return;
      if (res.needsCaptcha && res.challenge != null) {
        final verified = await _runCaptcha(res.challenge!);
        if (!mounted) return;
        if (verified != null) {
          _startCooldown();
        }
        return;
      }
      if (res.ok) {
        _startCooldown();
      } else {
        setState(() => _error = res.message.isNotEmpty ? res.message : context.l10n.couldnTSend);
      }
    } finally {
      if (mounted) setState(() => _sendingCode = false);
    }
  }

  Future<void> _submit() async {
    if (!_canLogin || _submitting || _oauthBusy) return;
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = context.l10n.enterYourEmailAndPassword);
      return;
    }
    if (_isRegister && _registrationVerifyEmail && _codeCtrl.text.trim().isEmpty) {
      setState(() => _error = context.l10n.enterTheEmailCode);
      return;
    }

    OsmiumHaptics.confirm();
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final app = ref.read(appControllerProvider);
      final accountSvc = ref.read(accountServiceProvider);

      if (_isRegister) {
        final res = await accountSvc.completeRegister(
          email: email,
          code: _codeCtrl.text.trim(),
          password: password,
          username: _usernameCtrl.text.trim().isNotEmpty
              ? _usernameCtrl.text.trim()
              : email.split('@').first,
          identity: app.identity,
        );
        if (!mounted) return;
        if (res.needsCaptcha && res.challenge != null) {
          await _finishCaptchaSignIn(res.challenge!, context.l10n.signUpFailed);
          return;
        }
        if (res.ok) {
          Navigator.of(context).pop(true);
        } else {
          setState(
            () => _error = res.message.isNotEmpty ? res.message : context.l10n.signUpFailed,
          );
        }
      } else {
        final res = await accountSvc.startLogin(
          email: email,
          password: password,
          identity: app.identity,
        );
        if (!mounted) return;
        if (res.needsCaptcha && res.challenge != null) {
          await _finishCaptchaSignIn(res.challenge!, context.l10n.signInFailed);
          return;
        }
        if (res.ok) {
          Navigator.of(context).pop(true);
        } else {
          setState(
            () => _error = res.message.isNotEmpty ? res.message : context.l10n.signInFailed,
          );
        }
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _buildAvailableOAuthRow(bool isDark) {
    final items = <Widget>[];
    void addCircle({
      required String provider,
      required String tooltip,
      required Color bg,
      Color? borderColor,
      required Widget icon,
    }) {
      items.add(
        _OAuthCircleButton(
          tooltip: tooltip,
          backgroundColor: bg,
          borderColor: borderColor,
          icon: icon,
          enabled: _canLogin && !_submitting && !_oauthBusy,
          onPressed: () => _startOAuthLogin(provider),
        ),
      );
    }

    if (_oauthProviders.apple) {
      addCircle(
        provider: 'apple',
        tooltip: context.l10n.appleSignIn,
        bg: isDark ? Colors.white : Colors.black,
        icon: Icon(Icons.apple, size: 28, color: isDark ? Colors.black : Colors.white),
      );
    }
    if (_oauthProviders.wechat) {
      addCircle(
        provider: 'wechat',
        tooltip: context.l10n.wechat,
        bg: const Color(0xFF07C160),
        icon: const ColorFiltered(
          colorFilter: ColorFilter.mode(Colors.white, BlendMode.srcIn),
          child: WechatBrandIcon(size: 26),
        ),
      );
    }
    if (_oauthProviders.qq) {
      addCircle(
        provider: 'qq',
        tooltip: 'QQ',
        bg: isDark ? const Color(0xFF1F2430) : Colors.white,
        borderColor: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : const Color(0xFFE4E8F0),
        icon: const QqBrandIcon(size: 24),
      );
    }
    if (_oauthProviders.google) {
      addCircle(
        provider: 'google',
        tooltip: 'Google',
        bg: isDark ? const Color(0xFF1F2430) : Colors.white,
        borderColor: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : const Color(0xFFE4E8F0),
        icon: const GoogleBrandIcon(size: 23),
      );
    }
    if (_oauthProviders.github) {
      addCircle(
        provider: 'github',
        tooltip: 'GitHub',
        bg: isDark ? const Color(0xFF1F2430) : Colors.white,
        borderColor: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : const Color(0xFFE4E8F0),
        icon: const GitHubBrandIcon(size: 23),
      );
    }
    if (_oauthProviders.microsoft) {
      addCircle(
        provider: 'microsoft',
        tooltip: 'Microsoft',
        bg: isDark ? const Color(0xFF1F2430) : Colors.white,
        borderColor: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : const Color(0xFFE4E8F0),
        icon: const MicrosoftBrandIcon(size: 23),
      );
    }
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 22,
      runSpacing: 12,
      children: items,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final pad = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final brandColor = OsmiumColors.brand(isDark);
    final ctaReady =
        _canLogin && !_submitting && !_oauthBusy && _hasRequiredInput;
    final canTapCta = _canLogin && !_submitting && !_oauthBusy;

    return MiuixScaffold(
      content: (_) {
        return ColoredBox(
          color: OsmiumColors.pageBg(isDark),
          child: Stack(
            fit: StackFit.expand,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final topHeroGap = (constraints.maxHeight * 0.15).clamp(
                    52.0,
                    128.0,
                  );
                  return SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.only(bottom: keyboard),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (constraints.maxHeight - keyboard).clamp(
                          0.0,
                          double.infinity,
                        ),
                      ),
                      child: IntrinsicHeight(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            32,
                            pad.top + topHeroGap,
                            32,
                            pad.bottom + 28,
                          ),
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 380),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // Centered minimalist Osmium brand lockup
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(11),
                                        child: Image.asset(
                                          'assets/images/osmium_logo.png',
                                          width: 44,
                                          height: 44,
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        context.l10n.appTitle,
                                        style: TextStyle(
                                          fontFamily: OsmiumTheme.fontFamily,
                                          fontSize: 30,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.4,
                                          color: OsmiumColors.textPrimary(
                                            isDark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 54),

                                  // Clean frameless underline email input
                                  _MinimalUnderlineField(
                                    controller: _emailCtrl,
                                    hintText: context.l10n.email,
                                    keyboardType: TextInputType.emailAddress,
                                    textInputAction: TextInputAction.next,
                                    trailing: _emailCtrl.text.isNotEmpty
                                        ? GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () {
                                              _emailCtrl.clear();
                                              setState(() => _error = null);
                                            },
                                            child: Padding(
                                              padding: const EdgeInsets.all(6),
                                              child: Icon(
                                                Icons.cancel_rounded,
                                                size: 18,
                                                color: OsmiumColors.textMuted(
                                                  isDark,
                                                ),
                                              ),
                                            ),
                                          )
                                        : null,
                                  ),

                                  // Smooth register fields reveal
                                  OsmiumAnimatedReveal(
                                    visible: _isRegister,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        const SizedBox(height: 16),
                                        _MinimalUnderlineField(
                                          controller: _usernameCtrl,
                                          hintText: context.l10n.displayName,
                                          textInputAction: TextInputAction.next,
                                        ),
                                        if (_registrationVerifyEmail) ...[
                                          const SizedBox(height: 16),
                                          _MinimalUnderlineField(
                                            controller: _codeCtrl,
                                            hintText: context.l10n.code,
                                            keyboardType: TextInputType.number,
                                            textInputAction:
                                                TextInputAction.next,
                                            trailing: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap:
                                                  (_canLogin &&
                                                      !_sendingCode &&
                                                      _codeCooldown == 0)
                                                  ? _sendRegisterCode
                                                  : null,
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 4,
                                                      vertical: 6,
                                                    ),
                                                child: Text(
                                                  _codeCooldown > 0
                                                      ? '${_codeCooldown}s'
                                                      : context.l10n.getCode,
                                                  style: TextStyle(
                                                    fontFamily:
                                                        OsmiumTheme.fontFamily,
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w500,
                                                    color:
                                                        (_canLogin &&
                                                            !_sendingCode &&
                                                            _codeCooldown == 0)
                                                        ? brandColor
                                                        : OsmiumColors.textMuted(
                                                            isDark,
                                                          ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const EmailCodeHint(),
                                        ],
                                      ],
                                    ),
                                  ),

                                  const SizedBox(height: 16),

                                  // Clean frameless underline password input
                                  _MinimalUnderlineField(
                                    controller: _passwordCtrl,
                                    hintText: context.l10n.password,
                                    obscureText: _obscurePassword,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _submit(),
                                    trailing: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        OsmiumHaptics.selection();
                                        setState(
                                          () => _obscurePassword =
                                              !_obscurePassword,
                                        );
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.all(6),
                                        child: Icon(
                                          _obscurePassword
                                              ? Icons.visibility_off_outlined
                                              : Icons.visibility_outlined,
                                          size: 19,
                                          color: OsmiumColors.textMuted(isDark),
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Server unreachable / validation error
                                  OsmiumAnimatedReveal(
                                    visible: _authApiFailed,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 14),
                                      child: Container(
                                        padding: const EdgeInsets.fromLTRB(
                                          12,
                                          10,
                                          10,
                                          10,
                                        ),
                                        decoration: BoxDecoration(
                                          color: OsmiumColors.dangerBg(isDark),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: MiuixText(
                                                context
                                                    .l10n
                                                    .canTReachTheServerRightNowSoSigningInIsnTPossibl,
                                                style: theme.textStyles.body2,
                                                color: OsmiumColors.dangerFg(
                                                  isDark,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            MiuixTextButton(
                                              context.l10n.actionRetry,
                                              enabled: !_checkingAuthApi,
                                              onPressed: _checkAuthAvailability,
                                              minHeight: 32,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  OsmiumAnimatedReveal(
                                    visible: _error != null,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: Text(
                                        _error ?? '',
                                        style: TextStyle(
                                          fontFamily: OsmiumTheme.fontFamily,
                                          fontSize: 13,
                                          color: OsmiumColors.dangerFg(isDark),
                                        ),
                                      ),
                                    ),
                                  ),

                                  const SizedBox(height: 12),
                                  AgreementPanel(
                                    gate: _agreements,
                                    open: (document, title) => isHarmonyOS
                                        ? HarmonyPlatform.openAgreementWebView(document, title)
                                        : openAgreementWebView(context, document, title),
                                    color: brandColor,
                                    foreground: OsmiumColors.textPrimary(isDark),
                                    busy: _submitting || _oauthBusy || _sendingCode,
                                    combinedCheckboxBuilder: (value, onChanged) =>
                                        MiuixCheckbox(
                                          value: value,
                                          enabled: onChanged != null,
                                          onChanged: onChanged,
                                        ),
                                  ),
                                  const SizedBox(height: 16),

                                  // Full-width rounded-12 soft-gray-to-cobalt CTA button
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: canTapCta ? _submit : null,
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 180,
                                      ),
                                      height: 50,
                                      decoration: BoxDecoration(
                                        color: ctaReady
                                            ? OsmiumColors.brandLight
                                            : (isDark
                                                  ? const Color(0xFF232733)
                                                  : const Color(0xFFE2E6EC)),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      alignment: Alignment.center,
                                      child: (_submitting || _checkingAuthApi)
                                          ? MiuixCircularProgressIndicator(
                                              size: 20,
                                              strokeWidth: 2.2,
                                              colors:
                                                  MiuixProgressIndicatorColors(
                                                    foregroundColor: ctaReady
                                                        ? OsmiumColors.onBrand
                                                        : OsmiumColors.textMuted(
                                                            isDark,
                                                          ),
                                                    disabledForegroundColor:
                                                        Colors.white54,
                                                    backgroundColor:
                                                        const Color(0x33FFFFFF),
                                                  ),
                                            )
                                          : Text(
                                              _isRegister
                                                  ? context.l10n.signUpAndSignIn
                                                  : context.l10n.signIn3,
                                              style: TextStyle(
                                                fontFamily:
                                                    OsmiumTheme.fontFamily,
                                                fontSize: 16.5,
                                                fontWeight: FontWeight.w600,
                                                color: ctaReady
                                                    ? OsmiumColors.onBrand
                                                    : OsmiumColors.textMuted(
                                                        isDark,
                                                      ),
                                              ),
                                            ),
                                    ),
                                  ),

                                  const SizedBox(height: 18),

                                  // Clean inline links under the CTA button
                                  Wrap(
                                    alignment: WrapAlignment.center,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 16,
                                    runSpacing: 8,
                                    children: [
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          OsmiumHaptics.selection();
                                          setState(() {
                                            _isRegister = !_isRegister;
                                            if (_isRegister) {
                                              unawaited(
                                                _loadRegistrationPolicy(),
                                              );
                                            }
                                            _error = null;
                                          });
                                        },
                                        child: Text(
                                          _isRegister
                                              ? (isZh
                                                    ? '已有账号？去登录'
                                                    : context.l10n.signIn3)
                                              : context.l10n.signUp,
                                          style: TextStyle(
                                            fontFamily: OsmiumTheme.fontFamily,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w500,
                                            color: brandColor,
                                          ),
                                        ),
                                      ),
                                      if (!_isRegister) ...[
                                        Container(
                                          width: 1,
                                          height: 12,
                                          color: isDark
                                              ? const Color(0xFF343946)
                                              : const Color(0xFFD5DAE4),
                                        ),
                                        GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: canTapCta
                                              ? _openLoginKeyDialog
                                              : null,
                                          child: Text(
                                            context.l10n.signInWithALoginKey,
                                            style: TextStyle(
                                              fontFamily:
                                                  OsmiumTheme.fontFamily,
                                              fontSize: 13.5,
                                              color: canTapCta
                                                  ? OsmiumColors.textSecondary(
                                                      isDark,
                                                    )
                                                  : OsmiumColors.textMuted(
                                                      isDark,
                                                    ),
                                            ),
                                          ),
                                        ),
                                        Container(
                                          width: 1,
                                          height: 12,
                                          color: isDark
                                              ? const Color(0xFF343946)
                                              : const Color(0xFFD5DAE4),
                                        ),
                                        GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: canTapCta
                                              ? _openRecoveryDialog
                                              : null,
                                          child: Text(
                                            context.l10n.canTSignIn,
                                            style: TextStyle(
                                              fontFamily:
                                                  OsmiumTheme.fontFamily,
                                              fontSize: 13.5,
                                              color: canTapCta
                                                  ? OsmiumColors.textSecondary(
                                                      isDark,
                                                    )
                                                  : OsmiumColors.textMuted(
                                                      isDark,
                                                    ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),

                                  const Spacer(),
                                  const SizedBox(height: 36),

                                  // Bottom centered circular OAuth buttons + muted 2-line footnote
                                  if (_authApiReachable &&
                                      _oauthProviders.hasAny) ...[
                                    _buildAvailableOAuthRow(isDark),
                                    const SizedBox(height: 16),
                                  ],
                                  Text(
                                    isZh
                                        ? '登录 Osmium 账号\n同步我的设备与远控配置'
                                        : 'Sign in with your Osmium account\nto sync devices and preferences',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontFamily: OsmiumTheme.fontFamily,
                                      fontSize: 12.5,
                                      height: 1.55,
                                      color: OsmiumColors.textMuted(isDark),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              Positioned(
                top: pad.top + 6,
                right: 12,
                child: FutureBuilder<bool>(
                  future: _hasSavedAccounts,
                  builder: (context, saved) {
                    if (saved.data != true || _oauthBusy || _submitting ||
                        _sendingCode || _twoFaVisible || _loginKeyVisible) {
                      return const SizedBox.shrink();
                    }
                    return MiuixIconButton(
                      minWidth: 44,
                      minHeight: 40,
                      onPressed: () async {
                        final app = ref.read(appControllerProvider);
                        final signedIn = await showAccountPicker(context, app);
                        if (signedIn && context.mounted && Navigator.canPop(context)) {
                          Navigator.pop(context, true);
                        }
                      },
                      child: Icon(
                        Icons.switch_account_outlined,
                        size: 22,
                        semanticLabel: context.l10n.accountPickerTitle,
                        color: colors.onSurface,
                      ),
                    );
                  },
                ),
              ),
              if (Navigator.of(context).canPop())
                Positioned(
                  top: pad.top + 6,
                  left: 8,
                  child: MiuixIconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    minWidth: 40,
                    minHeight: 40,
                    child: Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 19,
                      color: colors.onSurface,
                      semanticLabel: context.l10n.back,
                    ),
                  ),
                ),
              MiuixOverlayDialog(
                show: _oauthDialogVisible,
                title: context.l10n.signInWithProvider(
                  _oauthProviderLabel(_oauthProvider),
                ),
                onDismissRequest: _cancelOAuthFlow,
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: MiuixCircularProgressIndicator(
                          size: 28,
                          strokeWidth: 2.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    MiuixText(
                      context.l10n.completeProviderAuthInBrowser(
                        _oauthProviderLabel(_oauthProvider),
                      ),
                      style: theme.textStyles.body2,
                      color: colors.onSurfaceVariantSummary,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: MiuixTextButton(
                            context.l10n.actionCancel,
                            onPressed: _cancelOAuthFlow,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: MiuixTextButton(
                            context.l10n.reopen,
                            onPressed: () {
                              final url = _oauthSession?.authorizeUrl;
                              if (url != null && url.isNotEmpty) {
                                unawaited(
                                  ref
                                      .read(platformBridgeProvider)
                                      .openExternalUrl(url),
                                );
                              }
                            },
                            colors: MiuixButtonDefaults.buttonColorsPrimary(
                              context,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _buildLoginKeyDialog(context),
              _buildTwoFaDialog(context),
              _buildRecoveryDialog(context),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLoginKeyDialog(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;

    return MiuixOverlayDialog(
      show: _loginKeyVisible,
      title: context.l10n.signInWithALoginKey,
      onDismissRequest: _dismissLoginKeyDialog,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (ref.read(accountServiceProvider).supportsDeviceKeys) ...[
              MiuixTextButton(
                context.l10n.hardwareKeySignIn,
                enabled: !_loginKeySubmitting && _canLogin,
                onPressed: () => _submitLoginKey(hardware: true),
              ),
              const SizedBox(height: 12),
            ],
            MiuixText(
              context.l10n.enterALoginKeyYouCreatedEarlierToSignInQuickly,
              style: theme.textStyles.body2,
              color: colors.onSurfaceVariantSummary,
            ),
            const SizedBox(height: 12),
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _loginKeyCtrl,
              label: context.l10n.loginKey,
              obscureText: _obscureLoginKey,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submitLoginKey(),
              trailingIcon: MiuixIconButton(
                onPressed: () {
                  OsmiumHaptics.selection();
                  setState(() => _obscureLoginKey = !_obscureLoginKey);
                },
                minWidth: 34,
                minHeight: 34,
                child: Icon(
                  _obscureLoginKey
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 18,
                  color: colors.onSurfaceVariantSummary,
                ),
              ),
            ),
            OsmiumAnimatedReveal(
              visible: _loginKeyError != null,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: OsmiumColors.dangerBg(isDark),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: MiuixText(
                    _loginKeyError ?? '',
                    style: theme.textStyles.body2,
                    color: OsmiumColors.dangerFg(isDark),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: MiuixTextButton(
                    context.l10n.actionCancel,
                    enabled: !_loginKeySubmitting,
                    onPressed: _dismissLoginKeyDialog,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixTextButton(
                    _loginKeySubmitting ? context.l10n.signingIn : context.l10n.signIn3,
                    enabled: !_loginKeySubmitting,
                    onPressed: _submitLoginKey,
                    colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTwoFaDialog(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;

    return MiuixOverlayDialog(
      show: _twoFaVisible,
      title: context.l10n.twoStepVerification,
      onDismissRequest: _dismissTwoFaDialog,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MiuixText(
              _emailFactor.selected
                  ? '${context.l10n.factorEmailSent} ${_emailFactor.destination}'
                  : context.l10n.thisAccountUses2faEnterThe6DigitCodeFromYourAuth,
              style: theme.textStyles.body2,
              color: colors.onSurfaceVariantSummary,
            ),
            const SizedBox(height: 12),
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _twoFaCtrl,
              label: _emailFactor.selected ? context.l10n.factorEmailCode : context.l10n.str6DigitAuthenticatorCode,
              enabled: !_twoFaSubmitting,
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submitTwoFa(),
            ),
            if (_emailFactor.selected) const EmailCodeHint(),
            const SizedBox(height: 10),
            if (_emailFactor.destination != null) ...[
              MiuixTextButton(
                _emailFactor.selected ? context.l10n.factorPhoneUseCode : context.l10n.factorEmailExisting,
                enabled: !_twoFaSubmitting,
                onPressed: () {
                  if (_twoFaSubmitting) return;
                  _twoFaCtrl.clear();
                  setState(() {
                    _emailFactor.selected = !_emailFactor.selected;
                    _twoFaError = null;
                  });
                },
              ),
              const SizedBox(height: 8),
            ],
            MiuixTextButton(
              _emailFactor.seconds > 0
                  ? '${context.l10n.factorEmailRetry} (${_emailFactor.seconds}s)'
                  : _emailFactor.destination == null ? context.l10n.factorEmailSend : context.l10n.factorEmailRetry,
              enabled: !_twoFaSubmitting && _emailFactor.seconds == 0,
              onPressed: _sendTwoFaEmail,
            ),
            OsmiumAnimatedReveal(
              visible: _twoFaError != null,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: OsmiumColors.dangerBg(isDark),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: MiuixText(
                    _twoFaError ?? '',
                    style: theme.textStyles.body2,
                    color: OsmiumColors.dangerFg(isDark),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: MiuixTextButton(
                    context.l10n.actionCancel,
                    enabled: !_twoFaSubmitting,
                    onPressed: _dismissTwoFaDialog,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixTextButton(
                    _twoFaSubmitting ? context.l10n.verifying : context.l10n.verifyAndSignIn,
                    enabled: !_twoFaSubmitting,
                    onPressed: _submitTwoFa,
                    colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecoveryDialog(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    final ch = _selectedRecoveryChannel;
    final isRecChannel = ch?.isRecovery == true;
    final isLoginAction = isRecChannel && _recoveryActionLogin;

    return MiuixOverlayDialog(
      show: _recoveryVisible,
      title: context.l10n.recoverAccount,
      onDismissRequest: _dismissRecoveryDialog,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_recoveryStep == 0) ...[
              MiuixText(
                context.l10n.enterYourAccountOrRecoveryEmail,
                style: theme.textStyles.body2,
                color: colors.onSurfaceVariantSummary,
              ),
              const SizedBox(height: 12),
              OsmiumTextField(
                cornerRadius: OsmiumFieldDefaults.cornerRadius,
                insideMargin: OsmiumFieldDefaults.floatingMargin,
                controller: _recoveryLookupCtrl,
                label: context.l10n.emailAddress,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitRecoveryLookup(),
              ),
            ] else if (_recoveryStep == 1) ...[
              if (_recoveryChannels.length > 1) ...[
                MiuixText(
                  context.l10n.verifyEmail,
                  style: theme.textStyles.footnote1,
                  color: colors.onSurfaceVariantSummary,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    for (var i = 0; i < _recoveryChannels.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(
                        child: MiuixTextButton(
                          _recoveryChannels[i].isRecovery ? context.l10n.recoveryEmail : context.l10n.primaryEmail,
                          onPressed: () {
                            setState(() {
                              _recoveryChannelIdx = i;
                              if (!_recoveryChannels[i].isRecovery) {
                                _recoveryActionLogin = false;
                              }
                              _recoveryConfirmEmailCtrl.clear();
                              _recoveryError = null;
                            });
                          },
                          minHeight: 36,
                          colors: i == _recoveryChannelIdx
                              ? MiuixButtonDefaults.buttonColorsPrimary(context)
                              : null,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
              ],
              if (isRecChannel) ...[
                MiuixText(
                  context.l10n.verifyToContinue,
                  style: theme.textStyles.footnote1,
                  color: colors.onSurfaceVariantSummary,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: MiuixTextButton(
                        context.l10n.resetPassword,
                        onPressed: () =>
                            setState(() => _recoveryActionLogin = false),
                        minHeight: 36,
                        colors: !_recoveryActionLogin
                            ? MiuixButtonDefaults.buttonColorsPrimary(context)
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: MiuixTextButton(
                        context.l10n.signIn2,
                        onPressed: () =>
                            setState(() => _recoveryActionLogin = true),
                        minHeight: 36,
                        colors: _recoveryActionLogin
                            ? MiuixButtonDefaults.buttonColorsPrimary(context)
                            : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              MiuixText(
                context.l10n.receiveEmailAt(ch?.masked ?? ''),
                style: theme.textStyles.body2,
                color: colors.onSurface,
              ),
              const SizedBox(height: 10),
              OsmiumTextField(
                cornerRadius: OsmiumFieldDefaults.cornerRadius,
                insideMargin: OsmiumFieldDefaults.floatingMargin,
                controller: _recoveryConfirmEmailCtrl,
                label: context.l10n.confirmFullEmail,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _sendRecoveryCode(advanceOnSuccess: true),
              ),
            ] else ...[
              MiuixText(
                context.l10n.codeSentTo(ch?.masked ?? ''),
                style: theme.textStyles.body2,
                color: colors.onSurfaceVariantSummary,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OsmiumTextField(
                      cornerRadius: OsmiumFieldDefaults.cornerRadius,
                      insideMargin: OsmiumFieldDefaults.floatingMargin,
                      controller: _recoveryOtpCtrl,
                      label: context.l10n.str6DigitEmailCode,
                      keyboardType: TextInputType.number,
                      textInputAction: isLoginAction
                          ? TextInputAction.done
                          : TextInputAction.next,
                      onSubmitted: isLoginAction
                          ? (_) => _submitRecoveryConfirm()
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  MiuixTextButton(
                    _recoveryCooldown > 0
                        ? '${_recoveryCooldown}s'
                        : (_recoverySendingCode ? '…' : context.l10n.resend),
                    enabled: !_recoverySendingCode && _recoveryCooldown == 0,
                    onPressed: () => _sendRecoveryCode(advanceOnSuccess: false),
                    minHeight: 44,
                  ),
                ],
              ),
              const EmailCodeHint(),
              if (!isLoginAction) ...[
                const SizedBox(height: 10),
                OsmiumTextField(
                  cornerRadius: OsmiumFieldDefaults.cornerRadius,
                  insideMargin: OsmiumFieldDefaults.floatingMargin,
                  controller: _recoveryNewPwdCtrl,
                  label: context.l10n.newPassword8128Characters,
                  obscureText: _obscureRecPwd,
                  textInputAction: TextInputAction.next,
                  trailingIcon: MiuixIconButton(
                    onPressed: () =>
                        setState(() => _obscureRecPwd = !_obscureRecPwd),
                    minWidth: 34,
                    minHeight: 34,
                    child: Icon(
                      _obscureRecPwd
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 18,
                      color: colors.onSurfaceVariantSummary,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                OsmiumTextField(
                  cornerRadius: OsmiumFieldDefaults.cornerRadius,
                  insideMargin: OsmiumFieldDefaults.floatingMargin,
                  controller: _recoveryConfirmPwdCtrl,
                  label: context.l10n.confirmNewPassword,
                  obscureText: _obscureRecConfirmPwd,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submitRecoveryConfirm(),
                  trailingIcon: MiuixIconButton(
                    onPressed: () => setState(
                      () => _obscureRecConfirmPwd = !_obscureRecConfirmPwd,
                    ),
                    minWidth: 34,
                    minHeight: 34,
                    child: Icon(
                      _obscureRecConfirmPwd
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 18,
                      color: colors.onSurfaceVariantSummary,
                    ),
                  ),
                ),
              ],
            ],
            OsmiumAnimatedReveal(
              visible: _recoveryError != null,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: OsmiumColors.dangerBg(isDark),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: MiuixText(
                    _recoveryError ?? '',
                    style: theme.textStyles.body2,
                    color: OsmiumColors.dangerFg(isDark),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: MiuixTextButton(
                    _recoveryStep == 0 ? context.l10n.actionCancel : context.l10n.back2,
                    enabled: !_recoverySubmitting && !_recoverySendingCode,
                    onPressed: () {
                      if (_recoveryStep == 0) {
                        _dismissRecoveryDialog();
                      } else {
                        setState(() {
                          _recoveryStep -= 1;
                          _recoveryError = null;
                        });
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixTextButton(
                    _recoveryStep == 0
                        ? (_recoverySubmitting ? context.l10n.lookingUp : context.l10n.next)
                        : (_recoveryStep == 1
                              ? (_recoverySendingCode
                                    ? context.l10n.sending
                                    : (_recoveryCooldown > 0
                                          ? '${_recoveryCooldown}s'
                                          : context.l10n.sendCode))
                              : (_recoverySubmitting
                                    ? context.l10n.submitting
                                    : (isLoginAction ? context.l10n.signIn3 : context.l10n.resetPassword))),
                    enabled:
                        !_recoverySubmitting &&
                        !_recoverySendingCode &&
                        (_recoveryStep != 1 || _recoveryCooldown == 0),
                    onPressed: () {
                      if (_recoveryStep == 0) {
                        _submitRecoveryLookup();
                      } else if (_recoveryStep == 1) {
                        _sendRecoveryCode(advanceOnSuccess: true);
                      } else {
                        _submitRecoveryConfirm();
                      }
                    },
                    colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MinimalUnderlineField extends StatefulWidget {
  const _MinimalUnderlineField({
    required this.controller,
    required this.hintText,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.onSubmitted,
    this.trailing,
  });

  final TextEditingController controller;
  final String hintText;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;

  @override
  State<_MinimalUnderlineField> createState() => _MinimalUnderlineFieldState();
}

class _MinimalUnderlineFieldState extends State<_MinimalUnderlineField> {
  final FocusNode _focus = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted && _focused != _focus.hasFocus) {
      setState(() => _focused = _focus.hasFocus);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lineColor = _focused
        ? OsmiumColors.brand(isDark)
        : (isDark ? const Color(0xFF2D3240) : const Color(0xFFDCE1EB));

    return Material(
      type: MaterialType.transparency,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: lineColor, width: _focused ? 1.5 : 1.0),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focus,
                obscureText: widget.obscureText,
                keyboardType: widget.keyboardType,
                textInputAction: widget.textInputAction,
                onSubmitted: widget.onSubmitted,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                  color: OsmiumColors.textPrimary(isDark),
                ),
                cursorColor: OsmiumColors.brand(isDark),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  hintText: widget.hintText,
                  hintStyle: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w400,
                    color: OsmiumColors.textMuted(isDark),
                  ),
                ),
              ),
            ),
            ?widget.trailing,
          ],
        ),
      ),
    );
  }
}

class _OAuthCircleButton extends StatelessWidget {
  const _OAuthCircleButton({
    required this.tooltip,
    required this.backgroundColor,
    this.borderColor,
    required this.icon,
    required this.enabled,
    required this.onPressed,
  });

  final String tooltip;
  final Color backgroundColor;
  final Color? borderColor;
  final Widget icon;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: MiuixPressable(
          enabled: enabled,
          onPressed: enabled ? onPressed : null,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: backgroundColor,
              shape: BoxShape.circle,
              border: borderColor != null
                  ? Border.all(color: borderColor!, width: 1)
                  : null,
              boxShadow: const [
                BoxShadow(
                  color: Color(0x14000000),
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: icon,
          ),
        ),
      ),
    );
  }
}

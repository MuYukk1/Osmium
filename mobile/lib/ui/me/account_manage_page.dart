import 'dart:async';

import 'package:osmium_network/apple_authorization.dart';
import 'package:osmium_network/hardware_keys.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/ui/auth/factor_dialogs.dart';
import 'package:osmium_mobile/ui/auth/phone_approvals.dart';
import 'package:flutter/material.dart';
import 'package:osmium_message_center/osmium_message_center.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/captcha_webview_page.dart';
import 'package:osmium_mobile/ui/me/avatar_preview_page.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/widgets/osmium_motion_widgets.dart';
import 'package:osmium_mobile/ui/widgets/social_brand_icons.dart';

/// Dedicated Account & Security management page opened from "我的账号 >"
/// or "账号与安全" on the Me tab. Preserves every account operation (avatar,
/// nickname, email, recovery email, sign-in password, login keys, OAuth links).
class AccountManagePage extends ConsumerStatefulWidget {
  const AccountManagePage({super.key});

  @override
  ConsumerState<AccountManagePage> createState() => _AccountManagePageState();
}

class _AccountManagePageState extends ConsumerState<AccountManagePage> {
  final TextEditingController _nicknameCtrl = TextEditingController();
  final TextEditingController _emailPasswordCtrl = TextEditingController();
  final TextEditingController _currentEmailCtrl = TextEditingController();
  final TextEditingController _newEmailCtrl = TextEditingController();
  final TextEditingController _emailCodeCtrl = TextEditingController();
  final TextEditingController _setPwdConfirmEmailCtrl = TextEditingController();
  final TextEditingController _setPwdCodeCtrl = TextEditingController();
  final TextEditingController _setPwdNewCtrl = TextEditingController();
  final TextEditingController _setPwdConfirmCtrl = TextEditingController();
  final TextEditingController _keyNameCtrl = TextEditingController();
  final TextEditingController _keyConfirmEmailCtrl = TextEditingController();
  final TextEditingController _keyOtpCtrl = TextEditingController();
  final TextEditingController _recPwdCtrl = TextEditingController();
  final TextEditingController _recCurrentEmailCtrl = TextEditingController();
  final TextEditingController _recNewEmailCtrl = TextEditingController();
  final TextEditingController _recOtpCtrl = TextEditingController();

  bool _avatarBusy = false;
  String? _accountError;
  String? _accountSuccess;
  Timer? _accountSuccessTimer;

  bool _oauthBindBusy = false;
  bool _oauthBindDialogVisible = false;
  bool _oauthBindPolling = false;
  String _oauthBindProvider = '';
  OAuthStartData? _oauthBindSession;
  Timer? _oauthBindPollTimer;
  StreamSubscription<String>? _oauthBindDeepLinkSub;

  bool _oauthUnbindVisible = false;
  bool _oauthUnbindSubmitting = false;
  String _oauthUnbindProvider = '';

  bool _nicknameVisible = false;
  bool _nicknameSubmitting = false;
  String? _nicknameError;

  bool _emailVisible = false;
  bool _emailSubmitting = false;
  bool _emailSendingCode = false;
  bool _obscureEmailPassword = true;
  int _emailCodeCooldown = 0;
  Timer? _emailCooldownTimer;
  String? _emailError;

  bool _setPwdVisible = false;
  bool _setPwdSubmitting = false;
  bool _setPwdSendingCode = false;
  bool _obscureSetPwd = true;
  bool _obscureSetPwdConfirm = true;
  int _setPwdCodeCooldown = 0;
  Timer? _setPwdCooldownTimer;
  String? _setPwdError;

  bool _loginKeysVisible = false;
  bool _loginKeysLoading = false;
  List<LoginKeyItemDto> _loginKeys = const [];
  int _loginKeysMax = 10;
  String? _loginKeysError;
  final Set<String> _deletingKeyIds = <String>{};

  bool _createKeyVisible = false;
  bool _createKeySubmitting = false;
  bool _createKeySendingCode = false;
  int _createKeyCooldown = 0;
  Timer? _createKeyCooldownTimer;
  String? _createKeyError;

  bool _createdKeyVisible = false;
  String _createdKeyValue = '';
  bool _createdKeyCopied = false;

  bool _recEmailVisible = false;
  bool _recEmailRemoveMode = false;
  bool _recEmailSubmitting = false;
  bool _recEmailSendingCode = false;
  bool _obscureRecPwd = true;
  int _recEmailCooldown = 0;
  Timer? _recEmailCooldownTimer;
  String? _recEmailError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final app = ref.read(appControllerProvider);
      if (app.isLoggedIn && app.oauthBindings == null) {
        unawaited(app.refreshOAuthBindings());
      }
    });
  }

  @override
  void dispose() {
    _stopOAuthBindPolling(cancelRemote: true);
    _accountSuccessTimer?.cancel();
    _emailCooldownTimer?.cancel();
    _setPwdCooldownTimer?.cancel();
    _createKeyCooldownTimer?.cancel();
    _recEmailCooldownTimer?.cancel();
    _nicknameCtrl.dispose();
    _emailPasswordCtrl.dispose();
    _currentEmailCtrl.dispose();
    _newEmailCtrl.dispose();
    _emailCodeCtrl.dispose();
    _setPwdConfirmEmailCtrl.dispose();
    _setPwdCodeCtrl.dispose();
    _setPwdNewCtrl.dispose();
    _setPwdConfirmCtrl.dispose();
    _keyNameCtrl.dispose();
    _keyConfirmEmailCtrl.dispose();
    _keyOtpCtrl.dispose();
    _recPwdCtrl.dispose();
    _recCurrentEmailCtrl.dispose();
    _recNewEmailCtrl.dispose();
    _recOtpCtrl.dispose();
    super.dispose();
  }

  String _oauthProviderLabel(String provider) => switch (provider) {
    'google' => 'Google',
    'github' => 'GitHub',
    'microsoft' => 'Microsoft',
    'apple' => 'Apple',
    'qq' => 'QQ',
    'wechat' => context.l10n.wechat,
    _ => provider,
  };

  void _showAccountSuccess(String message) {
    _accountSuccessTimer?.cancel();
    setState(() {
      _accountError = null;
      _accountSuccess = message;
    });
    _accountSuccessTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _accountSuccess = null);
    });
  }

  void _stopOAuthBindPolling({required bool cancelRemote}) {
    _oauthBindPollTimer?.cancel();
    _oauthBindPollTimer = null;
    _oauthBindDeepLinkSub?.cancel();
    _oauthBindDeepLinkSub = null;
    _oauthBindPolling = false;
    final sess = _oauthBindSession;
    _oauthBindSession = null;
    if (cancelRemote && sess != null) {
      unawaited(
        ref
            .read(accountServiceProvider)
            .cancelOAuthLogin(state: sess.state, pollSecret: sess.pollSecret),
      );
    }
  }

  void _cancelOAuthBindFlow() {
    _stopOAuthBindPolling(cancelRemote: true);
    if (mounted) {
      setState(() {
        _oauthBindDialogVisible = false;
        _oauthBindBusy = false;
      });
    }
  }

  void _handleOAuthBindingTap(String provider) {
    if (_oauthBindBusy || _oauthUnbindSubmitting) return;
    final app = ref.read(appControllerProvider);
    final acct = app.account;
    final bindings = app.oauthBindings;
    if (!app.isLoggedIn ||
        acct == null ||
        acct.locked ||
        !app.isProfileComplete ||
        bindings == null) {
      return;
    }
    if (bindings.isBound(provider)) {
      _openOAuthUnbindDialog(provider);
    } else if (bindings.isAvailable(provider)) {
      unawaited(_startOAuthBind(provider));
    }
  }

  Future<void> _startOAuthBind(String provider) async {
    if (_oauthBindBusy) return;
    OsmiumHaptics.selection();
    setState(() {
      _oauthBindBusy = true;
      _oauthBindProvider = provider;
      _accountError = null;
      _accountSuccess = null;
    });

    final res = await ref.read(appControllerProvider).startOAuthBind(provider);
    if (!mounted) return;
    if (!res.ok || res.data == null ||
        (!res.data!.usesNativeApple && res.data!.authorizeUrl.isEmpty)) {
      setState(() {
        _oauthBindBusy = false;
        _accountError = res.message.isNotEmpty
            ? res.message
            : context.l10n.couldnTStartLinkingPleaseTryAgain;
      });
      return;
    }

    final session = res.data!;
    _stopOAuthBindPolling(cancelRemote: false);
    _oauthBindSession = session;

    if (session.usesNativeApple) {
      final service = ref.read(accountServiceProvider);
      final outcome = await service.authorizeNativeApple(
        session,
        stillActive: () => mounted && _oauthBindSession == session,
      );
      if (!mounted || _oauthBindSession != session) return;
      if (outcome == AppleAuthorizationResult.submitted) {
        await _pollOAuthBindOnce();
        if (!mounted || _oauthBindSession != session) return;
      }
      _stopOAuthBindPolling(cancelRemote: true);
      setState(() {
        _oauthBindBusy = false;
        if (outcome != AppleAuthorizationResult.cancelled) {
          _accountError = context.l10n.authorizationWasnTCompletedPleaseTryAgain;
        }
      });
      return;
    }

    final bridge = ref.read(platformBridgeProvider);
    final opened = await bridge.openExternalUrl(session.authorizeUrl);
    if (!mounted) return;
    if (!opened) {
      _stopOAuthBindPolling(cancelRemote: true);
      setState(() {
        _oauthBindBusy = false;
        _accountError =
            context.l10n.couldnTOpenTheBrowserCheckYourDefaultBrowserSett;
      });
      return;
    }

    setState(() => _oauthBindDialogVisible = true);
    _oauthBindDeepLinkSub = bridge.deepLinks.listen((link) {
      if (link.toLowerCase().startsWith('osmium://oauth-done')) {
        unawaited(_pollOAuthBindOnce());
      }
    });

    final intervalMs = session.pollIntervalMs.clamp(1000, 3000);
    _oauthBindPollTimer = Timer.periodic(
      Duration(milliseconds: intervalMs),
      (_) => unawaited(_pollOAuthBindOnce()),
    );
  }

  Future<void> _pollOAuthBindOnce() async {
    final session = _oauthBindSession;
    if (session == null || _oauthBindPolling || !mounted) return;
    _oauthBindPolling = true;
    try {
      final accountSvc = ref.read(accountServiceProvider);
      final res = await accountSvc.pollOAuthStatus(
        pollUrl: session.pollUrl,
        pollSecret: session.pollSecret,
      );
      if (!mounted || _oauthBindSession?.state != session.state) return;

      if (res.ok && res.data != null) {
        if (res.data!.state == 'completed' && res.data!.bound) {
          _stopOAuthBindPolling(cancelRemote: false);
          final label = _oauthProviderLabel(_oauthBindProvider);
          await ref.read(appControllerProvider).refreshOAuthBindings();
          if (!mounted) return;
          setState(() {
            _oauthBindDialogVisible = false;
            _oauthBindBusy = false;
          });
          OsmiumHaptics.confirm();
          _showAccountSuccess(OsmiumI18n.current.linkedProviderAccount(label));
        }
        return;
      }

      if (res.httpStatusCode > 0) {
        _stopOAuthBindPolling(cancelRemote: false);
        unawaited(ref.read(appControllerProvider).refreshOAuthBindings());
        setState(() {
          _oauthBindDialogVisible = false;
          _oauthBindBusy = false;
          _accountError = res.message.isNotEmpty
              ? res.message
              : context.l10n.accountLinkingWasnTCompletedPleaseTryAgain;
        });
      }
    } finally {
      _oauthBindPolling = false;
    }
  }

  void _openOAuthUnbindDialog(String provider) {
    OsmiumHaptics.selection();
    setState(() {
      _oauthUnbindProvider = provider;
      _oauthUnbindSubmitting = false;
      _oauthUnbindVisible = true;
    });
  }

  void _dismissOAuthUnbindDialog() {
    if (!_oauthUnbindVisible || _oauthUnbindSubmitting) return;
    setState(() => _oauthUnbindVisible = false);
  }

  Future<void> _confirmOAuthUnbind() async {
    if (_oauthUnbindSubmitting) return;
    final provider = _oauthUnbindProvider;
    final label = _oauthProviderLabel(provider);
    setState(() => _oauthUnbindSubmitting = true);
    try {
      final res = await ref
          .read(appControllerProvider)
          .unbindOAuthProvider(provider);
      if (!mounted) return;
      setState(() {
        _oauthUnbindSubmitting = false;
        _oauthUnbindVisible = false;
      });
      if (res.ok) {
        OsmiumHaptics.confirm();
        _showAccountSuccess(OsmiumI18n.current.unlinkedProviderAccount(label));
      } else {
        setState(
          () => _accountError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTUnlinkTheAccount,
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _oauthUnbindSubmitting = false;
          _oauthUnbindVisible = false;
          _accountError = context.l10n.couldnTUnlinkTheAccount;
        });
      }
    }
  }

  Future<void> _clearAvatar() async {
    final app = ref.read(appControllerProvider);
    final scope = app.accountService.requestScope;
    final avatar = app.account?.avatarData;
    if (_avatarBusy || scope == null || avatar == null || !app.isProfileComplete) {
      return;
    }
    setState(() => _avatarBusy = true);
    try {
      final confirmed = await showMiuixConfirmDialog(
        context: context,
        title: context.l10n.removeAvatar,
        message: context.l10n.removeAvatarConfirm,
        confirmLabel: context.l10n.remove,
        destructive: true,
      );
      if (!confirmed ||
          !mounted ||
          app.accountService.requestScope != scope ||
          app.account?.avatarData != avatar ||
          !app.isProfileComplete) {
        return;
      }
      OsmiumHaptics.confirm();
      setState(() => _accountError = null);
      final res = await app.updateAccountProfile(clearAvatar: true);
      if (!mounted || app.accountService.requestScope != scope) return;
      if (!res.ok) {
        setState(
          () => _accountError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTRemoveTheAvatar,
        );
      }
    } catch (_) {
      if (mounted && app.accountService.requestScope == scope) {
        setState(() => _accountError = context.l10n.couldnTRemoveTheAvatar);
      }
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  void _openNicknameDialog(String currentName) {
    if (!ref.read(appControllerProvider).isProfileComplete) return;
    OsmiumHaptics.selection();
    _nicknameCtrl.text = currentName;
    _nicknameCtrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: currentName.length,
    );
    setState(() {
      _nicknameError = null;
      _nicknameVisible = true;
    });
  }

  void _dismissNicknameDialog() {
    if (!_nicknameVisible) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _nicknameVisible = false;
      _nicknameSubmitting = false;
      _nicknameError = null;
    });
  }

  Future<void> _saveNickname() async {
    if (_nicknameSubmitting) return;
    final trimmed = _nicknameCtrl.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _nicknameError = context.l10n.enterADisplayName);
      return;
    }
    setState(() {
      _nicknameSubmitting = true;
      _nicknameError = null;
    });
    try {
      final res = await ref
          .read(appControllerProvider)
          .updateAccountProfile(username: trimmed);
      if (!mounted) return;
      if (res.ok) {
        OsmiumHaptics.confirm();
        _dismissNicknameDialog();
      } else {
        setState(
          () => _nicknameError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTChangeTheDisplayName,
        );
      }
    } finally {
      if (mounted) setState(() => _nicknameSubmitting = false);
    }
  }

  void _openChangeEmailDialog() {
    final acct = ref.read(appControllerProvider).account;
    if (acct != null && acct.hasEmail && !acct.hasPassword) return;
    OsmiumHaptics.selection();
    _emailPasswordCtrl.clear();
    _currentEmailCtrl.clear();
    _newEmailCtrl.clear();
    _emailCodeCtrl.clear();
    setState(() {
      _emailError = null;
      _obscureEmailPassword = true;
      _emailVisible = true;
    });
  }

  void _dismissChangeEmailDialog() {
    if (!_emailVisible) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _emailVisible = false;
      _emailSubmitting = false;
      _emailSendingCode = false;
      _emailError = null;
    });
  }

  void _startEmailCooldown() {
    _emailCooldownTimer?.cancel();
    setState(() => _emailCodeCooldown = 60);
    _emailCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_emailCodeCooldown <= 1) {
        timer.cancel();
        setState(() => _emailCodeCooldown = 0);
      } else {
        setState(() => _emailCodeCooldown -= 1);
      }
    });
  }

  Future<void> _sendChangeEmailCode() async {
    if (_emailSendingCode || _emailCodeCooldown > 0) return;
    final app = ref.read(appControllerProvider);
    final acct = app.account;
    final isAddEmail = acct != null && !acct.hasEmail && !acct.hasPassword;
    final password = isAddEmail ? null : _emailPasswordCtrl.text;
    final currentEmail = isAddEmail ? null : _currentEmailCtrl.text.trim();
    final newEmail = _newEmailCtrl.text.trim();
    if (!isAddEmail && (password == null || password.isEmpty)) {
      setState(() => _emailError = context.l10n.enterYourCurrentPassword);
      return;
    }
    if (!isAddEmail &&
        (currentEmail == null ||
            currentEmail.isEmpty ||
            !currentEmail.contains('@'))) {
      setState(() => _emailError = context.l10n.enterYourCurrentFullEmail);
      return;
    }
    if (newEmail.isEmpty || !newEmail.contains('@')) {
      setState(
        () => _emailError = isAddEmail
            ? context.l10n.enterAValidEmailAddress
            : context.l10n.enterAValidNewEmail,
      );
      return;
    }
    setState(() {
      _emailSendingCode = true;
      _emailError = null;
    });
    try {
      final res = await app.startChangeEmailSendCode(
        password: password,
        currentEmail: currentEmail,
        newEmail: newEmail,
      );
      if (!mounted) return;
      if (res.needsCaptcha && res.challenge != null) {
        final verified = await Navigator.of(context).push<Map<String, dynamic>>(
          MaterialPageRoute(
            builder: (_) => CaptchaWebViewPage(
              challenge: res.challenge!,
              accountService: ref.read(accountServiceProvider),
            ),
          ),
        );
        if (!mounted) return;
        if (verified != null) _startEmailCooldown();
        return;
      }
      if (res.ok) {
        _startEmailCooldown();
      } else {
        setState(
          () => _emailError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTSend,
        );
      }
    } finally {
      if (mounted) setState(() => _emailSendingCode = false);
    }
  }

  Future<void> _confirmChangeEmail() async {
    if (_emailSubmitting) return;
    final app = ref.read(appControllerProvider);
    final acct = app.account;
    final isAddEmail = acct != null && !acct.hasEmail && !acct.hasPassword;
    final password = isAddEmail ? null : _emailPasswordCtrl.text;
    final newEmail = _newEmailCtrl.text.trim();
    final code = _emailCodeCtrl.text.trim();
    if (!isAddEmail && (password == null || password.isEmpty)) {
      setState(() => _emailError = context.l10n.enterYourCurrentPassword);
      return;
    }
    if (newEmail.isEmpty || !newEmail.contains('@')) {
      setState(
        () => _emailError = isAddEmail
            ? context.l10n.enterAValidEmailAddress
            : context.l10n.enterAValidNewEmail,
      );
      return;
    }
    if (code.isEmpty) {
      setState(() => _emailError = context.l10n.enterTheCode);
      return;
    }
    setState(() {
      _emailSubmitting = true;
      _emailError = null;
    });
    try {
      final res = await app.confirmChangeEmail(
        password: password,
        newEmail: newEmail,
        code: code,
      );
      if (!mounted) return;
      if (res.ok) {
        OsmiumHaptics.confirm();
        _dismissChangeEmailDialog();
      } else {
        setState(
          () => _emailError = res.message.isNotEmpty
              ? res.message
              : (isAddEmail
                    ? context.l10n.couldnTBindTheEmail
                    : context.l10n.couldnTChangeTheEmail),
        );
      }
    } finally {
      if (mounted) setState(() => _emailSubmitting = false);
    }
  }

  void _openSetPasswordDialog() {
    final acct = ref.read(appControllerProvider).account;
    if (acct == null || !acct.hasEmail || acct.hasPassword) return;
    OsmiumHaptics.selection();
    _setPwdConfirmEmailCtrl.clear();
    _setPwdCodeCtrl.clear();
    _setPwdNewCtrl.clear();
    _setPwdConfirmCtrl.clear();
    setState(() {
      _setPwdError = null;
      _obscureSetPwd = true;
      _obscureSetPwdConfirm = true;
      _setPwdVisible = true;
    });
  }

  void _dismissSetPasswordDialog() {
    if (!_setPwdVisible) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _setPwdVisible = false;
      _setPwdSubmitting = false;
      _setPwdSendingCode = false;
      _setPwdError = null;
    });
  }

  void _startSetPwdCooldown() {
    _setPwdCooldownTimer?.cancel();
    setState(() => _setPwdCodeCooldown = 60);
    _setPwdCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_setPwdCodeCooldown <= 1) {
        timer.cancel();
        setState(() => _setPwdCodeCooldown = 0);
      } else {
        setState(() => _setPwdCodeCooldown -= 1);
      }
    });
  }

  Future<void> _sendSetPasswordCode() async {
    if (_setPwdSendingCode || _setPwdCodeCooldown > 0) return;
    final confirmEmail = _setPwdConfirmEmailCtrl.text.trim();
    if (confirmEmail.isEmpty || !confirmEmail.contains('@')) {
      setState(() => _setPwdError = context.l10n.enterYourFullEmail);
      return;
    }
    setState(() {
      _setPwdSendingCode = true;
      _setPwdError = null;
    });
    try {
      final res = await ref
          .read(appControllerProvider)
          .startSetPasswordSendCode(confirmEmail: confirmEmail);
      if (!mounted) return;
      if (res.needsCaptcha && res.challenge != null) {
        final verified = await Navigator.of(context).push<Map<String, dynamic>>(
          MaterialPageRoute(
            builder: (_) => CaptchaWebViewPage(
              challenge: res.challenge!,
              accountService: ref.read(accountServiceProvider),
            ),
          ),
        );
        if (!mounted) return;
        if (verified != null) _startSetPwdCooldown();
        return;
      }
      if (res.ok) {
        _startSetPwdCooldown();
      } else {
        setState(
          () => _setPwdError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTSend,
        );
      }
    } finally {
      if (mounted) setState(() => _setPwdSendingCode = false);
    }
  }

  Future<void> _confirmSetPassword() async {
    if (_setPwdSubmitting) return;
    final code = _setPwdCodeCtrl.text.trim();
    final newPwd = _setPwdNewCtrl.text;
    final confirmPwd = _setPwdConfirmCtrl.text;
    if (code.length != 6) {
      setState(() => _setPwdError = context.l10n.enterThe6DigitEmailCode);
      return;
    }
    if (newPwd.length < 8 || newPwd.length > 128) {
      setState(
        () => _setPwdError = context.l10n.passwordMustBe8To128Characters,
      );
      return;
    }
    if (newPwd != confirmPwd) {
      setState(() => _setPwdError = context.l10n.thePasswordsDonTMatch);
      return;
    }
    setState(() {
      _setPwdSubmitting = true;
      _setPwdError = null;
    });
    try {
      final res = await ref
          .read(appControllerProvider)
          .confirmSetPassword(code: code, newPassword: newPwd);
      if (!mounted) return;
      if (res.ok) {
        OsmiumHaptics.confirm();
        _dismissSetPasswordDialog();
      } else {
        setState(
          () => _setPwdError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTSetThePassword,
        );
      }
    } finally {
      if (mounted) setState(() => _setPwdSubmitting = false);
    }
  }

  String _formatKeyTime(int rawTs) {
    if (rawTs <= 0) return '';
    final ms = rawTs > 100000000000 ? rawTs : rawTs * 1000;
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    String pad2(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${pad2(dt.month)}-${pad2(dt.day)}';
  }

  bool _factorBusy = false;

  Future<void> _manageSecurity({required bool phone}) async {
    if (_factorBusy) return;
    final service = ref.read(accountServiceProvider);
    if (!service.supportsDeviceKeys || !service.isLoggedIn || service.session?.locked != false) return;
    final identity = ref.read(appControllerProvider).identity;
    final owner = service.session?.userId;
    final l = context.l10n;
    setState(() => _factorBusy = true);
    try {
      if (phone) {
        await manageApprovalPhone(context, service, identity, ref.read(phoneApprovalsProvider));
      } else {
        await addHardwareKey(context, service, identity.deviceName);
      }
    } on HardwareKeyCancelled {
      return;
    } catch (error) {
      if (!mounted || owner != service.session?.userId) return;
      await showMiuixAlertDialog(
        context: context,
        title: phone ? l.factorPhoneTitle : l.hardwareKeyTitle,
        message: error is FormatException ? error.message : phone ? l.factorFailed : l.hardwareKeyFailed,
      );
    } finally {
      if (mounted) setState(() => _factorBusy = false);
    }
  }

  void _openLoginKeysDialog() {
    final app = ref.read(appControllerProvider);
    final acct = app.account;
    if (!app.isLoggedIn || acct == null || acct.locked) return;
    OsmiumHaptics.selection();
    setState(() {
      _loginKeysError = null;
      _loginKeysVisible = true;
    });
    unawaited(_reloadLoginKeys());
  }

  void _dismissLoginKeysDialog() {
    if (!_loginKeysVisible) return;
    setState(() {
      _loginKeysVisible = false;
      _loginKeysError = null;
    });
  }

  Future<void> _reloadLoginKeys() async {
    if (!mounted) return;
    setState(() {
      _loginKeysLoading = true;
      _loginKeysError = null;
    });
    try {
      final res = await ref.read(accountServiceProvider).fetchLoginKeys();
      if (!mounted) return;
      if (res.ok && res.data != null) {
        setState(() {
          _loginKeys = res.data!.keys;
          _loginKeysMax = res.data!.maxKeys;
        });
      } else {
        setState(
          () => _loginKeysError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTGetTheLoginKey,
        );
      }
    } finally {
      if (mounted) setState(() => _loginKeysLoading = false);
    }
  }

  Future<void> _renameHardwareKey(LoginKeyItemDto item) async {
    final service = ref.read(accountServiceProvider);
    final owner = service.feedbackUserId;
    if (owner == null || _deletingKeyIds.contains(item.id)) return;
    final label = await showMiuixInputDialog(
      context: context,
      title: context.l10n.rename,
      initialValue: item.name,
      hintText: context.l10n.hardwareKeyLabel,
      validator: (value) => value.trim().isEmpty || value.trim().length > 40
          ? context.l10n.hardwareKeyNameLimit
          : null,
    );
    if (!mounted || label == null || label.trim() == item.name ||
        owner != service.feedbackUserId) {
      return;
    }
    setState(() {
      _deletingKeyIds.add(item.id);
      _loginKeysError = null;
    });
    try {
      await service.renameHardwareKey(item.id, label);
      if (mounted && service.feedbackUserId == owner) await _reloadLoginKeys();
    } on FormatException catch (error) {
      if (mounted) setState(() => _loginKeysError = error.message);
    } catch (_) {
      if (mounted) setState(() => _loginKeysError = context.l10n.factorFailed);
    } finally {
      if (mounted) setState(() => _deletingKeyIds.remove(item.id));
    }
  }

  Future<void> _deleteLoginKey(String id) async {
    if (_deletingKeyIds.contains(id)) return;
    OsmiumHaptics.confirm();
    setState(() {
      _deletingKeyIds.add(id);
      _loginKeysError = null;
    });
    try {
      final res = await ref.read(accountServiceProvider).deleteLoginKey(id);
      if (!mounted) return;
      if (res.ok) {
        setState(() {
          _loginKeys = _loginKeys.where((k) => k.id != id).toList();
        });
      } else {
        setState(
          () => _loginKeysError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTRemoveTheLoginKey,
        );
      }
    } finally {
      if (mounted) setState(() => _deletingKeyIds.remove(id));
    }
  }

  void _openCreateLoginKeyDialog() {
    final acct = ref.read(appControllerProvider).account;
    if (acct == null || !acct.hasEmail) {
      setState(
        () => _loginKeysError = context.l10n.bindAnEmailBeforeCreatingALoginKey,
      );
      return;
    }
    OsmiumHaptics.selection();
    _keyNameCtrl.clear();
    _keyConfirmEmailCtrl.clear();
    _keyOtpCtrl.clear();
    setState(() {
      _loginKeysVisible = false;
      _createKeyError = null;
      _createKeySubmitting = false;
      _createKeyVisible = true;
    });
  }

  void _dismissCreateLoginKeyDialog() {
    if (!_createKeyVisible || _createKeySubmitting) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _createKeyVisible = false;
      _createKeyError = null;
      _loginKeysVisible = true;
    });
  }

  void _startCreateKeyCooldown() {
    _createKeyCooldownTimer?.cancel();
    setState(() => _createKeyCooldown = 60);
    _createKeyCooldownTimer = Timer.periodic(const Duration(seconds: 1), (
      timer,
    ) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_createKeyCooldown <= 1) {
        timer.cancel();
        setState(() => _createKeyCooldown = 0);
      } else {
        setState(() => _createKeyCooldown -= 1);
      }
    });
  }

  Future<void> _sendCreateLoginKeyCode() async {
    if (_createKeySendingCode || _createKeyCooldown > 0) return;
    final confirmEmail = _keyConfirmEmailCtrl.text.trim();
    if (confirmEmail.isEmpty || !confirmEmail.contains('@')) {
      setState(() => _createKeyError = context.l10n.enterYourFullEmail);
      return;
    }
    setState(() {
      _createKeySendingCode = true;
      _createKeyError = null;
    });
    try {
      final accountSvc = ref.read(accountServiceProvider);
      final res = await accountSvc.startCreateLoginKeySendCode(
        confirmEmail: confirmEmail,
      );
      if (!mounted) return;
      if (res.needsCaptcha && res.challenge != null) {
        final verified = await Navigator.of(context).push<Map<String, dynamic>>(
          MaterialPageRoute(
            builder: (_) => CaptchaWebViewPage(
              challenge: res.challenge!,
              accountService: accountSvc,
            ),
          ),
        );
        if (!mounted) return;
        if (verified != null) _startCreateKeyCooldown();
        return;
      }
      if (res.ok) {
        _startCreateKeyCooldown();
      } else {
        setState(
          () => _createKeyError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTSendTheCode,
        );
      }
    } finally {
      if (mounted) setState(() => _createKeySendingCode = false);
    }
  }

  Future<void> _confirmCreateLoginKey() async {
    if (_createKeySubmitting) return;
    final code = _keyOtpCtrl.text.trim();
    if (code.length != 6) {
      setState(() => _createKeyError = context.l10n.enterThe6DigitEmailCode);
      return;
    }
    final name = _keyNameCtrl.text.trim();
    OsmiumHaptics.confirm();
    setState(() {
      _createKeySubmitting = true;
      _createKeyError = null;
    });
    try {
      final res = await ref
          .read(accountServiceProvider)
          .createLoginKey(
            code: code,
            name: name.isEmpty ? context.l10n.loginKey : name,
          );
      if (!mounted) return;
      if (res.ok && res.data != null && res.data!.loginKey.isNotEmpty) {
        FocusScope.of(context).unfocus();
        setState(() {
          _createKeyVisible = false;
          _createdKeyValue = res.data!.loginKey;
          _createdKeyCopied = false;
          _createdKeyVisible = true;
        });
        unawaited(_reloadLoginKeys());
      } else {
        setState(
          () => _createKeyError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTCreateTheLoginKey,
        );
      }
    } finally {
      if (mounted) setState(() => _createKeySubmitting = false);
    }
  }

  void _copyCreatedLoginKey() {
    if (_createdKeyValue.isEmpty) return;
    Clipboard.setData(ClipboardData(text: _createdKeyValue));
    OsmiumHaptics.selection();
    setState(() => _createdKeyCopied = true);
  }

  void _dismissCreatedLoginKeyDialog() {
    if (!_createdKeyVisible) return;
    setState(() {
      _createdKeyVisible = false;
      _createdKeyValue = '';
      _createdKeyCopied = false;
      _loginKeysVisible = true;
    });
  }

  void _openRecoveryEmailDialog() {
    final app = ref.read(appControllerProvider);
    final acct = app.account;
    if (!app.isLoggedIn ||
        acct == null ||
        acct.locked ||
        !app.isProfileComplete) {
      return;
    }
    OsmiumHaptics.selection();
    _recPwdCtrl.clear();
    _recCurrentEmailCtrl.clear();
    _recNewEmailCtrl.clear();
    _recOtpCtrl.clear();
    setState(() {
      _recEmailRemoveMode = false;
      _recEmailError = null;
      _obscureRecPwd = true;
      _recEmailSubmitting = false;
      _recEmailSendingCode = false;
      _recEmailVisible = true;
    });
  }

  void _dismissRecoveryEmailDialog({bool saved = false}) {
    if (!_recEmailVisible || (!saved && (_recEmailSubmitting || _recEmailSendingCode))) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _recEmailVisible = false;
      _recEmailError = null;
    });
  }

  void _startRecEmailCooldown() {
    _recEmailCooldownTimer?.cancel();
    setState(() => _recEmailCooldown = 60);
    _recEmailCooldownTimer = Timer.periodic(const Duration(seconds: 1), (
      timer,
    ) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_recEmailCooldown <= 1) {
        timer.cancel();
        setState(() => _recEmailCooldown = 0);
      } else {
        setState(() => _recEmailCooldown -= 1);
      }
    });
  }

  Future<void> _sendRecoveryEmailCode() async {
    if (_recEmailSendingCode || _recEmailCooldown > 0) return;
    final pwd = _recPwdCtrl.text;
    final curEmail = _recCurrentEmailCtrl.text.trim();
    final recEmail = _recNewEmailCtrl.text.trim();
    if (pwd.length < 8) {
      setState(() => _recEmailError = context.l10n.enterYourCurrentPassword2);
      return;
    }
    if (curEmail.isEmpty || !curEmail.contains('@')) {
      setState(() => _recEmailError = context.l10n.enterYourCurrentFullEmail);
      return;
    }
    if (!_recEmailRemoveMode && (recEmail.isEmpty || !recEmail.contains('@'))) {
      setState(
        () => _recEmailError = context.l10n.enterAValidRecoveryEmailAddress,
      );
      return;
    }
    setState(() {
      _recEmailSendingCode = true;
      _recEmailError = null;
    });
    try {
      final app = ref.read(appControllerProvider);
      final res = _recEmailRemoveMode
          ? await app.startRemoveRecoveryEmailSendCode(
              password: pwd,
              confirmEmail: curEmail,
            )
          : await app.startBindRecoveryEmailSendCode(
              password: pwd,
              currentEmail: curEmail,
              recoveryEmail: recEmail,
            );
      if (!mounted) return;
      if (res.needsCaptcha && res.challenge != null) {
        final verified = await Navigator.of(context).push<Map<String, dynamic>>(
          MaterialPageRoute(
            builder: (_) => CaptchaWebViewPage(
              challenge: res.challenge!,
              accountService: ref.read(accountServiceProvider),
            ),
          ),
        );
        if (!mounted) return;
        if (verified != null) _startRecEmailCooldown();
        return;
      }
      if (res.ok) {
        _startRecEmailCooldown();
      } else {
        setState(
          () => _recEmailError = res.message.isNotEmpty
              ? res.message
              : context.l10n.couldnTSend,
        );
      }
    } finally {
      if (mounted) setState(() => _recEmailSendingCode = false);
    }
  }

  Future<void> _confirmRecoveryEmail() async {
    if (_recEmailSubmitting) return;
    final pwd = _recPwdCtrl.text;
    final recEmail = _recNewEmailCtrl.text.trim();
    final code = _recOtpCtrl.text.trim();
    if (pwd.length < 8) {
      setState(() => _recEmailError = context.l10n.enterYourCurrentPassword2);
      return;
    }
    if (!_recEmailRemoveMode && (recEmail.isEmpty || !recEmail.contains('@'))) {
      setState(
        () => _recEmailError = context.l10n.enterAValidRecoveryEmailAddress,
      );
      return;
    }
    if (code.length != 6) {
      setState(() => _recEmailError = context.l10n.enterThe6DigitEmailCode);
      return;
    }
    setState(() {
      _recEmailSubmitting = true;
      _recEmailError = null;
    });
    try {
      final app = ref.read(appControllerProvider);
      final res = _recEmailRemoveMode
          ? await app.confirmRemoveRecoveryEmail(password: pwd, code: code)
          : await app.confirmBindRecoveryEmail(
              password: pwd,
              recoveryEmail: recEmail,
              code: code,
            );
      if (!mounted) return;
      if (res.ok) {
        OsmiumHaptics.confirm();
        _dismissRecoveryEmailDialog(saved: true);
        _showAccountSuccess(
          _recEmailRemoveMode
              ? context.l10n.recoveryEmailRemoved
              : context.l10n.recoveryEmailUpdated,
        );
      } else {
        setState(
          () => _recEmailError = res.message.isNotEmpty
              ? res.message
              : context.l10n.operationFailed,
        );
      }
    } finally {
      if (mounted) setState(() => _recEmailSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final acct = app.account;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    if (!app.isLoggedIn || acct == null) {
      return AppBackgroundScaffold(
        backgroundColor: OsmiumColors.pageBg(isDark),
        body: Column(
          children: [
            MobileTopBar(title: isZh ? '我的账号' : 'My Account'),
            Expanded(
              child: Center(
                child: Text(
                  isZh ? '尚未登录账号' : 'Not signed in',
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    color: OsmiumColors.textSecondary(isDark),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final avatar = ref.watch(accountAvatarProvider);
    final profileComplete = acct.isProfileComplete;
    final canManageEmail = !acct.hasEmail || profileComplete;
    final canSetPassword = acct.hasEmail && !acct.hasPassword;
    final oauthBindings = app.oauthBindings;
    final visibleProviders = oauthBindings == null
        ? const <String>[]
        : const ['google', 'github', 'microsoft', 'apple', 'qq', 'wechat']
            .where(oauthBindings.isVisible)
            .toList(growable: false);

    final page = AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Stack(
        children: [
          Column(
            children: [
              MobileTopBar(title: isZh ? '我的账号' : 'My Account'),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final hPad = responsiveHorizontalPadding(
                      constraints.maxWidth,
                    );
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: EdgeInsets.fromLTRB(
                        hPad,
                        12,
                        hPad,
                        bottomPad + 28,
                      ),
                      children: [
                        if (!profileComplete) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: OsmiumColors.warnBg(isDark),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              !acct.hasEmail
                                  ? context
                                        .l10n
                                        .forYourAccountSSecurityBindAnEmailAndSetASignInP
                                  : context
                                        .l10n
                                        .forYourAccountSSecuritySetASignInPasswordFirstRe,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 13,
                                height: 1.45,
                                color: OsmiumColors.warnFg(isDark),
                              ),
                            ),
                          ),
                        ],
                        if (_accountError != null) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: OsmiumColors.dangerBg(isDark),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              _accountError!,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 13,
                                color: OsmiumColors.dangerFg(isDark),
                              ),
                            ),
                          ),
                        ],
                        if (_accountSuccess != null) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: OsmiumColors.onlineBg(isDark),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              _accountSuccess!,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 13,
                                color: OsmiumColors.onlineFg(isDark),
                              ),
                            ),
                          ),
                        ],

                        // Profile basics card
                        MobileCard(
                          child: Column(
                            children: [
                              MobileListTile(
                                icon: Icons.account_circle_outlined,
                                title: context.l10n.avatarTitle,
                                subtitle: acct.avatarReview.pending
                                    ? context.l10n.avatarReviewPending
                                    : acct.avatarReview.state == 'unavailable'
                                        ? context.l10n.avatarReviewUnavailable
                                        : null,
                                enabled: !_avatarBusy,
                                trailing: _avatarBusy
                                    ? const MiuixCircularProgressIndicator(
                                        size: 16,
                                        strokeWidth: 2,
                                      )
                                    : AvatarReviewOverlay(
                                        review: acct.avatarReview,
                                        label: context.l10n.avatarReviewPending,
                                        child: SizedBox.square(
                                          dimension: acct.avatarReview.pending ? 52 : 32,
                                          child: ClipOval(
                                            child: avatar != null
                                                ? Image.memory(
                                                    avatar.bytes,
                                                    key: ValueKey(avatar.scope),
                                                    gaplessPlayback: true,
                                                    fit: BoxFit.cover,
                                                    errorBuilder: (_, _, _) =>
                                                        const Icon(Icons.person_outline_rounded),
                                                  )
                                                : const Icon(Icons.person_outline_rounded),
                                          ),
                                        ),
                                      ),
                                onTap: () => showAvatarPreview(context, app),
                              ),
                              if (avatar != null) ...[
                                const MobileDivider(indent: 52),
                                MobileListTile(
                                  icon: Icons.hide_image_outlined,
                                  title: context.l10n.removeAvatar,
                                  danger: true,
                                  enabled: !_avatarBusy && profileComplete,
                                  onTap: _clearAvatar,
                                ),
                              ],
                              const MobileDivider(indent: 52),
                              MobileListTile(
                                icon: Icons.badge_outlined,
                                title: context.l10n.changeDisplayName,
                                trailingText: acct.username,
                                enabled: profileComplete,
                                onTap: () => _openNicknameDialog(acct.username),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Security card
                        MobileCard(
                          child: Column(
                            children: [
                              MobileListTile(
                                icon: Icons.mail_outline_rounded,
                                title: acct.hasEmail
                                    ? context.l10n.changeEmail
                                    : context.l10n.bindEmail,
                                trailingText: acct.hasEmail
                                    ? acct.email
                                    : context.l10n.unbound,
                                enabled: canManageEmail,
                                onTap: _openChangeEmailDialog,
                              ),
                              const MobileDivider(indent: 52),
                              MobileListTile(
                                icon: Icons.verified_user_outlined,
                                title: context.l10n.recoveryEmail,
                                trailingText: acct.hasRecoveryEmail &&
                                        acct.recoveryEmail.isNotEmpty
                                    ? acct.recoveryEmail
                                    : context.l10n.notSet,
                                enabled: profileComplete && !acct.locked,
                                onTap: _openRecoveryEmailDialog,
                              ),
                              if (!acct.hasPassword) ...[
                                const MobileDivider(indent: 52),
                                MobileListTile(
                                  icon: Icons.lock_outline_rounded,
                                  title: context.l10n.setSignInPassword,
                                  trailingText: acct.hasEmail
                                      ? context.l10n.notSet
                                      : context.l10n.bindAnEmailFirst,
                                  enabled: canSetPassword,
                                  onTap: _openSetPasswordDialog,
                                ),
                              ],
                              const MobileDivider(indent: 52),
                              MobileListTile(
                                icon: Icons.vpn_key_outlined,
                                title: context.l10n.loginKey,
                                enabled: !acct.locked,
                                onTap: _openLoginKeysDialog,
                              ),
                              if (app.accountService.supportsDeviceKeys) ...[
                                const MobileDivider(indent: 52),
                                MobileListTile(
                                  icon: Icons.fingerprint_rounded,
                                  title: context.l10n.hardwareKeyCreate,
                                  enabled: !acct.locked && !_factorBusy,
                                  onTap: () => _manageSecurity(phone: false),
                                ),
                                const MobileDivider(indent: 52),
                                MobileListTile(
                                  icon: Icons.phonelink_lock_rounded,
                                  title: context.l10n.factorPhoneTitle,
                                  enabled: !acct.locked && !_factorBusy,
                                  onTap: () => _manageSecurity(phone: true),
                                ),
                              ],
                            ],
                          ),
                        ),

                        // Linked OAuth platforms card
                        if (oauthBindings == null &&
                            (app.oauthBindingsLoading ||
                                app.oauthBindingsFailed)) ...[
                          const SizedBox(height: 14),
                          MobileCard(
                            child: MobileListTile(
                              icon: Icons.link_rounded,
                              title: context.l10n.linkedPlatforms,
                              trailingText: app.oauthBindingsFailed
                                  ? context.l10n.tapToRetry
                                  : context.l10n.loading,
                              enabled: app.oauthBindingsFailed,
                              onTap: () => app.refreshOAuthBindings(),
                            ),
                          ),
                        ] else if (oauthBindings != null &&
                            oauthBindings.hasAnyVisible) ...[
                          const SizedBox(height: 14),
                          MobileCard(
                            child: Column(
                              children: [
                                for (final (index, provider) in visibleProviders.indexed) ...[
                                  if (index > 0) const MobileDivider(indent: 52),
                                  _buildOAuthTile(
                                    provider: provider,
                                    isBound: oauthBindings.isBound(provider),
                                    isAvailable: oauthBindings.isAvailable(
                                      provider,
                                    ),
                                    profileComplete: profileComplete,
                                    acct: acct,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
          _buildNicknameDialog(context),
          _buildChangeEmailDialog(context, acct),
          _buildRecoveryEmailDialog(context, acct),
          _buildSetPasswordDialog(context, acct),
          _buildLoginKeysDialog(context, acct),
          _buildCreateLoginKeyDialog(context, acct),
          _buildCreatedLoginKeyDialog(context),
          _buildOAuthBindDialog(context),
          _buildOAuthUnbindDialog(context),
        ],
      ),
    );
    final dismissDialog = _activeDialogDismiss;
    return PopScope(
      canPop: dismissDialog == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) dismissDialog?.call();
      },
      child: MiuixPopupScope(
        establishRoot: true,
        child: MiuixPopupHost(child: page),
      ),
    );
  }

  VoidCallback? get _activeDialogDismiss {
    if (_oauthUnbindVisible) return _dismissOAuthUnbindDialog;
    if (_oauthBindDialogVisible) return _cancelOAuthBindFlow;
    if (_createdKeyVisible) return _dismissCreatedLoginKeyDialog;
    if (_createKeyVisible) return _dismissCreateLoginKeyDialog;
    if (_loginKeysVisible) return _dismissLoginKeysDialog;
    if (_setPwdVisible) return _dismissSetPasswordDialog;
    if (_recEmailVisible) return _dismissRecoveryEmailDialog;
    if (_emailVisible) return _dismissChangeEmailDialog;
    if (_nicknameVisible) return _dismissNicknameDialog;
    return null;
  }

  Widget _buildOAuthTile({
    required String provider,
    required bool isBound,
    required bool isAvailable,
    required bool profileComplete,
    required AccountSessionData acct,
  }) {
    final enabled =
        profileComplete &&
        !acct.locked &&
        !_oauthBindBusy &&
        (isBound || isAvailable);
    final Widget brandIcon = switch (provider) {
      'google' => const GoogleBrandIcon(size: 20),
      'github' => const GitHubBrandIcon(),
      'microsoft' => const MicrosoftBrandIcon(),
      'apple' => Icon(Icons.apple, size: 24, color: Theme.of(context).colorScheme.onSurface),
      'qq' => const QqBrandIcon(size: 20),
      'wechat' => const WechatBrandIcon(size: 20),
      _ => const Icon(Icons.link_rounded, size: 20),
    };
    final title = switch (provider) {
      'google' => context.l10n.googleAccount,
      'github' => context.l10n.githubAccount,
      'microsoft' => context.l10n.microsoftAccount,
      'apple' => context.l10n.appleAccount,
      'qq' => context.l10n.qqAccount,
      'wechat' => context.l10n.wechatAccount,
      _ => provider,
    };
    final tag = isBound ? context.l10n.linked : context.l10n.link;
    return MobileListTile(
      leading: Opacity(opacity: enabled ? 1.0 : 0.45, child: brandIcon),
      title: title,
      trailingText: tag,
      enabled: enabled,
      onTap: () => _handleOAuthBindingTap(provider),
    );
  }

  Widget _buildNicknameDialog(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return MiuixOverlayDialog(
      show: _nicknameVisible,
      title: context.l10n.changeDisplayName,
      onDismissRequest: _dismissNicknameDialog,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _nicknameCtrl,
              label: context.l10n.displayName,
              autofocus: true,
              onSubmitted: (_) => _saveNickname(),
            ),
            OsmiumAnimatedReveal(
              visible: _nicknameError != null,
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
                    _nicknameError ?? '',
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
                    onPressed: _dismissNicknameDialog,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixTextButton(
                    _nicknameSubmitting
                        ? context.l10n.saving
                        : context.l10n.actionSave,
                    enabled: !_nicknameSubmitting,
                    onPressed: _saveNickname,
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

  Widget _buildChangeEmailDialog(
    BuildContext context,
    AccountSessionData acct,
  ) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    final isAddEmail = !acct.hasEmail && !acct.hasPassword;

    return MiuixOverlayDialog(
      show: _emailVisible,
      title: isAddEmail ? context.l10n.bindEmail : context.l10n.changeEmail,
      onDismissRequest: _dismissChangeEmailDialog,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!isAddEmail) ...[
              MiuixText(
                context.l10n.currentEmailValue(acct.email),
                style: theme.textStyles.body2,
                color: colors.onSurfaceVariantSummary,
              ),
              const SizedBox(height: 10),
              OsmiumTextField(
                cornerRadius: OsmiumFieldDefaults.cornerRadius,
                insideMargin: OsmiumFieldDefaults.floatingMargin,
                controller: _currentEmailCtrl,
                label: context.l10n.currentEmail,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              OsmiumTextField(
                cornerRadius: OsmiumFieldDefaults.cornerRadius,
                insideMargin: OsmiumFieldDefaults.floatingMargin,
                controller: _emailPasswordCtrl,
                label: context.l10n.currentPassword,
                obscureText: _obscureEmailPassword,
                textInputAction: TextInputAction.next,
                trailingIcon: MiuixIconButton(
                  onPressed: () {
                    OsmiumHaptics.selection();
                    setState(
                      () => _obscureEmailPassword = !_obscureEmailPassword,
                    );
                  },
                  minWidth: 34,
                  minHeight: 34,
                  child: Icon(
                    _obscureEmailPassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 18,
                    color: colors.onSurfaceVariantSummary,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _newEmailCtrl,
              label: isAddEmail
                  ? context.l10n.emailAddress
                  : context.l10n.newEmail,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OsmiumTextField(
                    cornerRadius: OsmiumFieldDefaults.cornerRadius,
                    insideMargin: OsmiumFieldDefaults.floatingMargin,
                    controller: _emailCodeCtrl,
                    label: context.l10n.code,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _confirmChangeEmail(),
                  ),
                ),
                const SizedBox(width: 8),
                MiuixTextButton(
                  _emailCodeCooldown > 0
                      ? '${_emailCodeCooldown}s'
                      : (_emailSendingCode ? '…' : context.l10n.getCode),
                  enabled: !_emailSendingCode && _emailCodeCooldown == 0,
                  onPressed: _sendChangeEmailCode,
                  minHeight: 44,
                ),
              ],
            ),
            const EmailCodeHint(),
            OsmiumAnimatedReveal(
              visible: _emailError != null,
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
                    _emailError ?? '',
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
                    onPressed: _dismissChangeEmailDialog,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixTextButton(
                    _emailSubmitting
                        ? context.l10n.submitting
                        : context.l10n.confirm,
                    enabled: !_emailSubmitting,
                    onPressed: _confirmChangeEmail,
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

  Widget _buildSetPasswordDialog(
    BuildContext context,
    AccountSessionData acct,
  ) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    return MiuixOverlayDialog(
      show: _setPwdVisible,
      title: context.l10n.setSignInPassword,
      onDismissRequest: _dismissSetPasswordDialog,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (acct.email.isNotEmpty) ...[
              MiuixText(
                context.l10n.receiveEmailAt(acct.email),
                style: theme.textStyles.body2,
                color: colors.onSurfaceVariantSummary,
              ),
              const SizedBox(height: 10),
            ],
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _setPwdConfirmEmailCtrl,
              label: context.l10n.confirmEmail,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OsmiumTextField(
                    cornerRadius: OsmiumFieldDefaults.cornerRadius,
                    insideMargin: OsmiumFieldDefaults.floatingMargin,
                    controller: _setPwdCodeCtrl,
                    label: context.l10n.emailCode,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.next,
                  ),
                ),
                const SizedBox(width: 8),
                MiuixTextButton(
                  _setPwdCodeCooldown > 0
                      ? '${_setPwdCodeCooldown}s'
                      : (_setPwdSendingCode ? '…' : context.l10n.getCode),
                  enabled: !_setPwdSendingCode && _setPwdCodeCooldown == 0,
                  onPressed: _sendSetPasswordCode,
                  minHeight: 44,
                ),
              ],
            ),
            const EmailCodeHint(),
            const SizedBox(height: 12),
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _setPwdNewCtrl,
              label: context.l10n.signInPassword8128Characters,
              obscureText: _obscureSetPwd,
              textInputAction: TextInputAction.next,
              trailingIcon: MiuixIconButton(
                onPressed: () => setState(() => _obscureSetPwd = !_obscureSetPwd),
                minWidth: 34,
                minHeight: 34,
                child: Icon(
                  _obscureSetPwd
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 18,
                  color: colors.onSurfaceVariantSummary,
                ),
              ),
            ),
            const SizedBox(height: 12),
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _setPwdConfirmCtrl,
              label: context.l10n.confirmSignInPassword,
              obscureText: _obscureSetPwdConfirm,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _confirmSetPassword(),
              trailingIcon: MiuixIconButton(
                onPressed: () => setState(
                  () => _obscureSetPwdConfirm = !_obscureSetPwdConfirm,
                ),
                minWidth: 34,
                minHeight: 34,
                child: Icon(
                  _obscureSetPwdConfirm
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 18,
                  color: colors.onSurfaceVariantSummary,
                ),
              ),
            ),
            OsmiumAnimatedReveal(
              visible: _setPwdError != null,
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
                    _setPwdError ?? '',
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
                    onPressed: _dismissSetPasswordDialog,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixTextButton(
                    _setPwdSubmitting
                        ? context.l10n.submitting
                        : context.l10n.confirm,
                    enabled: !_setPwdSubmitting,
                    onPressed: _confirmSetPassword,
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

  Widget _buildOAuthBindDialog(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final label = _oauthProviderLabel(_oauthBindProvider);
    return MiuixOverlayDialog(
      show: _oauthBindDialogVisible,
      title: context.l10n.linkProviderAccount(label),
      onDismissRequest: _cancelOAuthBindFlow,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: MiuixCircularProgressIndicator(
                size: 28,
                strokeWidth: 2.5,
              ),
            ),
          ),
          MiuixText(
            context.l10n.completeProviderLinkInBrowser(label),
            style: theme.textStyles.body1,
            color: colors.onSurface,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          MiuixText(
            context.l10n.youLlReturnToTheAppAutomaticallyOnceAuthorized,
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
                  onPressed: _cancelOAuthBindFlow,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MiuixTextButton(
                  context.l10n.reopen,
                  onPressed: () {
                    final url = _oauthBindSession?.authorizeUrl ?? '';
                    if (url.isNotEmpty) {
                      unawaited(
                        ref.read(platformBridgeProvider).openExternalUrl(url),
                      );
                    }
                  },
                  colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOAuthUnbindDialog(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    final label = _oauthProviderLabel(_oauthUnbindProvider);
    return MiuixOverlayDialog(
      show: _oauthUnbindVisible,
      title: context.l10n.unlinkAccount,
      onDismissRequest: _dismissOAuthUnbindDialog,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MiuixText(
            context.l10n.confirmUnlinkProvider(label),
            style: theme.textStyles.body2,
            color: colors.onSurfaceVariantSummary,
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: MiuixTextButton(
                  context.l10n.actionCancel,
                  enabled: !_oauthUnbindSubmitting,
                  onPressed: _dismissOAuthUnbindDialog,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MiuixTextButton(
                  _oauthUnbindSubmitting
                      ? context.l10n.working
                      : context.l10n.unlink,
                  enabled: !_oauthUnbindSubmitting,
                  onPressed: _confirmOAuthUnbind,
                  colors: MiuixButtonColors(
                    color: OsmiumColors.dangerBg(isDark),
                    disabledColor: colors.disabledSecondaryVariant,
                    contentColor: OsmiumColors.dangerFg(isDark),
                    disabledContentColor: colors.disabledOnSecondaryVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLoginKeysDialog(BuildContext context, AccountSessionData acct) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    final canCreate =
        acct.hasEmail && !_loginKeysLoading && _loginKeys.length < _loginKeysMax;

    return MiuixOverlayDialog(
      show: _loginKeysVisible,
      title: context.l10n.loginKey,
      onDismissRequest: _dismissLoginKeysDialog,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MiuixText(
            context.l10n.aLoginKeyLetsYouSignInToOsmiumWithoutAPasswordOr,
            style: theme.textStyles.body2,
            color: colors.onSurfaceVariantSummary,
          ),
          const SizedBox(height: 12),
          if (_loginKeysLoading && _loginKeys.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: MiuixCircularProgressIndicator(
                  size: 24,
                  strokeWidth: 2.2,
                ),
              ),
            )
          else if (_loginKeys.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: MiuixText(
                context.l10n.noLoginKeysYet,
                style: theme.textStyles.body2,
                color: colors.onSurfaceVariantSummary,
                textAlign: TextAlign.center,
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < _loginKeys.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      _buildLoginKeyRow(context, _loginKeys[i]),
                    ],
                  ],
                ),
              ),
            ),
          OsmiumAnimatedReveal(
            visible: _loginKeysError != null,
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
                  _loginKeysError ?? '',
                  style: theme.textStyles.body2,
                  color: OsmiumColors.dangerFg(isDark),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: MiuixTextButton(
                  context.l10n.actionClose,
                  onPressed: _dismissLoginKeysDialog,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MiuixTextButton(
                  context.l10n.newKey,
                  enabled: canCreate,
                  onPressed: _openCreateLoginKeyDialog,
                  colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLoginKeyRow(BuildContext context, LoginKeyItemDto item) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    final deleting = _deletingKeyIds.contains(item.id);
    final created = _formatKeyTime(item.createdAt);
    final lastUsed = item.lastUsedAt > 0
        ? context.l10n.lastUsedSuffix(_formatKeyTime(item.lastUsedAt))
        : '';
    final meta = created.isNotEmpty
        ? '${item.keyPrefix} | $created$lastUsed'
        : item.keyPrefix;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.onSurface.withValues(alpha: isDark ? 0.06 : 0.04),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MiuixText(
                  item.name,
                  style: theme.textStyles.body1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                MiuixText(
                  meta,
                  style: theme.textStyles.footnote1,
                  color: colors.onSurfaceVariantSummary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (item.keyPrefix == 'Passkey' &&
              ref.read(accountServiceProvider).supportsDeviceKeys && !deleting)
            Tooltip(
              message: context.l10n.rename,
              child: MiuixIconButton(
                minWidth: 38,
                minHeight: 38,
                onPressed: () => _renameHardwareKey(item),
                child: Icon(Icons.edit_outlined, size: 19, color: colors.primary),
              ),
            ),
          MiuixTextButton(
            deleting ? '…' : context.l10n.remove,
            enabled: !deleting,
            onPressed: () => _deleteLoginKey(item.id),
            minHeight: 32,
            colors: MiuixButtonColors(
              color: OsmiumColors.dangerBg(isDark),
              disabledColor: colors.disabledSecondaryVariant,
              contentColor: OsmiumColors.dangerFg(isDark),
              disabledContentColor: colors.disabledOnSecondaryVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCreateLoginKeyDialog(
    BuildContext context,
    AccountSessionData acct,
  ) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    return MiuixOverlayDialog(
      show: _createKeyVisible,
      title: context.l10n.createLoginKey,
      onDismissRequest: _dismissCreateLoginKeyDialog,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (acct.email.isNotEmpty) ...[
              MiuixText(
                context.l10n.receiveEmailAt(acct.email),
                style: theme.textStyles.body2,
                color: colors.onSurfaceVariantSummary,
              ),
              const SizedBox(height: 10),
            ],
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _keyConfirmEmailCtrl,
              label: context.l10n.confirmEmail,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _keyNameCtrl,
              label: context.l10n.keyNameOptional,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OsmiumTextField(
                    cornerRadius: OsmiumFieldDefaults.cornerRadius,
                    insideMargin: OsmiumFieldDefaults.floatingMargin,
                    controller: _keyOtpCtrl,
                    label: context.l10n.emailCode,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _confirmCreateLoginKey(),
                  ),
                ),
                const SizedBox(width: 8),
                MiuixTextButton(
                  _createKeyCooldown > 0
                      ? '${_createKeyCooldown}s'
                      : (_createKeySendingCode ? '…' : context.l10n.getCode),
                  enabled: !_createKeySendingCode && _createKeyCooldown == 0,
                  onPressed: _sendCreateLoginKeyCode,
                  minHeight: 44,
                ),
              ],
            ),
            const EmailCodeHint(),
            OsmiumAnimatedReveal(
              visible: _createKeyError != null,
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
                    _createKeyError ?? '',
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
                    enabled: !_createKeySubmitting,
                    onPressed: _dismissCreateLoginKeyDialog,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixTextButton(
                    _createKeySubmitting
                        ? context.l10n.creating
                        : context.l10n.create,
                    enabled: !_createKeySubmitting,
                    onPressed: _confirmCreateLoginKey,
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

  Widget _buildCreatedLoginKeyDialog(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    return MiuixOverlayDialog(
      show: _createdKeyVisible,
      title: context.l10n.loginKeyCreated,
      onDismissRequest: _dismissCreatedLoginKeyDialog,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MiuixText(
            context.l10n.thisKeyIsShownOnlyOnceCopyAndStoreItSomewhereSaf,
            style: theme.textStyles.body2,
            color: colors.onSurfaceVariantSummary,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.onSurface.withValues(alpha: isDark ? 0.08 : 0.05),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(
              _createdKeyValue,
              style: OsmiumTheme.monoStyle(
                fontSize: 13,
                color: colors.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: MiuixTextButton(
                  _createdKeyCopied
                      ? context.l10n.copied
                      : context.l10n.copyKey,
                  onPressed: _copyCreatedLoginKey,
                  colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MiuixTextButton(
                  context.l10n.iVeSavedIt,
                  onPressed: _dismissCreatedLoginKeyDialog,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRecoveryEmailDialog(
    BuildContext context,
    AccountSessionData acct,
  ) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    final hasRec = acct.hasRecoveryEmail;
    return MiuixOverlayDialog(
      show: _recEmailVisible,
      title: hasRec
          ? context.l10n.manageRecoveryEmail
          : context.l10n.addRecoveryEmail,
      onDismissRequest: _dismissRecoveryEmailDialog,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasRec) ...[
              MiuixText(
                context.l10n.currentRecoveryEmailValue(acct.recoveryEmail),
                style: theme.textStyles.body2,
                color: colors.onSurfaceVariantSummary,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: MiuixTextButton(
                      context.l10n.change,
                      onPressed: () => setState(() {
                        _recEmailRemoveMode = false;
                        _recEmailError = null;
                      }),
                      minHeight: 36,
                      colors: !_recEmailRemoveMode
                          ? MiuixButtonDefaults.buttonColorsPrimary(context)
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: MiuixTextButton(
                      context.l10n.remove,
                      onPressed: () => setState(() {
                        _recEmailRemoveMode = true;
                        _recEmailError = null;
                      }),
                      minHeight: 36,
                      colors: _recEmailRemoveMode
                          ? MiuixButtonColors(
                              color: OsmiumColors.dangerBg(isDark),
                              disabledColor: colors.disabledSecondaryVariant,
                              contentColor: OsmiumColors.dangerFg(isDark),
                              disabledContentColor:
                                  colors.disabledOnSecondaryVariant,
                            )
                          : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            MiuixText(
              context.l10n.currentEmailValue(acct.email),
              style: theme.textStyles.body2,
              color: colors.onSurfaceVariantSummary,
            ),
            const SizedBox(height: 10),
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _recCurrentEmailCtrl,
              label: context.l10n.currentEmail,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            OsmiumTextField(
              cornerRadius: OsmiumFieldDefaults.cornerRadius,
              insideMargin: OsmiumFieldDefaults.floatingMargin,
              controller: _recPwdCtrl,
              label: context.l10n.currentPassword,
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
            if (!_recEmailRemoveMode) ...[
              const SizedBox(height: 10),
              OsmiumTextField(
                cornerRadius: OsmiumFieldDefaults.cornerRadius,
                insideMargin: OsmiumFieldDefaults.floatingMargin,
                controller: _recNewEmailCtrl,
                label: context.l10n.newRecoveryEmail,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OsmiumTextField(
                    cornerRadius: OsmiumFieldDefaults.cornerRadius,
                    insideMargin: OsmiumFieldDefaults.floatingMargin,
                    controller: _recOtpCtrl,
                    label: context.l10n.code,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _confirmRecoveryEmail(),
                  ),
                ),
                const SizedBox(width: 8),
                MiuixTextButton(
                  _recEmailCooldown > 0
                      ? '${_recEmailCooldown}s'
                      : (_recEmailSendingCode ? '…' : context.l10n.getCode),
                  enabled: !_recEmailSendingCode && _recEmailCooldown == 0,
                  onPressed: _sendRecoveryEmailCode,
                  minHeight: 44,
                ),
              ],
            ),
            const EmailCodeHint(),
            OsmiumAnimatedReveal(
              visible: _recEmailError != null,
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
                    _recEmailError ?? '',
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
                    enabled: !_recEmailSubmitting && !_recEmailSendingCode,
                    onPressed: _dismissRecoveryEmailDialog,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixTextButton(
                    _recEmailSubmitting
                        ? context.l10n.submitting
                        : (_recEmailRemoveMode
                              ? context.l10n.remove2
                              : context.l10n.actionSave),
                    enabled: !_recEmailSubmitting && !_recEmailSendingCode,
                    onPressed: _confirmRecoveryEmail,
                    colors: _recEmailRemoveMode
                        ? MiuixButtonColors(
                            color: OsmiumColors.dangerBg(isDark),
                            disabledColor: colors.disabledSecondaryVariant,
                            contentColor: OsmiumColors.dangerFg(isDark),
                            disabledContentColor:
                                colors.disabledOnSecondaryVariant,
                          )
                        : MiuixButtonDefaults.buttonColorsPrimary(context),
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

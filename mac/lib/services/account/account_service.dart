import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:osmium_legal/osmium_legal.dart';
import 'package:osmium_message_center/osmium_message_center.dart';
import 'package:osmium_network/account_vault.dart';
import 'package:osmium_network/apple_authorization.dart';
import 'package:osmium_network/crash_reports.dart';
import 'package:osmium_network/feedback.dart';
import 'package:osmium_network/hardware_keys.dart';
import 'package:osmium_network/mail_delivery.dart';
import 'package:osmium_network/steam_library.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dio/io.dart';

import '../../core/strings.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../signaling/local_proxy_policy.dart';
import '../storage/secure_storage_service.dart';
import '../storage/shell_credential_store.dart';
import '../../core/models/touch_layout_models.dart';

part 'account_factors.dart';

class AccountService implements FeedbackAccount, CrashAccount, SteamAccess {
  AccountService(
    this._secureStorage, {
    Dio? dio,
    AccountSessionData? savedSession,
  }) : _session = savedSession {
    _dio =
        dio ??
        Dio(
          BaseOptions(
            baseUrl: OsmiumConstants.defaultApiBaseUrl,
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 25),
            headers: {
              'User-Agent': OsmiumConstants.userAgent,
              'X-Client-Version': OsmiumConstants.protocolVersion,
              'Content-Type': 'application/json',
            },
            validateStatus: (_) => true,
          ),
        );
    agreements = AgreementGate(_dio);
  }

  late final AgreementGate agreements;

  void useProxyPolicy(LocalProxyPolicy policy) {
    final adapter = _dio.httpClientAdapter;
    if (adapter is IOHttpClientAdapter) {
      adapter.createHttpClient = policy.createClient;
    }
  }

  static final _oauthPlatform = Platform.isLinux ? 'linux' : 'macos';

  final SecureStorageService _secureStorage;
  late final Dio _dio;
  final mailDelivery = MailDeliveryMonitor();
  String _apiBaseUrl = OsmiumConstants.defaultApiBaseUrl;

  String get apiBaseUrl => _apiBaseUrl;

  void setApiBaseUrl(String baseUrl) {
    var trimmed = baseUrl.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isEmpty) {
      trimmed = OsmiumConstants.defaultApiBaseUrl;
    }
    final origin = _session?.serviceUrl ?? '';
    if (origin.isNotEmpty && origin != trimmed) {
      _session = null;
      _rotateInFlight = null;
    }
    if (trimmed == _apiBaseUrl) return;
    mailDelivery.cancel();
    _apiBaseUrl = trimmed;
    _dio.options.baseUrl = trimmed;
    agreements.changeServer();
    CrashReports.changed(this);
  }

  AccountSessionData? _session;
  Future<AccountApiResult<AccountSessionData>>? _rotateInFlight;
  AccountSessionData? get session => _session;
  Future<bool> Function(AccountChallengeInfo)? solveReadCaptcha;
  bool get isLoggedIn => _session != null && _session!.isStokenValid;
  String get currentLtoken =>
      (_session != null && _session!.isLtokenValid) ? _session!.ltoken : '';

  @override
  String? get feedbackUserId {
    final user = _session;
    if (!isLoggedIn || user == null || user.locked || user.userId.isEmpty ||
        _apiBaseUrl != OsmiumConstants.defaultApiBaseUrl) {
      return null;
    }
    return user.userId;
  }

  @override
  String? get steamUserId => isLoggedIn && session?.locked == false ? session?.userId : null;

  @override
  Future<Map<String, dynamic>> steamCall(
    Map<String, dynamic> data, {
    bool add = false,
  }) async {
    final uid = steamUserId;
    if (uid == null) throw const FormatException('STEAM_DISABLED');
    final response = await _sendAuthed(
      'POST',
      add ? '/api/account/quick-launch/apps' : '/api/account/quick-launch/steam',
      expectedUserId: uid,
      body: data,
    );
    if (uid != steamUserId) throw const FormatException('STEAM_DISABLED');
    if (response.data case {'ok': true, 'data': final Map<String, dynamic> payload}) {
      return payload;
    }
    final code = response.data is Map ? response.data['code'] : null;
    throw FormatException(switch (code) {
      4006 => 'STEAM_DEVICE_OFFLINE',
      4018 => 'STEAM_DISABLED',
      4021 => 'STEAM_UNSUPPORTED',
      _ => add && response.statusCode == 409 ? 'STEAM_ALREADY_ADDED' : 'STEAM_UNAVAILABLE',
    });
  }

  @override
  Future<String?> issueCrashTicket(String owner, String digest) async {
    final uid = feedbackUserId;
    if (uid == null) return null;
    final response = await _sendAuthed(
      'POST',
      '/api/account/crash-ticket',
      expectedUserId: uid,
      body: {
        'platform': _oauthPlatform,
        'owner': owner,
        'digest': digest,
      },
    );
    if (response.statusCode != 200 || uid != feedbackUserId) return null;
    if (response.data case {'ok': true, 'data': {'ticket': String ticket}}) {
      return ticket;
    }
    return null;
  }

  @override
  Future<String?> issueFeedbackTicket(
    String owner, List<FeedbackRecord> logs, Map<String, Object> manifest,
  ) async {
    if (feedbackUserId != owner || logs.length > 6 ||
        logs.any((item) => !item.belongsTo(owner))) {
      return null;
    }
    final response = await _sendAuthed(
      'POST',
      '/api/account/feedback-ticket',
      expectedUserId: owner,
      body: {
        'platform': _oauthPlatform,
        'logs': logs.map((record) => record.toJson()).toList(),
        'transfer': manifest,
      },
    );
    if (response.statusCode != 200 || feedbackUserId != owner) return null;
    final data = response.data;
    if (data case {'ok': true, 'data': {'ticket': String ticket}}) return ticket;
    return null;
  }

  static Future<Directory> _feedbackDirectory() async {
    final root = await getApplicationSupportDirectory();
    return Directory('${root.path}/session-logs');
  }

  FeedbackJournal? openFeedbackJournal({required bool host}) {
    final user = feedbackUserId;
    return user == null ? null : FeedbackJournal(user, _feedbackDirectory, host: host);
  }

  Future<List<FeedbackRecord>> feedbackRecords(String owner) async {
    if (feedbackUserId != owner) return [];
    return FeedbackRecord.load(await _feedbackDirectory(), owner);
  }

  final _sessionController = StreamController<AccountSessionData?>.broadcast();
  @override
  Stream<AccountSessionData?> get sessionStream => _sessionController.stream;

  /// Restores the saved sign-in without touching the network; the caller
  /// refreshes it with [rotateLtoken] in the background.
  Future<AccountSessionData?> initialize() async {
    _session ??= await _secureStorage.loadAccountSession();
    final origin = _session?.serviceUrl ?? '';
    if (origin.isNotEmpty && origin != _apiBaseUrl) _session = null;
    CrashReports.changed(this);
    _sessionController.add(_session);
    return _session;
  }

  Uri resolveUri(String relativeOrAbsolute) {
    final base = Uri.parse('$_apiBaseUrl/');
    final parsed = Uri.tryParse(relativeOrAbsolute);
    if (parsed != null && parsed.hasScheme) {
      return parsed;
    }
    return base.resolve(relativeOrAbsolute.replaceFirst(RegExp(r'^/+'), ''));
  }

  /// Parses the server envelope the same way Windows `ParseEnvelope` does:
  /// `ok` is the envelope flag (never inferred from the HTTP status), the
  /// challenge exists only for HTTP 202 + code 100, and code 101 is pending.
  AccountApiResult<T> _parseEnvelope<T>(
    Response<dynamic> resp,
    T Function(Map<String, dynamic> data)? mapper,
  ) {
    final status = resp.statusCode ?? 0;
    final body = resp.data;
    final map = body is Map<String, dynamic> ? body : const <String, dynamic>{};

    final upgradeRequired = status == HttpStatus.upgradeRequired;
    final okFlag = !upgradeRequired && map['ok'] == true;
    final code = upgradeRequired
        ? OsmiumErrorCode.versionUnsupported
        : (map['code'] as num?)?.toInt() ?? (okFlag ? 0 : status);
    final message = (map['message'] ?? map['error'] ?? '').toString();

    AccountChallengeInfo? challenge;
    if (status == 202 && code == OsmiumErrorCode.accountCaptchaRequired) {
      final rawChallenge = map['challenge'] ?? map['data'];
      if (rawChallenge is Map<String, dynamic>) {
        challenge = AccountChallengeInfo.fromJson(rawChallenge);
      }
    }

    T? mappedData;
    final rawData = map['data'];
    if (okFlag && rawData is Map && rawData['delivery'] is Map) {
      final server = _apiBaseUrl;
      final address = resolveUri('/api/auth/email/delivery');
      final account = _session?.userId;
      final source = resp.requestOptions.uri;
      if (source.origin == address.origin &&
          (source.path.endsWith('/send-code') ||
              source.path.endsWith('/auth/challenge/status') ||
              source.path.endsWith('/auth/result'))) {
        mailDelivery.watch(
          rawData['delivery'],
          current: () => server == _apiBaseUrl && account == _session?.userId,
          query: (token) async {
            final result = await _dio.postUri<dynamic>(
              address,
              data: {'token': token},
              options: Options(followRedirects: false),
            );
            final body = result.data;
            if (result.statusCode != 200 || body is! Map || body['ok'] != true) return null;
            final data = body['data'];
            return data is Map ? data['state'] as String? : null;
          },
        );
      }
    }
    int? retryAfterSec = int.tryParse(resp.headers.value('retry-after') ?? '');
    if ((retryAfterSec == null || retryAfterSec <= 0) &&
        rawData is Map<String, dynamic>) {
      final rawRetry = rawData['retry_after'];
      if (rawRetry is num && rawRetry > 0) {
        retryAfterSec = rawRetry.ceil();
      }
    }
    String twoFaToken = '';
    if (code == OsmiumErrorCode.twoFaRequired &&
        rawData is Map<String, dynamic>) {
      twoFaToken = (rawData['two_fa_token'] ?? '').toString().trim();
    }

    if (challenge == null &&
        twoFaToken.isEmpty &&
        code != OsmiumErrorCode.challengePending &&
        okFlag &&
        mapper != null &&
        rawData is Map<String, dynamic>) {
      mappedData = mapper(rawData);
    }

    return AccountApiResult<T>(
      ok: okFlag,
      httpStatusCode: status,
      code: code,
      message: message,
      data: mappedData,
      challenge: challenge,
      twoFaToken: twoFaToken,
      retryAfterSec: retryAfterSec,
    );
  }

  String _formatWaitDuration(int? seconds) {
    if (seconds == null || seconds <= 0) return '';
    final hours = seconds ~/ 3600;
    final mins = (seconds % 3600) ~/ 60;
    final secs = seconds % 60;
    if (hours > 0 && mins > 0) return appStrings.durationHoursMinutes(hours, mins);
    if (hours > 0) return appStrings.durationHours(hours);
    if (mins > 0) return appStrings.durationMinutes(mins);
    return appStrings.durationSeconds(secs);
  }

  String _formatAccountError(
    int code,
    int status,
    String fallback, {
    int? retryAfterSec,
  }) {
    final wait = _formatWaitDuration(retryAfterSec);
    switch (code) {
      case OsmiumErrorCode.registrationDailyLimit:
        return appStrings.todaysRegistrationLimitHasBeenReached;
      case OsmiumErrorCode.usernameChangeCooldown:
        return wait.isNotEmpty
            ? appStrings.displayNameRetry(wait)
            : appStrings.displayNameChangeCooldown;
      case OsmiumErrorCode.avatarChangeCooldown:
        return wait.isNotEmpty
            ? appStrings.avatarRetry(wait)
            : appStrings.avatarChangeCooldown;
      case OsmiumErrorCode.emailChangeCooldown:
        return wait.isNotEmpty
            ? appStrings.emailChangeCooldown(wait)
            : appStrings.emailChangeLimit;
      case OsmiumErrorCode.recoveryEmailChangeCooldown:
        return wait.isNotEmpty ? appStrings.recoveryEmailRetry(wait) : appStrings.recoveryEmailChangeLimit;
      case OsmiumErrorCode.passwordResetCooldown:
        return wait.isNotEmpty
            ? appStrings.passwordResetCooldown(wait)
            : appStrings.passwordResetLimit;
      case OsmiumErrorCode.invalidEmail:
        return appStrings.pleaseEnterAValidEmailAddress;
      case OsmiumErrorCode.emailMismatch:
        return appStrings.emailAddressDoesNotMatch;
      case OsmiumErrorCode.recoveryEmailNotSet:
        return appStrings.noRecoveryEmailSet;
      case OsmiumErrorCode.recoveryEmailAlreadyUsed:
        return appStrings.thisEmailIsAlreadyInUse;
      case OsmiumErrorCode.recoveryEmailSameAsPrimary:
        return appStrings.recoveryEmailMustDifferFromPrimaryEmail;
      case OsmiumErrorCode.recoverySessionExpired:
        return appStrings.sessionExpiredPleaseTryAgain;
      case OsmiumErrorCode.emailConfirmTooManyAttempts:
        return appStrings.tooManyIncorrectAttemptsTryAgainLater;
      case OsmiumErrorCode.invalidPassword:
        return appStrings.passwordMustBeBetween8And128Characters;
      case OsmiumErrorCode.passwordMatchesAccount:
        return appStrings.passwordMatchesAccount;
      case OsmiumErrorCode.invalidUsername:
        return appStrings.pleaseEnterAValidUsername;
      case OsmiumErrorCode.invalidAvatar:
      case OsmiumErrorCode.payloadTooLarge:
        return appStrings.avatarSizeOrFormatError;
      case OsmiumErrorCode.invalidCredentials:
        return appStrings.incorrectEmailOrPassword;
      case OsmiumErrorCode.emailAlreadyRegistered:
        return appStrings.thisEmailAddressIsAlreadyRegistered;
      case OsmiumErrorCode.accountNotFound:
        return appStrings.noAccountFoundForThisEmailAddress;
      case OsmiumErrorCode.accountLocked:
        return appStrings.theAccountIsLockedUnlockItFirst;
      case OsmiumErrorCode.otpExpired:
        return appStrings.theCodeExpiredRequestANewOne;
      case OsmiumErrorCode.otpInvalid:
      case OsmiumErrorCode.invalidOtpFormat:
        return appStrings.incorrectCode;
      case OsmiumErrorCode.otpTooManyAttempts:
        return appStrings.tooManyIncorrectCodesRequestANewOne;
      case OsmiumErrorCode.otpCooldown:
        return appStrings.verificationRateLimit;
      case OsmiumErrorCode.smtpNotConfigured:
        return appStrings.thisServerHasnTConfiguredEmailDeliveryYet;
      case OsmiumErrorCode.smtpRecipientRejected:
        return appStrings.mailRejected;
      case OsmiumErrorCode.smtpSendFailed:
        return appStrings.verificationEmailFailed;
      case OsmiumErrorCode.smtpTimeout:
        return appStrings.theMailServerTimedOutTryAgainLater;
      case OsmiumErrorCode.rateLimited:
        return appStrings.tooManyRequestsPleaseTryAgainShortly;
      case OsmiumErrorCode.serviceQuotaExceeded:
        return appStrings.serviceTemporarilyUnavailable;
      case OsmiumErrorCode.accountProfileIncomplete:
        return appStrings.linkEmailAndPasswordHint;
      case OsmiumErrorCode.accountEmailRequired:
        return appStrings.pleaseLinkAnEmailAddressFirst;
      case OsmiumErrorCode.passwordAlreadySet:
        return appStrings.loginPasswordAlreadySet;
      case OsmiumErrorCode.oauthAlreadyBound:
        return appStrings.accountLinkedElsewhere;
      case OsmiumErrorCode.oauthProviderAlreadyBound:
        return appStrings.signInMethodAlreadyLinked;
      case OsmiumErrorCode.oauthProviderInvalid:
        return appStrings.unsupportedSignInMethod;
      case OsmiumErrorCode.oauthExpired:
        return appStrings.authorizationTimedOutPleaseTryAgain;
      case OsmiumErrorCode.oauthFailed:
        return appStrings.signInWasNotCompletedPleaseTryAgain;
      case OsmiumErrorCode.oauthNotConfigured:
        return appStrings.signInMethodUnavailable;
      case OsmiumErrorCode.twoFaInvalid:
        return appStrings.incorrect2FaCodePleaseTryAgain;
      case OsmiumErrorCode.twoFaExpired:
        return appStrings.option2FaSessionExpiredPleaseSignInAgain;
      case OsmiumErrorCode.loginKeyInvalid:
        return appStrings.invalidOrRevokedLoginKey;
      case OsmiumErrorCode.loginKeyLimitExceeded:
        return appStrings.maximumLimitOf10LoginKeysReached;
      case OsmiumErrorCode.versionUnsupported:
        return appStrings.appUpgradeRequired;
      case OsmiumErrorCode.deviceIdConflict:
        return appStrings.deviceIdConflictPleaseTryAgain;
      case OsmiumErrorCode.forbidden:
      case OsmiumErrorCode.accountAuthRequired:
        return appStrings.sessionExpiredPleaseSignInAgain;
    }
    if (status == 426) return appStrings.appUpgradeRequired;
    if (status == 423) return appStrings.theAccountIsLockedUnlockItFirst;
    if (status == 429) return appStrings.tooManyRequestsPleaseTryAgainShortly;
    return fallback;
  }

  Future<AccountApiResult<AccountSessionData>> startLogin({
    required String email,
    required String password,
    required DeviceIdentity identity,
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/login',
        data: {
          'email': email.trim(),
          'password': password,
          'device_id': identity.deviceId,
          'device_name': identity.deviceName,
          'os_version': OsmiumConstants.osVersion,
          'device_secret': identity.deviceSecret,
        },
      );
      final parsed = _parseEnvelope<AccountSessionData>(
        resp,
        AccountSessionData.fromLoginPayload,
      );
      return await _finishSignIn(parsed, parsed.data);
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> pollChallenge({
    required AccountChallengeInfo challenge,
    required CancelToken cancelToken,
  }) async {
    try {
      final uri = resolveUri(
        challenge.pollUrl.isNotEmpty
            ? challenge.pollUrl
            : '/api/challenge/${challenge.challengeId}',
      );
      final resp = await _dio.getUri<dynamic>(
        uri.replace(queryParameters: {...uri.queryParameters, 'wait': '1'}),
        cancelToken: cancelToken,
        options: Options(
          headers: {'X-Challenge-Secret': challenge.challengeSecret},
          followRedirects: false,
        ),
      );
      final body = resp.data is Map<String, dynamic>
          ? resp.data as Map<String, dynamic>
          : <String, dynamic>{};
      final code = (body['code'] as num?)?.toInt() ?? 0;
      final statusText = (body['status'] ?? '').toString().toLowerCase();

      // Windows treats code 101 as the only pending state; every other
      // response (including `ok:false` and non-202 HTTP statuses) is terminal.
      if (code == OsmiumErrorCode.challengePending || statusText == 'pending') {
        return const AccountApiResult(
          ok: false,
          httpStatusCode: 202,
          code: OsmiumErrorCode.challengePending,
          message: 'pending',
        );
      }

      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      final data = parsed.data;
      if (cancelToken.isCancelled) {
        return const AccountApiResult(ok: false, httpStatusCode: 0);
      }
      if (parsed.ok && data != null && data.containsKey('stoken')) {
        return await _finishSignIn(
          parsed,
          AccountSessionData.fromLoginPayload(data),
        );
      }
      if (!parsed.ok && !parsed.isPending) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.verificationFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<({bool enabled, bool verifyEmail})> registrationConfig() async {
    try {
      final response = await _dio.get<dynamic>('/api/auth/registration-config');
      final result = _parseEnvelope<Map<String, dynamic>>(response, (m) => m);
      final data = result.data;
      if (result.ok && data != null) {
        return (
          enabled: data['enabled'] == true,
          verifyEmail: data['verify_email'] != false,
        );
      }
    } catch (_) {}
    return (enabled: true, verifyEmail: true);
  }

  Future<AccountApiResult<Map<String, dynamic>>> startRegisterSendCode(
    String email,
  ) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/register/send-code',
        data: {'email': email.trim()},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok && !parsed.needsCaptcha) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> completeRegister({
    required String email,
    required String code,
    required String password,
    required String username,
    required DeviceIdentity identity,
  }) async {
    final normalizedPassword = password.trim().toLowerCase();
    if (normalizedPassword.isNotEmpty &&
        (normalizedPassword == email.trim().toLowerCase() ||
            normalizedPassword == username.trim().toLowerCase())) {
      const code = OsmiumErrorCode.passwordMatchesAccount;
      return AccountApiResult(
        ok: false,
        httpStatusCode: 400,
        code: code,
        message: _formatAccountError(code, 400, ''),
      );
    }

    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/register/confirm',
        data: {
          'email': email.trim(),
          'username': username.trim(),
          'password': password,
          'code': code.trim(),
          'device_id': identity.deviceId,
          'device_name': identity.deviceName,
          'os_version': OsmiumConstants.osVersion,
          'device_secret': identity.deviceSecret,
        },
      );
      final parsed = _parseEnvelope<AccountSessionData>(
        resp,
        AccountSessionData.fromLoginPayload,
      );
      return await _finishSignIn(parsed, parsed.data);
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<OAuthProvidersData>> fetchOAuthProviders() async {
    try {
      final nativeApple = await AppleAuthorization.available();
      final resp = await _dio.get<dynamic>(
        '/api/auth/oauth/providers',
        queryParameters: {'platform': _oauthPlatform, if (nativeApple) 'apple_native': '1'},
      );
      final parsed = _parseEnvelope<OAuthProvidersData>(
        resp,
        OAuthProvidersData.fromJson,
      );
      if (!parsed.ok || parsed.data == null) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            appStrings.thirdPartySignInIsTemporarilyUnavailable,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.thirdPartySignInIsTemporarilyUnavailable,
      );
    }
  }

  Future<AccountApiResult<OAuthStartData>> startOAuthLogin({
    required String provider,
    required DeviceIdentity identity,
  }) async {
    try {
      final nativeApple = provider == 'apple' && await AppleAuthorization.available();
      final resp = await _dio.post<dynamic>(
        '/api/auth/oauth/start',
        data: {
          'provider': provider.trim().toLowerCase(),
          if (nativeApple) 'apple_native': true,
          'platform': _oauthPlatform,
          'device_id': identity.deviceId,
          'device_name': identity.deviceName,
          'os_version': OsmiumConstants.osVersion,
          'device_secret': identity.deviceSecret,
        },
      );
      final parsed = _parseEnvelope<OAuthStartData>(
        resp,
        OAuthStartData.fromJson,
      );
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTStartTheSignInPleaseTryAgain,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AppleAuthorizationResult> authorizeNativeApple(
    OAuthStartData session, {
    required bool Function() stillActive,
  }) {
    if (!session.usesNativeApple) {
      return Future.value(AppleAuthorizationResult.failed);
    }
    return AppleAuthorization.authorize(
      state: session.state,
      nonce: session.appleNonce,
      submit: (grant) async {
        if (!stillActive()) return false;
        final response = await _dio.post<dynamic>(
          '/api/auth/oauth/apple/native',
          data: grant,
          options: Options(
            followRedirects: false,
            headers: {'X-OAuth-Secret': session.pollSecret},
          ),
        );
        final body = response.data;
        return response.statusCode == 200 && body is Map && body['ok'] == true;
      },
    );
  }

  Future<AccountApiResult<OAuthStatusData>> pollOAuthStatus({
    required String pollUrl,
    required String pollSecret,
  }) async {
    try {
      final uri = resolveUri(pollUrl);
      if (uri.origin != resolveUri('/').origin ||
          uri.userInfo.isNotEmpty ||
          pollSecret.isEmpty) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: 400,
          message: appStrings.invalidAuthorizationSession,
        );
      }
      final resp = await _dio.getUri<dynamic>(
        uri,
        options: Options(
          headers: {'X-OAuth-Secret': pollSecret},
          followRedirects: false,
        ),
      );
      final parsed = _parseEnvelope<OAuthStatusData>(
        resp,
        OAuthStatusData.fromJson,
      );
      if (parsed.ok &&
          parsed.data != null &&
          parsed.data!.state == 'completed' &&
          parsed.data!.intent != 'bind' &&
          parsed.data!.session != null) {
        final sess = parsed.data!.session!;
        if (sess.stoken.isNotEmpty && sess.ltoken.isNotEmpty) {
          await _setSession(sess);
        }
      } else if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.authorizationWasnTCompletedPleaseTryAgain,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<void> cancelOAuthLogin({
    required String state,
    required String pollSecret,
  }) async {
    try {
      await _dio.post<dynamic>(
        '/api/auth/oauth/cancel',
        data: {'state': state},
        options: Options(headers: {'X-OAuth-Secret': pollSecret}),
      );
    } catch (_) {}
  }

  Future<AccountApiResult<OAuthBindingsData>> fetchOAuthBindings() async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final nativeApple = await AppleAuthorization.available();
      final nativeFlag = nativeApple ? 1 : 0;
      final resp = await _sendAuthed(
        'GET',
        '/api/account/oauth/bindings?platform=$_oauthPlatform&apple_native=$nativeFlag',
      );
      final parsed = _parseEnvelope<OAuthBindingsData>(
        resp,
        OAuthBindingsData.fromJson,
      );
      if (!parsed.ok || parsed.data == null) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTLoadLinkedPlatformAccounts,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<OAuthStartData>> startOAuthBind({
    required String provider,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final nativeApple = provider == 'apple' && await AppleAuthorization.available();
      final resp = await _sendAuthed(
        'POST',
        '/api/account/oauth/bind/start',
        body: {
          'provider': provider.trim().toLowerCase(),
          if (nativeApple) 'apple_native': true,
          'platform': _oauthPlatform,
        },
      );
      final parsed = _parseEnvelope<OAuthStartData>(
        resp,
        OAuthStartData.fromJson,
      );
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTStartLinkingPleaseTryAgain,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> unbindOAuthProvider({
    required String provider,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/oauth/unbind',
        body: {'provider': provider.trim().toLowerCase()},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTUnlinkPleaseTryAgain,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> rotateLtoken() {
    final existing = _rotateInFlight;
    if (existing != null) return existing;
    final future = _rotateLtokenCore();
    _rotateInFlight = future;
    future.whenComplete(() {
      if (identical(_rotateInFlight, future)) {
        _rotateInFlight = null;
      }
    });
    return future;
  }

  Future<AccountApiResult<AccountSessionData>> _rotateLtokenCore() async {
    final cur = _session;
    if (cur == null || !cur.isStokenValid) {
      await clearSession();
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/ltoken',
        data: const <String, dynamic>{},
        options: Options(headers: {'X-SToken': cur.stoken}, followRedirects: false),
      );
      final status = resp.statusCode ?? 0;
      if (status == 403) {
        if (_session?.stoken == cur.stoken) {
          await clearSession();
        }
        return AccountApiResult(
          ok: false,
          httpStatusCode: 403,
          message: appStrings.yourSignInCredentialsExpired,
        );
      }
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.ok && parsed.data != null) {
        final d = parsed.data!;
        final ltok = (d['ltoken'] ?? '').toString();
        if (ltok.isNotEmpty) {
          final latest = _session;
          if (latest == null || latest.stoken != cur.stoken) {
            return AccountApiResult(
              ok: false,
              httpStatusCode: 401,
              message: appStrings.notSignedInLabel,
            );
          }
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          final exp = (d['expires_in'] as num?)?.toInt() ?? 0;
          final hasAvatarKey = d.containsKey('avatar_data');
          final rawAvatar = d['avatar_data'] as String?;
          final trimmedAvatar = rawAvatar?.trim();
          final serverDeviceId = (d['device_id'] as String?)?.trim();
          final nextHasEmail = d.containsKey('has_email')
              ? d['has_email'] == true
              : latest.hasEmail;
          final nextHasRecovery = d.containsKey('has_recovery_email')
              ? d['has_recovery_email'] == true
              : latest.hasRecoveryEmail;
          final nextHasPassword = d.containsKey('has_password')
              ? d['has_password'] == true
              : latest.hasPassword;
          final updated = latest.copyWith(
            avatarReview: AvatarReview.parse(d['avatar_review']),
            userId: (d['user_id'] ?? latest.userId).toString(),
            email: nextHasEmail ? (d['email'] ?? latest.email).toString() : '',
            recoveryEmail: nextHasRecovery
                ? (d['recovery_email'] ?? latest.recoveryEmail).toString()
                : '',
            hasRecoveryEmail: nextHasRecovery,
            username: (d['username'] ?? latest.username).toString(),
            avatarData:
                (hasAvatarKey &&
                    trimmedAvatar != null &&
                    trimmedAvatar.isNotEmpty)
                ? trimmedAvatar
                : null,
            clearAvatar:
                hasAvatarKey &&
                (trimmedAvatar == null || trimmedAvatar.isEmpty),
            ltoken: ltok,
            ltokenExpiresAtUnix: exp > 0 ? now + exp : 0,
            accountStatus: (d['account_status'] ?? latest.accountStatus)
                .toString(),
            locked: d['locked'] == true,
            hasEmail: nextHasEmail,
            hasPassword: nextHasPassword,
            twoFaEnabled: d.containsKey('two_fa_enabled')
                ? d['two_fa_enabled'] == true
                : latest.twoFaEnabled,
            assignedDeviceId:
                (serverDeviceId != null && serverDeviceId.isNotEmpty)
                ? serverDeviceId
                : latest.assignedDeviceId,
          );
          await accounts.save(updated, refresh: true);
          return AccountApiResult(ok: true, httpStatusCode: 200, data: updated);
        }
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: status,
        message: parsed.message,
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<bool> ensureAuthenticated({bool forceRotate = false}) async {
    if (!forceRotate && _session != null && _session!.isLtokenValid) {
      return true;
    }
    if (!isLoggedIn) return false;
    final res = await rotateLtoken();
    return res.ok && currentLtoken.isNotEmpty;
  }

  void Function() _requestGuard(String path) {
    final requestToken = _session?.stoken;
    final requestServer = _apiBaseUrl;
    return () {
      if (_session?.stoken != requestToken || _apiBaseUrl != requestServer) {
        throw DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.cancel,
          error: 'Account changed',
        );
      }
    };
  }

  Future<Response<dynamic>> _sendAuthed(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
    String? expectedUserId,
  }) async {
    final expectedBaseUrl = _apiBaseUrl;
    final checkOwner = _requestGuard(path);
    await ensureAuthenticated();
    checkOwner();
    final userId = _session?.userId;
    final baseUrl = _apiBaseUrl;
    final factor = path.startsWith('/api/account/passkeys/') || path.startsWith('/api/account/2fa/');
    Future<Response<dynamic>> sendOnce() async {
      checkOwner();
      if (expectedUserId != null &&
          (_session?.userId != expectedUserId || _apiBaseUrl != expectedBaseUrl)) {
        throw StateError('Account changed');
      }
      final result = await _dio.request<dynamic>(
        path,
        data: body,
        options: Options(
          method: method,
          followRedirects: factor || path == '/api/account/feedback-ticket' ||
                  path == '/api/account/crash-ticket' || path.startsWith('/api/account/quick-launch/')
              ? false
              : null,
          headers: {...?extraHeaders, 'X-LToken': currentLtoken},
        ),
      );
      checkOwner();
      return result;
    }

    var resp = await sendOnce();
    if (!factor && (resp.statusCode == 401 || resp.statusCode == 403) && isLoggedIn) {
      final rotated = await rotateLtoken();
      if (rotated.ok) {
        resp = await sendOnce();
      }
    }
    final solver = solveReadCaptcha;
    if (method == 'GET' && resp.statusCode == 202 && solver != null) {
      final challenge = _parseEnvelope<Object?>(resp, null).challenge;
      if (challenge != null && await solver(challenge) &&
          userId == _session?.userId && baseUrl == _apiBaseUrl) {
        resp = await sendOnce();
      }
    }
    checkOwner();
    return resp;
  }

  Future<Response<dynamic>> _sendAuthedUri(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
  }) async {
    final checkOwner = _requestGuard(uri.path);
    await ensureAuthenticated();
    checkOwner();
    Future<Response<dynamic>> sendOnce() async {
      checkOwner();
      final result = await _dio.requestUri<dynamic>(
        uri,
        data: body,
        options: Options(
          method: method,
          followRedirects: false,
          headers: {...?extraHeaders, 'X-LToken': currentLtoken},
        ),
      );
      checkOwner();
      return result;
    }

    var resp = await sendOnce();
    if ((resp.statusCode == 401 || resp.statusCode == 403) && isLoggedIn) {
      final rotated = await rotateLtoken();
      if (rotated.ok) {
        resp = await sendOnce();
      }
    }
    checkOwner();
    return resp;
  }

  String _formatQrError(int code, int status, String fallback) {
    switch (code) {
      case OsmiumErrorCode.qrExpired:
        return appStrings.qrCodeExpiredLabel;
      case OsmiumErrorCode.qrNotFound:
        return appStrings.invalidSignInQrCode;
      case OsmiumErrorCode.qrInvalidSignature:
        return appStrings.qrCodeSignatureCheckFailed;
      case OsmiumErrorCode.qrStateInvalid:
        return appStrings.theQrCodeChangedPleaseScanAgain;
      case OsmiumErrorCode.qrConfirmCooldown:
        return appStrings.checkTheSignInDetailsBeforeConfirming;
      case OsmiumErrorCode.qrCancelled:
        return appStrings.thisSignInRequestWasCancelled;
      case OsmiumErrorCode.accountLocked:
        return appStrings.qrSignInLocked;
      case OsmiumErrorCode.rateLimited:
        return appStrings.tooManyAttemptsTryAgainLater;
    }
    if (status == 401 || status == 403) {
      return appStrings.sessionExpiredPleaseSignInAgain;
    }
    return fallback.isNotEmpty ? fallback : appStrings.requestFailure(status);
  }

  /// Step 1 (mobile): Register the scanned QR login request on the server with
  /// custom `X-QR-Action: register` header and channel (`in_app` / `external`).
  Future<AccountApiResult<QrMobileRegisterData>> registerMobileQrLogin(
    QrParsedRequest request,
  ) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.signInToYourOsmiumAccountFirst,
      );
    }
    try {
      final body = <String, dynamic>{
        'qr_url': request.qrUrl,
        'channel': request.channel,
        if (request.isExternal && request.extTs != null)
          'ext_ts': request.extTs,
        if (request.isExternal && request.extNonce != null)
          'ext_nonce': request.extNonce,
        if (request.isExternal && request.extSig != null)
          'ext_sig': request.extSig,
      };
      final resp = await _sendAuthed(
        'POST',
        '/api/auth/qr/mobile/register',
        body: body,
        extraHeaders: const {'X-QR-Action': 'register'},
      );
      final parsed = _parseEnvelope<QrMobileRegisterData>(
        resp,
        QrMobileRegisterData.fromJson,
      );
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatQrError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  /// Step 2 (mobile): Request the QR code URL with the app-verify headers
  /// (`X-Osmium-QR-Mode: app-verify`, `X-QR-Scan-Token`, `X-QR-Scan-Nonce`,
  /// `X-QR-Channel`) to trigger the Geetest human-verification challenge.
  Future<AccountApiResult<Map<String, dynamic>>> requestQrVerifyChallenge(
    QrMobileRegisterData registration,
  ) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.signInToYourOsmiumAccountFirst,
      );
    }
    final verifyUri = resolveUri(registration.verifyUrl);
    final baseUri = Uri.parse(_apiBaseUrl);
    if (verifyUri.scheme.toLowerCase() != baseUri.scheme.toLowerCase() ||
        verifyUri.host.toLowerCase() != baseUri.host.toLowerCase() ||
        verifyUri.port != baseUri.port ||
        verifyUri.path != '/qr/login') {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 400,
        code: OsmiumErrorCode.qrInvalidSignature,
        message: appStrings.unexpectedVerificationDomain,
      );
    }
    try {
      final headers = <String, String>{
        ...registration.requiredHeaders,
        'X-Osmium-QR-Mode': 'app-verify',
        'X-QR-Scan-Token': registration.scanToken,
        'X-QR-Scan-Nonce': registration.scanNonce,
        'X-QR-Channel': registration.channel,
      };
      final resp = await _sendAuthedUri(
        'GET',
        verifyUri,
        extraHeaders: headers,
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok && !parsed.needsCaptcha) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatQrError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  /// Step 3 (mobile): Confirm or cancel PC login after inspecting PC info and
  /// waiting out the mandatory confirmation cooldown.
  Future<AccountApiResult<Map<String, dynamic>>> confirmMobileQrLogin({
    required String qid,
    required String confirmToken,
    required bool approve,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.signInToYourOsmiumAccountFirst,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/auth/qr/mobile/confirm',
        body: {'qid': qid, 'action': approve ? 'confirm' : 'cancel'},
        extraHeaders: {'X-QR-Confirm-Token': confirmToken},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok) {
        final retryAfterRaw = resp.headers.value('retry-after');
        final retryAfterSec = int.tryParse(retryAfterRaw ?? '');
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatQrError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message,
          ),
          data: retryAfterSec != null ? {'retry_after': retryAfterSec} : null,
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  /// Fetches the latest account profile (including `avatar_data`, `username`,
  /// `email`, and lock state) from `/api/account/status`, matching desktop
  /// `AccountService.GetAccountStatusAsync`.
  Future<AccountApiResult<AccountSessionData>> fetchAccountStatus() async {
    final cur = _session;
    if (!isLoggedIn || cur == null) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed('GET', '/api/account/status');
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.ok && parsed.data != null) {
        final latest = _session;
        if (latest == null || latest.userId != cur.userId) {
          return AccountApiResult(
            ok: false,
            httpStatusCode: 401,
            message: appStrings.notSignedInLabel,
          );
        }
        final d = parsed.data!;
        final hasAvatarKey = d.containsKey('avatar_data');
        final rawAvatar = d['avatar_data'] as String?;
        final trimmedAvatar = rawAvatar?.trim();
        final status = (d['account_status'] ?? latest.accountStatus).toString();
        final locked = d['locked'] == true || status.toLowerCase() == 'locked';
        final nextHasEmail = d.containsKey('has_email')
            ? d['has_email'] == true
            : latest.hasEmail;
        final nextHasRecovery = d.containsKey('has_recovery_email')
            ? d['has_recovery_email'] == true
            : latest.hasRecoveryEmail;
        final nextHasPassword = d.containsKey('has_password')
            ? d['has_password'] == true
            : latest.hasPassword;
        final updated = latest.copyWith(
          avatarReview: AvatarReview.parse(d['avatar_review']),
          userId: (d['user_id'] ?? latest.userId).toString(),
          email: nextHasEmail ? (d['email'] ?? latest.email).toString() : '',
          recoveryEmail: nextHasRecovery
              ? (d['recovery_email'] ?? latest.recoveryEmail).toString()
              : '',
          hasRecoveryEmail: nextHasRecovery,
          username: (d['username'] ?? latest.username).toString(),
          avatarData:
              (hasAvatarKey &&
                  trimmedAvatar != null &&
                  trimmedAvatar.isNotEmpty)
              ? trimmedAvatar
              : null,
          clearAvatar:
              hasAvatarKey && (trimmedAvatar == null || trimmedAvatar.isEmpty),
          accountStatus: status,
          locked: locked,
          hasEmail: nextHasEmail,
          hasPassword: nextHasPassword,
          twoFaEnabled: d.containsKey('two_fa_enabled')
              ? d['two_fa_enabled'] == true
              : latest.twoFaEnabled,
        );
        await accounts.save(updated, refresh: true);
        return AccountApiResult(
          ok: true,
          httpStatusCode: parsed.httpStatusCode,
          data: updated,
        );
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        message: parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTLoadTheAccount,
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  /// Updates account nickname and/or avatar via `POST /api/account/profile`,
  /// matching desktop `AccountService.UpdateProfileAsync`. Pass
  /// `clearAvatar: true` to remove the current avatar (`avatar_data: ""`).
  Future<AccountApiResult<AccountSessionData>> updateProfile({
    String? username,
    String? avatarData,
    bool clearAvatar = false,
  }) async {
    final cur = _session;
    if (!isLoggedIn || cur == null) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    final payload = <String, dynamic>{};
    if (username != null) {
      payload['username'] = username.trim();
    }
    if (clearAvatar) {
      payload['avatar_data'] = '';
    } else if (avatarData != null) {
      payload['avatar_data'] = avatarData;
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/profile',
        body: payload,
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.ok) {
        final latest = _session;
        if (latest == null || latest.userId != cur.userId) {
          return AccountApiResult(
            ok: false,
            httpStatusCode: 401,
            message: appStrings.notSignedInLabel,
          );
        }
        final d = parsed.data ?? const <String, dynamic>{};
        final nextUsername = (d['username'] ?? username ?? latest.username)
            .toString()
            .trim();
        final hasAvatarInResp = d.containsKey('avatar_data');
        final respAvatar = (d['avatar_data'] as String?)?.trim();
        final bool shouldClear =
            clearAvatar ||
            (hasAvatarInResp && (respAvatar == null || respAvatar.isEmpty));
        final String? nextAvatar = shouldClear
            ? null
            : (hasAvatarInResp
                  ? respAvatar
                  : (avatarData ?? latest.avatarData));
        final updated = latest.copyWith(
          username: nextUsername.isNotEmpty ? nextUsername : latest.username,
          avatarReview: AvatarReview.parse(d['avatar_review']),
          avatarData: nextAvatar,
          clearAvatar: shouldClear,
        );
        await accounts.save(updated, refresh: true);
        return AccountApiResult(
          ok: true,
          httpStatusCode: parsed.httpStatusCode,
          data: updated,
        );
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        retryAfterSec: parsed.retryAfterSec,
        message: _formatAccountError(
          parsed.code,
          parsed.httpStatusCode,
          parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTUpdateTheProfile,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<RecoveryLookupData>> lookupAccountRecovery(
    String email,
  ) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/recovery/lookup',
        data: {'email': email.trim()},
      );
      final parsed = _parseEnvelope<RecoveryLookupData>(
        resp,
        RecoveryLookupData.fromJson,
      );
      if (!parsed.ok || parsed.data == null) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTFindTheAccount,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> startResetPasswordSendCode({
    required String recoveryToken,
    required String channel,
    required String confirmEmail,
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/reset-password/send-code',
        data: {
          'recovery_token': recoveryToken.trim(),
          'channel': channel.trim().toLowerCase(),
          'confirm_email': confirmEmail.trim(),
        },
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok && !parsed.needsCaptcha) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> confirmResetPassword({
    required String recoveryToken,
    required String channel,
    required String confirmEmail,
    required String code,
    required String newPassword,
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/reset-password/confirm',
        data: {
          'recovery_token': recoveryToken.trim(),
          'channel': channel.trim().toLowerCase(),
          'confirm_email': confirmEmail.trim(),
          'code': code.trim(),
          'new_password': newPassword,
        },
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.passwordResetFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> startRecoveryLoginSendCode({
    required String recoveryToken,
    required String confirmEmail,
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/recovery-login/send-code',
        data: {
          'recovery_token': recoveryToken.trim(),
          'confirm_email': confirmEmail.trim(),
        },
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok && !parsed.needsCaptcha) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> confirmRecoveryLogin({
    required String recoveryToken,
    required String confirmEmail,
    required String code,
    required DeviceIdentity identity,
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/recovery-login/confirm',
        data: {
          'recovery_token': recoveryToken.trim(),
          'confirm_email': confirmEmail.trim(),
          'code': code.trim(),
          'device_id': identity.deviceId,
          'device_name': identity.deviceName,
          'os_version': OsmiumConstants.osVersion,
          'device_secret': identity.deviceSecret,
        },
      );
      final parsed = _parseEnvelope<AccountSessionData>(
        resp,
        AccountSessionData.fromLoginPayload,
      );
      if (parsed.requiresTwoFa) return parsed;
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.signInFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return await _finishSignIn(parsed, parsed.data);
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> startChangeEmailSendCode({
    String? password,
    String? currentEmail,
    required String newEmail,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final body = <String, dynamic>{
        'new_email': newEmail.trim(),
        if (password != null && password.isNotEmpty) 'password': password,
        if (currentEmail != null && currentEmail.trim().isNotEmpty)
          'current_email': currentEmail.trim(),
      };
      final resp = await _sendAuthed(
        'POST',
        '/api/account/email/send-code',
        body: body,
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok && !parsed.needsCaptcha) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> confirmChangeEmail({
    String? password,
    required String newEmail,
    required String code,
  }) async {
    final cur = _session;
    if (!isLoggedIn || cur == null) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final body = <String, dynamic>{
        'new_email': newEmail.trim(),
        'code': code.trim(),
        if (password != null && password.isNotEmpty) 'password': password,
      };
      final resp = await _sendAuthed(
        'POST',
        '/api/account/email/confirm',
        body: body,
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.ok) {
        final latest = _session;
        if (latest == null || latest.userId != cur.userId) {
          return AccountApiResult(
            ok: false,
            httpStatusCode: 401,
            message: appStrings.notSignedInLabel,
          );
        }
        final d = parsed.data ?? const <String, dynamic>{};
        final updatedEmail = (d['email'] ?? '').toString().trim();
        final updated = latest.copyWith(
          email: updatedEmail.isNotEmpty ? updatedEmail : latest.email,
          hasEmail: d.containsKey('has_email') ? d['has_email'] == true : true,
          hasPassword: d.containsKey('has_password')
              ? d['has_password'] == true
              : latest.hasPassword,
        );
        await accounts.save(updated, refresh: true);
        return AccountApiResult(
          ok: true,
          httpStatusCode: parsed.httpStatusCode,
          data: updated,
        );
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        retryAfterSec: parsed.retryAfterSec,
        message: _formatAccountError(
          parsed.code,
          parsed.httpStatusCode,
          parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTUpdateTheEmail,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>>
  startBindRecoveryEmailSendCode({
    required String password,
    required String currentEmail,
    required String recoveryEmail,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/recovery-email/send-code',
        body: {
          'password': password,
          'current_email': currentEmail.trim(),
          'recovery_email': recoveryEmail.trim(),
        },
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok && !parsed.needsCaptcha) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> confirmBindRecoveryEmail({
    required String password,
    required String recoveryEmail,
    required String code,
  }) async {
    final cur = _session;
    if (!isLoggedIn || cur == null) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/recovery-email/confirm',
        body: {
          'password': password,
          'recovery_email': recoveryEmail.trim(),
          'code': code.trim(),
        },
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.ok) {
        final latest = _session;
        if (latest == null || latest.userId != cur.userId) {
          return AccountApiResult(
            ok: false,
            httpStatusCode: 401,
            message: appStrings.notSignedInLabel,
          );
        }
        final d = parsed.data ?? const <String, dynamic>{};
        final updated = latest.copyWith(
          recoveryEmail: (d['recovery_email'] ?? '').toString().trim(),
          hasRecoveryEmail: d['has_recovery_email'] == true,
        );
        await accounts.save(updated, refresh: true);
        return AccountApiResult(
          ok: true,
          httpStatusCode: parsed.httpStatusCode,
          data: updated,
        );
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        retryAfterSec: parsed.retryAfterSec,
        message: _formatAccountError(
          parsed.code,
          parsed.httpStatusCode,
          parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTUpdateTheRecoveryEmail,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>>
  startRemoveRecoveryEmailSendCode({
    required String password,
    required String confirmEmail,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/recovery-email/remove/send-code',
        body: {'password': password, 'confirm_email': confirmEmail.trim()},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok && !parsed.needsCaptcha) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> confirmRemoveRecoveryEmail({
    required String password,
    required String code,
  }) async {
    final cur = _session;
    if (!isLoggedIn || cur == null) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/recovery-email/remove/confirm',
        body: {'password': password, 'code': code.trim()},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.ok) {
        final latest = _session;
        if (latest == null || latest.userId != cur.userId) {
          return AccountApiResult(
            ok: false,
            httpStatusCode: 401,
            message: appStrings.notSignedInLabel,
          );
        }
        final updated = latest.copyWith(
          recoveryEmail: '',
          hasRecoveryEmail: false,
        );
        await accounts.save(updated, refresh: true);
        return AccountApiResult(
          ok: true,
          httpStatusCode: parsed.httpStatusCode,
          data: updated,
        );
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        retryAfterSec: parsed.retryAfterSec,
        message: _formatAccountError(
          parsed.code,
          parsed.httpStatusCode,
          parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTRemoveTheRecoveryEmail,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> startSetPasswordSendCode({
    required String confirmEmail,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/password/send-code',
        body: {'confirm_email': confirmEmail.trim()},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (!parsed.ok && !parsed.needsCaptcha) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> confirmSetPassword({
    required String code,
    required String newPassword,
  }) async {
    final cur = _session;
    if (!isLoggedIn || cur == null) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/password/confirm',
        body: {'code': code.trim(), 'new_password': newPassword},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.ok) {
        final latest = _session;
        if (latest == null || latest.userId != cur.userId) {
          return AccountApiResult(
            ok: false,
            httpStatusCode: 401,
            message: appStrings.notSignedInLabel,
          );
        }
        final d = parsed.data ?? const <String, dynamic>{};
        final updated = latest.copyWith(
          hasEmail: d.containsKey('has_email') ? d['has_email'] == true : true,
          hasPassword: d.containsKey('has_password')
              ? d['has_password'] == true
              : true,
        );
        await accounts.save(updated, refresh: true);
        return AccountApiResult(
          ok: true,
          httpStatusCode: parsed.httpStatusCode,
          data: updated,
        );
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        retryAfterSec: parsed.retryAfterSec,
        message: _formatAccountError(
          parsed.code,
          parsed.httpStatusCode,
          parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSetThePassword,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<List<AccountDeviceDto>>> fetchDevices() async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed('GET', '/api/account/devices');
      final status = resp.statusCode ?? 0;
      final body = resp.data;
      if (status == 200 && body is Map<String, dynamic>) {
        final rawList = (body['data'] is Map<String, dynamic>)
            ? (body['data']['devices'] as List<dynamic>? ?? const [])
            : (body['devices'] as List<dynamic>? ?? const []);
        final devices = rawList
            .whereType<Map<String, dynamic>>()
            .take(100)
            .map(AccountDeviceDto.fromJson)
            .toList();
        return AccountApiResult(
          ok: true,
          httpStatusCode: status,
          data: devices,
        );
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: status,
        message: appStrings.couldnTLoadTheDeviceList,
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<AccountApiResult<List<QuickLaunchAppDto>>>
  fetchQuickLaunchApps() async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed('GET', '/api/account/quick-launch/apps');
      final status = resp.statusCode ?? 0;
      final body = resp.data;
      if (status == 200 && body is Map<String, dynamic>) {
        final rawList = (body['data'] is Map<String, dynamic>)
            ? (body['data']['apps'] as List<dynamic>? ?? const [])
            : (body['apps'] as List<dynamic>? ?? const []);
        final apps = rawList
            .whereType<Map<String, dynamic>>()
            .map(QuickLaunchAppDto.fromJson)
            .toList();
        return AccountApiResult(ok: true, httpStatusCode: status, data: apps);
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: status,
        message: appStrings.couldnTLoadQuickLaunchApps,
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<AccountApiResult<List<AccountDeviceDto>>> renameDevice(
    String deviceId,
    String customName,
  ) async {
    try {
      final normalizedId = DeviceIdentity.normalizeDeviceId(deviceId);
      final resp = await _sendAuthed(
        'POST',
        '/api/account/devices/rename',
        expectedUserId: _session?.userId,
        body: {'device_id': normalizedId, 'custom_name': customName.trim()},
      );
      final parsed = _parseEnvelope<List<AccountDeviceDto>>(resp, (m) {
        final rawList = m['devices'] as List<dynamic>? ?? const [];
        return rawList
            .whereType<Map<String, dynamic>>()
            .map(AccountDeviceDto.fromJson)
            .toList();
      });
      return AccountApiResult(
        ok: parsed.ok,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        message: parsed.message,
        data: parsed.data,
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<AccountApiResult<List<AccountDeviceDto>>> removeDevice(
    String deviceId,
  ) async {
    try {
      final normalizedId = DeviceIdentity.normalizeDeviceId(deviceId);
      final resp = await _sendAuthed(
        'POST',
        '/api/account/devices/remove',
        expectedUserId: _session?.userId,
        body: {'device_id': normalizedId},
      );
      final parsed = _parseEnvelope<List<AccountDeviceDto>>(resp, (m) {
        final rawList = m['devices'] as List<dynamic>? ?? const [];
        return rawList
            .whereType<Map<String, dynamic>>()
            .map(AccountDeviceDto.fromJson)
            .toList();
      });
      return AccountApiResult(
        ok: parsed.ok,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        message: parsed.message,
        data: parsed.data,
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  String _formatPowerError(int code, int status, String fallback) {
    switch (code) {
      case OsmiumErrorCode.powerDisabled:
        return appStrings.remotePowerDisabled;
      case OsmiumErrorCode.powerUnsupported:
        return appStrings.remotePowerUnsupported;
      case OsmiumErrorCode.powerCooldown:
        return appStrings.powerCommandRateLimit;
      case OsmiumErrorCode.deviceOffline:
        return appStrings.powerTargetOffline;
      case OsmiumErrorCode.selfConnect:
        return appStrings.remotePowerCanTBeAppliedToThisDevice;
      case OsmiumErrorCode.accountLocked:
        return appStrings.remotePowerLocked;
      case OsmiumErrorCode.accountProfileIncomplete:
        return appStrings.secureAccountHint;
      case OsmiumErrorCode.forbidden:
      case OsmiumErrorCode.accountAuthRequired:
        return appStrings.sameAccountControlOnly;
      case OsmiumErrorCode.rateLimited:
        return appStrings.tooManyAttemptsTryAgainLater;
    }
    if (status == 401 || status == 403) {
      return appStrings.invalidSessionOrAccessDenied;
    }
    return fallback.isNotEmpty ? fallback : appStrings.remotePowerFailure(status);
  }

  Future<String> requestDeviceUpdate(String deviceId, String userId) async {
    try {
      final response = await _sendAuthed(
        'POST',
        '/api/account/devices/update',
        body: {'device_id': DeviceIdentity.normalizeDeviceId(deviceId)},
        expectedUserId: userId,
      );
      final result = _parseEnvelope<String>(response, (data) {
        final status = data['status'];
        return status is String ? status : 'failed';
      });
      return result.ok ? result.data ?? 'failed' : 'failed';
    } on DioException {
      return 'unconfirmed';
    } on StateError {
      return 'unavailable';
    }
  }

  Future<AccountApiResult<DevicePowerResultData>> sendDevicePowerCommand({
    required String deviceId,
    required String action,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        code: OsmiumErrorCode.accountAuthRequired,
        message: appStrings.remotePowerSignIn,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/devices/power',
        body: {
          'device_id': DeviceIdentity.normalizeDeviceId(deviceId),
          'action': action.trim().toLowerCase(),
        },
      );
      final parsed = _parseEnvelope<DevicePowerResultData>(
        resp,
        DevicePowerResultData.fromJson,
      );
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatPowerError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> verifyTwoFaLogin({
    required String twoFaToken,
    required String code,
    bool email = false,
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/login/2fa/verify',
        data: {
          'two_fa_token': twoFaToken.trim(),
          'code': code.trim(),
          if (email) 'factor': 'email',
        },
        options: Options(followRedirects: false),
      );
      final parsed = _parseEnvelope<AccountSessionData>(
        resp,
        AccountSessionData.fromLoginPayload,
      );
      if (parsed.needsCaptcha) return parsed;
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.verificationFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return await _finishSignIn(parsed, parsed.data);
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<AccountSessionData>> loginWithKey({
    required String loginKey,
    required DeviceIdentity identity,
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/login/key',
        data: {
          'login_key': loginKey.trim(),
          'device_id': identity.deviceId,
          'device_name': identity.deviceName,
          'os_version': OsmiumConstants.osVersion,
          'device_secret': identity.deviceSecret,
        },
        options: Options(followRedirects: false),
      );
      final parsed = _parseEnvelope<AccountSessionData>(
        resp,
        AccountSessionData.fromLoginPayload,
      );
      if (parsed.needsCaptcha || parsed.requiresTwoFa) return parsed;
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          retryAfterSec: parsed.retryAfterSec,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.signInFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return await _finishSignIn(parsed, parsed.data);
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<LoginKeysListData>> fetchLoginKeys() async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed('GET', '/api/account/login-keys');
      final parsed = _parseEnvelope<LoginKeysListData>(
        resp,
        LoginKeysListData.fromJson,
      );
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTGetTheLoginKey,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> startCreateLoginKeySendCode({
    required String confirmEmail,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/login-keys/send-code',
        body: {'confirm_email': confirmEmail.trim()},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.needsCaptcha || parsed.ok) return parsed;
      return AccountApiResult(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        retryAfterSec: parsed.retryAfterSec,
        message: _formatAccountError(
          parsed.code,
          parsed.httpStatusCode,
          parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTSendTheCode,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<LoginKeyCreateData>> createLoginKey({
    required String code,
    required String name,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/login-keys/create',
        body: {'code': code.trim(), 'name': name.trim()},
      );
      final parsed = _parseEnvelope<LoginKeyCreateData>(
        resp,
        LoginKeyCreateData.fromJson,
      );
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTCreateTheLoginKey,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> deleteLoginKey(
    String id,
  ) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/login-keys/delete',
        body: {'id': id.trim()},
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (supportsDeviceKeys && parsed.ok && !parsed.needsCaptcha) {
        try {
          await HardwareKeys.forget(id.trim());
        } catch (_) {}
      }
      if (!parsed.ok) {
        return AccountApiResult(
          ok: false,
          httpStatusCode: parsed.httpStatusCode,
          code: parsed.code,
          message: _formatAccountError(
            parsed.code,
            parsed.httpStatusCode,
            parsed.message.isNotEmpty ? parsed.message : appStrings.couldnTRemoveTheLoginKey,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.networkException(e),
      );
    }
  }

  Future<void> logout({
    required String deviceId,
    bool revokeAll = false,
  }) async {
    final signingOut = _session?.stoken;
    if (currentLtoken.isNotEmpty) {
      try {
        await _sendAuthed(
          'POST',
          '/api/auth/logout',
          body: {'revoke_stoken': revokeAll, 'device_id': deviceId},
        );
      } catch (_) {}
    }
    if (_session?.stoken == signingOut) await clearSession();
  }

  /// Persists the session carried by a successful sign-in envelope. A success
  /// envelope without both tokens is reported as a failure so callers never
  /// close the login flow while still signed out. Verification steps can
  /// also carry `ok:true` and must pass through without saving a session.
  Future<AccountApiResult<T>> _finishSignIn<T>(
    AccountApiResult<T> parsed,
    AccountSessionData? session,
  ) async {
    if (!parsed.ok ||
        parsed.needsCaptcha ||
        parsed.requiresTwoFa ||
        parsed.isPending) {
      return parsed;
    }
    if (session == null || session.stoken.isEmpty || session.ltoken.isEmpty) {
      return AccountApiResult<T>(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        message: appStrings.missingSignInCredentialsPleaseTryAgain,
      );
    }
    await _setSession(session);
    return parsed;
  }

  late final accounts = AccountSwitcher<AccountSessionData>(
    vault: _secureStorage.sessions,
    endpoint: () => _apiBaseUrl,
    current: () => _session,
    encode: (session) => session.toJson(),
    decode: AccountSessionData.fromStoredJson,
    publish: (session) {
      if (_session?.stoken != session?.stoken) _rotateInFlight = null;
      if (_session?.userId != session?.userId) mailDelivery.cancel();
      _session = session?.copyWith(serviceUrl: _apiBaseUrl);
      CrashReports.changed(this);
      _sessionController.add(_session);
    },
    validate: (server, token) async {
      final reply = await _dio.post<dynamic>(
        '$server/api/auth/ltoken',
        data: const <String, dynamic>{},
        options: Options(
          headers: {'X-SToken': token},
          followRedirects: false,
        ),
      );
      return (reply.statusCode ?? 0, reply.data);
    },
  );

  Future<void> _setSession(AccountSessionData sess) => accounts.save(sess);

  Future<void> clearSession() => accounts.clear();

  Future<AccountApiResult<Map<String, dynamic>>> _accountOperation(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    try {
      return _parseEnvelope(
        await _sendAuthed(method, path, body: body),
        (data) => data,
      );
    } on DioException {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.accountServiceUnavailable,
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> fetchAccountHistory({
    required bool remote,
    String? cursor,
  }) {
    final path = remote ? '/api/account/remote-history' : '/api/account/login-history';
    final query = cursor == null ? '' : '?cursor=${Uri.encodeQueryComponent(cursor)}';
    return _accountOperation('GET', '$path$query');
  }

  Future<AccountApiResult<Map<String, dynamic>>> updateDeviceAnnotations(
    String deviceId,
    String note,
    String? tagColor,
  ) => _accountOperation(
    'POST',
    '/api/account/devices/annotations',
    body: {
      'device_id': DeviceIdentity.normalizeDeviceId(deviceId),
      'note': note,
      'tag_color': tagColor,
    },
  );

  Future<AccountApiResult<Map<String, dynamic>>> fetchDevicesPage(int offset) =>
      _accountOperation('GET', '/api/account/devices?offset=$offset');

  Future<AccountApiResult<Map<String, dynamic>>> startTwoFaSetup(
    String password,
  ) => _accountOperation(
    'POST',
    '/api/account/2fa/setup/start',
    body: {'password': password},
  );

  Future<AccountApiResult<Map<String, dynamic>>> finishTwoFaSetup(
    String setupToken,
    String code,
  ) => _accountOperation(
    'POST',
    '/api/account/2fa/setup/confirm',
    body: {'setup_token': setupToken, 'code': code},
  );

  Future<AccountApiResult<Map<String, dynamic>>> removeTwoFa(String password) =>
      _accountOperation(
        'POST',
        '/api/account/2fa/remove',
        body: {'password': password},
      );

  Future<AccountApiResult<Map<String, dynamic>>> deleteAccount(
    String password,
  ) async {
    final result = await _accountOperation(
      'POST',
      '/api/account/delete',
      body: {'password': password, 'confirm': true},
    );
    if (result.ok) await clearSession();
    return result;
  }

  Future<AccountApiResult<Map<String, dynamic>>> sendAccountLockCode(
    String email, {
    required bool unlock,
  }) => _accountOperation(
    'POST',
    '/api/account/${unlock ? 'unlock' : 'lock'}/send-code',
    body: {'confirm_email': email, if (unlock) 'channel': 'primary'},
  );

  Future<AccountApiResult<Map<String, dynamic>>> confirmAccountLock(
    String code, {
    required bool unlock,
  }) => _accountOperation(
    'POST',
    '/api/account/${unlock ? 'unlock' : 'lock'}/confirm',
    body: {'code': code, if (unlock) 'channel': 'primary'},
  );

  Future<AccountApiResult<Map<String, dynamic>>> fetchBlacklist() =>
      _accountOperation('GET', '/api/account/blacklist');

  Future<AccountApiResult<Map<String, dynamic>>> removeBlacklistUser(
    String id,
  ) => _accountOperation(
    'POST',
    '/api/account/blacklist/remove',
    body: {'blocked_user_id': id},
  );

  Future<AccountApiResult<Map<String, dynamic>>> createDesktopQr(
    DeviceIdentity identity,
  ) async {
    try {
      final resp = await _dio.post<dynamic>(
        '/api/auth/qr/create',
        data: {
          'device_id': identity.deviceId,
          'device_name': identity.deviceName,
          'device_secret': identity.deviceSecret,
          'os_version': OsmiumConstants.osVersion,
        },
      );
      return _parseEnvelope(resp, (data) => data);
    } on DioException {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: appStrings.accountServiceUnavailable,
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> pollDesktopQr(
    String url,
    String secret,
  ) async {
    final uri = resolveUri(url);
    if (uri.origin != resolveUri('/').origin ||
        uri.userInfo.isNotEmpty ||
        secret.isEmpty) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 400,
        message: appStrings.invalidQrSession,
      );
    }
    try {
      final resp = await _dio.getUri<dynamic>(
        uri,
        options: Options(
          headers: {'X-QR-Poll-Secret': secret},
          followRedirects: false,
        ),
      );
      return _parseEnvelope(resp, (data) => data);
    } on DioException {
      return const AccountApiResult(ok: false, httpStatusCode: 0);
    }
  }

  Future<void> adoptDesktopQrSession(Map<String, dynamic> data) async {
    final session = AccountSessionData.fromLoginPayload(data);
    if (session.stoken.isEmpty || session.ltoken.isEmpty) {
      throw FormatException(appStrings.missingLoginCredentials);
    }
    await _setSession(session);
  }

  Future<void> cancelDesktopQr(String id, String secret) async {
    try {
      await _dio.post<dynamic>(
        '/api/auth/qr/cancel',
        data: {'qid': id},
        options: Options(
          headers: {'X-QR-Poll-Secret': secret},
          followRedirects: false,
        ),
      );
    } on DioException {
      // The QR expires on the server even if cancellation cannot be sent.
    }
  }

  /// Windows `AddQuickLaunchAppAsync`; data is the saved app.
  Future<AccountApiResult<QuickLaunchAppDto>> addQuickLaunchApp({
    required String deviceId,
    required String name,
    required String exePath,
    String? iconData,
  }) async {
    try {
      final icon = iconData?.trim() ?? '';
      final resp = await _sendAuthed(
        'POST',
        '/api/account/quick-launch/apps',
        body: {
          'device_id': DeviceIdentity.normalizeDeviceId(deviceId),
          'name': name.trim(),
          'exe_path': exePath.trim(),
          'icon_data': icon.isEmpty ? null : icon,
        },
      );
      return _parseEnvelope<QuickLaunchAppDto>(resp, (m) {
        final app = m['app'];
        return app is Map<String, dynamic>
            ? QuickLaunchAppDto.fromJson(app)
            : const QuickLaunchAppDto(
                id: '',
                deviceId: '',
                deviceName: '',
                name: '',
                exePath: '',
              );
      });
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `DeleteQuickLaunchAppAsync`.
  Future<AccountApiResult<void>> deleteQuickLaunchApp(String appId) async {
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/quick-launch/apps/delete',
        body: {'id': appId.trim()},
      );
      return _parseEnvelope<void>(resp, null);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `ListShellCredentialsAsync`.
  Future<AccountApiResult<List<String>>> listShellCredentials() async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed('GET', '/api/account/shell-credentials');
      return _parseEnvelope<List<String>>(resp, (m) {
        final raw = m['devices'];
        if (raw is! List) return const <String>[];
        return raw
            .whereType<String>()
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(growable: false);
      });
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `DeleteShellCredentialAsync`.
  Future<AccountApiResult<void>> deleteShellCredential(String deviceId) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final normalized = ShellCredentialStore.normalizeDeviceId(deviceId);
      final resp = await _sendAuthed(
        'POST',
        '/api/account/shell-credentials/delete',
        body: {'device_id': normalized},
      );
      return _parseEnvelope<void>(resp, null);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  static const String _touchLayoutsPath = '/api/account/touch-layouts';
  static const String _layoutExchangePath = '/api/account/layout-exchange';

  static String _layoutQuery(String path, Map<String, String?> params) {
    final pairs = <String>[];
    params.forEach((key, value) {
      if (value != null && value.isNotEmpty) {
        pairs.add('$key=${Uri.encodeQueryComponent(value)}');
      }
    });
    return pairs.isEmpty ? path : '$path?${pairs.join('&')}';
  }

  /// Windows `GetTouchLayoutsAsync`.
  Future<AccountApiResult<CloudTouchLayouts>> getTouchLayouts({
    String? cursor,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'GET',
        _layoutQuery(_touchLayoutsPath, {'version': '2', 'cursor': cursor}),
      );
      return _parseEnvelope<CloudTouchLayouts>(resp, CloudTouchLayouts.fromJson);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `ChangeTouchLayoutAsync`.
  Future<AccountApiResult<void>> changeTouchLayout({
    required int revision,
    CloudTouchLayout? layout,
    String? removed,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        _touchLayoutsPath,
        body: {
          'revision': revision,
          'upserts': layout != null
              ? <Map<String, dynamic>>[layout.toJson()]
              : const <Map<String, dynamic>>[],
          'removes': removed != null ? <String>[removed] : const <String>[],
        },
      );
      return _parseEnvelope<void>(resp, null);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `GetLayoutExchangeAsync`.
  Future<AccountApiResult<TouchLayoutFeed<SharedTouchLayout>>>
  getLayoutExchange({
    required String view,
    String? cursor,
    String? search,
    String? game,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'GET',
        _layoutQuery(_layoutExchangePath, {
          'view': view,
          'cursor': cursor,
          'q': search,
          'game': game,
        }),
      );
      return _parseEnvelope<TouchLayoutFeed<SharedTouchLayout>>(
        resp,
        (m) => TouchLayoutFeed.fromJson(m, SharedTouchLayout.fromJson),
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `GetSharedTouchLayoutAsync`.
  Future<AccountApiResult<SharedTouchLayout>> getSharedTouchLayout({
    required String view,
    required String id,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'GET',
        _layoutQuery(_layoutExchangePath, {'view': view, 'id': id}),
      );
      return _parseEnvelope<SharedTouchLayout>(resp, SharedTouchLayout.fromJson);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `GetTouchLayoutGamesAsync`.
  Future<AccountApiResult<TouchLayoutFeed<TouchLayoutGame>>>
  getTouchLayoutGames({String? cursor, String? search}) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'GET',
        _layoutQuery(_layoutExchangePath, {
          'view': 'games',
          'cursor': cursor,
          'q': search,
        }),
      );
      return _parseEnvelope<TouchLayoutFeed<TouchLayoutGame>>(
        resp,
        (m) => TouchLayoutFeed.fromJson(m, TouchLayoutGame.fromJson),
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `ImportTouchLayoutAsync`.
  Future<AccountApiResult<void>> importTouchLayout({
    required String view,
    required String id,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '$_layoutExchangePath/import',
        body: {'view': view, 'id': id},
      );
      return _parseEnvelope<void>(resp, null);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  /// Windows `DeletePublishedTouchLayoutAsync`.
  Future<AccountApiResult<void>> deletePublishedTouchLayout(String id) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '$_layoutExchangePath/delete',
        body: {'id': id},
      );
      return _parseEnvelope<void>(resp, null);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  void dispose() {
    mailDelivery.cancel();
    mailDelivery.onRejected = null;
    CrashReports.detach(this);
    agreements.dispose();
    _sessionController.close();
    _dio.close();
  }
}

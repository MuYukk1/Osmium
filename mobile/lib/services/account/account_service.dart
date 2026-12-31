import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:osmium_legal/osmium_legal.dart';
import 'package:osmium_message_center/osmium_message_center.dart';
import 'package:osmium_network/account_vault.dart';
import 'package:osmium_network/apple_authorization.dart';
import 'package:osmium_network/crash_reports.dart';
import 'package:osmium_network/feedback.dart';
import 'package:osmium_network/hardware_keys.dart';
import 'package:osmium_network/mail_delivery.dart';
import 'package:osmium_network/steam_library.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/models/layout_exchange.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/services/storage/secure_storage_service.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

part 'account_factors.dart';
part 'native_oauth.dart';

typedef AccountRequestScope = ({String userId, String baseUrl});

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
  bool get isLoggedIn => _session != null && _session!.isStokenValid;
  AccountRequestScope? get requestScope => isLoggedIn
      ? (userId: _session!.userId, baseUrl: _apiBaseUrl)
      : null;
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
      scope: requestScope,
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
    final active = requestScope;
    if (uid == null || active == null) return null;
    final response = await _sendAuthed(
      'POST',
      '/api/account/crash-ticket',
      scope: active,
      body: {
        'platform': isHarmonyOS ? 'harmony' : Platform.isIOS ? 'ios' : 'android',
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
      scope: requestScope,
      body: {
        'platform': isHarmonyOS ? 'harmony' : Platform.isIOS ? 'ios' : 'android',
        'logs': logs.map((record) => record.toJson()).toList(),
        'transfer': manifest,
      },
    );
    if (response.statusCode != 200 || feedbackUserId != owner) return null;
    final data = response.data;
    if (data case {'ok': true, 'data': {'ticket': String ticket}}) return ticket;
    return null;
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

    final okFlag = map['ok'] == true;
    final code = (map['code'] as num?)?.toInt() ?? (okFlag ? 0 : status);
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
    if (hours > 0 && mins > 0) {
      return OsmiumI18n.current.durationHoursMinutes(hours, mins);
    }
    if (hours > 0) return OsmiumI18n.current.durationHours(hours);
    if (mins > 0) return OsmiumI18n.current.durationMinutes(mins);
    return OsmiumI18n.current.durationSeconds(secs);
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
        return OsmiumI18n.current.dailySignUpLimitReached;
      case OsmiumErrorCode.usernameChangeCooldown:
        return wait.isNotEmpty
            ? OsmiumI18n.current.nameChangeCooldownWait(wait)
            : OsmiumI18n.current.displayNameChangeCooldown;
      case OsmiumErrorCode.avatarChangeCooldown:
        return wait.isNotEmpty
            ? OsmiumI18n.current.avatarChangeCooldownWait(wait)
            : OsmiumI18n.current.avatarChangeCooldown;
      case OsmiumErrorCode.emailChangeCooldown:
        return wait.isNotEmpty
            ? OsmiumI18n.current.emailChangeCooldownWait(wait)
            : OsmiumI18n.current.emailCanBeChangedOnceEvery24HoursTryAgainLater;
      case OsmiumErrorCode.recoveryEmailChangeCooldown:
        return wait.isNotEmpty
            ? OsmiumI18n.current.recoveryEmailCooldownWait(wait)
            : OsmiumI18n.current.recoveryEmailCanBeChangedOnlyOnceEvery24Hours;
      case OsmiumErrorCode.passwordResetCooldown:
        return wait.isNotEmpty
            ? OsmiumI18n.current.passwordResetCooldownWait(wait)
            : OsmiumI18n.current.passwordCanBeResetOnceEvery24HoursTryAgainLater;
      case OsmiumErrorCode.invalidEmail:
        return OsmiumI18n.current.enterAValidEmailAddress2;
      case OsmiumErrorCode.emailMismatch:
        return OsmiumI18n.current.theEmailAddressesDonTMatch;
      case OsmiumErrorCode.recoveryEmailNotSet:
        return OsmiumI18n.current.noRecoveryEmailSet;
      case OsmiumErrorCode.recoveryEmailAlreadyUsed:
        return OsmiumI18n.current.thisEmailIsAlreadyInUse;
      case OsmiumErrorCode.recoveryEmailSameAsPrimary:
        return OsmiumI18n.current.theRecoveryEmailCanTBeTheSameAsThePrimaryEmail;
      case OsmiumErrorCode.recoverySessionExpired:
        return OsmiumI18n.current.verificationExpiredPleaseTryAgain2;
      case OsmiumErrorCode.emailConfirmTooManyAttempts:
        return OsmiumI18n.current.tooManyIncorrectEmailAttemptsTryAgainLater;
      case OsmiumErrorCode.invalidPassword:
        return OsmiumI18n.current.passwordMustBe8To128Characters;
      case OsmiumErrorCode.passwordMatchesAccount:
        return OsmiumI18n.current.thePasswordCanTMatchYourUsernameOrEmail;
      case OsmiumErrorCode.invalidUsername:
        return OsmiumI18n.current.enterAValidDisplayName;
      case OsmiumErrorCode.invalidAvatar:
      case OsmiumErrorCode.payloadTooLarge:
        return OsmiumI18n.current.theAvatarImageIsInvalidOrTooLarge;
      case OsmiumErrorCode.invalidCredentials:
        return OsmiumI18n.current.incorrectEmailOrPassword;
      case OsmiumErrorCode.emailAlreadyRegistered:
        return OsmiumI18n.current.thisEmailIsAlreadyRegistered;
      case OsmiumErrorCode.accountNotFound:
        return OsmiumI18n.current.noAccountFoundForThisEmail;
      case OsmiumErrorCode.accountLocked:
        return OsmiumI18n.current.theAccountIsLockedUnlockItFirst;
      case OsmiumErrorCode.otpExpired:
        return OsmiumI18n.current.theCodeExpiredRequestANewOne;
      case OsmiumErrorCode.otpInvalid:
      case OsmiumErrorCode.invalidOtpFormat:
        return OsmiumI18n.current.incorrectCode;
      case OsmiumErrorCode.otpTooManyAttempts:
        return OsmiumI18n.current.tooManyIncorrectCodesRequestANewOne;
      case OsmiumErrorCode.otpCooldown:
        return OsmiumI18n.current.codesAreBeingRequestedTooOftenTryAgainLater;
      case OsmiumErrorCode.smtpNotConfigured:
        return OsmiumI18n.current.thisServerHasnTConfiguredEmailDeliveryYet;
      case OsmiumErrorCode.smtpRecipientRejected:
        return OsmiumI18n.current.mailRejected;
      case OsmiumErrorCode.smtpSendFailed:
        return OsmiumI18n.current.couldnTSendTheCodeEmailTryAgainLater;
      case OsmiumErrorCode.smtpTimeout:
        return OsmiumI18n.current.theMailServerTimedOutTryAgainLater;
      case OsmiumErrorCode.rateLimited:
        return OsmiumI18n.current.tooManyRequestsTryAgainLater;
      case OsmiumErrorCode.serviceQuotaExceeded:
        return OsmiumI18n.current.theServiceIsTemporarilyUnavailableTryAgainLater;
      case OsmiumErrorCode.accountProfileIncomplete:
        return OsmiumI18n.current.bindAnEmailAndSetASignInPasswordBeforeDoingThis;
      case OsmiumErrorCode.accountEmailRequired:
        return OsmiumI18n.current.bindAnEmailFirst;
      case OsmiumErrorCode.passwordAlreadySet:
        return OsmiumI18n.current.thisAccountAlreadyHasASignInPassword;
      case OsmiumErrorCode.oauthAlreadyBound:
        return OsmiumI18n.current.thisAccountIsAlreadyLinkedToAnotherOsmiumAccount;
      case OsmiumErrorCode.oauthProviderAlreadyBound:
        return OsmiumI18n.current.thisAccountIsAlreadyLinkedToThatPlatform;
      case OsmiumErrorCode.oauthProviderInvalid:
        return OsmiumI18n.current.thisSignInMethodIsnTSupported;
      case OsmiumErrorCode.oauthExpired:
        return OsmiumI18n.current.signInAuthorizationTimedOutPleaseTryAgain;
      case OsmiumErrorCode.oauthFailed:
        return OsmiumI18n.current.signInAuthorizationWasnTCompletedPleaseTryAgain;
      case OsmiumErrorCode.oauthNotConfigured:
        return OsmiumI18n.current.thisSignInMethodIsnTAvailableYetTryAgainLaterOrS;
      case OsmiumErrorCode.twoFaInvalid:
        return OsmiumI18n.current.incorrectAuthenticatorCodePleaseTryAgain;
      case OsmiumErrorCode.twoFaExpired:
        return OsmiumI18n.current.twoStepVerificationTimedOutPleaseSignInAgain;
      case OsmiumErrorCode.loginKeyInvalid:
        return OsmiumI18n.current.theLoginKeyIsInvalidOrWasRemoved;
      case OsmiumErrorCode.loginKeyLimitExceeded:
        return OsmiumI18n.current.youVeReachedTheLoginKeyLimit10;
      case OsmiumErrorCode.versionUnsupported:
        return OsmiumI18n.current.thisAppVersionIsNoLongerSupportedUpdateToTheLate;
      case OsmiumErrorCode.deviceIdConflict:
        return OsmiumI18n.current.deviceIdConflictPleaseTryAgain;
      case OsmiumErrorCode.forbidden:
      case OsmiumErrorCode.accountAuthRequired:
        return OsmiumI18n.current.yourSessionExpiredPleaseSignInAgain;
    }
    if (status == 426) return OsmiumI18n.current.thisAppVersionIsNoLongerSupportedUpdateToTheLate;
    if (status == 423) return OsmiumI18n.current.theAccountIsLockedUnlockItFirst;
    if (status == 429) return OsmiumI18n.current.tooManyRequestsTryAgainLater;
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
          'os_version': mobilePlatformName,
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
        message: OsmiumI18n.current.networkError(e),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.verificationFailed,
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
        return (enabled: data['enabled'] == true, verifyEmail: data['verify_email'] != false);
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
          'os_version': mobilePlatformName,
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
        message: OsmiumI18n.current.networkError(e),
      );
    }
  }

  Future<Response<dynamic>> _sendOAuthRequest(
    Future<Response<dynamic>> Function(String platform) send,
  ) => send(Platform.isIOS ? 'ios' : 'android');

  Future<AccountApiResult<OAuthProvidersData>> fetchOAuthProviders() async {
    try {
      final nativeApple = await AppleAuthorization.available();
      final resp = await _sendOAuthRequest(
        (platform) => _dio.get<dynamic>(
          '/api/auth/oauth/providers',
          queryParameters: {'platform': platform, if (nativeApple) 'apple_native': '1'},
        ),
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
          message: OsmiumI18n.current.canTReachTheAccountServiceCheckYourNetworkAndTry,
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.canTReachTheAccountServiceCheckYourNetworkAndTry,
      );
    }
  }

  Future<AccountApiResult<OAuthStartData>> startOAuthLogin({
    required String provider,
    required DeviceIdentity identity,
  }) async {
    try {
      final nativeApple = provider == 'apple' && await AppleAuthorization.available();
      final resp = await _sendOAuthRequest(
        (platform) => _dio.post<dynamic>(
          '/api/auth/oauth/start',
          data: {
            'provider': provider.trim().toLowerCase(),
            if (nativeApple) 'apple_native': true,
            'platform': platform,
            'device_id': identity.deviceId,
            'device_name': identity.deviceName,
            'os_version': mobilePlatformName,
            'device_secret': identity.deviceSecret,
          },
        ),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTStartTheSignInPleaseTryAgain,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
      final endpoint = resolveUri(pollUrl);
      final base = Uri.parse(_apiBaseUrl);
      if (!endpoint.isScheme('https') || endpoint.origin != base.origin ||
          endpoint.userInfo.isNotEmpty || endpoint.hasFragment) {
        return const AccountApiResult(ok: false, httpStatusCode: 400);
      }
      final checkOwner = _requestGuard(endpoint.path);
      final resp = await _dio.getUri<dynamic>(
        endpoint,
        options: Options(
          headers: {'X-OAuth-Secret': pollSecret},
          followRedirects: false,
        ),
      );
      checkOwner();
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.authorizationWasnTCompletedPleaseTryAgain,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        options: Options(headers: {'X-OAuth-Secret': pollSecret}, followRedirects: false),
      );
    } catch (_) {}
  }

  Future<AccountApiResult<OAuthBindingsData>> fetchOAuthBindings() async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: OsmiumI18n.current.notSignedIn,
      );
    }
    try {
      final nativeApple = await AppleAuthorization.available();
      final nativeFlag = nativeApple ? 1 : 0;
      final resp = await _sendOAuthRequest(
        (platform) => _sendAuthed(
          'GET',
          '/api/account/oauth/bindings?platform=$platform&apple_native=$nativeFlag',
        ),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTLoadLinkedPlatformAccounts,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
      );
    }
    try {
      final nativeApple = provider == 'apple' && await AppleAuthorization.available();
      final resp = await _sendOAuthRequest(
        (platform) => _sendAuthed(
          'POST',
          '/api/account/oauth/bind/start',
          body: {
            'provider': provider.trim().toLowerCase(),
            if (nativeApple) 'apple_native': true,
            'platform': platform,
          },
        ),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTStartLinkingPleaseTryAgain,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTUnlinkPleaseTryAgain,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
          message: OsmiumI18n.current.yourSignInCredentialsExpired,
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
              message: OsmiumI18n.current.notSignedIn,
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
                (hasAvatarKey && trimmedAvatar != null && trimmedAvatar.isNotEmpty)
                    ? trimmedAvatar
                    : null,
            clearAvatar:
                hasAvatarKey && (trimmedAvatar == null || trimmedAvatar.isEmpty),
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
        code: parsed.code,
        message: parsed.message,
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<bool> ensureAuthenticated({bool forceRotate = false}) async {
    if (!forceRotate && _session != null && _session!.isLtokenValid) return true;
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
    AccountRequestScope? scope,
    bool solveWriteCaptcha = false,
  }) async {
    if (scope != null && scope != requestScope) {
      throw StateError('Account changed');
    }
    final checkOwner = _requestGuard(path);
    await ensureAuthenticated();
    checkOwner();
    final requestOwner = requestScope;
    final factor = path.startsWith('/api/account/passkeys/') || path.startsWith('/api/account/2fa/');
    Future<Response<dynamic>> sendOnce() async {
      checkOwner();
      if (scope != null && scope != requestScope) {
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
          headers: {
            ...?extraHeaders,
            'X-LToken': currentLtoken,
          },
        ),
      );
      checkOwner();
      return result;
    }

    var resp = await sendOnce();
    if (!factor && (resp.statusCode == 401 || resp.statusCode == 403) &&
        isLoggedIn &&
        (scope == null || scope == requestScope)) {
      final rotated = await rotateLtoken();
      if (rotated.ok) {
        resp = await sendOnce();
      }
    }
    final solver = solveAccountCaptcha;
    if ((method == 'GET' || solveWriteCaptcha) &&
        resp.statusCode == 202 &&
        solver != null) {
      final challenge = _parseEnvelope<Object?>(resp, null).challenge;
      if (challenge != null && await solver(challenge) && requestOwner == requestScope) {
        resp = await sendOnce();
      }
    }
    checkOwner();
    return resp;
  }

  Future<bool> Function(AccountChallengeInfo)? solveAccountCaptcha;

  Future<AccountApiResult<TouchLayoutSnapshot>> fetchTouchLayouts(
    AccountRequestScope scope, {
    String? cursor,
  }) {
    final query = Uri(queryParameters: {
      'version': '2',
      'cursor': ?cursor,
    }).query;
    return _requestTouchLayouts(
      'GET',
      scope,
      TouchLayoutSnapshot.fromJson,
      suffix: '?$query',
    );
  }

  Future<AccountApiResult<TouchLayoutPreset?>> fetchTouchLayout(
    AccountRequestScope scope,
    String id,
  ) => _requestTouchLayouts(
    'GET',
    scope,
    _decodeTouchLayout,
    suffix: '?id=${Uri.encodeQueryComponent(id)}',
  );

  Future<AccountApiResult<({int revision, TouchLayoutPreset? preset})>>
  fetchTouchLayoutVersion(AccountRequestScope scope, String id) =>
      _requestTouchLayouts(
        'GET',
        scope,
        (data) => (revision: data['revision'] as int, preset: _decodeTouchLayout(data)),
        suffix: '?id=${Uri.encodeQueryComponent(id)}',
      );

  static TouchLayoutPreset? _decodeTouchLayout(Map<String, dynamic> data) {
    final preset = data['preset'];
    return preset is Map<String, dynamic>
        ? TouchLayoutPreset.fromJson(preset)
        : null;
  }

  Future<void> markTouchLayoutUsed(
    AccountRequestScope scope,
    String id, {
    bool recordUsage = false,
  }) async {
    await _requestTouchLayouts(
      'POST',
      scope,
      (_) => true,
      suffix: '/use',
      body: {'id': id, if (recordUsage) 'record_usage': true},
    );
  }

  Future<AccountApiResult<({int revision, int? total})>> saveTouchLayoutChanges(
    AccountRequestScope scope,
    int revision,
    List<TouchLayoutPreset> upserts,
    List<String> removes,
  ) => _requestTouchLayouts(
    'POST',
    scope,
    (data) => (revision: data['revision'] as int, total: data['total'] as int?),
    body: {
      'revision': revision,
      'upserts': upserts.map((preset) => preset.toJson()).toList(),
      'removes': removes,
    },
  );

  static const _exchangePath = '/api/account/layout-exchange';

  Future<AccountApiResult<LayoutExchangePage>> fetchLayoutExchange(
    AccountRequestScope scope,
    LayoutExchangeView view, {
    String? cursor,
    String? search,
    String? game,
    bool favoritesOnly = false,
  }) => _requestScoped(
    'GET',
    '$_exchangePath?${Uri(queryParameters: {
      'view': view.name,
      'cursor': ?cursor,
      'q': ?search,
      'game': ?game,
      if (favoritesOnly) 'favorites': '1',
    }).query}',
    scope,
    LayoutExchangePage.fromJson,
  );

  Future<AccountApiResult<LayoutGamePage>> fetchLayoutGames(
    AccountRequestScope scope, {
    String? cursor,
    String? search,
  }) => _requestScoped(
    'GET',
    '$_exchangePath?${Uri(queryParameters: {
      'view': 'games',
      'cursor': ?cursor,
      'q': ?search,
    }).query}',
    scope,
    LayoutGamePage.fromJson,
  );

  Future<AccountApiResult<LayoutExchangeItem>> fetchLayoutExchangeItem(
    AccountRequestScope scope,
    LayoutExchangeView view,
    String id,
  ) => _requestScoped(
    'GET',
    '$_exchangePath?${Uri(queryParameters: {'view': view.name, 'id': id}).query}',
    scope,
    LayoutExchangeItem.fromJson,
  );

  Future<AccountApiResult<Map<String, dynamic>>> submitExchangedLayout(
    AccountRequestScope scope,
    Map<String, dynamic> submission,
  ) => _requestScoped(
    'POST',
    '$_exchangePath/submit',
    scope,
    (data) => data,
    body: submission,
    solveWriteCaptcha: true,
  );

  Future<AccountApiResult<String>> importLayoutCode(
    AccountRequestScope scope,
    String code,
  ) => _requestScoped(
    'POST',
    '$_exchangePath/import',
    scope,
    (data) => data['id'] as String,
    body: {'view': 'code', 'id': code},
  );

  Future<AccountApiResult<({String id, int? uses})>> importExchangedLayout(
    AccountRequestScope scope,
    LayoutExchangeView view,
    String id,
  ) => _requestScoped(
    'POST',
    '$_exchangePath/import',
    scope,
    (data) => (id: data['id'] as String, uses: data['uses'] as int?),
    body: {'view': view.name, 'id': id},
  );

  Future<AccountApiResult<LayoutEngagement>> setLayoutReaction(
    AccountRequestScope scope,
    String id,
    LayoutReaction reaction,
    bool enabled,
  ) => _requestScoped(
    'POST',
    '$_exchangePath/engagement',
    scope,
    LayoutEngagement.fromJson,
    body: {'id': id, 'action': reaction.name, 'enabled': enabled},
  );

  Future<AccountApiResult<String>> deletePublishedLayout(
    AccountRequestScope scope,
    String id,
  ) => _requestScoped(
    'POST',
    '$_exchangePath/delete',
    scope,
    (data) => data['id'] as String,
    body: {'id': id},
  );

  Future<AccountApiResult<T>> _requestTouchLayouts<T>(
    String method,
    AccountRequestScope scope,
    T Function(Map<String, dynamic>) decode, {
    Map<String, dynamic>? body,
    String suffix = '',
  }) => _requestScoped(
    method,
    '/api/account/touch-layouts$suffix',
    scope,
    decode,
    body: body,
  );

  Future<AccountApiResult<T>> _requestScoped<T>(
    String method,
    String path,
    AccountRequestScope scope,
    T Function(Map<String, dynamic>) decode, {
    Map<String, dynamic>? body,
    bool solveWriteCaptcha = false,
  }) async {
    try {
      final response = await _sendAuthed(
        method,
        path,
        body: body,
        scope: scope,
        solveWriteCaptcha: solveWriteCaptcha,
      );
      if (scope != requestScope) {
        return AccountApiResult<T>(ok: false, httpStatusCode: 401);
      }
      return _parseEnvelope<T>(response, decode);
    } catch (_) {
      return AccountApiResult<T>(ok: false, httpStatusCode: 0);
    }
  }

  Future<Response<dynamic>> _sendAuthedUri(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
    Map<String, String>? extraHeaders,
  }) async {
    await ensureAuthenticated();
    Future<Response<dynamic>> sendOnce() => _dio.requestUri<dynamic>(
      uri,
      data: body,
      options: Options(
        method: method,
        headers: {
          ...?extraHeaders,
          'X-LToken': currentLtoken,
        },
      ),
    );

    var resp = await sendOnce();
    if ((resp.statusCode == 401 || resp.statusCode == 403) && isLoggedIn) {
      final rotated = await rotateLtoken();
      if (rotated.ok) {
        resp = await sendOnce();
      }
    }
    return resp;
  }

  String _formatQrError(int code, int status, String fallback) {
    switch (code) {
      case OsmiumErrorCode.qrExpired:
        return OsmiumI18n.current.theQrCodeExpiredRefreshItOnThePcAndScanAgain;
      case OsmiumErrorCode.qrNotFound:
        return OsmiumI18n.current.theSignInQrCodeDoesnTExistOrHasExpired;
      case OsmiumErrorCode.qrInvalidSignature:
        return OsmiumI18n.current.qrCodeSignatureCheckFailed;
      case OsmiumErrorCode.qrStateInvalid:
        return OsmiumI18n.current.theQrCodeChangedPleaseScanAgain;
      case OsmiumErrorCode.qrConfirmCooldown:
        return OsmiumI18n.current.checkTheSignInDetailsBeforeConfirming;
      case OsmiumErrorCode.qrCancelled:
        return OsmiumI18n.current.thisSignInRequestWasCancelled;
      case OsmiumErrorCode.accountLocked:
        return OsmiumI18n.current.theAccountIsLockedSoQrSignInCanTBeAuthorized;
      case OsmiumErrorCode.rateLimited:
        return OsmiumI18n.current.tooManyAttemptsTryAgainLater;
    }
    if (status == 401 || status == 403) {
      return OsmiumI18n.current.yourSessionExpiredPleaseSignInAgain;
    }
    return fallback.isNotEmpty ? fallback : OsmiumI18n.current.requestFailedWithStatus(status);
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
        message: OsmiumI18n.current.signInToYourOsmiumAccountFirst,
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
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.signInToYourOsmiumAccountFirst,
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
        message: OsmiumI18n.current.theVerificationAddressHasAnUnexpectedDomainReque,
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
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.signInToYourOsmiumAccountFirst,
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
          data: retryAfterSec != null
              ? {'retry_after': retryAfterSec}
              : null,
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
            message: OsmiumI18n.current.notSignedIn,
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
              (hasAvatarKey && trimmedAvatar != null && trimmedAvatar.isNotEmpty)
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
        message: parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTLoadTheAccount,
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
            message: OsmiumI18n.current.notSignedIn,
          );
        }
        final d = parsed.data ?? const <String, dynamic>{};
        final nextUsername = (d['username'] ?? username ?? latest.username)
            .toString()
            .trim();
        final hasAvatarInResp = d.containsKey('avatar_data');
        final respAvatar = (d['avatar_data'] as String?)?.trim();
        final bool shouldClear = clearAvatar ||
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
          parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTUpdateTheProfile,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTFindTheAccount,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.passwordResetFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
          'os_version': mobilePlatformName,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.signInFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return await _finishSignIn(parsed, parsed.data);
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
            message: OsmiumI18n.current.notSignedIn,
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
          parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTUpdateTheEmail,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> startBindRecoveryEmailSendCode({
    required String password,
    required String currentEmail,
    required String recoveryEmail,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: OsmiumI18n.current.notSignedIn,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
            message: OsmiumI18n.current.notSignedIn,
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
          parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTUpdateTheRecoveryEmail,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
      );
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> startRemoveRecoveryEmailSendCode({
    required String password,
    required String confirmEmail,
  }) async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: OsmiumI18n.current.notSignedIn,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/recovery-email/remove/send-code',
        body: {
          'password': password,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/recovery-email/remove/confirm',
        body: {
          'password': password,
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
            message: OsmiumI18n.current.notSignedIn,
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
          parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTRemoveTheRecoveryEmail,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSend,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/password/confirm',
        body: {
          'code': code.trim(),
          'new_password': newPassword,
        },
      );
      final parsed = _parseEnvelope<Map<String, dynamic>>(resp, (m) => m);
      if (parsed.ok) {
        final latest = _session;
        if (latest == null || latest.userId != cur.userId) {
          return AccountApiResult(
            ok: false,
            httpStatusCode: 401,
            message: OsmiumI18n.current.notSignedIn,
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
          parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSetThePassword,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
      );
    }
  }

  AccountApiResult<List<AccountDeviceDto>> _deviceListResult(
    Response<dynamic> response, {
    bool mutation = false,
  }) {
    final status = response.statusCode ?? 0;
    final body = response.data;
    final envelope = body is Map<String, dynamic>
        ? body
        : const <String, dynamic>{};
    final payload = envelope['data'];
    final error = envelope['error'];
    final rawCode = envelope['code'] ?? (error is Map ? error['code'] : null);
    final code = rawCode == null ? 0 : int.tryParse(rawCode.toString());
    final success = envelope['ok'] == true ||
        (!mutation && !envelope.containsKey('ok') && error == null);
    if (status == 200 && success && code == 0) {
      final devices = AccountDeviceDto.tryParseList(
        payload is Map ? payload['devices'] : envelope['devices'],
        limit: mutation ? null : 100,
      );
      if (devices != null || mutation) {
        return AccountApiResult(ok: true, httpStatusCode: status, data: devices);
      }
    }
    final message = [
      envelope['message'],
      if (error is Map) error['message'] else error,
      if (body is String && !body.trimLeft().startsWith(RegExp(r'[<{\[]')))
        body,
      if (code == null) rawCode,
    ].whereType<String>().where((s) => s.trim().isNotEmpty).firstOrNull;
    return AccountApiResult(
      ok: false,
      httpStatusCode: status,
      code: code ?? 0,
      message: message ?? _formatAccountError(
        code ?? 0,
        status,
        OsmiumI18n.current.couldnTLoadTheDeviceList,
      ),
    );
  }

  Future<AccountApiResult<List<AccountDeviceDto>>> fetchDevices() async {
    final scope = requestScope;
    if (scope == null) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: OsmiumI18n.current.notSignedIn,
      );
    }
    try {
      if (currentLtoken.isEmpty) {
        final auth = await rotateLtoken();
        if (!auth.ok) {
          return AccountApiResult(
            ok: false,
            httpStatusCode: auth.httpStatusCode,
            code: auth.code,
            message: auth.message,
          );
        }
      }
      final resp = await _sendAuthed('GET', '/api/account/devices', scope: scope);
      return _deviceListResult(resp);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<AccountApiResult<QuickLaunchAppDto>> addQuickLaunchApp({
    required String deviceId,
    required String name,
    required String exePath,
    String? iconData,
  }) async {
    try {
      final icon = iconData?.trim() ?? '';
      final owner = requestScope;
      if (owner == null || steamUserId == null) return const AccountApiResult(ok: false, httpStatusCode: 401);
      final resp = await _sendAuthed(
        'POST',
        '/api/account/quick-launch/apps',
        scope: owner,
        body: {
          'device_id': DeviceIdentity.normalizeDeviceId(deviceId),
          'name': name.trim(),
          'exe_path': exePath.trim(),
          'icon_data': icon.isEmpty ? null : icon,
        },
      );
      if (owner != requestScope) return const AccountApiResult(ok: false, httpStatusCode: 401);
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

  Future<AccountApiResult<void>> deleteQuickLaunchApp(String appId) async {
    try {
      final owner = requestScope;
      if (owner == null || steamUserId == null) return const AccountApiResult(ok: false, httpStatusCode: 401);
      final resp = await _sendAuthed(
        'POST',
        '/api/account/quick-launch/apps/delete',
        scope: owner,
        body: {'id': appId.trim()},
      );
      if (owner != requestScope) return const AccountApiResult(ok: false, httpStatusCode: 401);
      return _parseEnvelope<void>(resp, null);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<AccountApiResult<List<QuickLaunchAppDto>>> fetchQuickLaunchApps() async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: OsmiumI18n.current.notSignedIn,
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
        return AccountApiResult(
          ok: true,
          httpStatusCode: status,
          data: apps,
        );
      }
      return AccountApiResult(
        ok: false,
        httpStatusCode: status,
        message: OsmiumI18n.current.couldnTLoadQuickLaunchApps,
      );
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  Future<AccountApiResult<Map<String, dynamic>>> updateDeviceAnnotations(
    String deviceId,
    String note,
    String? tagColor,
  ) async {
    try {
      final response = await _sendAuthed(
        'POST',
        '/api/account/devices/annotations',
        body: {
          'device_id': DeviceIdentity.normalizeDeviceId(deviceId),
          'note': note,
          'tag_color': tagColor,
        },
      );
      return _parseEnvelope(response, (data) => data);
    } on DioException {
      return const AccountApiResult(ok: false, httpStatusCode: 0);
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
        scope: requestScope,
        body: {
          'device_id': normalizedId,
          'custom_name': customName.trim(),
        },
      );
      return _deviceListResult(resp, mutation: true);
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
        scope: requestScope,
        body: {'device_id': normalizedId},
      );
      return _deviceListResult(resp, mutation: true);
    } catch (e) {
      return AccountApiResult(ok: false, httpStatusCode: 0, message: '$e');
    }
  }

  String _formatPowerError(int code, int status, String fallback) {
    switch (code) {
      case OsmiumErrorCode.powerDisabled:
        return OsmiumI18n.current.remotePowerIsOffOnTheTargetPc;
      case OsmiumErrorCode.powerUnsupported:
        return OsmiumI18n.current.theTargetDeviceDoesnTSupportRemotePowerYetOrItsM;
      case OsmiumErrorCode.powerCooldown:
        return OsmiumI18n.current.tooManyPowerActionsWaitAFewSecondsAndTryAgain;
      case OsmiumErrorCode.deviceOffline:
        return OsmiumI18n.current.theTargetPcIsOfflineSoItCanTBeShutDownOrRestarte;
      case OsmiumErrorCode.selfConnect:
        return OsmiumI18n.current.remotePowerCanTBeAppliedToThisDevice;
      case OsmiumErrorCode.accountLocked:
        return OsmiumI18n.current.theAccountIsLockedSoRemotePowerIsnTAvailable;
      case OsmiumErrorCode.accountProfileIncomplete:
        return OsmiumI18n.current.toProtectYourDevicesBindAnEmailAndSetASignInPass2;
      case OsmiumErrorCode.forbidden:
      case OsmiumErrorCode.accountAuthRequired:
        return OsmiumI18n.current.onlyDevicesSignedInToTheSameAccountCanControlThe;
      case OsmiumErrorCode.rateLimited:
        return OsmiumI18n.current.tooManyAttemptsTryAgainLater;
    }
    if (status == 401 || status == 403) {
      return OsmiumI18n.current.yourSessionIsInvalidOrYouCanTControlThisDevice;
    }
    return fallback.isNotEmpty ? fallback : OsmiumI18n.current.remotePowerFailedWithStatus(status);
  }

  Future<String> requestDeviceUpdate(String deviceId) async {
    final scope = requestScope;
    if (scope == null) return 'unavailable';
    try {
      final response = await _sendAuthed(
        'POST',
        '/api/account/devices/update',
        body: {'device_id': DeviceIdentity.normalizeDeviceId(deviceId)},
        scope: scope,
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
        message: OsmiumI18n.current.signInToTheSameAccountBeforeUsingRemotePower,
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
        message: OsmiumI18n.current.networkError(e),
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.verificationFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return await _finishSignIn(parsed, parsed.data);
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
          'os_version': mobilePlatformName,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.signInFailed,
            retryAfterSec: parsed.retryAfterSec,
          ),
        );
      }
      return await _finishSignIn(parsed, parsed.data);
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
      );
    }
  }

  Future<AccountApiResult<LoginKeysListData>> fetchLoginKeys() async {
    if (!isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: OsmiumI18n.current.notSignedIn,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTGetTheLoginKey,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
          parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTSendTheCode,
          retryAfterSec: parsed.retryAfterSec,
        ),
      );
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
      );
    }
    try {
      final resp = await _sendAuthed(
        'POST',
        '/api/account/login-keys/create',
        body: {
          'code': code.trim(),
          'name': name.trim(),
        },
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTCreateTheLoginKey,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
        message: OsmiumI18n.current.notSignedIn,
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
            parsed.message.isNotEmpty ? parsed.message : OsmiumI18n.current.couldnTRemoveTheLoginKey,
          ),
        );
      }
      return parsed;
    } catch (e) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 0,
        message: OsmiumI18n.current.networkError(e),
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
  /// close the login flow while still signed out. The live server answers a
  /// captcha step with `ok:true, code:100`, so challenge and pending envelopes
  /// pass through untouched.
  Future<AccountApiResult<T>> _finishSignIn<T>(
    AccountApiResult<T> parsed,
    AccountSessionData? session,
  ) async {
    if (!parsed.ok || parsed.challenge != null || parsed.requiresTwoFa || parsed.isPending) {
      return parsed;
    }
    if (session == null || session.stoken.isEmpty || session.ltoken.isEmpty) {
      return AccountApiResult<T>(
        ok: false,
        httpStatusCode: parsed.httpStatusCode,
        code: parsed.code,
        message: OsmiumI18n.current.missingSignInCredentialsPleaseTryAgain,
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

  void dispose() {
    mailDelivery.cancel();
    mailDelivery.onRejected = null;
    CrashReports.detach(this);
    agreements.dispose();
    _sessionController.close();
    _dio.close();
  }
}

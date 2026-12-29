part of 'account_service.dart';

extension AccountFactors on AccountService {
  bool get supportsDeviceKeys =>
      apiBaseUrl == OsmiumConstants.defaultApiBaseUrl;

  String _factorMessage(AccountApiResult<dynamic> result) =>
      _formatAccountError(
        result.code,
        result.httpStatusCode,
        OsmiumI18n.current.factorFailed,
        retryAfterSec: result.retryAfterSec,
      );

  Future<Map<String, dynamic>> _factorPost(
    String path,
    Map<String, dynamic> body,
  ) async {
    final owner = session?.userId;
    if (!supportsDeviceKeys ||
        !isLoggedIn ||
        owner == null ||
        session!.locked) {
      throw FormatException(OsmiumI18n.current.factorFailed);
    }
    final response = await _sendAuthed(
      'POST',
      '/api/account/$path',
      body: body,
      scope: requestScope,
    );
    if (!supportsDeviceKeys ||
        !isLoggedIn ||
        owner != session?.userId ||
        session!.locked) {
      throw FormatException(OsmiumI18n.current.factorFailed);
    }
    final result = _parseEnvelope<Map<String, dynamic>>(
      response,
      (data) => data,
    );
    if (path == '2fa/phone/respond' &&
        result.code == OsmiumErrorCode.twoFaInvalid) {
      throw FormatException(OsmiumI18n.current.factorPhoneWrong);
    }
    if (!result.ok || result.data == null) {
      throw FormatException(_factorMessage(result));
    }
    return result.data!;
  }

  Future<Map<String, dynamic>?> sendFactorEmail(
    String token,
    Future<Map<String, dynamic>?> Function(AccountChallengeInfo) captcha,
    bool Function() active,
  ) async {
    bool current() => active() && agreements.accepted && !isLoggedIn;
    if (!current()) return null;
    final response = await _dio.post<dynamic>(
      '/api/auth/login/2fa/email/send-code',
      data: {'two_fa_token': token.trim()},
      options: Options(followRedirects: false),
    );
    if (!current()) return null;
    final result = _parseEnvelope<Map<String, dynamic>>(
      response,
      (data) => data,
    );
    if (result.needsCaptcha && result.challenge != null) {
      final data = await captcha(result.challenge!);
      return current() ? data : null;
    }
    if (!result.ok || result.data == null) {
      throw FormatException(_factorMessage(result));
    }
    return result.data;
  }

  Future<Map<String, dynamic>> phoneStatus() =>
      _factorPost('2fa/phone/status', {});
  Future<Map<String, dynamic>> disablePhone(String code) =>
      _factorPost('2fa/phone/disable', {'code': code.trim()});

  Future<void> renameHardwareKey(String id, String name) async {
    final label = name.trim();
    if (label.isEmpty || label.length > 40) {
      throw FormatException(OsmiumI18n.current.hardwareKeyNameLimit);
    }
    await _factorPost('passkeys/rename', {'id': id, 'name': label});
  }

  Future<void> registerHardwareKey({
    required String name,
    required String password,
    required String code,
    String pin = '',
  }) async {
    if (name.trim().isEmpty || name.trim().length > 40) {
      throw FormatException(OsmiumI18n.current.hardwareKeyNameLimit);
    }
    final owner = session?.userId;
    final options = await _factorPost('passkeys/options', {
      'name': name.trim(),
      'kind': HardwareKeys.kind,
      'password': password,
      if (code.trim().isNotEmpty) 'code': code.trim(),
    });
    await HardwareKeys.register(
      options,
      name,
      OsmiumI18n.current.hardwareKeyCreate,
      pin,
      (proof) async {
        if (owner == null || session?.userId != owner) {
          throw const HardwareKeyCancelled();
        }
        return _factorPost('passkeys/register', proof);
      },
    );
  }

  Future<AccountApiResult<AccountSessionData>> loginWithHardwareKey({
    required DeviceIdentity identity,
    required ChooseHardwareKey choose,
    required bool Function() active,
    String pin = '',
  }) async {
    bool current() =>
        active() && supportsDeviceKeys && !isLoggedIn && agreements.accepted;
    if (!current()) throw const HardwareKeyCancelled();
    final response = await _dio.post<dynamic>(
      '/api/auth/login/passkey/options',
      data: {
        'kind': HardwareKeys.kind,
        'device_id': identity.deviceId,
        'device_name': identity.deviceName,
        'os_version': mobilePlatformName,
        'device_secret': identity.deviceSecret,
      },
      options: Options(followRedirects: false),
    );
    final options = _parseEnvelope<Map<String, dynamic>>(
      response,
      (data) => data,
    );
    if (!current()) throw const HardwareKeyCancelled();
    if (!options.ok || options.data == null) {
      throw FormatException(_factorMessage(options));
    }
    final proof = await HardwareKeys.login(
      options.data!,
      OsmiumI18n.current.hardwareKeySignIn,
      pin,
      choose,
    );
    if (!current()) throw const HardwareKeyCancelled();
    final verified = await _dio.post<dynamic>(
      '/api/auth/login/passkey/verify',
      data: proof,
      options: Options(followRedirects: false),
    );
    if (!current()) throw const HardwareKeyCancelled();
    final parsed = _parseEnvelope<AccountSessionData>(
      verified,
      AccountSessionData.fromLoginPayload,
    );
    if (parsed.requiresTwoFa || parsed.needsCaptcha) return parsed;
    if (!parsed.ok) throw FormatException(_factorMessage(parsed));
    return _finishSignIn(parsed, parsed.data);
  }

  Future<Map<String, dynamic>> startPhoneAuthenticator(String password) =>
      _factorPost('2fa/setup/start', {'password': password});

  Future<Map<String, dynamic>> finishPhoneAuthenticator(
    String token,
    String code,
  ) => _factorPost('2fa/setup/confirm', {
    'setup_token': token,
    'code': code.trim(),
  });

  Future<Map<String, dynamic>> enablePhone(
    DeviceIdentity identity,
    String code,
  ) => _factorPost('2fa/phone/enable', {
    'device_secret': identity.deviceSecret,
    'code': code.trim(),
  });

  Future<Map<String, dynamic>> pendingApproval(DeviceIdentity identity) =>
      _factorPost('2fa/phone/pending', {
        'device_secret': identity.deviceSecret,
      });

  Future<bool> answerApproval(
    DeviceIdentity identity,
    String id,
    String? code,
  ) async {
    final data = await _factorPost('2fa/phone/respond', {
      'device_secret': identity.deviceSecret,
      'request_id': id,
      'accept': code != null,
      'code': ?code,
    });
    return data['state'] == 'approved';
  }
}

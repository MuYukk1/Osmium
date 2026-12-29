part of 'account_service.dart';

extension AccountFactors on AccountService {
  bool get supportsDeviceKeys =>
      apiBaseUrl == OsmiumConstants.defaultApiBaseUrl;

  String _factorMessage(AccountApiResult<dynamic> result) =>
      _formatAccountError(
        result.code,
        result.httpStatusCode,
        appStrings.factorFailed,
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
      throw FormatException(appStrings.factorFailed);
    }
    final response = await _sendAuthed(
      'POST',
      '/api/account/$path',
      body: body,
      expectedUserId: owner,
    );
    if (!supportsDeviceKeys ||
        !isLoggedIn ||
        owner != session?.userId ||
        session!.locked) {
      throw FormatException(appStrings.factorFailed);
    }
    final result = _parseEnvelope<Map<String, dynamic>>(
      response,
      (data) => data,
    );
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
      throw FormatException(appStrings.hardwareKeyNameLimit);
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
      throw FormatException(appStrings.hardwareKeyNameLimit);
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
      appStrings.hardwareKeyCreate,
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
        'os_version': OsmiumConstants.osVersion,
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
      appStrings.hardwareKeySignIn,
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

  Future<Map<String, dynamic>> _phoneLogin(
    String path,
    String token,
    DeviceIdentity identity, [
    String? requestId,
  ]) async {
    if (!supportsDeviceKeys || isLoggedIn || !agreements.accepted) {
      throw const HardwareKeyCancelled();
    }
    final response = await _dio.post<dynamic>(
      '/api/auth/login/2fa/phone/$path',
      data: {
        'device_secret': identity.deviceSecret,
        'device_id': identity.deviceId,
        'two_fa_token': token,
        'request_id': ?requestId,
      },
      options: Options(
        followRedirects: false,
        receiveTimeout: const Duration(seconds: 8),
      ),
    );
    final parsed = _parseEnvelope<Map<String, dynamic>>(
      response,
      (data) => data,
    );
    if (!parsed.ok || parsed.data == null) {
      throw FormatException(_factorMessage(parsed));
    }
    return parsed.data!;
  }

  Future<bool> hasApprovalPhone(String token, DeviceIdentity identity) async =>
      (await _phoneLogin('options', token, identity))['available'] == true;

  Future<Map<String, dynamic>> startApproval(
    String token,
    DeviceIdentity identity,
  ) => _phoneLogin('request', token, identity);

  Future<void> cancelApproval(
    String token,
    DeviceIdentity identity,
    String id,
  ) async {
    try {
      await _phoneLogin('cancel', token, identity, id);
    } catch (_) {}
  }

  Future<String> checkApproval(
    String token,
    DeviceIdentity identity,
    String id,
    bool Function() active,
  ) async {
    final data = await _phoneLogin('status', token, identity, id);
    if (!active() ||
        !supportsDeviceKeys ||
        !agreements.accepted ||
        isLoggedIn) {
      throw const HardwareKeyCancelled();
    }
    if (data['state'] == 'pending' ||
        data['state'] == 'denied' ||
        data['state'] == 'expired') {
      return data['state'] as String;
    }
    final account = AccountSessionData.fromLoginPayload(data);
    if (account.stoken.isEmpty ||
        account.ltoken.isEmpty ||
        account.userId.isEmpty) {
      throw FormatException(appStrings.factorFailed);
    }
    await _setSession(account);
    return 'accepted';
  }
}

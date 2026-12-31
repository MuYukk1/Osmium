part of 'account_service.dart';

enum NativeOAuthResult { browser, submitted, cancelled, failed }

extension NativeOAuth on AccountService {
  static const _channel = MethodChannel('com.osmium.mobile/native');

  Future<NativeOAuthResult> authorizeNative(
    OAuthStartData session, {
    required bool Function() stillActive,
  }) async {
    final base = _apiBaseUrl;
    final owner = requestScope;
    bool active() =>
        stillActive() && base == _apiBaseUrl && requestScope == owner;
    if (session.usesNativeApple) {
      final result = await authorizeNativeApple(session, stillActive: active);
      return switch (result) {
        AppleAuthorizationResult.submitted => NativeOAuthResult.submitted,
        AppleAuthorizationResult.cancelled => NativeOAuthResult.cancelled,
        AppleAuthorizationResult.failed => NativeOAuthResult.failed,
      };
    }
    if (!Platform.isAndroid ||
        session.provider != 'google' ||
        base != OsmiumConstants.defaultApiBaseUrl ||
        session.googleNonce.isEmpty) {
      return NativeOAuthResult.browser;
    }
    if (!active() ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(session.googleNonce)) {
      return NativeOAuthResult.failed;
    }
    try {
      final grant = await _channel
          .invokeMapMethod<String, dynamic>('googleSignIn', {
            'nonce': session.googleNonce,
          })
          .timeout(const Duration(minutes: 4));
      if (!active() || grant?['status'] == 'cancelled') {
        return NativeOAuthResult.cancelled;
      }
      if (grant?['status'] == 'unavailable') return NativeOAuthResult.browser;
      final token = grant?['id_token'];
      if (grant?['status'] != 'success' ||
          token is! String ||
          token.isEmpty ||
          token.length > 16384) {
        return NativeOAuthResult.failed;
      }
      final response = await _dio.post<dynamic>(
        '$base/api/auth/oauth/google/native',
        data: {'state': session.state, 'id_token': token},
        options: Options(
          followRedirects: false,
          headers: {'X-OAuth-Secret': session.pollSecret},
        ),
      );
      if (!active()) return NativeOAuthResult.cancelled;
      final body = response.data;
      if ((response.statusCode, body) case (
        503,
        {'ok': false, 'data': {'use_browser': true}},
      )) {
        return NativeOAuthResult.browser;
      }
      return response.statusCode == 200 && body is Map && body['ok'] == true
          ? NativeOAuthResult.submitted
          : NativeOAuthResult.failed;
    } on MissingPluginException {
      return NativeOAuthResult.browser;
    } on TimeoutException {
      await cancelNativeGoogle(session);
      return NativeOAuthResult.failed;
    } catch (_) {
      return NativeOAuthResult.failed;
    }
  }

  Future<void> cancelNativeGoogle(OAuthStartData session) async {
    if (!Platform.isAndroid || session.googleNonce.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('googleSignInCancel', {
        'nonce': session.googleNonce,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}

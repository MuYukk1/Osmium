import 'dart:io';
import 'package:flutter/services.dart';

enum AppleAuthorizationResult { submitted, cancelled, failed }

abstract final class AppleAuthorization {
  static final _channel = MethodChannel(
    Platform.isIOS ? 'com.osmium.mobile/native' : 'com.osmium.mac/native',
  );

  static Future<bool> available() async {
    if (!Platform.isIOS && !Platform.isMacOS) return false;
    try {
      return await _channel
              .invokeMethod<bool>('appleLoginAvailable')
              .timeout(const Duration(seconds: 3)) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<AppleAuthorizationResult> authorize({
    required String state,
    required String nonce,
    required Future<bool> Function(Map<String, String>) submit,
  }) async {
    if (nonce.length != 43 || !await available()) {
      return AppleAuthorizationResult.failed;
    }
    try {
      final grant = await _channel.invokeMapMethod<String, String>('appleLogin', {
        'state': state,
        'nonce': nonce,
      }).timeout(const Duration(minutes: 4));
      if (grant == null) return AppleAuthorizationResult.cancelled;
      final code = grant['code'];
      final token = grant['id_token'];
      if (code == null || code.isEmpty || token == null || token.isEmpty) {
        return AppleAuthorizationResult.failed;
      }
      final accepted = await submit({
        'state': state,
        'code': code,
        'id_token': token,
      });
      return accepted
          ? AppleAuthorizationResult.submitted
          : AppleAuthorizationResult.failed;
    } catch (_) {
      return AppleAuthorizationResult.failed;
    }
  }
}

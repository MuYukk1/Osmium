import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'device_secrets.dart';
import 'linux_security_key.dart';

typedef ChooseHardwareKey = Future<int?> Function(List<String> labels);
typedef KeyRegistration = Future<Map<String, dynamic>> Function(
  Map<String, String> proof,
);

class HardwareKeyMissing implements Exception {
  const HardwareKeyMissing();
}

class HardwareKeyCancelled implements Exception {
  const HardwareKeyCancelled();
}

class _LocalKey {
  const _LocalKey(this.id, this.name, this.record);
  final String id;
  final String name;
  final String record;

  Map<String, String> toJson() => {'id': id, 'name': name, 'record': record};
}

abstract final class HardwareKeys {
  static const _storage = DeviceSecrets(
    FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
      mOptions: MacOsOptions(useDataProtectionKeyChain: false),
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.unlocked_this_device,
      ),
    ),
  );
  static const _index = 'osmium_device_keys_v1';
  static final _channel = MethodChannel(
    Platform.isMacOS ? 'com.osmium.mac/native' : 'com.osmium.mobile/native',
  );
  static final _keyId = RegExp(r'^[a-zA-Z0-9_-]{43}$');
  static final _challengeId = RegExp(r'^[a-zA-Z0-9_-]{32}$');
  static String get kind => Platform.isLinux ? 'webauthn' : 'device';

  static Future<List<_LocalKey>> _read() async {
    final raw = await _storage.read(key: _index);
    if (raw == null || raw.isEmpty) return [];
    final rows = jsonDecode(raw) as List;
    return [
      for (final row in rows)
        if (row case {
          'id': String id,
          'name': String name,
          'record': String record,
        })
          if (_keyId.hasMatch(id) && name.isNotEmpty && name.length <= 160)
            _LocalKey(id, name, record),
    ];
  }

  static Future<void> _write(List<_LocalKey> keys) async {
    if (keys.isEmpty) {
      await _storage.delete(key: _index);
    } else {
      await _storage.write(key: _index, value: jsonEncode(keys));
    }
  }

  static Future<void> forget(String record) async {
    if (Platform.isLinux || record.isEmpty) return;
    final keys = await _read();
    final removed = keys.where((key) => key.record == record).toList();
    for (final item in removed) {
      await _remove(item.id);
    }
    if (removed.isNotEmpty) {
      keys.removeWhere((key) => key.record == record);
      await _write(keys);
    }
  }

  static Future<void> _remove(String id) async {
    await _channel.invokeMethod<bool>('deviceKeyRemove', {'id': id});
  }

  static Future<int> _choose(
    List<String> labels,
    ChooseHardwareKey choose,
  ) async {
    if (labels.isEmpty) throw const HardwareKeyMissing();
    if (labels.length == 1) return 0;
    final index = await choose(labels);
    if (index == null || index < 0 || index >= labels.length) {
      throw const HardwareKeyCancelled();
    }
    return index;
  }

  static String _encode(List<int> value) =>
      base64UrlEncode(value).replaceAll('=', '');

  static String _challenge(Map<String, dynamic> options) {
    final id = options['challenge_id'] as String;
    if (!_challengeId.hasMatch(id) ||
        !_keyId.hasMatch(options['challenge'] as String)) {
      throw const FormatException();
    }
    return id;
  }

  static Future<Map<String, String>> _sign(
    Map<String, dynamic> options,
    String id,
    bool create,
    String reason,
  ) async {
    final action = create ? 'register' : 'login';
    final input = utf8.encode(
      'Osmium device key v1\n$action\n${options['challenge']}',
    );
    if (!_keyId.hasMatch(id) || _encode(input) != options['signing_input']) {
      throw const FormatException();
    }
    final result = await _channel.invokeMapMethod<String, Uint8List>(
      create ? 'deviceKeyCreate' : 'deviceKeySign',
      {'id': id, 'input': input, 'reason': reason},
    );
    if (result == null) throw const HardwareKeyCancelled();
    return {
      'credential_id': id,
      'signature': _encode(result['signature']!),
      if (create) 'public_key': _encode(result['publicKey']!),
    };
  }

  static Future<Map<String, String>> login(
    Map<String, dynamic> options,
    String reason,
    String pin,
    ChooseHardwareKey choose,
  ) async {
    final challenge = _challenge(options);
    final Map<String, String> proof;
    if (Platform.isLinux) {
      final choices = await LinuxSecurityKey.confirm(options, false, pin);
      final index = await _choose([
        for (final item in choices) item['label']!,
      ], choose);
      proof = choices[index]..remove('label');
    } else {
      final keys = await _read();
      final index = await _choose([for (final key in keys) key.name], choose);
      proof = await _sign(options, keys[index].id, false, reason);
    }
    return {'challenge_id': challenge, ...proof};
  }

  static Future<Map<String, dynamic>> register(
    Map<String, dynamic> options,
    String name,
    String reason,
    String pin,
    KeyRegistration commit,
  ) async {
    final challenge = _challenge(options);
    if (Platform.isLinux) {
      final result = await LinuxSecurityKey.confirm(options, true, pin);
      return commit({'challenge_id': challenge, ...result.single});
    }
    final id = options['credential_id'] as String;
    final keys = await _read();
    if (keys.any((key) => key.id == id)) throw const FormatException();
    final proof = await _sign(options, id, true, reason);
    final label = name.trim().isEmpty ? 'Osmium' : name.trim();
    final display = options['user_name']?.toString() ?? '';
    final description = display.isEmpty ? label : '$label - $display';
    try {
      keys.add(_LocalKey(id, description, ''));
      await _write(keys);
      final response = await commit({'challenge_id': challenge, ...proof});
      final record = response['id'] as String;
      if (record.isEmpty) throw const FormatException();
      keys[keys.length - 1] = _LocalKey(id, description, record);
      await _write(keys);
      return response;
    } catch (_) {
      try {
        await _remove(id);
        keys.removeWhere((key) => key.id == id);
        await _write(keys);
      } catch (_) {}
      rethrow;
    }
  }
}

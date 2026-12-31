import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:osmium_network/account_vault.dart';
import 'package:osmium_network/device_secrets.dart';

import '../../core/models/account_models.dart';

class SecureStorageService {
  static const _kFixedAccessCodeKey = 'osmium_fixed_access_code_v1';
  static const _kTemporaryCodeKey = 'osmium_temporary_code_v1';

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    // The data-protection keychain needs keychain-access-groups, which an
    // ad-hoc signature cannot carry; the login keychain still encrypts.
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
  );

  late final AccountVault _vault = AccountVault(DeviceSecrets(_storage));
  AccountVault get sessions => _vault;

  Future<AccountSessionData?> loadAccountSession() async {
    try {
      final data = await sessions.loadActive();
      return data == null ? null : AccountSessionData.fromStoredJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<String> loadTemporaryCode() async {
    try {
      return await _storage.read(key: _kTemporaryCodeKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> saveTemporaryCode(String code) =>
      _storage.write(key: _kTemporaryCodeKey, value: code);

  Future<String> loadFixedAccessCode() async {
    try {
      return await _storage.read(key: _kFixedAccessCodeKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> saveFixedAccessCode(String code) => code.isEmpty
      ? _storage.delete(key: _kFixedAccessCodeKey)
      : _storage.write(key: _kFixedAccessCodeKey, value: code);
}

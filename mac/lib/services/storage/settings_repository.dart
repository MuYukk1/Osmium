import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/device_identity.dart';
import '../../core/models/osmium_settings.dart';
import '../../core/models/remote_session_profile.dart';

class SettingsRepository {
  static const _kDeviceId = 'osmium_device_id';
  static const _kDeviceSecret = 'osmium_device_secret';
  static const _kDeviceName = 'osmium_device_name';
  static const _kCustomDeviceName = 'osmium_device_name_custom';
  static const _kSettings = 'osmium_settings_v1';
  static const _kHistory = 'osmium_conn_history_v1';
  static const _kSessionProfiles = 'osmium_session_profiles_v1';
  static const _kLastAnnouncedUpdate = 'osmium_last_announced_update_version';

  SharedPreferences? _prefs;

  Future<SharedPreferences> _ensurePrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  Future<String?> loadLastAnnouncedUpdate() async {
    final prefs = await _ensurePrefs();
    return prefs.getString(_kLastAnnouncedUpdate);
  }

  Future<void> saveLastAnnouncedUpdate(String version) async {
    final prefs = await _ensurePrefs();
    await prefs.setString(_kLastAnnouncedUpdate, version);
  }

  Future<DeviceIdentity> loadOrCreateIdentity({
    required String systemName,
  }) async {
    final prefs = await _ensurePrefs();
    var id = prefs.getString(_kDeviceId) ?? '';
    if (DeviceIdentity.normalizeDeviceId(id).length != 9) {
      id = DeviceIdentity.generateDeviceId();
      await prefs.setString(_kDeviceId, id);
    }
    var secret = (prefs.getString(_kDeviceSecret) ?? '').trim();
    if (secret.length < 16) {
      secret = DeviceIdentity.generateDeviceSecret();
      await prefs.setString(_kDeviceSecret, secret);
    }
    final savedName = prefs.getString(_kDeviceName)?.trim();
    // "Mac" was stored as a default in the controller-only build, not a system name.
    final explicitName = prefs.getBool(_kCustomDeviceName) == true;
    final name =
        savedName != null &&
            savedName.isNotEmpty &&
            (savedName != 'Mac' || explicitName)
        ? savedName
        : systemName;
    if (savedName == 'Mac' && !explicitName) await prefs.remove(_kDeviceName);
    return DeviceIdentity(deviceId: id, deviceName: name, deviceSecret: secret);
  }

  Future<void> saveAssignedDeviceIdentity({
    required String deviceId,
    String? deviceSecret,
  }) async {
    final normalized = DeviceIdentity.normalizeDeviceId(deviceId);
    if (normalized.length < 6 || normalized.length > 12) return;
    final prefs = await _ensurePrefs();
    await prefs.setString(_kDeviceId, normalized);
    if (deviceSecret != null && deviceSecret.trim().length >= 16) {
      await prefs.setString(_kDeviceSecret, deviceSecret.trim());
    }
  }

  Future<void> saveDeviceName(String name) async {
    final prefs = await _ensurePrefs();
    await prefs.setString(_kDeviceName, name.trim());
    await prefs.setBool(_kCustomDeviceName, true);
  }

  Future<OsmiumSettings> loadSettings() async {
    final prefs = await _ensurePrefs();
    final raw = prefs.getString(_kSettings);
    if (raw == null) return const OsmiumSettings();
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return OsmiumSettings.fromJson(map);
    } catch (_) {
      return const OsmiumSettings(allowSessionClipboard: false, hostAllowClipboard: false);
    }
  }

  Future<void> saveSettings(OsmiumSettings settings) async {
    final prefs = await _ensurePrefs();
    await prefs.setString(_kSettings, jsonEncode(settings.toJson()));
  }

  Future<Map<String, RemoteSessionProfile>> loadSessionProfiles() async {
    final prefs = await _ensurePrefs();
    final raw = prefs.getString(_kSessionProfiles);
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in map.entries)
          if (e.value is Map<String, dynamic>)
            e.key: RemoteSessionProfile.fromJson(
              e.value as Map<String, dynamic>,
            ),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> saveSessionProfiles(
    Map<String, RemoteSessionProfile> profiles,
  ) async {
    final prefs = await _ensurePrefs();
    await prefs.setString(
      _kSessionProfiles,
      jsonEncode(profiles.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }

  Future<List<ConnectionHistoryEntry>> loadHistory() async {
    final prefs = await _ensurePrefs();
    final raw = prefs.getString(_kHistory);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(ConnectionHistoryEntry.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<ConnectionHistoryEntry>> upsertHistory(
    ConnectionHistoryEntry entry,
  ) async {
    final current = List<ConnectionHistoryEntry>.from(await loadHistory());
    current.removeWhere((e) => e.deviceId == entry.deviceId);
    current.insert(0, entry);
    if (current.length > 20) {
      current.removeRange(20, current.length);
    }
    final prefs = await _ensurePrefs();
    await prefs.setString(
      _kHistory,
      jsonEncode(current.map((e) => e.toJson()).toList()),
    );
    return current;
  }

  Future<void> clearHistory() async {
    final prefs = await _ensurePrefs();
    await prefs.remove(_kHistory);
  }

  Future<List<ConnectionHistoryEntry>> removeHistory(String deviceId) async {
    final current = List<ConnectionHistoryEntry>.from(await loadHistory());
    current.removeWhere((e) => e.deviceId == deviceId);
    final prefs = await _ensurePrefs();
    await prefs.setString(
      _kHistory,
      jsonEncode(current.map((e) => e.toJson()).toList()),
    );
    return current;
  }
}

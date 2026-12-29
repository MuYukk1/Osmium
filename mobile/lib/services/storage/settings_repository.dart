import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/models/remote_session_profile.dart';
import 'package:osmium_mobile/core/models/stream_display_options.dart';

class SettingsRepository {
  SettingsRepository({Future<Directory?> Function()? noBackupDirectory})
    : _noBackupDirectory = noBackupDirectory ?? _androidNoBackupDirectory;

  final Future<Directory?> Function() _noBackupDirectory;
  Future<String?>? _signalingInstanceId;

  static Future<Directory?> _androidNoBackupDirectory() async {
    if (!Platform.isAndroid) return null;
    const channel = MethodChannel('com.osmium.mobile/native');
    final path = await channel.invokeMethod<String>('getNoBackupFilesDirectory');
    return path == null || path.isEmpty ? null : Directory(path);
  }

  // Keep the same signaling instance across process restarts. Restored device
  // preferences must not make a second installation claim the same instance.
  Future<String?> loadSignalingInstanceId() =>
      _signalingInstanceId ??= _readOrCreateSignalingInstanceId().timeout(
        const Duration(milliseconds: 500),
        onTimeout: () => null,
      );

  Future<String?> _readOrCreateSignalingInstanceId() async {
    try {
      final directory = await _noBackupDirectory();
      if (directory == null || !directory.isAbsolute) return null;
      final file = File('${directory.path}/osmium-signaling-instance-v1');
      const size = 18; // 24 URL-safe characters, matching the session fallback.
      if (await file.exists() && await file.length() == size) {
        final bytes = await file.readAsBytes();
        if (bytes.length == size) return base64Url.encode(bytes);
      }
      final random = Random.secure();
      final bytes = List<int>.generate(size, (_) => random.nextInt(256));
      final pending = File('${file.path}.tmp');
      await pending.writeAsBytes(bytes, flush: true);
      await pending.rename(file.path);
      return base64Url.encode(bytes);
    } catch (_) {
      // A missing platform bridge or inaccessible storage must not block login.
      return null;
    }
  }

  static const _kDeviceId = 'osmium_device_id';
  static const _kDeviceSecret = 'osmium_device_secret';
  static const _kDeviceName = 'osmium_device_name';
  static const _kSettings = 'osmium_settings_v1';
  static const _defaultSettings = OsmiumSettings(
    resolutionSource: StreamDisplaySource.host,
    frameRateSource: StreamDisplaySource.host,
  );
  static const _kHistory = 'osmium_conn_history_v1';
  static const _kSessionProfiles = 'osmium_session_profiles_v1';
  static const _kLastAnnouncedUpdate = 'osmium_last_announced_update';

  SharedPreferences? _prefs;

  Future<SharedPreferences> _ensurePrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  Future<String?> loadLastAnnouncedUpdate() async {
    final prefs = await _ensurePrefs();
    return prefs.get(_kLastAnnouncedUpdate)?.toString();
  }

  Future<void> saveLastAnnouncedUpdate(String announcementId) async {
    final prefs = await _ensurePrefs();
    final versionCode = int.tryParse(announcementId);
    if (versionCode != null) {
      await prefs.setInt(_kLastAnnouncedUpdate, versionCode);
    } else {
      await prefs.setString(_kLastAnnouncedUpdate, announcementId);
    }
  }

  static bool _isLegacyDefaultDeviceName(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ||
        trimmed == 'Android Phone' ||
        trimmed == 'Osmium Mobile';
  }

  Future<DeviceIdentity> loadOrCreateIdentity({
    String? defaultDeviceName,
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
    final resolvedDefault = (defaultDeviceName ?? '').trim();
    var name = (prefs.getString(_kDeviceName) ?? '').trim();
    if (_isLegacyDefaultDeviceName(name)) {
      name = resolvedDefault.isNotEmpty
          ? resolvedDefault
          : (Platform.isAndroid ? 'Android Phone' : 'Osmium Mobile');
      await prefs.setString(_kDeviceName, name);
    }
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
  }

  Future<OsmiumSettings> loadSettings() async {
    final prefs = await _ensurePrefs();
    final raw = prefs.getString(_kSettings);
    if (raw == null || raw.isEmpty) return _defaultSettings;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return OsmiumSettings.fromJson(map).forStreamSession();
    } catch (_) {
      return _defaultSettings;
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
            e.key: RemoteSessionProfile.fromJson(e.value as Map<String, dynamic>),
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

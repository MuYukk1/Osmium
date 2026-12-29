import 'dart:convert';
import 'dart:io';

import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/osmium_settings.dart';
import 'secure_storage_service.dart';

/// Launch mode derived from command-line arguments passed by `launchd` or the OS.
enum UnattendedLaunchMode {
  /// Standard interactive desktop launch.
  normal,

  /// Post-login Aqua background agent launch (window stays hidden until reopened).
  background,

  /// Pre-login macOS LoginWindow agent launch (headless host-only mode).
  loginWindow;

  bool get isHeadless => this != normal;
  bool get isLoginWindow => this == loginWindow;

  static UnattendedLaunchMode fromArgs(List<String> args) {
    if (args.contains(MacSystemServiceSpec.loginWindowArg)) {
      return UnattendedLaunchMode.loginWindow;
    }
    if (args.contains(MacSystemServiceSpec.backgroundArg)) {
      return UnattendedLaunchMode.background;
    }
    return UnattendedLaunchMode.normal;
  }
}

/// Canonical paths, labels, and launchd plist templates for the macOS
/// unattended / pre-login system service.
abstract final class MacSystemServiceSpec {
  static const loginWindowArg = '--osmium-loginwindow-agent';
  static const backgroundArg = '--osmium-background';

  static const loginWindowLabel = 'com.osmium.osmiumMac.loginwindow';
  static const aquaAgentLabel = 'com.osmium.osmiumMac.agent';

  static const launchAgentsDir = '/Library/LaunchAgents';
  static const loginWindowPlistPath =
      '$launchAgentsDir/$loginWindowLabel.plist';
  static const aquaAgentPlistPath = '$launchAgentsDir/$aquaAgentLabel.plist';

  static const sharedSupportDir = '/Library/Application Support/Osmium';
  static const snapshotFilePath = '$sharedSupportDir/unattended-host.json';
  static const defaultAppBundlePath = '/Applications/Osmium.app';
  static const defaultExecutablePath =
      '$defaultAppBundlePath/Contents/MacOS/Osmium';

  /// Returns whether [bundlePath] is an installed permanent location suitable
  /// for referencing from `/Library/LaunchAgents` (i.e. inside `/Applications`
  /// and not mounted on a DMG volume or App Translocation sandbox).
  static bool isPermanentAppBundlePath(String bundlePath) {
    final normalized = bundlePath.trim();
    if (normalized.isEmpty) return false;
    if (normalized.contains('AppTranslocation') ||
        normalized.startsWith('/Volumes/') ||
        normalized.startsWith('/private/var/folders/') ||
        normalized.startsWith('/var/folders/')) {
      return false;
    }
    return normalized.startsWith('/Applications/') &&
        normalized.endsWith('.app');
  }

  static String _escapeXml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  /// Generates the `/Library/LaunchAgents` plist that runs Osmium headless on
  /// the macOS pre-login `LoginWindow` session.
  static String buildLoginWindowPlist({
    String executablePath = defaultExecutablePath,
  }) {
    final exe = _escapeXml(executablePath);
    return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>Label</key>
\t<string>$loginWindowLabel</string>
\t<key>ProgramArguments</key>
\t<array>
\t\t<string>$exe</string>
\t\t<string>$loginWindowArg</string>
\t</array>
\t<key>LimitLoadToSessionType</key>
\t<array>
\t\t<string>LoginWindow</string>
\t</array>
\t<key>RunAtLoad</key>
\t<true/>
\t<key>KeepAlive</key>
\t<true/>
\t<key>ProcessType</key>
\t<string>Interactive</string>
\t<key>ThrottleInterval</key>
\t<integer>5</integer>
</dict>
</plist>
''';
  }

  /// Generates the `/Library/LaunchAgents` plist that keeps Osmium running
  /// quietly in the logged-in `Aqua` session without fighting explicit quits.
  static String buildAquaAgentPlist({
    String executablePath = defaultExecutablePath,
  }) {
    final exe = _escapeXml(executablePath);
    return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>Label</key>
\t<string>$aquaAgentLabel</string>
\t<key>ProgramArguments</key>
\t<array>
\t\t<string>$exe</string>
\t\t<string>$backgroundArg</string>
\t</array>
\t<key>LimitLoadToSessionType</key>
\t<array>
\t\t<string>Aqua</string>
\t</array>
\t<key>RunAtLoad</key>
\t<true/>
\t<key>KeepAlive</key>
\t<dict>
\t\t<key>SuccessfulExit</key>
\t\t<false/>
\t</dict>
\t<key>ProcessType</key>
\t<string>Interactive</string>
\t<key>ThrottleInterval</key>
\t<integer>5</integer>
</dict>
</plist>
''';
  }
}

/// System-readable host configuration snapshot synchronized by the logged-in
/// Osmium app so the pre-login `LoginWindow` agent can register with the same
/// device identity, host settings, and credentials before any user keychain
/// is unlocked.
class UnattendedHostSnapshot {
  static const int currentSchemaVersion = 1;

  const UnattendedHostSnapshot({
    required this.identity,
    required this.settings,
    this.fixedAccessCode = '',
    this.temporaryCode = '',
    this.accountSession,
    required this.updatedAtMs,
  });

  final DeviceIdentity identity;
  final OsmiumSettings settings;
  final String fixedAccessCode;
  final String temporaryCode;
  final AccountSessionData? accountSession;
  final int updatedAtMs;

  /// Whether a remote controller has a valid way to authenticate against this
  /// snapshot at the login screen (either a fixed security code or an active
  /// same-account session).
  bool get hasUnattendedCredential =>
      (settings.useFixedAccessCode && fixedAccessCode.trim().isNotEmpty) ||
      (accountSession?.isStokenValid ?? false);

  /// Returns host settings sanitized for the pre-login `LoginWindow` session:
  /// disables interactive dialogs, user file sharing, pasteboard sync, and
  /// desktop app launching while preserving capture/network/auth preferences.
  OsmiumSettings sanitizedForLoginWindow() => settings.copyWith(
    hostViewOnlyApproved: true,
    requireApprovalDialog: false,
    hostLockWindowDuringRemote: false,
    hostNotifyOnConnect: false,
    hostFlashDockOnConnect: false,
    hostLockScreenAfterSession: false,
    hostAllowQuickLaunch: false,
    allowSessionClipboard: false,
    hostAllowClipboard: false,
    hostAllowFileTransfer: false,
    standaloneFileTransferEnabled: false,
    standaloneFileTransferExplicit: false,
    standaloneFileTransferRoot: '',
    standaloneFileTransferExtraRoots: const [],
  );

  Map<String, dynamic> toJson() => {
    'schema_version': currentSchemaVersion,
    'updated_at_ms': updatedAtMs,
    'device_id': DeviceIdentity.normalizeDeviceId(identity.deviceId),
    'device_secret': identity.deviceSecret.trim(),
    'device_name': identity.deviceName.trim(),
    'settings': settings.toJson(),
    'fixed_access_code': fixedAccessCode.trim(),
    'temporary_code': temporaryCode.trim(),
    if (accountSession != null) 'account_session': accountSession!.toJson(),
  };

  static UnattendedHostSnapshot? tryFromJson(Map<String, dynamic> json) {
    final version = (json['schema_version'] as num?)?.toInt() ?? 0;
    if (version != currentSchemaVersion) return null;
    final deviceId = DeviceIdentity.normalizeDeviceId(
      (json['device_id'] ?? '').toString(),
    );
    final deviceSecret = (json['device_secret'] ?? '').toString().trim();
    if (deviceId.length < 6 || deviceId.length > 12 || deviceSecret.length < 16) {
      return null;
    }
    final rawName = (json['device_name'] ?? '').toString().trim();
    final settingsRaw = json['settings'];
    final settings = settingsRaw is Map<String, dynamic>
        ? OsmiumSettings.fromJson(settingsRaw)
        : const OsmiumSettings();
    final sessionRaw = json['account_session'];
    AccountSessionData? session;
    if (sessionRaw is Map<String, dynamic>) {
      final parsed = AccountSessionData.fromStoredJson(sessionRaw);
      if (parsed.userId.isNotEmpty && parsed.stoken.isNotEmpty) {
        session = parsed;
      }
    }
    return UnattendedHostSnapshot(
      identity: DeviceIdentity(
        deviceId: deviceId,
        deviceName: rawName.isNotEmpty ? rawName : 'Mac',
        deviceSecret: deviceSecret,
      ),
      settings: settings,
      fixedAccessCode: (json['fixed_access_code'] ?? '').toString().trim(),
      temporaryCode: (json['temporary_code'] ?? '').toString().trim(),
      accountSession: session,
      updatedAtMs: (json['updated_at_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Reads and writes [UnattendedHostSnapshot] to a root-readable file
/// (`/Library/Application Support/Osmium/unattended-host.json` by default).
class UnattendedHostSnapshotStore {
  UnattendedHostSnapshotStore({
    String? filePath,
  }) : filePath = filePath ?? MacSystemServiceSpec.snapshotFilePath;

  final String filePath;

  File get _file => File(filePath);
  Directory get _dir => _file.parent;

  Future<bool> directoryExists() async {
    try {
      return await _dir.exists();
    } catch (_) {
      return false;
    }
  }

  Future<bool> exists() async {
    try {
      return await _file.exists();
    } catch (_) {
      return false;
    }
  }

  Future<UnattendedHostSnapshot?> load() async {
    try {
      if (!await _file.exists()) return null;
      final raw = await _file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return UnattendedHostSnapshot.tryFromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Atomically writes [snapshot] with owner-only (`0600`) permissions on POSIX.
  ///
  /// When [createDirectory] is false (the default for background sync), returns
  /// `false` without creating directories if the system service directory has
  /// not been installed yet.
  Future<bool> save(
    UnattendedHostSnapshot snapshot, {
    bool createDirectory = false,
  }) async {
    File? tmp;
    try {
      if (!await _dir.exists()) {
        if (!createDirectory) return false;
        await _dir.create(recursive: true);
        await _chmod(_dir.path, '700');
      }
      final payload = jsonEncode(snapshot.toJson());
      tmp = File('$filePath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}');
      await tmp.writeAsString(payload, flush: true);
      await _chmod(tmp.path, '600');
      await tmp.rename(filePath);
      await _chmod(filePath, '600');
      return true;
    } catch (_) {
      try {
        if (tmp != null && await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return false;
    }
  }

  Future<bool> delete() async {
    try {
      if (await _file.exists()) {
        await _file.delete();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _chmod(String path, String mode) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('/bin/chmod', [mode, path]);
    } catch (_) {
      // Best-effort permission hardening.
    }
  }
}

/// In-memory [SecureStorageService] used in `LoginWindow` mode where the
/// logged-in user's macOS login keychain is unavailable.
class EphemeralSecureStorageService extends SecureStorageService {
  EphemeralSecureStorageService({
    AccountSessionData? initialSession,
    String fixedAccessCode = '',
    String temporaryCode = '',
  }) : _session = initialSession,
       _fixedCode = fixedAccessCode,
       _tempCode = temporaryCode;

  AccountSessionData? _session;
  String _fixedCode;
  String _tempCode;

  @override
  Future<AccountSessionData?> loadAccountSession() async => _session;

  @override
  Future<void> saveAccountSession(AccountSessionData session) async {
    _session = session;
  }

  @override
  Future<void> clearAccountSession() async {
    _session = null;
  }

  @override
  Future<String> loadTemporaryCode() async => _tempCode;

  @override
  Future<void> saveTemporaryCode(String code) async {
    _tempCode = code;
  }

  @override
  Future<String> loadFixedAccessCode() async => _fixedCode;

  @override
  Future<void> saveFixedAccessCode(String code) async {
    _fixedCode = code;
  }
}

/// Native installation state of the macOS `LoginWindow` + `Aqua` system service.
class MacSystemServiceStatus {
  const MacSystemServiceStatus({
    this.supported = false,
    this.installed = false,
    this.loginWindowInstalled = false,
    this.aquaAgentInstalled = false,
    this.snapshotPresent = false,
    this.bundlePath = '',
    this.executablePath = '',
    this.bundleInApplications = false,
    this.installedExecutablePath = '',
    this.needsRepair = false,
    this.isLoginWindowAgent = false,
    this.isBackgroundAgent = false,
  });

  static const unsupported = MacSystemServiceStatus();

  final bool supported;
  final bool installed;
  final bool loginWindowInstalled;
  final bool aquaAgentInstalled;
  final bool snapshotPresent;
  final String bundlePath;
  final String executablePath;
  final bool bundleInApplications;
  final String installedExecutablePath;
  final bool needsRepair;
  final bool isLoginWindowAgent;
  final bool isBackgroundAgent;

  bool get anyPlistInstalled => loginWindowInstalled || aquaAgentInstalled;

  factory MacSystemServiceStatus.fromMap(Map<Object?, Object?>? raw) {
    if (raw == null) return unsupported;
    return MacSystemServiceStatus(
      supported: raw['supported'] == true,
      installed: raw['installed'] == true,
      loginWindowInstalled: raw['loginWindowInstalled'] == true,
      aquaAgentInstalled: raw['aquaAgentInstalled'] == true,
      snapshotPresent: raw['snapshotPresent'] == true,
      bundlePath: (raw['bundlePath'] ?? '').toString(),
      executablePath: (raw['executablePath'] ?? '').toString(),
      bundleInApplications: raw['bundleInApplications'] == true,
      installedExecutablePath: (raw['installedExecutablePath'] ?? '').toString(),
      needsRepair: raw['needsRepair'] == true,
      isLoginWindowAgent: raw['isLoginWindowAgent'] == true,
      isBackgroundAgent: raw['isBackgroundAgent'] == true,
    );
  }
}

/// Result returned by native `installSystemService` / `uninstallSystemService`.
class MacSystemServiceActionResult {
  const MacSystemServiceActionResult({
    required this.ok,
    required this.code,
    this.message = '',
    this.status,
  });

  final bool ok;
  final String code;
  final String message;
  final MacSystemServiceStatus? status;

  bool get cancelled => code == 'cancelled';
  bool get notInApplications => code == 'not_in_applications';

  factory MacSystemServiceActionResult.fromMap(Map<Object?, Object?>? raw) {
    if (raw == null) {
      return const MacSystemServiceActionResult(
        ok: false,
        code: 'unsupported',
      );
    }
    final statusRaw = raw['status'];
    return MacSystemServiceActionResult(
      ok: raw['ok'] == true,
      code: (raw['code'] ?? (raw['ok'] == true ? 'ok' : 'failed')).toString(),
      message: (raw['message'] ?? '').toString(),
      status: statusRaw is Map<Object?, Object?>
          ? MacSystemServiceStatus.fromMap(statusRaw)
          : null,
    );
  }
}

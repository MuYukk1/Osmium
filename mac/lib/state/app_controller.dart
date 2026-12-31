import 'dart:async';

import 'package:osmium_network/account_vault.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_network/crash_reports.dart';

import '../core/strings.dart';
import '../core/constants/osmium_constants.dart';
import '../core/models/account_models.dart';
import '../core/models/boss_key.dart';
import '../core/models/device_identity.dart';
import '../core/models/osmium_settings.dart';
import '../core/models/remote_session_profile.dart';
import '../services/account/account_service.dart';
import '../services/engine/osmium_engine.dart';
import '../services/engine/platform_bridge.dart';
import '../services/network/wake_on_lan_service.dart';
import '../services/session/host_account_actions.dart';
import '../services/session/host_file_workspace.dart';
import '../services/session/host_session_controller.dart';
import '../services/session/workspace_mounts.dart';
import '../services/signaling/signaling_client.dart';
import '../services/storage/device_wallpaper_store.dart';
import '../services/storage/secure_storage_service.dart';
import '../services/storage/settings_repository.dart';
import '../services/storage/unattended_host_snapshot.dart';
import '../services/storage/window_background_store.dart';
import '../ui/theme/osmium_mac_theme.dart';

final unattendedLaunchModeProvider = Provider<UnattendedLaunchMode>(
  (ref) => UnattendedLaunchMode.normal,
);
final unattendedSnapshotStoreProvider = Provider<UnattendedHostSnapshotStore>(
  (ref) => UnattendedHostSnapshotStore(),
);
final secureStorageProvider = Provider<SecureStorageService>(
  (ref) => SecureStorageService(),
);
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(),
);
final deviceWallpaperStoreProvider = Provider<DeviceWallpaperStore>(
  (ref) => DeviceWallpaperStore(),
);
final windowBackgroundStoreProvider = Provider<WindowBackgroundStore>(
  (ref) => WindowBackgroundStore(),
);
final osmiumEngineProvider = Provider<OsmiumEngine>((ref) => OsmiumEngine());
final platformBridgeProvider = Provider<PlatformBridge>(
  (ref) => PlatformBridge(),
);

/// The sign-in saved on disk, read before the first frame in `main`.
final savedAccountSessionProvider = Provider<AccountSessionData?>(
  (ref) => null,
);

final accountServiceProvider = Provider<AccountService>((ref) {
  final svc = AccountService(
    ref.read(secureStorageProvider),
    savedSession: ref.read(savedAccountSessionProvider),
  );
  CrashReports.bind(svc);
  ref.onDispose(svc.dispose);
  return svc;
});

final signalingClientProvider = Provider<SignalingClient>((ref) {
  final client = SignalingClient();
  ref.onDispose(client.dispose);
  return client;
});

class AppController extends ChangeNotifier {
  AppController({
    required this.settingsRepo,
    required this.accountService,
    required this.signaling,
    DeviceWallpaperStore? wallpaperStore,
    WindowBackgroundStore? windowBackgroundStore,
    PlatformBridge? platformBridge,
    OsmiumEngine? engine,
    SecureStorageService? secureStorage,
    UnattendedHostSnapshotStore? unattendedSnapshotStore,
    this.unattendedMode = UnattendedLaunchMode.normal,
  }) : platformBridge = platformBridge ?? PlatformBridge(),
       secureStorage = secureStorage ?? SecureStorageService(),
       unattendedSnapshotStore =
           unattendedSnapshotStore ?? UnattendedHostSnapshotStore(),
       engine = engine ?? OsmiumEngine(),
       wallpaperStore = wallpaperStore ?? DeviceWallpaperStore(),
       windowBackgroundStore = windowBackgroundStore ?? WindowBackgroundStore(),
       _account = accountService.session,
       // A saved sign-in shows device placeholders until the list arrives.
       _refreshingDevices = accountService.isLoggedIn;

  final SettingsRepository settingsRepo;
  final AccountService accountService;
  final SignalingClient signaling;
  final DeviceWallpaperStore wallpaperStore;
  final WindowBackgroundStore windowBackgroundStore;
  final SecureStorageService secureStorage;
  final UnattendedHostSnapshotStore unattendedSnapshotStore;
  final UnattendedLaunchMode unattendedMode;
  final PlatformBridge platformBridge;
  final OsmiumEngine engine;

  WindowBackground? _windowBackground;
  bool _hasWindowBackgroundCopy = false;
  bool _windowBackgroundUnreadable = false;
  bool _importingWindowBackground = false;
  int _windowBackgroundVersion = 0;

  WindowBackground? get windowBackground => _windowBackground;
  bool get hasWindowBackgroundCopy => _hasWindowBackgroundCopy;
  bool get windowBackgroundUnreadable => _windowBackgroundUnreadable;
  bool get importingWindowBackground => _importingWindowBackground;
  int get windowBackgroundVersion => _windowBackgroundVersion;
  Color? get backgroundAccent => _windowBackground?.palette.accent;

  Color? get effectiveAccentSeed {
    if (_settings.useBackgroundAccent && backgroundAccent != null) {
      return backgroundAccent;
    }
    return OsmiumMacTheme.colorFromArgb(_settings.themeAccentArgb);
  }

  Future<void> _restoreWindowBackground() async {
    final startVersion = _windowBackgroundVersion;
    final hasCopy = await windowBackgroundStore.exists();
    if (!hasCopy) return;
    _hasWindowBackgroundCopy = true;
    try {
      final loaded = await windowBackgroundStore.load();
      if (_windowBackgroundVersion != startVersion) return;
      _windowBackground = loaded;
      _windowBackgroundUnreadable = false;
      _windowBackgroundVersion++;
    } catch (_) {
      if (_windowBackgroundVersion != startVersion) return;
      _windowBackground = null;
      _windowBackgroundUnreadable = true;
    }
    notifyListeners();
  }

  Future<void> importWindowBackgroundFromFile(String path) =>
      _importWindowBackground(() => windowBackgroundStore.importFromFile(path));

  Future<void> importWindowBackgroundFromUrl(String url) =>
      _importWindowBackground(
        () => windowBackgroundStore.importFromUrl(
          url,
          createClient: signaling.proxy.createClient,
        ),
      );

  Future<void> _importWindowBackground(
    Future<WindowBackground> Function() action,
  ) async {
    if (_importingWindowBackground) return;
    _importingWindowBackground = true;
    notifyListeners();
    try {
      final loaded = await action();
      _windowBackground = loaded;
      _hasWindowBackgroundCopy = true;
      _windowBackgroundUnreadable = false;
      _windowBackgroundVersion++;
    } finally {
      _importingWindowBackground = false;
      notifyListeners();
    }
  }

  Future<void> removeWindowBackground() async {
    if (_importingWindowBackground) return;
    await windowBackgroundStore.remove();
    _windowBackground = null;
    _hasWindowBackgroundCopy = false;
    _windowBackgroundUnreadable = false;
    _windowBackgroundVersion++;
    notifyListeners();
  }

  Future<void> setUseBackgroundAccent(bool enabled) =>
      updateSettings(_settings.copyWith(useBackgroundAccent: enabled));

  Future<void> setManualAccent(int? argb) => updateSettings(
    _settings.copyWith(
      themeAccentArgb: argb,
      clearThemeAccent: argb == null,
      useBackgroundAccent: _hasWindowBackgroundCopy ? false : null,
    ),
  );
  late final HostSessionController host = HostSessionController(
    signaling,
    engine,
    platformBridge,
    () => _settings,
    feedbackJournal: () => accountService.openFeedbackJournal(host: true),
    terminalAccount: () => accountService.isLoggedIn && accountService.session?.locked == false
        ? accountService.session?.userId : null,
    persistCode: (code) async {
      await secureStorage.saveTemporaryCode(code);
      if (!unattendedMode.isLoginWindow) {
        unawaited(syncUnattendedSnapshot());
      }
    },
    standaloneFileRoots: () => _accessibleStandaloneFileRoots,
  );

  late final _hostAccountActions = HostAccountActions(
    signaling,
    platformBridge,
    host,
    () => _settings,
    () => isProfileComplete && isLoggedIn ? _account?.userId : null,
    () => _identity.deviceId,
  );
  StreamSubscription<Map<String, dynamic>>? _hostCommands;

  int _powerProfileRevision = 0;

  Future<void> _publishAccountActions() async {
    final revision = ++_powerProfileRevision;
    if (!_settings.hostAllowRemotePower || !Platform.isMacOS) {
      signaling.setHostAccountActions(
        quickLaunch: _settings.hostAllowQuickLaunch,
        remotePower: _settings.hostAllowRemotePower,
      );
      return;
    }
    Map<Object?, Object?>? addresses;
    try {
      final preferences = await Process.run('/usr/bin/pmset', [
        '-g',
        'live',
      ]).timeout(const Duration(seconds: 2));
      if (preferences.exitCode == 0 &&
          WakeOnLanService.wakeForNetworkAccessEnabled(
            preferences.stdout as String,
          )) {
        addresses = await platformBridge.ethernetWakeAddresses();
      }
    } on Exception {
      // Keep restart and shutdown available if the wake profile cannot be read.
    }
    if (revision != _powerProfileRevision) return;
    final macs = (addresses?['macs'] as List?)?.whereType<String>() ?? const [];
    final broadcasts =
        (addresses?['broadcasts'] as List?)?.whereType<String>() ?? const [];
    signaling.setHostAccountActions(
      quickLaunch: _settings.hostAllowQuickLaunch,
      remotePower: _settings.hostAllowRemotePower,
      wolMacs: macs
          .where((mac) => WakeOnLanService.tryParseMacAddress(mac) != null)
          .toSet()
          .take(6)
          .toList(),
      wolBroadcasts: broadcasts
          .where((address) {
            final ip = InternetAddress.tryParse(address);
            return ip != null && WakeOnLanService.isPrivateOrBroadcastIpv4(ip);
          })
          .toSet()
          .take(8)
          .toList(),
    );
  }

  Future<void> _applyProxyPolicy() async {
    final policy = signaling.proxy;
    policy.bypass = _settings.bypassLocalProxy;
    if (policy.bypass) return;
    final origins = <Uri>{
      Uri.parse(accountService.apiBaseUrl),
      Uri.parse(_settings.signalingServerUrl),
    };
    final proxies = <String, String>{};
    for (final uri in origins) {
      final secure = uri.scheme == 'https';
      final scheme = secure ? 'https' : 'http';
      final port = uri.hasPort ? uri.port : (secure ? 443 : 80);
      final key = '$scheme://${uri.host}:$port';
      final proxy = await platformBridge.systemProxyForUrl('$key/');
      if (proxy != null) proxies[key] = proxy;
    }
    policy.systemProxy = proxies;
  }

  bool _initialized = false;
  bool get initialized => _initialized;

  DeviceIdentity _identity = const DeviceIdentity(
    deviceId: '000000000',
    deviceName: '—',
  );
  DeviceIdentity get identity => _identity;

  OsmiumSettings _settings = const OsmiumSettings();
  OsmiumSettings get settings => _settings;

  List<ConnectionHistoryEntry> _history = const [];
  Map<String, RemoteSessionProfile> _sessionProfiles = {};
  List<ConnectionHistoryEntry> get history => _history;

  AccountSessionData? _account;
  AccountSessionData? get account => _account;
  bool get isLoggedIn => accountService.isLoggedIn;
  bool get isProfileComplete => _account?.isProfileComplete ?? false;

  OAuthBindingsData? _oauthBindings;
  OAuthBindingsData? get oauthBindings => _oauthBindings;
  bool _oauthBindingsLoading = false;
  bool get oauthBindingsLoading => _oauthBindingsLoading;
  bool _oauthBindingsFailed = false;
  bool get oauthBindingsFailed => _oauthBindingsFailed;

  List<AccountDeviceDto> _accountDevices = const [];
  List<AccountDeviceDto> get accountDevices => _accountDevices;
  AccountDeviceDto? _localAccountDevice;
  AccountDeviceDto? get localAccountDevice => isLoggedIn ? _localAccountDevice : null;

  List<QuickLaunchAppDto> _quickLaunchApps = const [];
  List<QuickLaunchAppDto> get quickLaunchApps => _quickLaunchApps;

  int _accountGeneration = 0;

  DeviceListOwner? get _deviceListOwner {
    final userId = accountService.session?.userId;
    if (!isLoggedIn || userId == null || userId.isEmpty || userId != _account?.userId) {
      return null;
    }
    return (userId: userId, generation: _accountGeneration);
  }

  bool _refreshingQuickLaunch = false;
  bool get refreshingQuickLaunch => _refreshingQuickLaunch;

  Map<String, String> _deviceWallpapers = const {};
  String? wallpaperPathFor(String deviceId) =>
      _deviceWallpapers[DeviceIdentity.normalizeDeviceId(deviceId)];

  bool _refreshingDevices;
  bool get refreshingDevices => _refreshingDevices;
  bool _devicesFetchInFlight = false;
  bool _pendingDevicesRefresh = false;
  bool _appInForeground = true;
  int _activeTabIndex = 0;
  bool _rotatingWsAuth = false;
  DateTime _lastWsAuthRotateAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _ltokenRefreshTimer;
  Timer? _foregroundPresenceTimer;

  SignalingConnectionState _signalingState =
      SignalingConnectionState.disconnected;
  SignalingConnectionState get signalingState => _signalingState;

  StreamSubscription<SignalingConnectionState>? _sigStateSub;
  StreamSubscription<bool>? _sigAccountAuthSub;
  StreamSubscription<String>? _sigAccountRevokedSub;
  StreamSubscription<List<AccountDeviceDto>>? _sigDevicesSub;
  StreamSubscription<void>? _sigUnreachableSub;
  StreamSubscription<void>? _sigQuickLaunchSyncSub;
  StreamSubscription<(String, String?)>? _sigDeviceIdSub;
  StreamSubscription<AccountSessionData?>? _acctSub;

  // Startup-only alert: once signaling has registered, later drops just show
  // as an offline state, like the Windows client.
  bool _signalingEverConnected = false;
  bool _unreachableAlertArmed = true;
  final _serverUnreachableCtrl = StreamController<void>.broadcast();

  /// Fires when the server can't be reached on launch (three failed tries in
  /// a row, before any successful connect). Re-armed by [retrySignaling].
  Stream<void> get serverUnreachable => _serverUnreachableCtrl.stream;

  void retrySignaling() {
    _unreachableAlertArmed = true;
    signaling.retryNow();
  }

  List<String> _accessibleStandaloneFileRoots = const [];
  bool _linuxFileVolumes = false;
  bool _choosingStandaloneFileDirectory = false;
  int _standaloneFileDirectoryCheck = 0;

  bool get supportsStandaloneFileHost => engine.supportsStandaloneFileHost;
  List<String> get accessibleStandaloneFileRoots => _accessibleStandaloneFileRoots;
  bool get standaloneFileDirectoryAvailable => _accessibleStandaloneFileRoots.isNotEmpty;
  bool isStandaloneFileDirectoryAvailable(String path) =>
      _accessibleStandaloneFileRoots.contains(path);
  bool get choosingStandaloneFileDirectory => _choosingStandaloneFileDirectory;
  bool get standaloneFileTransferAvailable =>
      host.standaloneFileTransferAvailable;

  Future<void> _refreshStandaloneFileDirectory() async {
    final check = ++_standaloneFileDirectoryCheck;
    final roots = <String>{..._settings.standaloneFileTransferRoots};
    if (supportsStandaloneFileHost && _linuxFileVolumes) {
      roots.addAll((await linuxWorkspaceVolumes()).map((volume) => volume.path));
    }
    final available = supportsStandaloneFileHost
        ? [
            for (final path in roots)
              if (await canAccessStandaloneFileDirectory(path)) path,
          ]
        : const <String>[];
    if (check != _standaloneFileDirectoryCheck ||
        listEquals(_accessibleStandaloneFileRoots, available)) {
      return;
    }
    host.disconnectStandaloneFiles();
    _accessibleStandaloneFileRoots = List.unmodifiable(available);
    host.refreshHostAccess();
    notifyListeners();
  }

  Future<bool> chooseStandaloneFileDirectory(
    Future<String?> Function(String?) pick,
  ) async {
    if (_choosingStandaloneFileDirectory) return false;
    _choosingStandaloneFileDirectory = true;
    notifyListeners();
    try {
      final path = await pick(
        _accessibleStandaloneFileRoots.firstOrNull ??
            Platform.environment['HOME'],
      );
      if (path == null) return false;
      final root = await Directory(path).resolveSymbolicLinks();
      if (!await canAccessStandaloneFileDirectory(root)) {
        throw FileSystemException('The selected directory is unavailable');
      }
      final roots = _settings.standaloneFileTransferRoots;
      if (roots.contains(root)) {
        await _refreshStandaloneFileDirectory();
      } else {
        await _saveStandaloneFileRoots([...roots, root]);
      }
      return true;
    } finally {
      _choosingStandaloneFileDirectory = false;
      notifyListeners();
    }
  }

  Future<void> removeStandaloneFileDirectory(String path) =>
      _saveStandaloneFileRoots(
        _settings.standaloneFileTransferRoots.where((root) => root != path).toList(),
      );

  Future<void> _saveStandaloneFileRoots(List<String> roots) => updateSettings(
    _settings.copyWith(
      standaloneFileTransferRoot: roots.firstOrNull ?? '',
      standaloneFileTransferEnabled:
          Platform.isMacOS && roots.isEmpty ? false : null,
      standaloneFileTransferExtraRoots: roots.skip(1).toList(growable: false),
    ),
  );

  Future<void> _selectDefaultFileDirectory() async {
    if (!supportsStandaloneFileHost) {
      return;
    }
    final home = Platform.environment['HOME'];
    if (home == null || !home.startsWith('/')) return;
    try {
      final uid = await Process.run('id', ['-u']);
      if (uid.exitCode != 0 || (int.tryParse('${uid.stdout}'.trim()) ?? 0) <= 0) {
        return;
      }
      final path = await Directory(home).resolveSymbolicLinks();
      if (path == '/' ||
          path == '/root' ||
          path == '/private/var/root' ||
          !await canAccessStandaloneFileDirectory(path)) {
        return;
      }
      _linuxFileVolumes = Platform.isLinux;
      if (_settings.standaloneFileTransferEnabled &&
          _settings.standaloneFileTransferRoots.isEmpty) {
        _settings = _settings.copyWith(standaloneFileTransferRoot: path);
        await settingsRepo.saveSettings(_settings);
      }
    } on FileSystemException {
      // Keep the directory picker available if the default is inaccessible.
    } on ProcessException {
      // A missing user ID check cannot authorize a default directory.
    }
  }

  /// Builds a snapshot of the current host identity, settings, and credentials
  /// for the pre-login `LoginWindow` agent.
  UnattendedHostSnapshot buildUnattendedSnapshot({int? updatedAtMs}) =>
      UnattendedHostSnapshot(
        identity: _identity,
        settings: _settings,
        fixedAccessCode: host.fixedAccessCode,
        temporaryCode: host.code,
        accountSession: accountService.session,
        updatedAtMs: updatedAtMs ?? DateTime.now().millisecondsSinceEpoch,
      );

  /// Synchronizes the shared unattended snapshot when running interactively.
  ///
  /// When [createDirectory] is false (the default for passive background sync),
  /// this is a no-op until the system service directory has been created.
  Future<bool> syncUnattendedSnapshot({bool createDirectory = false}) async {
    if (unattendedMode.isLoginWindow || !_initialized) return false;
    return unattendedSnapshotStore.save(
      buildUnattendedSnapshot(),
      createDirectory: createDirectory,
    );
  }

  Future<MacSystemServiceStatus> systemServiceStatus() =>
      platformBridge.systemServiceStatus();

  Future<MacSystemServiceActionResult> installSystemService() async {
    final current = await platformBridge.systemServiceStatus();
    if (!current.supported) {
      return const MacSystemServiceActionResult(ok: false, code: 'unsupported');
    }
    if (!current.bundleInApplications) {
      return MacSystemServiceActionResult(
        ok: false,
        code: 'not_in_applications',
        status: current,
      );
    }
    final exe = current.executablePath.isNotEmpty
        ? current.executablePath
        : MacSystemServiceSpec.defaultExecutablePath;
    final snapshotJson = jsonEncode(buildUnattendedSnapshot().toJson());
    return platformBridge.installSystemService(
      loginWindowPlist: MacSystemServiceSpec.buildLoginWindowPlist(
        executablePath: exe,
      ),
      aquaAgentPlist: MacSystemServiceSpec.buildAquaAgentPlist(
        executablePath: exe,
      ),
      snapshotJson: snapshotJson,
    );
  }

  Future<MacSystemServiceActionResult> uninstallSystemService() =>
      platformBridge.uninstallSystemService();

  Future<void> _initializeLoginWindowAgent() async {
    final snapshot = await unattendedSnapshotStore.load();
    if (snapshot == null) {
      _initialized = true;
      notifyListeners();
      return;
    }

    _identity = snapshot.identity;
    _settings = snapshot.sanitizedForLoginWindow();
    final normalizedOverride = SignalingClient.normalizeServerOverride(
      _settings.signalingServerOverride,
    );
    if (normalizedOverride != _settings.signalingServerOverride) {
      _settings = _settings.copyWith(
        signalingServerOverride: normalizedOverride,
      );
    }
    accountService.setApiBaseUrl(
      SignalingClient.apiBaseUrlFromSignaling(_settings.signalingServerUrl),
    );
    host.fixedAccessCode = snapshot.fixedAccessCode;
    host.initializeTemporaryCode(snapshot.temporaryCode);
    await _applyProxyPolicy();
    accountService.useProxyPolicy(signaling.proxy);
    _account = await accountService.initialize();

    _sigStateSub = signaling.stateStream.listen((state) {
      _signalingState = state;
      if (state == SignalingConnectionState.connected) {
        _signalingEverConnected = true;
      }
      notifyListeners();
    });

    _sigAccountAuthSub = signaling.accountAuthStatusStream.listen((authed) {
      if (!authed && accountService.isLoggedIn && !_rotatingWsAuth) {
        final elapsed = DateTime.now()
            .difference(_lastWsAuthRotateAt)
            .inSeconds;
        if (elapsed >= 15) {
          unawaited(_ensureFreshLtokenForSignaling());
        }
      }
    });

    _sigAccountRevokedSub = signaling.accountRevokedStream.listen((userId) {
      if (accountService.session?.userId == userId) {
        unawaited(accountService.clearSession());
      }
    });

    _acctSub = accountService.sessionStream.listen((session) {
      final prevLtoken = _account?.ltoken;
      _account = session;
      final nextToken = accountService.currentLtoken;
      if (session == null ||
          nextToken != prevLtoken ||
          !signaling.isAccountAuthenticated) {
        signaling.updateAuthToken(nextToken);
      }
      notifyListeners();
    });

    _hostCommands = signaling.hostCommandStream.listen(
      _hostAccountActions.handle,
    );
    await _publishAccountActions();
    await host.refreshAuthorization();
    signaling.start(
      serverUrl: _settings.signalingServerUrl,
      deviceId: _identity.deviceId,
      deviceName: _identity.deviceName,
      deviceSecret: _identity.deviceSecret,
      ltoken: accountService.currentLtoken,
    );

    _ltokenRefreshTimer?.cancel();
    _ltokenRefreshTimer = Timer.periodic(const Duration(minutes: 6), (_) {
      if (!accountService.isLoggedIn) return;
      final sess = accountService.session;
      if (sess == null ||
          sess.isLtokenExpiringSoon ||
          !signaling.isAccountAuthenticated) {
        unawaited(_ensureFreshLtokenForSignaling());
      }
    });

    _initialized = true;
    notifyListeners();

    if (accountService.isLoggedIn) {
      unawaited(_ensureFreshLtokenForSignaling());
    }
  }

  Future<void> initialize() async {
    if (_initialized) return;
    if (unattendedMode.isLoginWindow) {
      await _initializeLoginWindowAgent();
      return;
    }

    final macName = (await platformBridge.getComputerName())?.trim();
    _identity = await settingsRepo.loadOrCreateIdentity(
      systemName: macName != null && macName.isNotEmpty
          ? macName
          : Platform.localHostname,
    );
    _settings = await settingsRepo.loadSettings();
    final normalizedOverride = SignalingClient.normalizeServerOverride(
      _settings.signalingServerOverride,
    );
    if (normalizedOverride != _settings.signalingServerOverride) {
      _settings = _settings.copyWith(
        signalingServerOverride: normalizedOverride,
      );
    }
    accountService.setApiBaseUrl(
      SignalingClient.apiBaseUrlFromSignaling(_settings.signalingServerUrl),
    );
    host.fixedAccessCode = await secureStorage.loadFixedAccessCode();
    host.initializeTemporaryCode(await secureStorage.loadTemporaryCode());
    await _applyProxyPolicy();
    accountService.useProxyPolicy(signaling.proxy);
    _history = await settingsRepo.loadHistory();
    _sessionProfiles = await settingsRepo.loadSessionProfiles();
    _deviceWallpapers = Map.unmodifiable(await wallpaperStore.loadAll());
    unawaited(_restoreWindowBackground());
    _account = await accountService.initialize();

    _sigStateSub = signaling.stateStream.listen((state) {
      _signalingState = state;
      if (state == SignalingConnectionState.connected) {
        _signalingEverConnected = true;
        if (accountService.isLoggedIn) {
          unawaited(refreshAccountDevices(silent: true));
        }
      }
      notifyListeners();
    });

    _sigAccountAuthSub = signaling.accountAuthStatusStream.listen((authed) {
      if (!authed && accountService.isLoggedIn && !_rotatingWsAuth) {
        final elapsed = DateTime.now()
            .difference(_lastWsAuthRotateAt)
            .inSeconds;
        if (elapsed >= 15) {
          unawaited(_ensureFreshLtokenForSignaling());
        }
      } else if (authed && accountService.isLoggedIn) {
        unawaited(refreshAccountDevices(silent: true));
      }
    });

    _sigAccountRevokedSub = signaling.accountRevokedStream.listen((userId) {
      if (accountService.session?.userId == userId) {
        unawaited(accountService.clearSession());
      }
    });

    _sigUnreachableSub = signaling.unreachableStream.listen((_) {
      if (_signalingEverConnected || !_unreachableAlertArmed) return;
      _unreachableAlertArmed = false;
      _serverUnreachableCtrl.add(null);
    });

    signaling.deviceListOwner = () => _deviceListOwner;
    _sigDevicesSub = signaling.accountDevicesStream.listen((devices) {
      _applyAccountDevices(devices);
      notifyListeners();
    });

    _sigQuickLaunchSyncSub = signaling.quickLaunchSyncStream.listen((_) {
      if (accountService.isLoggedIn) {
        unawaited(refreshQuickLaunchApps());
      }
    });

    _sigDeviceIdSub = signaling.deviceIdReassignedStream.listen((evt) {
      final (newId, newSecret) = evt;
      unawaited(_adoptAssignedDeviceIdentity(newId, newSecret));
    });

    _acctSub = accountService.sessionStream.listen((session) {
      final prevUserId = _account?.userId;
      final prevLtoken = _account?.ltoken;
      _account = session;
      if (prevUserId != session?.userId) {
        host.terminals.clear();
        host.disconnectAllExtendedDisplays();
        host.disconnectStandaloneFiles();
        _resetAccountLists();
      }
      if (session != null && session.assignedDeviceId != null) {
        final normAssigned = DeviceIdentity.normalizeDeviceId(
          session.assignedDeviceId!,
        );
        if (normAssigned.length >= 6 &&
            normAssigned.length <= 12 &&
            normAssigned != _identity.deviceId) {
          unawaited(_adoptAssignedDeviceIdentity(normAssigned, null));
        }
      }
      final nextToken = accountService.currentLtoken;
      if (session == null ||
          nextToken != prevLtoken ||
          !signaling.isAccountAuthenticated) {
        signaling.updateAuthToken(nextToken);
      }
      if (session != null) {
        if (prevUserId != session.userId) {
          refreshAccountDevices();
          unawaited(refreshQuickLaunchApps());
          unawaited(refreshOAuthBindings());
        } else if (_oauthBindings == null) {
          unawaited(refreshOAuthBindings());
        }
      }
      unawaited(syncUnattendedSnapshot());
      notifyListeners();
    });

    _hostCommands = signaling.hostCommandStream.listen(
      _hostAccountActions.handle,
    );
    await _publishAccountActions();
    await _selectDefaultFileDirectory();
    await _refreshStandaloneFileDirectory();
    await host.refreshAuthorization();
    signaling.start(
      serverUrl: _settings.signalingServerUrl,
      deviceId: _identity.deviceId,
      deviceName: _identity.deviceName,
      deviceSecret: _identity.deviceSecret,
      ltoken: accountService.currentLtoken,
    );

    _ltokenRefreshTimer?.cancel();
    _ltokenRefreshTimer = Timer.periodic(const Duration(minutes: 6), (_) {
      if (!accountService.isLoggedIn) return;
      final sess = accountService.session;
      if (sess == null ||
          sess.isLtokenExpiringSoon ||
          !signaling.isAccountAuthenticated) {
        unawaited(_ensureFreshLtokenForSignaling());
      }
    });

    _foregroundPresenceTimer?.cancel();
    _foregroundPresenceTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (!_appInForeground || !accountService.isLoggedIn) return;
      signaling.ensureAlive();
      if (_activeTabIndex == 0) {
        unawaited(refreshAccountDevices(silent: true));
      }
    });

    _initialized = true;
    unawaited(syncUnattendedSnapshot());
    if (Platform.isMacOS) {
      unawaited(
        platformBridge.setBossKey(
          _settings.bossKey.modifiers,
          _settings.bossKey.keyCode,
        ),
      );
    }
    notifyListeners();

    if (accountService.isLoggedIn) {
      unawaited(_restoreAccount());
    } else if (_refreshingDevices) {
      _refreshingDevices = false;
      notifyListeners();
    }
  }

  Future<void> _ensureFreshLtokenForSignaling() async {
    if (_rotatingWsAuth || !accountService.isLoggedIn) return;
    _rotatingWsAuth = true;
    _lastWsAuthRotateAt = DateTime.now();
    try {
      final res = await accountService.rotateLtoken();
      if (res.ok && accountService.currentLtoken.isNotEmpty) {
        final assigned = res.data?.assignedDeviceId;
        if (assigned != null && assigned.isNotEmpty) {
          final normAssigned = DeviceIdentity.normalizeDeviceId(assigned);
          if (normAssigned.length >= 6 &&
              normAssigned.length <= 12 &&
              normAssigned != _identity.deviceId) {
            await _adoptAssignedDeviceIdentity(normAssigned, null);
          }
        }
        signaling.updateAuthToken(accountService.currentLtoken);
        unawaited(refreshAccountDevices(silent: true));
      }
    } finally {
      _rotatingWsAuth = false;
    }
  }

  Future<String?> refreshLtokenForRemoteConnect() async {
    if (!accountService.isLoggedIn) return null;
    _lastWsAuthRotateAt = DateTime.now();
    final res = await accountService.rotateLtoken();
    if (!res.ok || accountService.currentLtoken.isEmpty) {
      return null;
    }
    final assigned = res.data?.assignedDeviceId;
    if (assigned != null && assigned.isNotEmpty) {
      final normAssigned = DeviceIdentity.normalizeDeviceId(assigned);
      if (normAssigned.length >= 6 &&
          normAssigned.length <= 12 &&
          normAssigned != _identity.deviceId) {
        await _adoptAssignedDeviceIdentity(normAssigned, null);
      }
    }
    final token = accountService.currentLtoken;
    signaling.updateAuthToken(token);
    if (signaling.state == SignalingConnectionState.connected &&
        !signaling.isAccountAuthenticated) {
      try {
        await signaling.accountAuthStatusStream
            .firstWhere((ok) => ok)
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    return token;
  }

  void setAppLifecycleState(bool inForeground) {
    _appInForeground = inForeground;
  }

  void setActiveTab(int index) {
    _activeTabIndex = index;
    if (index == 0 && accountService.isLoggedIn) {
      signaling.ensureAlive();
      unawaited(refreshAccountDevices(silent: true));
    }
  }

  Future<void> onAppResumed() async {
    _appInForeground = true;
    if (!_initialized) return;
    unawaited(host.refreshAuthorization());
    unawaited(_refreshStandaloneFileDirectory());
    signaling.ensureAlive(forceProbe: true);
    unawaited(_publishAccountActions());
    if (!accountService.isLoggedIn) return;
    final sess = accountService.session;
    if (sess == null ||
        sess.isLtokenExpiringSoon ||
        !signaling.isAccountAuthenticated) {
      await _ensureFreshLtokenForSignaling();
    } else {
      await refreshAccountDevices(silent: true);
    }
  }

  /// Signed in from the saved session: rotate the ltoken, then refresh the
  /// profile and device list, keeping the placeholders up the whole time.
  Future<void> _restoreAccount() async {
    _refreshingDevices = true;
    notifyListeners();
    try {
      await accountService.rotateLtoken();
    } finally {
      _refreshingDevices = false;
    }
    if (accountService.isLoggedIn) {
      await Future.wait([
        refreshAccountProfile(),
        refreshAccountDevices(),
        refreshQuickLaunchApps(),
        refreshOAuthBindings(),
      ]);
    } else {
      notifyListeners();
    }
  }

  Future<AccountApiResult<AccountSessionData>> refreshAccountProfile() async {
    if (!accountService.isLoggedIn) {
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    final res = await accountService.fetchAccountStatus();
    if (res.ok && res.data != null) {
      _account = res.data;
      notifyListeners();
    }
    unawaited(refreshOAuthBindings());
    return res;
  }

  Future<AccountApiResult<OAuthBindingsData>> refreshOAuthBindings() async {
    if (!accountService.isLoggedIn) {
      _oauthBindings = null;
      _oauthBindingsLoading = false;
      _oauthBindingsFailed = false;
      return AccountApiResult(
        ok: false,
        httpStatusCode: 401,
        message: appStrings.notSignedInLabel,
      );
    }
    final generation = _accountGeneration;
    _oauthBindingsLoading = true;
    _oauthBindingsFailed = false;
    notifyListeners();
    try {
      final res = await accountService.fetchOAuthBindings();
      if (generation != _accountGeneration) return res;
      if (res.ok && res.data != null) {
        _oauthBindings = res.data;
        _oauthBindingsFailed = false;
      } else if (_oauthBindings == null) {
        _oauthBindingsFailed = true;
      }
      return res;
    } finally {
      if (generation == _accountGeneration) {
        _oauthBindingsLoading = false;
        notifyListeners();
      }
    }
  }

  Future<AccountApiResult<OAuthStartData>> startOAuthBind(String provider) {
    return accountService.startOAuthBind(provider: provider);
  }

  Future<AccountApiResult<Map<String, dynamic>>> unbindOAuthProvider(
    String provider,
  ) async {
    final res = await accountService.unbindOAuthProvider(provider: provider);
    if (res.ok) {
      await refreshOAuthBindings();
    }
    return res;
  }

  Future<AccountApiResult<AccountSessionData>> updateAccountProfile({
    String? username,
    String? avatarData,
    bool clearAvatar = false,
  }) async {
    final res = await accountService.updateProfile(
      username: username,
      avatarData: avatarData,
      clearAvatar: clearAvatar,
    );
    if (res.ok && res.data != null) {
      _account = res.data;
      notifyListeners();
    }
    return res;
  }

  Future<AccountApiResult<Map<String, dynamic>>> startChangeEmailSendCode({
    String? password,
    String? currentEmail,
    required String newEmail,
  }) {
    return accountService.startChangeEmailSendCode(
      password: password,
      currentEmail: currentEmail,
      newEmail: newEmail,
    );
  }

  Future<AccountApiResult<AccountSessionData>> confirmChangeEmail({
    String? password,
    required String newEmail,
    required String code,
  }) async {
    final res = await accountService.confirmChangeEmail(
      password: password,
      newEmail: newEmail,
      code: code,
    );
    if (res.ok && res.data != null) {
      _account = res.data;
      notifyListeners();
    }
    return res;
  }

  Future<AccountApiResult<Map<String, dynamic>>>
  startBindRecoveryEmailSendCode({
    required String password,
    required String currentEmail,
    required String recoveryEmail,
  }) {
    return accountService.startBindRecoveryEmailSendCode(
      password: password,
      currentEmail: currentEmail,
      recoveryEmail: recoveryEmail,
    );
  }

  Future<AccountApiResult<AccountSessionData>> confirmBindRecoveryEmail({
    required String password,
    required String recoveryEmail,
    required String code,
  }) async {
    final res = await accountService.confirmBindRecoveryEmail(
      password: password,
      recoveryEmail: recoveryEmail,
      code: code,
    );
    if (res.ok && res.data != null) {
      _account = res.data;
      notifyListeners();
    }
    return res;
  }

  Future<AccountApiResult<Map<String, dynamic>>>
  startRemoveRecoveryEmailSendCode({
    required String password,
    required String confirmEmail,
  }) {
    return accountService.startRemoveRecoveryEmailSendCode(
      password: password,
      confirmEmail: confirmEmail,
    );
  }

  Future<AccountApiResult<AccountSessionData>> confirmRemoveRecoveryEmail({
    required String password,
    required String code,
  }) async {
    final res = await accountService.confirmRemoveRecoveryEmail(
      password: password,
      code: code,
    );
    if (res.ok && res.data != null) {
      _account = res.data;
      notifyListeners();
    }
    return res;
  }

  Future<AccountApiResult<Map<String, dynamic>>> startSetPasswordSendCode({
    required String confirmEmail,
  }) {
    return accountService.startSetPasswordSendCode(confirmEmail: confirmEmail);
  }

  Future<AccountApiResult<AccountSessionData>> confirmSetPassword({
    required String code,
    required String newPassword,
  }) async {
    final res = await accountService.confirmSetPassword(
      code: code,
      newPassword: newPassword,
    );
    if (res.ok && res.data != null) {
      _account = res.data;
      notifyListeners();
      unawaited(refreshAccountDevices());
    }
    return res;
  }

  /// Per-host session choices; created on first use and saved by [saveSessionProfile].
  String _profileKey(String deviceId) =>
      deviceId.startsWith('lan:') ? deviceId : DeviceIdentity.normalizeDeviceId(deviceId);

  RemoteSessionProfile sessionProfileFor(String deviceId) =>
      _sessionProfiles[_profileKey(deviceId)] ??
      RemoteSessionProfile();

  Future<void> saveSessionProfile(
    String deviceId,
    RemoteSessionProfile profile,
  ) async {
    final id = _profileKey(deviceId);
    if (id.isEmpty) return;
    _sessionProfiles[id] = profile;
    await settingsRepo.saveSessionProfiles(_sessionProfiles);
  }

  /// Saves only the settings a session changed, so one host's choices
  /// don't overwrite every other default.
  Future<void> updateSettingsFromSession(Map<String, dynamic> changed) =>
      updateSettings(
        OsmiumSettings.fromJson({..._settings.toJson(), ...changed}),
      );

  Future<void> setSessionClipboardAllowed(bool allowed) async {
    if (_settings.allowSessionClipboard == allowed || (allowed && host.controllerRequest != null)) return;
    await _applyUserSettings(_settings.copyWith(allowSessionClipboard: allowed));
  }

  Future<void> updateSettings(OsmiumSettings next) {
    final locked = host.controllerRequest != null;
    return _applyUserSettings(next.copyWith(
      allowSessionClipboard: _settings.allowSessionClipboard,
      hostAllowClipboard: locked ? _settings.hostAllowClipboard : next.hostAllowClipboard,
      hostAllowFileTransfer: locked ? _settings.hostAllowFileTransfer : next.hostAllowFileTransfer,
    ));
  }

  Future<void> _applyUserSettings(OsmiumSettings next) async {
    if (next.allowCaptureSettingsWhileControlled != _settings.allowCaptureSettingsWhileControlled &&
        (host.streaming || host.controllerName != null)) {
      next = next.copyWith(
        allowCaptureSettingsWhileControlled: _settings.allowCaptureSettingsWhileControlled,
      );
    }
    final normalizedOverride = SignalingClient.normalizeServerOverride(
      next.signalingServerOverride,
    );
    final hostInputChanged =
        _settings.hostAllowInputControl != next.hostAllowInputControl;
    if (hostInputChanged && !next.hostAllowInputControl &&
        next.allowRemoteControl && host.inputEnabled) {
      next = next.copyWith(hostViewOnlyApproved: true);
    }
    final effective = normalizedOverride == next.signalingServerOverride
        ? next
        : next.copyWith(signalingServerOverride: normalizedOverride);
    final serverChanged =
        effective.signalingServerUrl != _settings.signalingServerUrl;
    if (serverChanged && accountService.session != null) {
      final detached = await accountService.accounts.change(
        deviceId: _identity.deviceId,
        allowed: () => true,
      );
      if (detached != AccountChange.done) return;
      signaling.updateAuthToken('');
    }
    if (serverChanged ||
        _settings.enableEncryption != effective.enableEncryption ||
        _settings.hostAllowPrivacyScreen != effective.hostAllowPrivacyScreen ||
        _settings.hostCaptureAudio != effective.hostCaptureAudio ||
        _settings.hostCaptureCursor != effective.hostCaptureCursor) {
      host.disconnect();
    }
    final proxyChanged =
        _settings.bypassLocalProxy != effective.bypassLocalProxy;
    final accountActionsChanged =
        _settings.hostAllowQuickLaunch != effective.hostAllowQuickLaunch ||
        _settings.hostAllowRemotePower != effective.hostAllowRemotePower;
    final standaloneRootChanged = !listEquals(
      _settings.standaloneFileTransferRoots,
      effective.standaloneFileTransferRoots,
    );
    final standaloneEnabledChanged =
        _settings.standaloneFileTransferEnabled !=
            effective.standaloneFileTransferEnabled ||
        _settings.standaloneFileTransferExplicit !=
            effective.standaloneFileTransferExplicit;
    final clipboardPolicyChanged =
        _settings.allowHostClipboard != effective.allowHostClipboard ||
        _settings.allowHostClipboardFiles != effective.allowHostClipboardFiles;
    _settings = effective;
    if (clipboardPolicyChanged) host.refreshClipboardPolicy();
    if (hostInputChanged && !effective.hostAllowInputControl) {
      host.terminals.clear();
      host.revokeInput();
    }
    if (standaloneRootChanged) {
      _standaloneFileDirectoryCheck++;
      _accessibleStandaloneFileRoots = const [];
    }
    if (serverChanged) host.disconnectStandaloneFiles();
    if (standaloneRootChanged || standaloneEnabledChanged) {
      host.refreshHostAccess();
    }
    if (hostInputChanged) unawaited(host.refreshAuthorization());
    if (serverChanged) {
      _resetAccountLists();
      accountService.setApiBaseUrl(
        SignalingClient.apiBaseUrlFromSignaling(effective.signalingServerUrl),
      );
      _signalingEverConnected = false;
      _unreachableAlertArmed = true;
    }
    if (accountActionsChanged) unawaited(_publishAccountActions());
    if (proxyChanged || serverChanged) await _applyProxyPolicy();
    if (serverChanged) {
      signaling.updateServerUrl(effective.signalingServerUrl);
    }
    notifyListeners();
    await settingsRepo.saveSettings(effective);
    unawaited(syncUnattendedSnapshot());
    if (standaloneRootChanged || standaloneEnabledChanged) {
      await _refreshStandaloneFileDirectory();
    }
  }

  /// Registers and persists the global BossKey shortcut.
  /// Returns `false` if the shortcut is invalid or could not be registered with the OS.
  Future<bool> setBossKey(BossKeyShortcut shortcut) async {
    if (!shortcut.isValid) return false;
    if (Platform.isMacOS) {
      final ok = await platformBridge.setBossKey(
        shortcut.modifiers,
        shortcut.keyCode,
      );
      if (!ok) return false;
    }
    await updateSettings(
      _settings.copyWith(
        bossKeyModifiers: shortcut.modifiers,
        bossKeyKeyCode: shortcut.keyCode,
      ),
    );
    return true;
  }

  Future<void> setAllowRemoteControl(bool allow, {bool viewOnly = false}) async {
    if (host.changing || host.streaming) return;
    final onlyView = allow && (viewOnly || host.needsViewConsent);
    await Future.wait([
      updateSettings(_settings.copyWith(
        allowRemoteControl: allow,
        hostAllowInputControl: onlyView ? false : null,
        hostViewOnlyApproved: allow,
      )),
      host.setEnabled(allow),
    ]);
  }

  String get fixedAccessCode => host.fixedAccessCode;

  Future<void> setFixedAccessCode(String code) async {
    final trimmed = code.trim();
    if (trimmed == host.fixedAccessCode) return;
    host.fixedAccessCode = trimmed;
    if (trimmed.isEmpty && _settings.useFixedAccessCode) {
      await updateSettings(_settings.copyWith(useFixedAccessCode: false));
    } else {
      notifyListeners();
    }
    await secureStorage.saveFixedAccessCode(trimmed);
    unawaited(syncUnattendedSnapshot());
  }

  /// Windows `IsSameAccountController` for the session this Mac is hosting.
  bool isSameAccountController(IncomingConnectEvent request) {
    final uid = _account?.userId ?? '';
    return request.sameAccountVerified ||
        (accountService.isLoggedIn &&
            uid.isNotEmpty &&
            (request.controllerUserId ?? '').toLowerCase() ==
                uid.toLowerCase());
  }

  /// Blocks the account controlling this Mac and ends the session.
  void blacklistHostController() {
    final request = host.controllerRequest;
    if (request == null || isSameAccountController(request)) return;
    signaling.sendBlacklistUser(_identity.deviceId);
    host.disconnect();
  }

  Future<void> renameSelf(String nextName) async {
    final trimmed = nextName.trim();
    if (trimmed.isEmpty) return;
    _identity = _identity.copyWith(deviceName: trimmed);
    await settingsRepo.saveDeviceName(trimmed);
    signaling.updateDeviceName(trimmed);
    unawaited(syncUnattendedSnapshot());
    notifyListeners();
    if (accountService.isLoggedIn && _identity.deviceId.isNotEmpty) {
      unawaited(accountService.renameDevice(_identity.deviceId, trimmed));
    }
  }

  void _applyAccountDevices(List<AccountDeviceDto> devices) {
    _localAccountDevice = null;
    final peers = <AccountDeviceDto>[];
    for (final device in devices) {
      if (device.deviceId == _identity.deviceId) {
        _localAccountDevice = device;
      } else {
        peers.add(device);
      }
    }
    _accountDevices = peers;
  }

  bool get canChangeAccount =>
      !unattendedMode.isLoginWindow && !host.streaming &&
      host.controllerRequest == null && host.activeExtendedDisplays.isEmpty;

  Future<AccountChange> changeAccount({String? userId, bool Function()? allowed}) {
    final deviceId = _identity.deviceId;
    return accountService.accounts.change(
      userId: userId,
      deviceId: deviceId,
      allowed: () => deviceId == _identity.deviceId &&
          canChangeAccount &&
          (allowed?.call() ?? true),
    );
  }

  void _resetAccountLists() {
    _hostAccountActions.cancelLaunch();
    _accountGeneration++;
    _refreshingQuickLaunch = false;
    _applyAccountDevices(const []);
    _quickLaunchApps = const [];
    _oauthBindings = null;
    _oauthBindingsLoading = false;
    _oauthBindingsFailed = false;
  }

  Future<void> refreshAccountDevices({bool silent = false}) async {
    final owner = _deviceListOwner;
    if (owner == null) return;
    if (_devicesFetchInFlight) {
      _pendingDevicesRefresh = true;
      return;
    }
    _devicesFetchInFlight = true;
    final showLoader = !silent || _accountDevices.isEmpty;
    if (showLoader && !_refreshingDevices) {
      _refreshingDevices = true;
      notifyListeners();
    }
    try {
      final res = await accountService.fetchDevices();
      if (owner == _deviceListOwner && res.ok && res.data != null) {
        _applyAccountDevices(res.data!);
      }
    } finally {
      _devicesFetchInFlight = false;
      _refreshingDevices = false;
      notifyListeners();
      if (_pendingDevicesRefresh) {
        _pendingDevicesRefresh = false;
        unawaited(refreshAccountDevices(silent: true));
      }
    }
  }

  Future<void> refreshQuickLaunchApps() async {
    if (!accountService.isLoggedIn || _refreshingQuickLaunch) return;
    final generation = _accountGeneration;
    _refreshingQuickLaunch = true;
    notifyListeners();
    try {
      final res = await accountService.fetchQuickLaunchApps();
      if (generation == _accountGeneration && res.ok && res.data != null) {
        _quickLaunchApps = res.data!;
      }
    } finally {
      if (generation == _accountGeneration) {
        _refreshingQuickLaunch = false;
        notifyListeners();
      }
    }
  }

  AccountDeviceDto? findAccountDevice(String deviceId) {
    final norm = DeviceIdentity.normalizeDeviceId(deviceId);
    for (final d in _accountDevices) {
      if (DeviceIdentity.normalizeDeviceId(d.deviceId) == norm) return d;
    }
    return null;
  }

  String _formatQuickLaunchError(int code, String reason) {
    switch (reason.toUpperCase()) {
      case 'STEAM_MISSING':
        return appStrings.steamMissing;
      case 'STEAM_GAME_MISSING':
        return appStrings.steamGameMissing;
      case 'STEAM_DISABLED':
        return appStrings.steamDisabled;
      case 'STEAM_UNSUPPORTED':
        return appStrings.steamNotSupported;
      case 'STEAM_DEVICE_OFFLINE':
        return appStrings.steamOfflineHost;
      case 'STEAM_BUSY':
        return appStrings.steamBusy;
      case 'STEAM_CLIENT_INVALID':
        return appStrings.steamInvalidClient;
      case 'STEAM_RESTART_REQUIRED':
        return appStrings.steamRestart;
      case 'STEAM_OFFLINE_UNAVAILABLE':
        return appStrings.steamOfflineUnavailable;
      case 'STEAM_MODE_REQUIRED':
        return appStrings.steamChoose;
      case 'DIRECTORY_NOT_FOUND':
      case 'PATH_NOT_FOUND':
        return appStrings.remoteDirectoryMissing;
      case 'BINARY_NOT_FOUND':
      case 'NO_EXECUTABLE_IN_DIR':
      case 'NOT_VALID_EXE':
      case 'INVALID_EXECUTABLE':
        return appStrings.launchTargetNotFound;
      case 'PROCESS_EXITED_EARLY':
        return appStrings.launchExitedEarly;
      case 'FOREGROUND_TIMEOUT':
      case 'LAUNCH_TIMEOUT':
        return appStrings.launchWindowTimeout;
      case 'HOST_BUSY':
        return appStrings.targetSessionBusy;
      case 'ACCESS_DENIED':
        return appStrings.accessDeniedWhileReadingTheTargetFolder;
    }
    switch (code) {
      case OsmiumErrorCode.deviceOffline:
        return appStrings.targetComputerIsCurrentlyOffline;
      case OsmiumErrorCode.forbidden:
        return appStrings.targetComputerDoesNotBelongToYourAccount;
      case OsmiumErrorCode.quickLaunchDisabled:
        return appStrings.quickLaunchIsDisabledOnTheTargetComputer;
      case OsmiumErrorCode.remoteDisabled:
        return appStrings.remoteControlDisabled;
      case OsmiumErrorCode.quickLaunchNotFound:
        return appStrings.launchTargetNotFound;
      case OsmiumErrorCode.selfConnect:
        return appStrings.youCanTStartARemoteSessionOnThisDevice;
      case OsmiumErrorCode.reverseSession:
        return reverseSessionMessage;
      case OsmiumErrorCode.accountLocked:
        return appStrings.theAccountIsLockedUnlockItFirst;
      case OsmiumErrorCode.accountAuthRequired:
        return appStrings.quickLaunchSignIn;
      case OsmiumErrorCode.rateLimited:
        return appStrings.tooManyAttemptsTryAgainLater;
    }
    return appStrings.quickLaunchFailed;
  }

  Future<({bool ok, String message, String deviceName, bool cancelled})>
  launchQuickApp(
    QuickLaunchAppDto app, {
    required void Function(String stage) onStage,
    required ValueNotifier<bool> cancelled,
  }) async {
    if (cancelled.value) {
      return (ok: false, message: '', deviceName: app.deviceName, cancelled: true);
    }
    if (!accountService.isLoggedIn) {
      return (
        ok: false,
        message: appStrings.quickLaunchSignIn,
        deviceName: app.deviceName,
        cancelled: false,
      );
    }
    if (_signalingState != SignalingConnectionState.connected) {
      return (
        ok: false,
        message: appStrings.notConnectedToSignalingYetTryAgainShortly,
        deviceName: app.deviceName,
        cancelled: false,
      );
    }

    final targetId = DeviceIdentity.normalizeDeviceId(app.deviceId);
    final peer = findAccountDevice(targetId);
    final displayName = peer?.displayName ?? app.deviceName;
    final cooldown = signaling.remainingConnectCooldownMs;
    if (cooldown > 0) {
      return (
        ok: false,
        message: appStrings.waitSeconds((cooldown / 1000).ceil()),
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (host.isControlledByDevice(targetId)) {
      return (
        ok: false,
        message: reverseSessionMessage,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (peer == null) {
      return (
        ok: false,
        message: appStrings.targetComputerDoesNotBelongToYourAccount,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (!peer.isOnline) {
      return (
        ok: false,
        message: appStrings.targetComputerIsCurrentlyOffline,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (!peer.allowQuickLaunch) {
      return (
        ok: false,
        message: appStrings.quickLaunchIsDisabledOnTheTargetComputer,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (!peer.allowRemote) {
      return (
        ok: false,
        message: appStrings.remoteControlDisabled,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (peer.isBeingControlled) {
      return (
        ok: false,
        message: appStrings.targetSessionBusy,
        deviceName: displayName,
        cancelled: false,
      );
    }

    onStage(appStrings.launchVerifying);

    final reqId = 'ql_${DeviceIdentity.generateDeviceSecret()}';
    final completer = Completer<QuickLaunchStartResponseEvent?>();
    late final StreamSubscription<QuickLaunchStartResponseEvent> sub;
    sub = signaling.quickLaunchStartResponseStream.listen((evt) {
      if (evt.requestId != reqId || completer.isCompleted) return;
      if ((evt.ok || evt.hostDeviceId.isNotEmpty) &&
          DeviceIdentity.normalizeDeviceId(evt.hostDeviceId) != targetId) {
        return;
      }
      if (evt.status.toLowerCase() == 'launching') {
        onStage(appStrings.launchWaitingForWindow);
        return;
      }
      completer.complete(evt);
    });

    var ready = false;
    void onCancelChanged() {
      if (cancelled.value) {
        cancelled.removeListener(onCancelChanged);
        signaling.sendQuickLaunchCancel(
          requestId: reqId,
          targetDeviceId: targetId,
        );
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      }
    }

    cancelled.addListener(onCancelChanged);
    final timer = Timer(const Duration(seconds: 42), () {
      if (!completer.isCompleted) {
        signaling.sendQuickLaunchCancel(
          requestId: reqId,
          targetDeviceId: targetId,
        );
        completer.complete(
          const QuickLaunchStartResponseEvent(
            requestId: '',
            hostDeviceId: '',
            status: 'failed',
            ok: false,
            code: 0,
            reason: 'LAUNCH_TIMEOUT',
          ),
        );
      }
    });

    try {
      final sent = signaling.sendQuickLaunchStart(
        requestId: reqId,
        targetDeviceId: targetId,
        appId: app.id,
        exePath: app.exePath,
        appName: app.name,
        steamMode: app.steamMode,
        steamAction: app.steamAction,
      );
      if (!sent) {
        return (
          ok: false,
          message: appStrings.signalingIsnTAvailableTryAgainShortly,
          deviceName: displayName,
          cancelled: false,
        );
      }

      final evt = await completer.future;
      if (cancelled.value || evt == null) {
        return (
          ok: false,
          message: '',
          deviceName: displayName,
          cancelled: true,
        );
      }
      if (evt.ok && evt.status.toLowerCase() == 'ready') {
        ready = true;
        onStage(appStrings.appReadyForRemoteControl);
        return (
          ok: true,
          message: '',
          deviceName: displayName,
          cancelled: false,
        );
      }
      return (
        ok: false,
        message: _formatQuickLaunchError(evt.code, evt.reason),
        deviceName: displayName,
        cancelled: false,
      );
    } finally {
      timer.cancel();
      if (!ready) cancelled.removeListener(onCancelChanged);
      await sub.cancel();
    }
  }

  Future<bool> updateDeviceAnnotations(
    String deviceId,
    String note,
    String? tagColor,
  ) async {
    final userId = account?.userId;
    if (userId == null || !isLoggedIn || account?.locked == true) return false;
    final result = await accountService.updateDeviceAnnotations(deviceId, note, tagColor);
    if (result.ok && account?.userId == userId) {
      await refreshAccountDevices(silent: true);
    }
    return result.ok;
  }

  Future<bool> renameRemoteDevice(String deviceId, String customName) async {
    final owner = _deviceListOwner;
    if (owner == null) return false;
    final res = await accountService.renameDevice(deviceId, customName);
    if (owner != _deviceListOwner) return false;
    if (res.ok) {
      if (res.data != null) {
        _applyAccountDevices(res.data!);
        notifyListeners();
      } else {
        await refreshAccountDevices();
      }
    }
    return res.ok;
  }

  Future<bool> removeRemoteDevice(String deviceId) async {
    final owner = _deviceListOwner;
    if (owner == null) return false;
    final normalized = DeviceIdentity.normalizeDeviceId(deviceId);
    final stoken = accountService.session?.stoken;
    final res = await accountService.removeDevice(deviceId);
    if (owner != _deviceListOwner) {
      // Removing this device can revoke its login before the HTTP reply arrives.
      return res.ok &&
          normalized == _identity.deviceId &&
          accountService.session == null &&
          _accountGeneration == owner.generation + 1;
    }
    if (accountService.session?.stoken != stoken) return false;
    if (res.ok) {
      if (res.data != null) {
        _applyAccountDevices(res.data!);
      } else {
        _accountDevices = _accountDevices
            .where(
              (d) => DeviceIdentity.normalizeDeviceId(d.deviceId) != normalized,
            )
            .toList();
      }
      final stillInHistory = _history.any(
        (h) => DeviceIdentity.normalizeDeviceId(h.deviceId) == normalized,
      );
      if (!stillInHistory && _deviceWallpapers.containsKey(normalized)) {
        final next = Map<String, String>.from(_deviceWallpapers)
          ..remove(normalized);
        _deviceWallpapers = Map.unmodifiable(next);
        unawaited(wallpaperStore.deleteWallpaper(normalized));
      }
      notifyListeners();
    }
    return res.ok;
  }

  Future<void> saveDeviceWallpaper(String deviceId, Uint8List bytes) async {
    final normalized = DeviceIdentity.normalizeDeviceId(deviceId);
    if (normalized.length != 9) return;
    final savedPath = await wallpaperStore.saveWallpaper(normalized, bytes);
    if (savedPath == null) return;
    final next = Map<String, String>.from(_deviceWallpapers)
      ..[normalized] = savedPath;
    _deviceWallpapers = Map.unmodifiable(next);
    notifyListeners();
  }

  // Signaling accepts a Windows host paired with a mobile display.
  static bool get canHostExtendedDisplays => Platform.isWindows;

  static bool canBeExtendedDisplayClient(AccountDeviceDto d) =>
      canHostExtendedDisplays && !d.isComputerDevice;

  static bool canBeExtendedDisplayHost(AccountDeviceDto d) =>
      (Platform.isAndroid || Platform.isIOS) &&
      d.isComputerDevice &&
      RegExp(r'\bwindows\b', caseSensitive: false).hasMatch(d.osVersion);

  Future<({bool ok, String code, String message})>
  inviteDeviceAsExtendedDisplay(AccountDeviceDto device) {
    return host.inviteDeviceAsExtendedDisplay(
      targetDeviceId: device.deviceId,
      localDeviceName: _identity.deviceName,
      isLoggedIn: isLoggedIn,
      peerOnline: device.isOnline,
      peerSupported: canBeExtendedDisplayClient(device),
    );
  }

  Future<({bool ok, String message})> executeRemotePowerAction(
    AccountDeviceDto device,
    String action,
  ) async {
    final normAction = action.trim().toLowerCase();
    if (!accountService.isLoggedIn) {
      return (ok: false, message: appStrings.remotePowerSignIn);
    }
    if (!isProfileComplete) {
      return (
        ok: false,
        message: appStrings.secureAccountHint,
      );
    }
    if (!device.isComputerDevice) {
      return (ok: false, message: appStrings.remotePowerSameAccount);
    }

    final res = await accountService.sendDevicePowerCommand(
      deviceId: device.deviceId,
      action: normAction,
    );
    if (!res.ok || res.data == null) {
      return (
        ok: false,
        message: res.message.isNotEmpty ? res.message : appStrings.remotePowerActionFailed,
      );
    }

    final data = res.data!;
    final name = device.displayName;
    if (normAction == 'wake') {
      if (data.alreadyOnline) {
        return (ok: true, message: appStrings.wakeAlreadyOnline(name));
      }
      final macs = data.wolMacs.isNotEmpty ? data.wolMacs : device.wolMacs;
      final broadcasts = data.wolBroadcasts.isNotEmpty
          ? data.wolBroadcasts
          : device.wolBroadcasts;
      if (macs.isNotEmpty) {
        await WakeOnLanService.sendMagicPackets(
          macAddresses: macs,
          targetBroadcasts: broadcasts,
          ports: const [9, 7],
          repeatCount: 3,
        );
      }
      if (data.relayedCount > 0) {
        return (
          ok: true,
          message:
              appStrings.wakeViaPeers(name, data.relayedCount),
        );
      }
      return (
        ok: true,
        message: appStrings.wakeViaLan(name),
      );
    }

    if (normAction == 'restart') {
      final delay = data.delaySeconds > 0 ? data.delaySeconds : 3;
      return (ok: true, message: appStrings.restartCommandSent(name, delay));
    }

    final delay = data.delaySeconds > 0 ? data.delaySeconds : 3;
    return (ok: true, message: appStrings.shutdownCommandSent(name, delay));
  }

  Future<void> recordConnectionHistory({
    required String deviceId,
    required String deviceName,
    String savedAccessCode = '',
    bool sameAccount = false,
  }) async {
    _history = await settingsRepo.upsertHistory(
      ConnectionHistoryEntry(
        deviceId: DeviceIdentity.normalizeDeviceId(deviceId),
        deviceName: deviceName.isNotEmpty
            ? deviceName
            : DeviceIdentity.formatDeviceId(deviceId),
        savedAccessCode: savedAccessCode,
        lastConnectedAtMs: DateTime.now().millisecondsSinceEpoch,
        sameAccount: sameAccount,
      ),
    );
    notifyListeners();
  }

  Future<void> clearConnectionHistory() async {
    await settingsRepo.clearHistory();
    _history = const [];
    notifyListeners();
  }

  Future<void> removeHistoryEntry(String deviceId) async {
    _history = await settingsRepo.removeHistory(deviceId);
    notifyListeners();
  }

  Future<void> logout({bool revokeAll = false}) async {
    host.disconnectAllExtendedDisplays();
    await accountService.logout(
      deviceId: _identity.deviceId,
      revokeAll: revokeAll,
    );
    if (!accountService.isLoggedIn) _resetAccountLists();
    notifyListeners();
  }

  Future<void> _adoptAssignedDeviceIdentity(
    String newDeviceId,
    String? newDeviceSecret,
  ) async {
    final normalized = DeviceIdentity.normalizeDeviceId(newDeviceId);
    if (normalized.length < 6 || normalized.length > 12) return;
    final secretChanged =
        newDeviceSecret != null &&
        newDeviceSecret.trim().length >= 16 &&
        newDeviceSecret.trim() != _identity.deviceSecret;
    if (normalized == _identity.deviceId && !secretChanged) return;

    await settingsRepo.saveAssignedDeviceIdentity(
      deviceId: normalized,
      deviceSecret: secretChanged ? newDeviceSecret.trim() : null,
    );
    _identity = _identity.copyWith(
      deviceId: normalized,
      deviceSecret: secretChanged ? newDeviceSecret.trim() : null,
    );
    signaling.updateDeviceIdentity(
      deviceId: _identity.deviceId,
      deviceSecret: _identity.deviceSecret,
    );
    unawaited(syncUnattendedSnapshot());
    notifyListeners();
  }

  @override
  void dispose() {
    _standaloneFileDirectoryCheck++;
    _powerProfileRevision++;
    _hostAccountActions.dispose();
    _hostCommands?.cancel();
    _ltokenRefreshTimer?.cancel();
    _foregroundPresenceTimer?.cancel();
    _sigStateSub?.cancel();
    _sigAccountAuthSub?.cancel();
    _sigAccountRevokedSub?.cancel();
    signaling.deviceListOwner = null;
    _sigDevicesSub?.cancel();
    _sigUnreachableSub?.cancel();
    _sigQuickLaunchSyncSub?.cancel();
    _sigDeviceIdSub?.cancel();
    _acctSub?.cancel();
    _serverUnreachableCtrl.close();
    host.dispose();
    super.dispose();
  }
}

final appControllerProvider = ChangeNotifierProvider<AppController>((ref) {
  return AppController(
    settingsRepo: ref.read(settingsRepositoryProvider),
    accountService: ref.read(accountServiceProvider),
    signaling: ref.read(signalingClientProvider),
    wallpaperStore: ref.read(deviceWallpaperStoreProvider),
    windowBackgroundStore: ref.read(windowBackgroundStoreProvider),
    platformBridge: ref.read(platformBridgeProvider),
    engine: ref.read(osmiumEngineProvider),
    secureStorage: ref.read(secureStorageProvider),
    unattendedSnapshotStore: ref.read(unattendedSnapshotStoreProvider),
    unattendedMode: ref.read(unattendedLaunchModeProvider),
  );
});

import 'dart:async';

import 'package:osmium_network/account_vault.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_network/crash_reports.dart';
import 'package:osmium_network/lan_socket.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/models/remote_session_profile.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/services/engine/osmium_engine.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_mobile/services/network/wake_on_lan_service.dart';
import 'package:osmium_mobile/services/signaling/signaling_client.dart';
import 'package:osmium_mobile/services/storage/device_wallpaper_store.dart';
import 'package:osmium_mobile/services/storage/secure_storage_service.dart';
import 'package:osmium_mobile/services/storage/settings_repository.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

final secureStorageProvider = Provider<SecureStorageService>(
  (ref) => SecureStorageService(),
);
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(),
);
final deviceWallpaperStoreProvider = Provider<DeviceWallpaperStore>(
  (ref) => DeviceWallpaperStore(),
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
    this.platformBridge,
    DeviceWallpaperStore? wallpaperStore,
  }) : wallpaperStore = wallpaperStore ?? DeviceWallpaperStore(),
       _account = accountService.session,
       // A saved sign-in shows device placeholders until the list arrives.
       _refreshingDevices = accountService.isLoggedIn;

  final SettingsRepository settingsRepo;
  final AccountService accountService;
  final SignalingClient signaling;
  final PlatformBridge? platformBridge;
  final DeviceWallpaperStore wallpaperStore;

  bool _initialized = false;
  bool get initialized => _initialized;

  DeviceIdentity _identity = const DeviceIdentity(
    deviceId: '000000000',
    deviceName: 'Osmium Mobile',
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

  List<AccountDeviceDto>? _accountDevices;
  List<AccountDeviceDto> get accountDevices => _accountDevices ?? const [];
  bool get hasDeviceList => _accountDevices != null;
  String? _deviceListError;
  String? get deviceListError => _deviceListError ?? signaling.connectionError;

  List<QuickLaunchAppDto> _quickLaunchApps = const [];
  List<QuickLaunchAppDto> get quickLaunchApps => _quickLaunchApps;

  int _accountGeneration = 0;
  int get accountGeneration => _accountGeneration;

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
  Future<void> _wallpaperWrite = Future.value();
  String? wallpaperPathFor(String deviceId) =>
      _deviceWallpapers[DeviceWallpaperStore.cacheKey(deviceId)];

  bool _refreshingDevices;
  bool get refreshingDevices => _refreshingDevices;
  DeviceListOwner? _devicesFetchOwner;
  bool _pendingDevicesRefresh = false;
  bool _appInForeground = true;
  bool _remoteSessionActive = false;
  int _activeTabIndex = 0;
  bool _rotatingWsAuth = false;
  DateTime _lastWsAuthRotateAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _ltokenRefreshTimer;
  Timer? _presenceTimer;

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

  Future<void> initialize() async {
    if (_initialized) return;

    final instanceId = settingsRepo.loadSignalingInstanceId();
    final hardwareName = await platformBridge?.getDeviceBrandModel();
    _identity = await settingsRepo.loadOrCreateIdentity(
      defaultDeviceName: hardwareName,
    );
    _settings = await settingsRepo.loadSettings();
    LanSocket.setBypassLocalProxy(_settings.bypassLocalProxy);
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
    _history = await settingsRepo.loadHistory();
    _sessionProfiles = await settingsRepo.loadSessionProfiles();
    _deviceWallpapers = Map.unmodifiable(await wallpaperStore.loadAll());
    _account = await accountService.initialize();
    final signalingInstanceId = await instanceId;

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
        final elapsed = DateTime.now().difference(_lastWsAuthRotateAt).inSeconds;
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
      _acceptDeviceList(devices);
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
      if (prevUserId != session?.userId) _resetAccountLists();
      if ((prevUserId == null) != (session == null)) _updateBackgroundPresence();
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
      notifyListeners();
    });

    signaling.start(
      serverUrl: _settings.signalingServerUrl,
      instanceId: signalingInstanceId,
      deviceId: _identity.deviceId,
      deviceName: _identity.deviceName,
      deviceSecret: _identity.deviceSecret,
      ltoken: accountService.currentLtoken,
    );

    _ltokenRefreshTimer?.cancel();
    _ltokenRefreshTimer = Timer.periodic(const Duration(minutes: 6), (_) {
      if (!accountService.isLoggedIn) return;
      final sess = accountService.session;
      if (sess == null || sess.isLtokenExpiringSoon || !signaling.isAccountAuthenticated) {
        unawaited(_ensureFreshLtokenForSignaling());
      }
    });

    _presenceTimer?.cancel();
    _presenceTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if ((!_appInForeground && !Platform.isAndroid) ||
          (!accountService.isLoggedIn && !_remoteSessionActive)) {
        return;
      }
      signaling.ensureAlive();
      if (_appInForeground && _activeTabIndex == 0 && accountService.isLoggedIn) {
        unawaited(refreshAccountDevices(silent: true));
      }
    });

    _initialized = true;
    _updateBackgroundPresence();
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

  void setRemoteSessionActive(bool active) {
    if (_remoteSessionActive == active) return;
    _remoteSessionActive = active;
    _updateBackgroundPresence();
  }

  void _updateBackgroundPresence() {
    unawaited(platformBridge?.setConnectionPresence(
      enabled: accountService.isLoggedIn || _remoteSessionActive,
      sessionActive: _remoteSessionActive,
    ));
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
    _updateBackgroundPresence();
    signaling.ensureAlive(forceProbe: true);
    if (!accountService.isLoggedIn) return;
    final sess = accountService.session;
    if (sess == null || sess.isLtokenExpiringSoon || !signaling.isAccountAuthenticated) {
      await _ensureFreshLtokenForSignaling();
    } else {
      await refreshAccountDevices(silent: true);
    }
  }

  /// Signed in from the saved session: rotate the ltoken, then refresh the
  /// profile and device list, keeping the placeholders up the whole time.
  Future<void> _restoreAccount() async {
    final owner = _deviceListOwner;
    _refreshingDevices = true;
    notifyListeners();
    final result = await accountService.rotateLtoken();
    if (owner != _deviceListOwner) return;
    _refreshingDevices = false;
    if (!result.ok && !hasDeviceList && _deviceListError == null) {
      _deviceListError = _formatDeviceListError(result);
      notifyListeners();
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
        message: OsmiumI18n.current.notSignedIn,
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
        message: OsmiumI18n.current.notSignedIn,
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

  Future<AccountApiResult<Map<String, dynamic>>> startBindRecoveryEmailSendCode({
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

  Future<AccountApiResult<Map<String, dynamic>>> startRemoveRecoveryEmailSendCode({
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
  static String _sessionProfileKey(String deviceId) =>
      deviceId.startsWith('lan:') ? deviceId : DeviceIdentity.normalizeDeviceId(deviceId);

  RemoteSessionProfile sessionProfileFor(String deviceId) =>
      _sessionProfiles[_sessionProfileKey(deviceId)] ??
      RemoteSessionProfile();

  Future<void> saveSessionProfile(
    String deviceId,
    RemoteSessionProfile profile,
  ) async {
    final id = _sessionProfileKey(deviceId);
    if (id.isEmpty) return;
    _sessionProfiles[id] = profile;
    await settingsRepo.saveSessionProfiles(_sessionProfiles);
  }

  Future<void> updateSettings(OsmiumSettings next) async {
    final normalizedOverride = SignalingClient.normalizeServerOverride(
      next.signalingServerOverride,
    );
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
    _settings = effective;
    LanSocket.setBypassLocalProxy(effective.bypassLocalProxy);
    if (serverChanged) {
      _resetAccountLists();
      accountService.setApiBaseUrl(
        SignalingClient.apiBaseUrlFromSignaling(effective.signalingServerUrl),
      );
      _signalingEverConnected = false;
      _unreachableAlertArmed = true;
      signaling.updateServerUrl(effective.signalingServerUrl);
    }
    notifyListeners();
    await settingsRepo.saveSettings(effective);
  }

  Future<void> renameSelf(String nextName) async {
    final trimmed = nextName.trim();
    if (trimmed.isEmpty) return;
    _identity = _identity.copyWith(deviceName: trimmed);
    await settingsRepo.saveDeviceName(trimmed);
    signaling.updateDeviceName(trimmed);
    notifyListeners();
    if (accountService.isLoggedIn && _identity.deviceId.isNotEmpty) {
      unawaited(accountService.renameDevice(_identity.deviceId, trimmed));
    }
  }

  bool get canChangeAccount => !_remoteSessionActive;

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
    _accountGeneration++;
    _refreshingQuickLaunch = false;
    _accountDevices = null;
    _deviceListError = null;
    _devicesFetchOwner = null;
    _pendingDevicesRefresh = false;
    _refreshingDevices = false;
    _quickLaunchApps = const [];
    _oauthBindings = null;
    _oauthBindingsLoading = false;
    _oauthBindingsFailed = false;
  }

  void _acceptDeviceList(Iterable<AccountDeviceDto> devices) {
    _accountDevices = devices
        .where((d) => d.deviceId != _identity.deviceId)
        .toList();
    _deviceListError = null;
  }

  String _formatDeviceListError(AccountApiResult<Object?> result) {
    final status = result.httpStatusCode;
    final codes = [
      if (status > 0) 'HTTP $status',
      if (result.code != 0 && result.code != status) result.code.toString(),
    ];
    return [
      if (result.message.trim().isNotEmpty) result.message,
      if (codes.isNotEmpty) codes.join(' - '),
      if (codes.isEmpty && result.message.trim().isEmpty)
        OsmiumI18n.current.serverUnreachableTitle,
    ].join('\n');
  }

  Future<void> refreshAccountDevices({bool silent = false}) async {
    final owner = _deviceListOwner;
    if (owner == null) return;
    if (_devicesFetchOwner == owner) {
      _pendingDevicesRefresh = true;
      return;
    }
    _devicesFetchOwner = owner;
    final previous = _accountDevices;
    final showLoader = !silent || !hasDeviceList;
    if (showLoader && !_refreshingDevices) {
      _refreshingDevices = true;
      notifyListeners();
    }
    try {
      final res = await accountService.fetchDevices();
      if (owner != _deviceListOwner || !identical(previous, _accountDevices)) {
        return;
      }
      if (res.ok && res.data != null) {
        _acceptDeviceList(res.data!);
      } else {
        _deviceListError = _formatDeviceListError(res);
      }
    } finally {
      if (_devicesFetchOwner == owner) {
        _devicesFetchOwner = null;
        _refreshingDevices = false;
        final pending = _pendingDevicesRefresh;
        _pendingDevicesRefresh = false;
        notifyListeners();
        if (pending && owner == _deviceListOwner) {
          unawaited(refreshAccountDevices(silent: true));
        }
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
    for (final d in accountDevices) {
      if (DeviceIdentity.normalizeDeviceId(d.deviceId) == norm) return d;
    }
    return null;
  }

  String _formatQuickLaunchError(int code, String reason) {
    switch (reason.toUpperCase()) {
      case 'STEAM_MISSING':
        return OsmiumI18n.current.steamMissing;
      case 'STEAM_GAME_MISSING':
        return OsmiumI18n.current.steamGameMissing;
      case 'STEAM_DISABLED':
        return OsmiumI18n.current.steamDisabled;
      case 'STEAM_UNSUPPORTED':
        return OsmiumI18n.current.steamNotSupported;
      case 'STEAM_DEVICE_OFFLINE':
        return OsmiumI18n.current.steamOfflineHost;
      case 'STEAM_BUSY':
        return OsmiumI18n.current.steamBusy;
      case 'STEAM_CLIENT_INVALID':
        return OsmiumI18n.current.steamInvalidClient;
      case 'STEAM_RESTART_REQUIRED':
        return OsmiumI18n.current.steamRestart;
      case 'STEAM_OFFLINE_UNAVAILABLE':
        return OsmiumI18n.current.steamOfflineUnavailable;
      case 'STEAM_MODE_REQUIRED':
        return OsmiumI18n.current.steamChoose;
      case 'DIRECTORY_NOT_FOUND':
      case 'PATH_NOT_FOUND':
        return OsmiumI18n.current.thatFolderDoesnTExistOnTheTargetPcCheckThePath;
      case 'BINARY_NOT_FOUND':
      case 'NO_EXECUTABLE_IN_DIR':
      case 'NOT_VALID_EXE':
      case 'INVALID_EXECUTABLE':
        return OsmiumI18n.current.noRunnableExecutableFoundInTheTargetFolder;
      case 'PROCESS_EXITED_EARLY':
        return OsmiumI18n.current.theAppExitedBeforeAWindowAppeared;
      case 'FOREGROUND_TIMEOUT':
      case 'LAUNCH_TIMEOUT':
        return OsmiumI18n.current.timedOutWaitingForTheAppWindowCheckTheTargetPc;
      case 'HOST_BUSY':
        return OsmiumI18n.current.theTargetPcIsInAnotherRemoteSessionTryAgainLater;
      case 'ACCESS_DENIED':
        return OsmiumI18n.current.noPermissionToAccessThatFolderOnTheTargetPc;
    }
    switch (code) {
      case OsmiumErrorCode.deviceOffline:
        return OsmiumI18n.current.theTargetPcIsOfflineSoTheAppCanTBeVerifiedAndLau;
      case OsmiumErrorCode.forbidden:
        return OsmiumI18n.current.theTargetDeviceIsnTOnTheSignedInAccount;
      case OsmiumErrorCode.quickLaunchDisabled:
        return OsmiumI18n.current.quickLaunchIsDisabledOnTheTargetPc;
      case OsmiumErrorCode.remoteDisabled:
        return OsmiumI18n.current.remoteControlIsnTAllowedOnTheTargetPc;
      case OsmiumErrorCode.quickLaunchNotFound:
        return OsmiumI18n.current.noRunnableExecutableFoundInTheTargetFolder;
      case OsmiumErrorCode.selfConnect:
        return OsmiumI18n.current.youCanTStartARemoteSessionOnThisDevice;
      case OsmiumErrorCode.accountLocked:
        return OsmiumI18n.current.theAccountIsLockedUnlockItFirst;
      case OsmiumErrorCode.accountAuthRequired:
        return OsmiumI18n.current.signInToTheSameAccountBeforeUsingQuickLaunch;
      case OsmiumErrorCode.rateLimited:
        return OsmiumI18n.current.tooManyAttemptsTryAgainLater;
    }
    return OsmiumI18n.current.launchFailedCheckYourNetworkAndTheTargetPcThenTr;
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
        message: OsmiumI18n.current.signInToTheSameAccountBeforeUsingQuickLaunch,
        deviceName: app.deviceName,
        cancelled: false,
      );
    }
    if (_signalingState != SignalingConnectionState.connected) {
      return (
        ok: false,
        message: OsmiumI18n.current.notConnectedToSignalingYetTryAgainShortly,
        deviceName: app.deviceName,
        cancelled: false,
      );
    }

    final targetId = DeviceIdentity.normalizeDeviceId(app.deviceId);
    final peer = findAccountDevice(targetId);
    final displayName = peer?.displayName ?? app.deviceName;
    if (peer == null) {
      return (
        ok: false,
        message: OsmiumI18n.current.theTargetDeviceIsnTOnTheSignedInAccount,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (!peer.isOnline) {
      return (
        ok: false,
        message: OsmiumI18n.current.theTargetPcIsOfflineSoTheAppCanTBeVerifiedAndLau,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (!peer.allowQuickLaunch) {
      return (
        ok: false,
        message: OsmiumI18n.current.quickLaunchIsDisabledOnTheTargetPc,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (!peer.canViewDesktop) {
      return (
        ok: false,
        message: OsmiumI18n.current.remoteControlIsnTAllowedOnTheTargetPc,
        deviceName: displayName,
        cancelled: false,
      );
    }
    if (peer.isBeingControlled) {
      return (
        ok: false,
        message: OsmiumI18n.current.theTargetPcIsInAnotherRemoteSessionTryAgainLater,
        deviceName: displayName,
        cancelled: false,
      );
    }

    onStage(OsmiumI18n.current.checkingTheTargetDeviceSStatusPermissionsAndAppF);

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
        onStage(OsmiumI18n.current.checksPassedLaunchingTheAppAndWaitingForItsWindo);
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
          message: OsmiumI18n.current.signalingIsnTAvailableTryAgainShortly,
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
        onStage(
          findAccountDevice(targetId)?.allowInput == false
              ? OsmiumI18n.current.startViewing
              : OsmiumI18n.current.theAppWindowIsReadyStartingRemoteControl,
        );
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
        _acceptDeviceList(res.data!);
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
    final res = await accountService.removeDevice(deviceId);
    if (owner != _deviceListOwner) return false;
    if (res.ok) {
      final normalized = DeviceIdentity.normalizeDeviceId(deviceId);
      if (res.data != null) {
        _acceptDeviceList(res.data!);
      } else if (hasDeviceList) {
        _accountDevices = accountDevices
            .where((d) => DeviceIdentity.normalizeDeviceId(d.deviceId) != normalized)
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

  Future<void> saveDeviceWallpaper(String deviceId, Uint8List bytes) =>
      _updateDeviceWallpaper(deviceId, bytes);

  Future<void> removeDeviceWallpaper(String deviceId) =>
      _updateDeviceWallpaper(deviceId, null);

  Future<void> _updateDeviceWallpaper(String deviceId, Uint8List? bytes) {
    final key = DeviceWallpaperStore.cacheKey(deviceId);
    if (key == null) return Future.value();
    return _wallpaperWrite = _wallpaperWrite.then((_) async {
      if (bytes == null) {
        await wallpaperStore.deleteWallpaper(key);
        if (!_deviceWallpapers.containsKey(key)) return;
        _deviceWallpapers = Map.unmodifiable({..._deviceWallpapers}..remove(key));
      } else {
        final path = await wallpaperStore.saveWallpaper(key, bytes);
        if (path == null) return;
        _deviceWallpapers = Map.unmodifiable({..._deviceWallpapers, key: path});
      }
      notifyListeners();
    });
  }

  void forceDisconnectDevice(AccountDeviceDto device) {
    signaling.sendForceDisconnect(device);
  }

  Future<({bool ok, String message})> executeRemotePowerAction(
    AccountDeviceDto device,
    String action,
  ) async {
    final normAction = action.trim().toLowerCase();
    if (!accountService.isLoggedIn) {
      return (ok: false, message: OsmiumI18n.current.signInToTheSameAccountBeforeUsingRemotePower);
    }
    if (!isProfileComplete) {
      return (ok: false, message: OsmiumI18n.current.toProtectYourDevicesBindAnEmailAndSetASignInPass2);
    }
    if (!device.isComputerDevice) {
      return (ok: false, message: OsmiumI18n.current.remotePowerWorksOnlyOnComputersOnTheSameAccount);
    }

    final res = await accountService.sendDevicePowerCommand(
      deviceId: device.deviceId,
      action: normAction,
    );
    if (!res.ok || res.data == null) {
      return (
        ok: false,
        message: res.message.isNotEmpty ? res.message : OsmiumI18n.current.remotePowerActionFailed,
      );
    }

    final data = res.data!;
    final name = device.displayName;
    if (normAction == 'wake') {
      if (data.alreadyOnline) {
        return (ok: true, message: OsmiumI18n.current.deviceAlreadyOnline(name));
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
              OsmiumI18n.current.wakeRelayed(name, data.relayedCount),
        );
      }
      return (
        ok: true,
        message:
            OsmiumI18n.current.wakeLocal(name),
      );
    }

    if (normAction == 'restart') {
      final delay = data.delaySeconds > 0 ? data.delaySeconds : 3;
      return (ok: true, message: OsmiumI18n.current.restartSent(name, delay));
    }

    final delay = data.delaySeconds > 0 ? data.delaySeconds : 3;
    return (ok: true, message: OsmiumI18n.current.shutdownSent(name, delay));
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

  Future<void> removeHistoryEntry(String deviceId) async {
    _history = await settingsRepo.removeHistory(deviceId);
    notifyListeners();
  }

  Future<void> logout({bool revokeAll = false}) async {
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
    notifyListeners();
  }

  @override
  void dispose() {
    _ltokenRefreshTimer?.cancel();
    _presenceTimer?.cancel();
    unawaited(platformBridge?.setConnectionPresence(enabled: false, sessionActive: false));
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
    super.dispose();
  }
}

final appControllerProvider = ChangeNotifierProvider<AppController>((ref) {
  return AppController(
    settingsRepo: ref.read(settingsRepositoryProvider),
    accountService: ref.read(accountServiceProvider),
    signaling: ref.read(signalingClientProvider),
    platformBridge: ref.read(platformBridgeProvider),
    wallpaperStore: ref.read(deviceWallpaperStoreProvider),
  );
});

typedef AccountAvatar = ({
  AccountRequestScope scope,
  String data,
  Uint8List bytes,
});

final accountAvatarProvider = Provider.autoDispose<AccountAvatar?>((ref) {
  final (:scope, :userId, :data) = ref.watch(
    appControllerProvider.select((app) => (
      scope: app.accountService.requestScope,
      userId: app.account?.userId,
      data: app.account?.avatarData,
    )),
  );
  if (scope == null || scope.userId != userId || data == null) return null;
  final bytes = decodeAvatarDataUri(data);
  return bytes == null ? null : (scope: scope, data: data, bytes: bytes);
});

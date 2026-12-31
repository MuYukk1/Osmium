import 'dart:async';
import 'package:osmium_mobile/ui/session/mobile_terminal.dart';

import 'package:osmium_network/crash_reports.dart';
import 'package:osmium_network/session_hint.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/extended_display_spec.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/models/remote_session_profile.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/services/session/lock_pin.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/services/storage/touch_layout_store.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/layouts/layout_exchange_page.dart';
import 'package:osmium_mobile/ui/layouts/layout_submission_form.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_layout_editor.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_scheme_picker_overlay.dart';
import 'package:osmium_mobile/ui/auth/captcha_webview_page.dart';
import 'package:osmium_mobile/ui/session/widgets/session_signals.dart';
import 'package:osmium_mobile/ui/session/widgets/session_view.dart';
import 'package:osmium_mobile/ui/session/widgets/virtual_keyboard_overlay.dart';
import 'package:osmium_mobile/ui/shared/extended_display_invite_dialog.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';

class RemoteSessionPage extends ConsumerStatefulWidget {
  const RemoteSessionPage({super.key, required this.request});

  final SessionConnectRequest request;

  @override
  ConsumerState<RemoteSessionPage> createState() => _RemoteSessionPageState();
}

class _RemoteSessionPageState extends ConsumerState<RemoteSessionPage> {
  late final RemoteSessionController _session;
  SessionHint? _hint;
  late final String _hintScope;
  late final SessionSignals _signals;
  late final AppLifecycleListener _sessionLifecycle;
  late final AppController _appController;
  late SessionConnectRequest _connectRequest = widget.request;
  bool _panelOpen = false;
  bool _closing = false;
  ValueNotifier<bool>? _launchLifetime;
  Timer? _launchFailureExit;
  bool _changingExtendedDisplayResolution = false;

  /// Port mapping, a second-level page of the "操作" panel.
  bool _portMappingOpen = false;
  KeyboardOverlayMode _keyboardMode = KeyboardOverlayMode.none;

  // Virtual touch buttons (#11)
  final TouchLayoutStore _layoutStore = TouchLayoutStore();
  late final AccountService _touchAccountService;
  late final AccountRequestScope? _touchAccountScope;
  bool _touchBusy = true;
  int? _touchRevision;
  Map<String, String> _savedTouchPresets = const {};
  final List<String?> _touchPageCursors = [null];
  String? _touchNextCursor;
  int? _touchCloudTotal;
  bool _touchCloudPaged = false;
  String? _touchNotice;
  List<TouchLayoutPreset> _localTouchPresets = const [];
  List<TouchLayoutPreset> _touchPresets = defaultTouchLayoutPresets();
  String _touchActiveId = defaultTouchLayoutId;
  bool _touchEditing = false;
  List<TouchButtonSpec>? _touchOriginalButtons;
  bool _touchDiscardPrompt = false;

  bool _touchEnabled = false;
  bool _touchGameMode = true;
  bool _touchEditorOpen = false;
  bool _touchSchemePickerOpen = false;
  String? _focusButtonId;

  @override
  void initState() {
    super.initState();
    CrashReports.track(CrashActivity.sessionOpening);
    final app = _appController = ref.read(appControllerProvider);
    _touchAccountService = app.accountService;
    _hintScope = SessionHint.scope(app.accountService.session?.userId, app.accountService.apiBaseUrl);
    _touchAccountScope = widget.request.lanPeer == null ? _touchAccountService.requestScope : null;
    final deviceId = widget.request.targetDeviceId;
    final profile = app.sessionProfileFor(deviceId);
    final initialSettings = profile.apply(
      app.settings,
      extendedDisplay: widget.request.extendedDisplay,
    );
    _session = RemoteSessionController(
      feedbackUserId: app.accountService.feedbackUserId,
      engine: ref.read(osmiumEngineProvider),
      platformBridge: ref.read(platformBridgeProvider),
      signaling: ref.read(signalingClientProvider),
      initialSettings: widget.request.extendedDisplay &&
              !profile.settings.containsKey('displayMode')
          ? initialSettings.copyWith(displayMode: _defaultExtendedDisplayMode(profile))
          : initialSettings,
      profile: profile,
      lockPinStore: widget.request.lanPeer == null ? LockPinStore(app.accountService, deviceId) : null,
      isSessionForeground: () => mounted && !_closing && !_panelOpen &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          ModalRoute.of(context)?.isCurrent == true,
      onProfileChanged: (p) => app.saveSessionProfile(deviceId, p),
      solveCaptcha: _solveCaptcha,
      refreshAuthToken: app.refreshLtokenForRemoteConnect,
      recoveryToken: () async => _touchAccountScope != null &&
              app.accountService.requestScope == _touchAccountScope
          ? app.accountService.currentLtoken
          : null,
      onDisconnectRequested: () => _exitSession(closeDialogs: true),
      onDesktopWallpaperReceived: app.saveDeviceWallpaper,
    );
    _signals = SessionSignals(_session);
    ref.listenManual(
      appControllerProvider.select((app) => app.settings.connectionWarnings),
      (_, enabled) => _signals.setConnectionWarnings(enabled),
      fireImmediately: true,
    );
    _sessionLifecycle = AppLifecycleListener(
      onInactive: () => _session.setSessionVisible(false),
      onHide: () => _session.setSessionVisible(false),
      onResume: () => _session.setSessionVisible(true),
    );
    _session.addListener(_onSessionEnded);

    unawaited(_loadTouchLayouts());
    scheduleMicrotask(_startConnect);
  }

  Future<void> _startConnect() async {
    if (!mounted || _closing) return;
    final app = ref.read(appControllerProvider);
    app.setRemoteSessionActive(true);
    final item = _connectRequest.quickLaunch;
    if (item == null) return _connectSession(app);
    if (_launchLifetime != null) return;
    _launchFailureExit?.cancel();
    final lifetime = _launchLifetime = ValueNotifier(false);
    final strings = context.l10n;
    final title = strings.launchingName(item.name);
    void progress(String stage) {
      if (mounted && !_closing && !lifetime.value) {
        _session.showQuickLaunchProgress(title, stage);
      }
    }

    String error;
    try {
      final result = await app.launchQuickApp(item, onStage: progress, cancelled: lifetime);
      if (!mounted || _closing || lifetime.value || result.cancelled) return;
      if (result.ok && _touchAccountScope == app.accountService.requestScope) {
        await _connectSession(app);
        return;
      }
      error = result.message;
    } catch (_) {
      error = strings.launchFailedCheckYourNetworkAndTheTargetPcThenTr;
    }
    if (!mounted || _closing || lifetime.value) return;
    _session.showQuickLaunchProgress(
      strings.canTLaunch,
      error.isEmpty ? strings.canTLaunch : error,
      failed: true,
    );
    _launchFailureExit = Timer(const Duration(seconds: 2), () {
      if (mounted && !_closing) unawaited(_exitSession());
    });
  }

  void _releaseQuickLaunch() {
    final lifetime = _launchLifetime;
    _launchLifetime = null;
    lifetime?.value = true;
    lifetime?.dispose();
  }

  Future<void> _connectSession(AppController app) async {
    if (_connectRequest.lanPeer != null) {
      await _session.connect(_connectRequest, ltoken: '');
      return;
    }
    app.recordConnectionHistory(
      deviceId: widget.request.targetDeviceId,
      deviceName: widget.request.targetDeviceName,
      savedAccessCode: widget.request.sameAccount
          ? ''
          : widget.request.accessCode,
      sameAccount: widget.request.sameAccount,
    );
    String ltoken = app.accountService.currentLtoken;
    final sess = app.accountService.session;
    if (app.accountService.isLoggedIn &&
        (ltoken.isEmpty ||
            sess == null ||
            sess.isLtokenExpiringSoon ||
            !app.signaling.isAccountAuthenticated)) {
      ltoken =
          (await app.refreshLtokenForRemoteConnect()) ??
          app.accountService.currentLtoken;
    } else {
      await app.accountService.ensureAuthenticated();
      ltoken = app.accountService.currentLtoken;
    }
    if (!mounted || _closing) return;
    final request = _connectRequest;
    if (request.quickLaunch != null && _touchAccountScope != app.accountService.requestScope) {
      await _exitSession();
      return;
    }
    if (request.extendedDisplayInviteId.isNotEmpty) {
      _connectRequest = SessionConnectRequest(
        targetDeviceId: request.targetDeviceId,
        targetDeviceName: request.targetDeviceName,
        sameAccount: true,
        extendedDisplay: true,
        extendedDisplayWidth: request.extendedDisplayWidth,
        extendedDisplayHeight: request.extendedDisplayHeight,
        extendedDisplayRefreshRate: request.extendedDisplayRefreshRate,
        extendedDisplayPhysicalWidthMm: request.extendedDisplayPhysicalWidthMm,
        extendedDisplayPhysicalHeightMm:
            request.extendedDisplayPhysicalHeightMm,
        extendedDisplayPortrait: request.extendedDisplayPortrait,
      );
    }
    await _session.connect(request, ltoken: ltoken);
  }

  DisplayMode _defaultExtendedDisplayMode(RemoteSessionProfile profile) =>
      profile.extendedDisplaySize == null ? DisplayMode.stretch : DisplayMode.fit;

  Future<void> _changeExtendedDisplayResolution() async {
    if (_changingExtendedDisplayResolution || _closing ||
        _session.phase != SessionPhase.streaming) {
      return;
    }
    _changingExtendedDisplayResolution = true;
    try {
      final request = await chooseExtendedDisplaySession(
        context,
        app: _appController,
        platformBridge: ref.read(platformBridgeProvider),
        deviceId: widget.request.targetDeviceId,
        deviceName: widget.request.targetDeviceName,
        reconnect: true,
      );
      if (!mounted || _closing || request == null ||
          _session.phase != SessionPhase.streaming) {
        return;
      }
      _session.applySettings(_appController.settings);
      if (!_session.profile.settings.containsKey('displayMode')) {
        _session.applySettings(
          _session.settings.copyWith(
            displayMode: _defaultExtendedDisplayMode(_session.profile),
          ),
        );
      }
      if (_connectRequest.extendedDisplayWidth == request.extendedDisplayWidth &&
          _connectRequest.extendedDisplayHeight ==
              request.extendedDisplayHeight &&
          _connectRequest.extendedDisplayRefreshRate ==
              request.extendedDisplayRefreshRate &&
          _connectRequest.extendedDisplayPhysicalWidthMm ==
              request.extendedDisplayPhysicalWidthMm &&
          _connectRequest.extendedDisplayPhysicalHeightMm ==
              request.extendedDisplayPhysicalHeightMm &&
          _connectRequest.extendedDisplayPortrait ==
              request.extendedDisplayPortrait) {
        return;
      }
      _connectRequest = request;
      _closePanel();
      await _session.disconnect();
      await _startConnect();
    } finally {
      _changingExtendedDisplayResolution = false;
    }
  }

  Future<void> _toggleExtendedDisplayOrientation() async {
    if (_changingExtendedDisplayResolution ||
        _closing ||
        _session.phase != SessionPhase.streaming) {
      return;
    }
    _changingExtendedDisplayResolution = true;
    try {
      final currentlyPortrait =
          _connectRequest.extendedDisplayPortrait ||
          _session.extendedDisplayPortrait ||
          _connectRequest.extendedDisplayHeight >
              _connectRequest.extendedDisplayWidth;
      final nextOrientation = currentlyPortrait
          ? ExtendedDisplayOrientation.landscape
          : ExtendedDisplayOrientation.portrait;
      await _appController.updateSettings(
        _appController.settings.copyWith(
          extendedDisplayOrientation: nextOrientation,
        ),
      );
      if (!mounted || _closing) return;
      _session.applySettings(_appController.settings);

      final metrics = await ref.read(platformBridgeProvider).getDisplayMetrics();
      if (!mounted || _closing) return;
      final spec = resolveExtendedDisplaySpec(
        metrics: metrics,
        scalePreset: _appController.settings.extendedDisplayScalePreset,
        orientation: nextOrientation,
        maxFps: _appController.settings.extendedDisplayMaxFps,
      );
      final profile = _appController.sessionProfileFor(
        widget.request.targetDeviceId,
      );
      var targetWidth = spec.width;
      var targetHeight = spec.height;
      if (profile.extendedDisplaySize case final custom?) {
        final swapped = (custom.height > custom.width) != spec.isPortrait;
        final nextCustom = swapped
            ? (width: custom.height, height: custom.width)
            : custom;
        profile.extendedDisplaySize = nextCustom;
        await _appController.saveSessionProfile(
          widget.request.targetDeviceId,
          profile,
        );
        targetWidth = nextCustom.width;
        targetHeight = nextCustom.height;
      }
      if (!mounted || _closing) return;
      _connectRequest = _connectRequest.copyWith(
        extendedDisplayWidth: targetWidth,
        extendedDisplayHeight: targetHeight,
        extendedDisplayRefreshRate: spec.refreshRate,
        extendedDisplayPhysicalWidthMm: spec.physicalWidthMm,
        extendedDisplayPhysicalHeightMm: spec.physicalHeightMm,
        extendedDisplayPortrait: spec.isPortrait,
        extendedDisplayInviteId: '',
      );
      _closePanel();
      await _session.disconnect();
      await _startConnect();
    } finally {
      _changingExtendedDisplayResolution = false;
    }
  }

  Future<bool> _solveCaptcha(AccountChallengeInfo challenge) async {
    if (!mounted) return false;
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => CaptchaWebViewPage(
          challenge: challenge,
          accountService: ref.read(accountServiceProvider),
        ),
      ),
    );
    return result != null;
  }

  @override
  void dispose() {
    CrashReports.track(CrashActivity.sessionClosing);
    _launchFailureExit?.cancel();
    _releaseQuickLaunch();
    _session.removeListener(_onSessionEnded);
    _appController.setRemoteSessionActive(false);
    _sessionLifecycle.dispose();
    _signals.dispose();
    _hint?.finish();
    _session.dispose();
    super.dispose();
  }

  bool _openedTerminal = false;

  void _onSessionEnded() {
    final req = widget.request;
    if (!_openedTerminal && req.openTerminal && _session.terminalLink != null && !_closing) {
      _openedTerminal = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closing && _session.terminalLink != null) {
          unawaited(openMobileTerminal(context, _session));
        }
      });
    }
    if (_hint == null && _session.hasReceivedFirstFrame && !req.extendedDisplay && !_closing) {
      _hint = SessionHint(req.targetDeviceId, _hintScope, _session.viewOnly, req.lanPeer)..begin();
    }
    if (_session.phase == SessionPhase.ended || _session.phase == SessionPhase.failed) {
      _releaseQuickLaunch();
      _hint?.finish();
      _appController.setRemoteSessionActive(false);
    }
    if (_session.phase == SessionPhase.ended &&
        !_closing &&
        !_changingExtendedDisplayResolution) {
      scheduleMicrotask(() {
        if (mounted && !_changingExtendedDisplayResolution) {
          unawaited(_exitSession());
        }
      });
    }
  }

  Future<void> _exitSession({bool closeDialogs = false}) async {
    if (_closing) return;
    _closing = true;
    _releaseQuickLaunch();
    try {
      await _session.disconnect();
    } finally {
      if (mounted) {
        final route = ModalRoute.of(context);
        final navigator = route?.navigator;
        if (route != null && navigator != null) {
          if (closeDialogs && route.isActive) {
            navigator.popUntil((candidate) => candidate is! PopupRoute<dynamic>);
          }
          if (route.isCurrent) {
            navigator.pop();
          } else if (route.isActive) {
            navigator.removeRoute(route);
          }
        }
      }
    }
  }

  void _updateSettings(OsmiumSettings next) {
    final changed = RemoteSessionProfile.diff(_session.settings, next);
    if (changed.isEmpty) return;
    _session.applySettings(next);
    final app = ref.read(appControllerProvider);
    _session.profile.recordChanges(
      changed,
      extendedDisplay: widget.request.extendedDisplay,
    );
    unawaited(
      app.saveSessionProfile(widget.request.targetDeviceId, _session.profile),
    );
    setState(() {});
  }

  String? get _touchStorageScope {
    final scope = _touchAccountScope;
    return scope == null ? null : TouchLayoutStore.accountStorageScope(scope.baseUrl, scope.userId);
  }

  List<TouchLayoutPreset> _customTouchPresets(
    List<TouchLayoutPreset> presets,
  ) => presets.where((preset) => !preset.builtIn).toList();

  static const _deviceTouchPresetPrefix = 'device:';

  bool _isDeviceTouchPreset(String id) => id.startsWith(_deviceTouchPresetPrefix);

  List<TouchLayoutPreset> _withDeviceTouchPresets(
    List<TouchLayoutPreset> presets,
    String activeId,
  ) {
    final ids = presets.map((preset) => preset.id).toSet();
    return [
      ...presets,
      for (final preset in _localTouchPresets)
        if (!ids.contains(preset.id) ||
            '$_deviceTouchPresetPrefix${preset.id}' == activeId)
          preset.copyWith(id: '$_deviceTouchPresetPrefix${preset.id}'),
    ];
  }

  Map<String, String> _encodeTouchPresets(List<TouchLayoutPreset> presets) => {
    for (final preset in presets) preset.id: jsonEncode(preset.toJson()),
  };

  String _deviceTouchPresetId(TouchLayoutPreset preset) =>
      preset.id.substring(_deviceTouchPresetPrefix.length);

  Future<void> _loadTouchLayouts() async {
    try {
      final loaded = await _layoutStore.load(accountScope: _touchStorageScope);
      final scope = _touchAccountScope;
      if (scope != null) {
        final local = await _layoutStore.load();
        if (!mounted) return;
        _localTouchPresets = _customTouchPresets(local.presets);
      }
      if (!mounted) return;
      final presets = scope == null
          ? loaded.presets
          : loaded.presets
              .where((preset) => !_isDeviceTouchPreset(preset.id))
              .toList();
      final visible = _withDeviceTouchPresets(presets, loaded.activeId);
      setState(() {
        _touchPresets = visible;
        _savedTouchPresets = _encodeTouchPresets(_customTouchPresets(presets));
        _touchActiveId = visible.any((preset) => preset.id == loaded.activeId)
            ? loaded.activeId
            : defaultTouchLayoutId;
        _touchEnabled = loaded.enabled;
        _touchGameMode = loaded.gameMode;
      });
      if (scope != null) {
        if (await _refreshTouchCloud() &&
            _touchCloudPaged &&
            !_isDeviceTouchPreset(_touchActiveId) &&
            !defaultTouchLayoutPresets().any((preset) => preset.id == _touchActiveId)) {
          unawaited(_touchAccountService.markTouchLayoutUsed(
            scope, _touchActiveId, recordUsage: _touchEnabled,
          ));
        }
      }
    } catch (_) {
      if (mounted) _showTouchNotice(context.l10n.touchLayoutsOffline);
    } finally {
      if (mounted) setState(() => _touchBusy = false);
    }
  }

  Future<void> _importCloudPreset(bool marketplace) async {
    final scope = _touchAccountScope;
    if (scope == null || _touchBusy || _touchEditing) return;
    setState(() => _touchBusy = true);
    String? id;
    try {
      id = marketplace
          ? await Navigator.of(context).push<String>(
              MaterialPageRoute(builder: (_) => TouchLayoutExchangePage(
                account: _touchAccountService, scope: scope, inSession: true,
              )),
            )
          : await importPrivateLayout(context, _touchAccountService, scope);
      if (!mounted || _touchAccountService.requestScope != scope) return;
      if (marketplace || id != null) {
        _touchPageCursors..clear()..add(null);
        if (!await _refreshTouchCloud(include: id)) return;
      }
    } finally {
      if (mounted) setState(() => _touchBusy = false);
    }
    if (!mounted || id == null || !_touchPresets.any((preset) => preset.id == id)) return;
    if (await _saveTouchLayouts(_touchPresets, id, enabled: true) && mounted) {
      _closeTouchSchemePicker();
      _showTouchNotice(context.l10n.layoutExchangeImported);
    }
  }

  Future<bool> _refreshTouchCloud({String? cursor, String? include}) async {
    final scope = _touchAccountScope;
    if (scope == null) return false;
    final response = await _touchAccountService.fetchTouchLayouts(scope, cursor: cursor);
    if (!mounted) return false;
    final snapshot = response.data;
    if (!response.ok || snapshot == null) {
      _showTouchNotice(context.l10n.touchLayoutsOffline);
      return false;
    }
    final builtIns = defaultTouchLayoutPresets();
    final cloud = [...builtIns, ...snapshot.presets];
    if (snapshot.paged &&
        !_isDeviceTouchPreset(_touchActiveId) &&
        !cloud.any((preset) => preset.id == _touchActiveId)) {
      final active = await _touchAccountService.fetchTouchLayout(scope, _touchActiveId);
      if (!mounted) return false;
      if (active.ok && active.data != null) cloud.add(active.data!);
    }
    if (include != null && !cloud.any((preset) => preset.id == include)) {
      final imported = await _touchAccountService.fetchTouchLayout(scope, include);
      if (!mounted) return false;
      if (!imported.ok || imported.data == null) {
        _showTouchNotice(context.l10n.touchLayoutsOffline);
        return false;
      }
      cloud.add(imported.data!);
    }
    setState(() {
      _touchRevision = snapshot.revision;
      _touchNextCursor = snapshot.nextCursor;
      _touchCloudTotal = snapshot.total;
      _touchCloudPaged = snapshot.paged;
      _savedTouchPresets = _encodeTouchPresets(_customTouchPresets(cloud));
      _touchPresets = _withDeviceTouchPresets(cloud, _touchActiveId);
      if (!_touchPresets.any((preset) => preset.id == _touchActiveId)) {
        _touchActiveId = defaultTouchLayoutId;
      }
      _touchEditing = false;
      _touchOriginalButtons = null;
      _touchNotice = null;
    });
    unawaited(_session.setLayoutEditorLandscape(false));
    await _cacheTouchLayouts();
    return true;
  }

  Future<void> _reloadTouchCloud({int direction = 0}) async {
    if (_touchBusy || _touchEditing ||
        (direction > 0 && _touchNextCursor == null) ||
        (direction < 0 && _touchPageCursors.length < 2)) {
      return;
    }
    final String? cursor;
    if (direction > 0) {
      cursor = _touchNextCursor;
    } else if (direction < 0) {
      cursor = _touchPageCursors[_touchPageCursors.length - 2];
    } else {
      cursor = null;
    }
    setState(() => _touchBusy = true);
    try {
      if (await _refreshTouchCloud(cursor: cursor) && mounted) {
        if (direction > 0) {
          _touchPageCursors.add(cursor);
        } else if (direction < 0) {
          _touchPageCursors.removeLast();
        } else {
          _touchPageCursors
            ..clear()
            ..add(null);
        }
      }
    } finally {
      if (mounted) setState(() => _touchBusy = false);
    }
  }

  Future<void> _cacheTouchLayouts() => _layoutStore.save(
    _touchAccountScope == null
        ? _touchPresets
        : [
            for (final preset in _touchPresets)
              if (!_isDeviceTouchPreset(preset.id) || preset.id == _touchActiveId)
                preset,
          ],
    _touchActiveId,
    enabled: _touchEnabled,
    gameMode: _touchGameMode,
    accountScope: _touchStorageScope,
  );

  bool get _canSendRemotePower {
    final request = widget.request;
    if (!request.sameAccount || request.lanPeer != null ||
        request.extendedDisplay || request.viewOnly) {
      return false;
    }
    final device = _appController.findAccountDevice(request.targetDeviceId);
    return device != null && device.isComputerDevice && device.allowRemotePower;
  }

  Future<void> _sendRemotePower(String action) async {
    if (!mounted || _closing || !_canSendRemotePower || _session.viewOnly ||
        _session.viewOnlyLocked || !_session.hasReceivedFirstFrame ||
        _session.phase != SessionPhase.streaming ||
        _session.targetDeviceId != widget.request.targetDeviceId ||
        (action != 'restart' && action != 'shutdown')) {
      return;
    }
    final device = _appController.findAccountDevice(_session.targetDeviceId);
    if (device == null) return;
    try {
      final result = await _appController.executeRemotePowerAction(device, action);
      if (mounted && !_closing) showMiuixToast(context, result.message);
    } catch (_) {
      if (mounted && !_closing) showMiuixToast(context, context.l10n.remotePowerActionFailed);
    }
  }

  void _showTouchNotice(String message) {
    if (!mounted) return;
    setState(() => _touchNotice = message);
    if (!_touchEditorOpen) {
      showMiuixToast(context, message);
    }
  }

  List<TouchButtonSpec> get _activeTouchButtons {
    for (final preset in _touchPresets) {
      if (preset.id == _touchActiveId) return preset.buttons;
    }
    return const <TouchButtonSpec>[];
  }

  String get _activeTouchPresetName {
    for (final preset in _touchPresets) {
      if (preset.id == _touchActiveId) return preset.name;
    }
    return _touchPresets.isNotEmpty ? _touchPresets.first.name : '';
  }

  Future<void> _openTouchSchemePicker() async {
    if (_touchEditing && !await _discardTouchEditing()) return;
    if (!mounted) return;
    setState(() {
      _touchSchemePickerOpen = true;
      _panelOpen = false;
      _touchEditorOpen = false;
      _portMappingOpen = false;
      _keyboardMode = KeyboardOverlayMode.none;
      _focusButtonId = null;
    });
  }

  void _closeTouchSchemePicker() {
    if (!mounted || !_touchSchemePickerOpen) return;
    setState(() => _touchSchemePickerOpen = false);
  }

  void _hotSwitchTouchPreset(String presetId) {
    if (!mounted) return;
    unawaited(_saveTouchLayouts(_touchPresets, presetId, enabled: true));
  }

  Future<void> _saveDeviceTouchEdits(List<TouchLayoutPreset> presets) async {
    final saved = _encodeTouchPresets(_localTouchPresets);
    final present = <String, TouchLayoutPreset>{
      for (final preset in presets)
        if (_isDeviceTouchPreset(preset.id))
          preset.id: preset.copyWith(id: _deviceTouchPresetId(preset)),
    };
    final changed = {
      for (final preset in present.values)
        if (saved[preset.id] != jsonEncode(preset.toJson())) preset.id: preset,
    };
    final removed = {
      for (final preset in _touchPresets)
        if (_isDeviceTouchPreset(preset.id) && !present.containsKey(preset.id))
          _deviceTouchPresetId(preset),
    };
    if (changed.isEmpty && removed.isEmpty) return;

    final local = await _layoutStore.load();
    final updated = [
      for (final preset in local.presets)
        if (!removed.contains(preset.id)) (changed[preset.id] ?? preset),
    ];
    await _layoutStore.save(
      updated,
      removed.contains(local.activeId) ? defaultTouchLayoutId : local.activeId,
      enabled: local.enabled,
      gameMode: local.gameMode,
    );
    _localTouchPresets = _customTouchPresets(updated);
  }

  Future<bool> _saveTouchLayouts(
    List<TouchLayoutPreset> presets,
    String activeId, {
    bool? enabled,
    bool? gameMode,
  }) async {
    if (_touchBusy || !mounted) return false;
    setState(() {
      _touchBusy = true;
      _touchNotice = null;
    });
    try {
      final scope = _touchAccountScope;
      final cloud = scope == null
          ? presets
          : presets
              .where((preset) => !_isDeviceTouchPreset(preset.id))
              .toList();
      final custom = _customTouchPresets(cloud);
      if (!_touchCloudPaged && custom.length > TouchLayoutPreset.maxSaved) {
        _showTouchNotice(context.l10n.touchLayoutLimit(TouchLayoutPreset.maxSaved));
        return false;
      }
      if (presets.where((preset) => !preset.builtIn).any((preset) {
        final model = scope != null && _isDeviceTouchPreset(preset.id)
            ? preset.copyWith(id: _deviceTouchPresetId(preset))
            : preset;
        return utf8.encode(jsonEncode(model.toJson())).length >
            TouchLayoutPreset.maxBytes;
      })) {
        _showTouchNotice(context.l10n.touchLayoutTooLarge);
        return false;
      }

      final encoded = _encodeTouchPresets(custom);
      final upserts = custom
          .where((preset) => encoded[preset.id] != _savedTouchPresets[preset.id])
          .toList();
      final removes = _savedTouchPresets.keys
          .where((id) => !encoded.containsKey(id))
          .toList();
      if (scope != null && (upserts.isNotEmpty || removes.isNotEmpty)) {
        final revision = _touchRevision;
        if (revision == null) {
          if (await _refreshTouchCloud() && mounted) {
            _showTouchNotice(context.l10n.touchLayoutsConflict);
          }
          return false;
        }
        final result = await _touchAccountService.saveTouchLayoutChanges(
          scope, revision, upserts, removes,
        );
        if (!mounted) return false;
        if (!result.ok || result.data == null) {
          if (result.code == OsmiumErrorCode.concurrentOperation) {
            if (await _refreshTouchCloud() && mounted) {
              _showTouchNotice(context.l10n.touchLayoutsConflict);
            }
          } else {
            _showTouchNotice(switch (result.code) {
              OsmiumErrorCode.layoutButtonTextRejected =>
                context.l10n.touchButtonTextRejected,
              OsmiumErrorCode.touchLayoutLimitExceeded =>
                context.l10n.touchLayoutLimit(
                  _touchCloudPaged ? TouchLayoutPreset.maxAccountSaved : TouchLayoutPreset.maxSaved,
                ),
              OsmiumErrorCode.payloadTooLarge =>
                context.l10n.touchLayoutTooLarge,
              _ => context.l10n.touchLayoutsSaveFailed,
            });
          }
          return false;
        }
        _touchRevision = result.data!.revision;
        _touchCloudTotal = result.data!.total ?? custom.length;
      }
      if (scope != null) await _saveDeviceTouchEdits(presets);
      if (!mounted) return false;
      final activeChanged = _touchActiveId != activeId;
      final visible = _touchCloudPaged && custom.length > TouchLayoutPreset.cloudPageSize
          ? [
              ...defaultTouchLayoutPresets(),
              ...custom.where((preset) => preset.id == activeId),
              ...custom.where((preset) => preset.id != activeId).take(TouchLayoutPreset.cloudPageSize - 1),
            ]
          : cloud;
      setState(() {
        _savedTouchPresets = _encodeTouchPresets(_customTouchPresets(visible));
        _touchPresets = _withDeviceTouchPresets(visible, activeId);
        _touchActiveId = activeId;
        if (enabled != null) _touchEnabled = enabled;
        if (gameMode != null) _touchGameMode = gameMode;
      });
      if (scope != null && _touchCloudPaged && (activeChanged || enabled == true) &&
          custom.any((preset) => preset.id == activeId)) {
        unawaited(_touchAccountService.markTouchLayoutUsed(scope, activeId, recordUsage: _touchEnabled));
      }
      await _cacheTouchLayouts();
      return true;
    } catch (_) {
      if (mounted) _showTouchNotice(context.l10n.touchLayoutsSaveFailed);
      return false;
    } finally {
      if (mounted) setState(() => _touchBusy = false);
    }
  }

  List<TouchLayoutPreset> get _unimportedLocalTouchPresets {
    final existing = _touchPresets.map((preset) => preset.id).toSet();
    return _localTouchPresets
        .where((preset) => !existing.contains(preset.id))
        .map(
          (preset) => preset.duplicate(
            id: 'local-${sha256.convert(utf8.encode(preset.id))}',
          ),
        )
        .where((preset) => !existing.contains(preset.id))
        .toList();
  }

  void _importLocalTouchPresets() {
    final local = _unimportedLocalTouchPresets;
    if (local.isNotEmpty) {
      unawaited(
        _saveTouchLayouts([..._touchPresets, ...local], local.first.id),
      );
    }
  }

  Future<void> _applyTouchEditing() async {
    if (await _saveTouchLayouts(_touchPresets, _touchActiveId) && mounted) {
      _setTouchEditing(false);
    }
  }

  Future<bool> _discardTouchEditing() async {
    if (_touchBusy || _touchDiscardPrompt) return false;
    final original = _touchOriginalButtons;
    if (original != null && !identical(original, _activeTouchButtons)) {
      _touchDiscardPrompt = true;
      try {
        final discard = await showMiuixConfirmDialog(
          context: context,
          title: context.l10n.touchEditorDiscard,
          confirmLabel: context.l10n.touchEditorDiscardAction,
          destructive: true,
        );
        if (!mounted || !discard) return false;
      } finally {
        _touchDiscardPrompt = false;
      }
      _updateTouchButtons(original);
    }
    _setTouchEditing(false);
    return true;
  }

  void _editNewTouchLayout() {
    _closeTouchEditor();
    _closeTouchSchemePicker();
    _setTouchEditing(true, newPreset: true);
  }

  void _setTouchEditing(bool editing, {bool newPreset = false}) {
    if (!mounted ||
        _touchBusy ||
        (_touchEditing == editing && !newPreset) ||
        (editing &&
            !_touchPresets.any(
              (preset) => preset.id == _touchActiveId && !preset.builtIn,
            ))) {
      return;
    }
    setState(() {
      _touchEditing = editing;
      _touchOriginalButtons = editing ? _activeTouchButtons : null;
      _focusButtonId = null;
    });
    unawaited(_session.setLayoutEditorLandscape(editing));
  }

  void _updateTouchButtons(List<TouchButtonSpec> buttons) {
    if (_touchBusy || !mounted) return;
    final presets = _touchPresets
        .map(
          (preset) => preset.id == _touchActiveId && !preset.builtIn
              ? preset.copyWith(buttons: buttons)
              : preset,
        )
        .toList();
    if (_touchEditing) {
      setState(() => _touchPresets = presets);
    } else {
      unawaited(_saveTouchLayouts(presets, _touchActiveId));
    }
  }

  /// The rail's 键位 button is the panel's only toggle: there is no close icon
  /// inside the panel, so a second tap on the same rail button hides it.
  void _toggleTouchEditor() {
    if (!mounted) return;
    setState(() {
      _touchEditorOpen = !_touchEditorOpen;
      _focusButtonId = null;
      if (_touchEditorOpen) {
        _panelOpen = false;
        _touchSchemePickerOpen = false;
        _keyboardMode = KeyboardOverlayMode.none;
        _portMappingOpen = false;
      }
    });
  }

  void _closeTouchEditor() {
    if (!mounted || !_touchEditorOpen) return;
    setState(() {
      _touchEditorOpen = false;
      _focusButtonId = null;
    });
  }

  void _selectTouchButton(String? id) {
    if (!mounted || (!_touchEditorOpen && !_touchEditing)) return;
    setState(() => _focusButtonId = id);
  }

  void _toggleControlMode() {
    final cur = _session.settings;
    final nextMode = cur.controlMode == ControlMode.directTouch
        ? ControlMode.precisionMouse
        : ControlMode.directTouch;
    _updateSettings(cur.copyWith(controlMode: nextMode));
  }

  void _openPanel() {
    setState(() {
      _keyboardMode = KeyboardOverlayMode.none;
      _panelOpen = true;
      _touchEditorOpen = false;
      _touchSchemePickerOpen = false;
      _portMappingOpen = false;
      _focusButtonId = null;
    });
  }

  void _closePanel() {
    if (_panelOpen) setState(() => _panelOpen = false);
  }

  /// Opens the port mapping page; the control panel has already closed itself.
  void _openPortMapping() {
    if (!mounted) return;
    setState(() {
      _panelOpen = false;
      _touchEditorOpen = false;
      _touchSchemePickerOpen = false;
      _focusButtonId = null;
      _keyboardMode = KeyboardOverlayMode.none;
      _portMappingOpen = true;
    });
  }

  void _closePortMapping() {
    if (_portMappingOpen) setState(() => _portMappingOpen = false);
  }

  void _setKeyboardMode(KeyboardOverlayMode mode) {
    setState(() {
      if (mode != KeyboardOverlayMode.none) {
        _panelOpen = false;
        _touchEditorOpen = false;
        _touchSchemePickerOpen = false;
        _portMappingOpen = false;
        _focusButtonId = null;
      }
      _keyboardMode = mode;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = _session.settings;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_touchSchemePickerOpen) {
          _closeTouchSchemePicker();
          return;
        }
        if (_touchEditorOpen) {
          _closeTouchEditor();
          return;
        }
        if (_portMappingOpen) {
          _closePortMapping();
          return;
        }
        if (_panelOpen) {
          _closePanel();
          return;
        }
        if (_keyboardMode != KeyboardOverlayMode.none) {
          _setKeyboardMode(KeyboardOverlayMode.none);
          return;
        }
        if (_touchEditing) {
          await _discardTouchEditing();
          return;
        }
        await _exitSession();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            SessionView(
              controller: _session,
              signals: _signals,
              settings: settings,
              initialRailFolded: widget.request.extendedDisplay,
              panelOpen: _panelOpen,
              portMappingOpen: _portMappingOpen,
              onOpenPortMapping: _openPortMapping,
              onPowerAction: _canSendRemotePower ? _sendRemotePower : null,
              onClosePortMapping: _closePortMapping,
              keyboardMode: _keyboardMode,
              onOpenPanel: _openPanel,
              onClosePanel: _closePanel,
              onToggleControlMode: _toggleControlMode,
              onKeyboardModeChanged: _setKeyboardMode,
              onSettingsChanged: _updateSettings,
              onChangeExtendedDisplayResolution: widget.request.extendedDisplay
                  ? _changeExtendedDisplayResolution
                  : null,
              onToggleExtendedDisplayOrientation: widget.request.extendedDisplay
                  ? _toggleExtendedDisplayOrientation
                  : null,
              touchButtons: _activeTouchButtons,
              touchEnabled: _touchEnabled,
              onTouchEnabledChanged: (enabled) {
                if (!mounted) return;
                unawaited(
                  _saveTouchLayouts(
                    _touchPresets,
                    _touchActiveId,
                    enabled: enabled,
                  ),
                );
              },
              touchGameMode: _touchGameMode,
              touchEditing: _touchEditing,
              onTouchButtonsChanged: _updateTouchButtons,
              onTouchEditingChanged: _setTouchEditing,
              onOpenTouchEditor: _toggleTouchEditor,
              onSelectTouchButton: _selectTouchButton,
              selectedTouchButtonId: _focusButtonId,
              touchEditBusy: _touchBusy,
              onApplyTouchEditing: _applyTouchEditing,
              touchTapMode: _session.settings.touchTapMode,
              onTapModeChanged: (value) {
                if (!mounted) return;
                _updateSettings(
                  _session.settings.copyWith(touchTapMode: value),
                );
              },
              touchEditorOpen: _touchEditorOpen,
              onCloseTouchEditor: _closeTouchEditor,
              touchSchemePickerOpen: _touchSchemePickerOpen,
              onOpenTouchSchemePicker: _openTouchSchemePicker,
              activeTouchPresetName: _activeTouchPresetName,
              onDisconnect: _exitSession,
              onRetry: _startConnect,
            ),
            TouchSchemePickerOverlay(
              visible: _touchSchemePickerOpen,
              presets: _touchPresets,
              activeId: _touchActiveId,
              enabled: _touchEnabled,
              syncBusy: _touchBusy,
              cloudTotal: _touchCloudPaged ? _touchCloudTotal : null,
              onSelectPreset: _hotSwitchTouchPreset,
              onChanged: _saveTouchLayouts,
              onOpenEditor: _toggleTouchEditor,
              onStartEditing: () => _setTouchEditing(true),
              onEditNewPreset: _editNewTouchLayout,
              onImportCloud: _touchAccountScope == null ? null : _importCloudPreset,
              onImportLocal: _unimportedLocalTouchPresets.isEmpty
                  ? null
                  : _importLocalTouchPresets,
              onClose: _closeTouchSchemePicker,
            ),
            // Kept mounted so the panel can slide back into the rail when the
            // 键位 rail button is tapped again.
            TouchLayoutEditorSheet(
              visible: _touchEditorOpen,
              presets: _touchPresets,
              activeId: _touchActiveId,
              editing: _touchEditing,
              enabled: _touchEnabled,
              gameMode: _touchGameMode,
              onChanged: _saveTouchLayouts,
              onEditingChanged: _setTouchEditing,
              onEditNewPreset: _editNewTouchLayout,
              onEnabledChanged: (enabled) {
                if (!mounted) return;
                unawaited(
                  _saveTouchLayouts(
                    _touchPresets,
                    _touchActiveId,
                    enabled: enabled,
                  ),
                );
              },
              onGameModeChanged: (gameMode) {
                if (!mounted) return;
                unawaited(
                  _saveTouchLayouts(
                    _touchPresets,
                    _touchActiveId,
                    gameMode: gameMode,
                  ),
                );
              },
              onClose: _closeTouchEditor,
              onApply: _applyTouchEditing,
              syncBusy: _touchBusy,
              syncNotice: _touchNotice,
              onSync: _touchAccountScope == null ? null : _reloadTouchCloud,
              cloudTotal: _touchCloudPaged ? _touchCloudTotal : null,
              onPreviousCloudPage: _touchPageCursors.length > 1
                  ? () => _reloadTouchCloud(direction: -1)
                  : null,
              onNextCloudPage: _touchNextCursor != null
                  ? () => _reloadTouchCloud(direction: 1)
                  : null,
              onImportLocal: _unimportedLocalTouchPresets.isEmpty
                  ? null
                  : _importLocalTouchPresets,
              focusButtonId: _focusButtonId,
            ),
          ],
        ),
      ),
    );
  }
}

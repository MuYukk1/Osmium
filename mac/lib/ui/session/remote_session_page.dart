import 'dart:async';

import 'package:osmium_network/crash_reports.dart';
import 'package:osmium_network/session_hint.dart';
import 'package:osmium_network/remote_ink.dart';
import 'ink_labels.dart';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_glass/macos_glass.dart' show GlassTheme, GlassThemeData;
import 'package:macos_ui/macos_ui.dart';

import '../../core/strings.dart';
import '../../core/models/account_models.dart';
import '../../core/models/host_status.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/models/osmium_settings.dart';
import '../../core/models/remote_session_profile.dart';
import '../../services/account/account_service.dart';
import '../../services/session/host_session_controller.dart';
import '../../services/session/lock_pin.dart';
import '../../services/session/port_mapping_client.dart';
import '../../services/session/remote_session_controller.dart';
import '../../services/engine/platform_bridge.dart';
import '../../state/app_controller.dart';
import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import 'captcha_webview_page.dart';
import 'session_osd_overlay.dart';
import 'session_windows.dart';
import 'package:osmium_network/terminal_manager.dart';
import 'terminal_labels.dart';
import 'clipboard_session_status.dart';

/// Compensate for the local four-point Dock guard only where the picture
/// reaches the bottom of the Mac display. Preserve 1:1 mouse motion elsewhere.
double remotePointerY(
  double localY,
  double videoHeight,
  double? fullscreenHeight,
) {
  const inset = 4.0; // Matches setFullscreenEdgeGuard in OsmiumNativePlugin.
  const band = 32.0;
  final start = videoHeight - band;
  if (fullscreenHeight == null || start <= 0 || localY <= start) {
    return localY / videoHeight;
  }
  // The video is centered. A letterbox may already keep it above the guard.
  final bottomGap = (fullscreenHeight - videoHeight) / 2;
  if (bottomGap >= inset) return localY / videoHeight;
  final usable = band - inset + bottomGap.clamp(0.0, inset);
  final progress = ((localY - start) / usable).clamp(0.0, 1.0);
  return (start + band * progress) / videoHeight;
}

class NetworkQualityWarning extends StatelessWidget {
  const NetworkQualityWarning({
    super.key,
    required this.visible,
    required this.onDismiss,
  });

  final bool visible;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    const foreground = Color(0xFFFFD890);
    const style = TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w600);
    return Center(
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xE0241C12),
                  borderRadius: BorderRadius.all(Radius.circular(6)),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 4,
              children: [
                IgnorePointer(
                  child: Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: OsmiumText(
                        context.l10n.weakNetworkNotice,
                        textAlign: TextAlign.center,
                        style: style,
                      ),
                    ),
                  ),
                ),
                CupertinoButton(
                  color: const Color(0x24FFD890),
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  borderRadius: BorderRadius.circular(5),
                  onPressed: onDismiss,
                  child: OsmiumText(
                    context.l10n.dismissForSession,
                    textAlign: TextAlign.center,
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class RemoteSessionPage extends ConsumerStatefulWidget {
  const RemoteSessionPage({
    super.key,
    required this.request,
    this.controller,
    this.onViewingChanged,
    this.window,
    this.windowSettings,
    this.windowProfile,
    this.windowAccount,
    this.windowPeer,
  });

  final SessionConnectRequest request;
  final SessionWindowClient? window;
  final ValueChanged<bool?>? onViewingChanged;
  final OsmiumSettings? windowSettings;
  final RemoteSessionProfile? windowProfile;
  final AccountService? windowAccount;
  final AccountDeviceDto? windowPeer;

  /// Test seam (screenshot harness): used instead of a new controller.
  final RemoteSessionController? controller;

  @override
  ConsumerState<RemoteSessionPage> createState() => _RemoteSessionPageState();
}

class _RemoteSessionPageState extends ConsumerState<RemoteSessionPage> {
  late final RemoteSessionController _session;
  SessionHint? _hint;
  late final String _hintScope;
  final _focus = FocusNode();
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<void>? _closeRequest;
  StreamSubscription<bool>? _fullscreenEvents;
  StreamSubscription<bool>? _bossKeyEvents;
  AppController? get _app =>
      widget.window == null ? ref.read(appControllerProvider) : null;
  bool _windowActive = false;
  bool _hostLocked = false;
  bool _shellDialogOpen = false;
  bool _openedTerminal = false;
  PortMappingClient? _inlineShellMapper;
  bool get _windowAllowsControl => widget.window?.hostLocked != true;
  bool get _windowAcceptsInput =>
      !_shellDialogOpen &&
      _windowAllowsControl &&
      (widget.window?.focused ?? true);
  PortMappingClient? get _shellMapping => widget.window != null
      ? widget.window!.shellMapping
      : (_hostLocked ? null : _inlineShellMapper);
  HostSessionController? _host;
  bool Function()? _previousHostClipboardWatch;
  late final bool Function() _hostClipboardWatch;
  bool _fullScreen = false;
  bool _wasFullScreen = false;
  // Retain the user's position across mouse capture and fullscreen changes.
  final _controlPosition = ValueNotifier(const Alignment(1, -0.55));
  bool _closing = false;
  bool _confirmingWindowClose = false;
  bool _showClipboardStatus = true;
  bool _weakNetworkDismissed = false;
  bool _starting = false;
  ValueNotifier<bool>? _launchLifetime;
  Timer? _launchFailureExit;
  bool _hasStreamed = false;
  int _buttons = 0;
  Offset _scrollRemainder = Offset.zero;
  ({NativeVideoGeometryEvent geometry, int textureId})? _presentedFrame;
  NativeVideoGeometryEvent? _pendingGeometry;
  Timer? _geometryRetry;
  int? _fittedTexture;

  @override
  void initState() {
    super.initState();
    CrashReports.track(CrashActivity.sessionOpening);
    final window = widget.window;
    final app = _app;
    final settings = widget.windowSettings ?? app!.settings;
    _host = app?.host;
    final deviceId = widget.request.targetDeviceId;
    final profile = widget.windowProfile ?? app!.sessionProfileFor(deviceId);
    final account = widget.windowAccount ?? app!.accountService;
    final owner = (account.session?.userId, account.apiBaseUrl);
    _hintScope = SessionHint.scope(owner.$1, owner.$2);
    _session =
        (widget.controller ??
              RemoteSessionController(
                feedbackJournal: () => account.openFeedbackJournal(host: false),
                engine: ref.read(osmiumEngineProvider),
                platformBridge: ref.read(platformBridgeProvider),
                signaling: window?.signaling ?? app!.signaling,
                initialSettings: profile.apply(settings),
                host: app?.host,
                profile: profile,
                onProfileChanged: (p) async {
                  if (window != null) {
                    await window.call<void>('profile', p.toJson());
                  } else {
                    await app!.saveSessionProfile(deviceId, p);
                  }
                },
                refreshAuthToken: window != null
                    ? () => window.call<String>('token')
                    : app!.refreshLtokenForRemoteConnect,
                recoveryToken: window != null
                    ? () => window.call<String>('recoveryToken')
                    : () async => account.isLoggedIn &&
                            (account.session?.userId, account.apiBaseUrl) == owner
                        ? account.currentLtoken
                        : null,
                onDesktopWallpaperReceived: widget.request.lanPeer != null ? null : (id, bytes) async {
                  if (window != null) {
                    await window.call<void>('wallpaper', bytes);
                  } else {
                    await app!.saveDeviceWallpaper(id, bytes);
                  }
                },
                isClipboardLocked: () => !mounted || _closing || !_windowAllowsControl,
                isSessionFocused: () =>
                    mounted &&
                    !_closing &&
                    _windowAcceptsInput &&
                    _focus.hasFocus &&
                    WidgetsBinding.instance.lifecycleState ==
                        AppLifecycleState.resumed,
                lockPinStore: widget.request.sameAccount &&
                        deviceId.isNotEmpty &&
                        account.isLoggedIn
                    ? LockPinStore(account, deviceId)
                    : null,
                solveCaptcha: (challenge) async {
                  if (!mounted || _closing) return false;
                  final result = await Navigator.of(context)
                      .push<Map<String, dynamic>>(
                        CupertinoPageRoute(
                          builder: (_) => CaptchaWebViewPage(
                            challenge: challenge,
                            accountService: account,
                          ),
                        ),
                      );
                  return result != null;
                },
              ))
          ..addListener(_onSessionChanged);
    _previousHostClipboardWatch = _host?.shouldWatchClipboard;
    _hostClipboardWatch = () =>
        (_previousHostClipboardWatch?.call() ?? true) &&
        !_session.watchesLocalClipboard;
    _host?.shouldWatchClipboard = _hostClipboardWatch;
    if (app != null) {
      ref.listenManual(
        appControllerProvider.select(
          (app) => (
            limit: app.settings.clipboardInlineLimitMiB,
            warnings: app.settings.connectionWarnings,
            clipboard: app.settings.allowSessionClipboard,
          ),
        ),
        (_, options) => _session.applySettings(
          _session.settings.copyWith(
            clipboardInlineLimitMiB: options.limit,
            connectionWarnings: options.warnings,
            allowSessionClipboard: options.clipboard,
          ),
        ),
      );
    }
    _lifecycle = AppLifecycleListener(
      onInactive: _loseFocus,
      onHide: () {
        _loseFocus();
        _session.setSessionVisible(false);
      },
      onResume: () {
        _session.setWindowFocused(window?.focused ?? true);
        _session.setSessionVisible(true);
      },
    );
    if (window != null) {
      _closeRequest = window.closeRequests.stream.listen(
        (_) => unawaited(_requestWindowClose()),
      );
      _fullscreenEvents = window.fullScreenChanges.stream.listen(
        _updateFullScreen,
      );
      _bossKeyEvents = window.bossKeyHiddenChanges.stream.listen(
        _session.setBossKeyHidden,
      );
      window.addListener(_windowChanged);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _closing) return;
      window?.ready();
      final bridge = _session.platformBridge;
      _wasFullScreen = await bridge.beginSessionWindow();
      if (!mounted || _closing) return;
      final fullScreen =
          _wasFullScreen ||
          settings.sessionWindowMode == SessionWindowMode.fullScreen;
      if (fullScreen) await _setFullScreen(true);
      if (!mounted || _closing) return;
      await bridge.setPreventSleep(settings.keepAwake);
      if (mounted && !_closing) await _connect();
    });
  }

  void _syncInlineShellMapper(RemoteSessionController? session) {
    if (widget.window != null) return;
    final channel = _hostLocked ? null : session?.shellChannel;
    if (_inlineShellMapper?.channel == channel) return;
    final old = _inlineShellMapper;
    _inlineShellMapper = null;
    old?.dispose();
    if (channel != null) {
      _inlineShellMapper = PortMappingClient(channel, () {});
    }
  }

  bool? _reportedViewOnly;

  void _reportViewing() {
    if (widget.request.extendedDisplay || widget.request.lanPeer != null ||
        widget.request.fileTransferOnly) {
      return;
    }
    final active = !_closing && _session.phase == SessionPhase.streaming &&
        _session.hasReceivedFirstFrame && !_session.reconnecting;
    final viewOnly = active
        ? _session.viewOnly || !_session.hostStatus.inputAllowed || !_windowAllowsControl
        : null;
    if (_reportedViewOnly == viewOnly) return;
    _reportedViewOnly = viewOnly;
    widget.window?.setViewing(viewOnly);
    widget.onViewingChanged?.call(viewOnly);
  }

  void _onSessionChanged() {
    _reportViewing();
    widget.window?.syncMappings(_closing ? null : _session);
    _syncInlineShellMapper(_closing ? null : _session);
    widget.window?.setClipboardWatch(_session.watchesLocalClipboard);
    if (!_hasStreamed && _session.hasReceivedFirstFrame && !_closing && !widget.request.extendedDisplay) {
      final window = widget.window;
      if (window == null) {
        _hint = SessionHint(widget.request.targetDeviceId, _hintScope, _session.viewOnly, widget.request.lanPeer)..begin();
      } else {
        unawaited(window.call<void>('markActive', _session.viewOnly));
      }
    }
    if (!_openedTerminal && widget.request.openTerminal && _shellMapping != null && !_closing) {
      _openedTerminal = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closing) unawaited(_openShellAssistance());
      });
    }
    _hasStreamed |= _session.hasReceivedFirstFrame;
    if (_session.phase == SessionPhase.ended || _session.phase == SessionPhase.failed) {
      _releaseQuickLaunch();
      _hint?.finish();
      if (_hasStreamed) unawaited(widget.window?.call<void>('clearActive'));
    }
    if (_session.phase == SessionPhase.ended &&
        !_closing &&
        (widget.window == null || _hasStreamed)) {
      scheduleMicrotask(() {
        if (mounted) unawaited(_close());
      });
      return;
    }
    final toast = _session.toastMessage;
    if (!mounted || _closing || toast == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing || _session.toastMessage != toast) return;
      _session.clearToast();
      OsmiumToast.show(context, toast);
    });
  }

  void _releaseQuickLaunch() {
    final lifetime = _launchLifetime;
    if (lifetime == null) return;
    _launchLifetime = null;
    lifetime.value = true;
    lifetime.dispose();
    final window = widget.window;
    if (window != null) {
      window.onLaunchStage = null;
      unawaited(window.call<void>('cancelQuickLaunch'));
    }
  }

  void _launchFailed(String error) {
    if (!mounted || _closing) return;
    _session.showQuickLaunchProgress(appStrings.quickLaunchFailed, error, failed: true);
    _launchFailureExit = Timer(const Duration(seconds: 2), () {
      if (mounted && !_closing) unawaited(_close());
    });
  }

  Future<void> _connect() async {
    if (_starting) return;
    _starting = true;
    _scrollRemainder = Offset.zero;
    final app = _app;
    final window = widget.window;
    final request = widget.request;
    final name = window?.quickLaunchName ?? request.quickLaunch?.name;
    try {
      if (name != null) {
        _launchFailureExit?.cancel();
        final lifetime = _launchLifetime = ValueNotifier(false);
        final title = appStrings.launchingApp(name);
        void progress(String stage) {
          if (mounted && !_closing && !lifetime.value) {
            _session.showQuickLaunchProgress(title, stage);
          }
        }

        progress(appStrings.launchVerifying);
        String? error;
        if (window != null) {
          window.onLaunchStage = progress;
          final result = await window.call<String>('quickLaunch');
          window.onLaunchStage = null;
          if (result != '') error = result ?? appStrings.quickLaunchFailed;
        } else {
          final result = await app!.launchQuickApp(
            request.quickLaunch!,
            onStage: progress,
            cancelled: lifetime,
          );
          if (!result.ok) error = result.message;
        }
        if (!mounted || _closing || lifetime.value) return;
        if (error != null) return _launchFailed(error);
      }
      final token = request.lanPeer != null ? '' : window != null
          ? await window.call<String>('token') ?? ''
          : await app!.refreshLtokenForRemoteConnect() ??
                app.accountService.currentLtoken;
      if (!mounted || _closing) return;
      await _session.connect(request, ltoken: token);
      if (mounted && !_closing && request.lanPeer == null && _session.phase == SessionPhase.streaming) {
        if (window != null) {
          await window.call<void>('history');
        } else {
          await app!.recordConnectionHistory(
            deviceId: request.targetDeviceId,
            deviceName: request.targetDeviceName,
            sameAccount: request.sameAccount,
          );
        }
      }
    } catch (_) {
      if (name == null) rethrow;
      _launchFailed(appStrings.quickLaunchFailed);
    } finally {
      _starting = false;
    }
  }

  void _windowChanged() {
    _reportViewing();
    widget.window?.syncMappings(_closing ? null : _session);
    final window = widget.window!;
    if (_session.settings.clipboardInlineLimitMiB != window.clipboardLimitMiB ||
        _session.settings.connectionWarnings != window.connectionWarnings ||
        _session.settings.allowSessionClipboard != window.allowSessionClipboard) {
      _session.applySettings(
        _session.settings.copyWith(
          clipboardInlineLimitMiB: window.clipboardLimitMiB,
          connectionWarnings: window.connectionWarnings,
          allowSessionClipboard: window.allowSessionClipboard,
        ),
      );
    }
    final active = _windowAcceptsInput;
    if (active != _windowActive) {
      _windowActive = active;
      if (!active) _releaseInput();
      _session.setWindowFocused(active);
    }
    if (window.hostLocked != _hostLocked) {
      _hostLocked = window.hostLocked;
      if (_hostLocked && _session.pointerCaptureActive) {
        unawaited(_session.togglePointerCapture());
      }
      if (_session.settings.captureSystemKeys) {
        unawaited(
          _session.platformBridge.setSystemKeyCapture(
            !_hostLocked && !_session.viewOnly,
          ),
        );
      }
      if (mounted) setState(() {});
    }
  }

  void _loseFocus() {
    widget.window?.setClipboardWatch(false);
    _releaseInput();
    _session.setWindowFocused(false);
  }

  void _releaseInput() {
    _buttons = 0;
    _scrollRemainder = Offset.zero;
    _session.releaseHeldInput();
  }

  Future<void> _setFullScreen(bool enabled) async {
    await _session.platformBridge.setFullScreen(enabled);
    _updateFullScreen(enabled);
  }

  void _updateFullScreen(bool enabled) {
    if (mounted && !_closing && enabled != _fullScreen) {
      setState(() => _fullScreen = enabled);
    }
  }

  Future<void> _requestWindowClose() async {
    if (_closing || _confirmingWindowClose || !mounted) return;
    final window = widget.window!;
    final active = switch (_session.phase) {
      SessionPhase.idle || SessionPhase.failed || SessionPhase.ended => false,
      _ => true,
    };
    if (!window.confirmClose || !active) {
      await _close();
      return;
    }
    _confirmingWindowClose = true;
    try {
      final approved = await showOsmiumConfirm(
        context,
        title: appStrings.closeTheRemoteWindow,
        message: appStrings.closeRemoteWindowPrompt,
        confirmLabel: appStrings.closeAndDisconnect,
        cancelLabel: appStrings.actionCancel,
        destructive: true,
      );
      if (approved && mounted) await _close();
    } finally {
      _confirmingWindowClose = false;
      if (mounted && !_closing) window.cancelClose();
    }
  }

  Future<void> _openShellAssistance() async {
    final mapping = _shellMapping;
    if (mapping == null || _shellDialogOpen || _closing) return;
    _releaseInput();
    if (_session.pointerCaptureActive) {
      unawaited(_session.togglePointerCapture());
    }
    final restoreSystemKeys =
        _session.settings.captureSystemKeys && !_hostLocked && !_session.viewOnly;
    if (restoreSystemKeys) {
      unawaited(_session.platformBridge.setSystemKeyCapture(false));
    }
    setState(() => _shellDialogOpen = true);
    try {
      await openTerminals(
        context,
        () => mounted && !_closing && !_session.viewOnly && !_hostLocked ? _shellMapping?.terminals : null,
        terminalLabels(context),
      );
    } finally {
      if (mounted) {
        setState(() => _shellDialogOpen = false);
      } else {
        _shellDialogOpen = false;
      }
      if (restoreSystemKeys && !_closing && !_hostLocked && !_session.viewOnly) {
        unawaited(_session.platformBridge.setSystemKeyCapture(true));
      }
      if (mounted && !_closing) {
        _focus.requestFocus();
      }
    }
  }

  Future<void> _configureLockPin() async {
    final store = _session.lockPinStore;
    if (store == null || !_session.canConfigureLockPin) return;
    _session.cancelLockPin();
    try {
      final saved = await store.hasPin();
      final paused = saved && await store.isPaused();
      if (!mounted || _closing || !_session.canConfigureLockPin) return;
      final ctrl = TextEditingController();
      String? errorText;
      final l10n = context.l10n;
      final result = await showMacosSheet<String>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setSheetState) => MacosSheet(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    OsmiumText(
                      l10n.lockPinTitle,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    OsmiumText(
                      paused
                          ? l10n.lockPinPausedHint
                          : saved
                          ? l10n.lockPinSavedHint
                          : l10n.lockPinEmptyHint,
                      style: MacosTheme.of(ctx).typography.footnote.copyWith(
                        color: OsmiumMacTheme.secondaryText(ctx),
                      ),
                    ),
                    MacosTextField(
                      controller: ctrl,
                      autofocus: true,
                      obscureText: true,
                      maxLength: 127,
                      placeholder: l10n.lockPinPlaceholder,
                      onChanged: (_) {
                        if (errorText != null) {
                          setSheetState(() => errorText = null);
                        }
                      },
                      onSubmitted: (_) {
                        final pin = ctrl.text.trim();
                        if (!LockPinStore.valid(pin)) {
                          setSheetState(() => errorText = l10n.lockPinInvalid);
                          return;
                        }
                        Navigator.of(ctx).pop(pin);
                      },
                    ),
                    if (errorText != null)
                      OsmiumText(
                        errorText!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: OsmiumMacTheme.danger,
                        ),
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 8,
                      children: [
                        if (saved)
                          OsmiumButton(
                            secondary: true,
                            onPressed: () => Navigator.of(ctx).pop(''),
                            child: Text(l10n.actionDelete),
                          ),
                        OsmiumButton(
                          secondary: true,
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: Text(l10n.actionCancel),
                        ),
                        OsmiumButton(
                          onPressed: () {
                            final pin = ctrl.text.trim();
                            if (!LockPinStore.valid(pin)) {
                              setSheetState(
                                () => errorText = l10n.lockPinInvalid,
                              );
                              return;
                            }
                            Navigator.of(ctx).pop(pin);
                          },
                          child: Text(l10n.actionSave),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      ctrl.dispose();
      if (result == null || !mounted || _closing || !_session.canConfigureLockPin) {
        return;
      }
      if (result.isEmpty) {
        await store.remove();
        if (mounted && store.current) {
          OsmiumToast.show(context, context.l10n.lockPinRemoved);
        }
      } else {
        await store.save(result);
        if (mounted && store.current) {
          OsmiumToast.show(context, context.l10n.lockPinSaved);
        }
      }
    } catch (_) {
      if (mounted && !_closing) {
        OsmiumToast.show(context, context.l10n.lockPinKeychainError);
      }
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _reportViewing();
    _releaseQuickLaunch();
    widget.window?.syncMappings(null);
    _syncInlineShellMapper(null);
    try {
      _releaseInput();
      await _session.disconnect();
      await _session.platformBridge.setPreventSleep(false);
      if (widget.window == null) {
        await _session.platformBridge.setFullScreen(_wasFullScreen);
      }
    } finally {
      if (widget.window case final window?) {
        window.close();
      } else if (mounted) {
        final route = ModalRoute.of(context);
        final navigator = route?.navigator;
        if (route != null && navigator != null) {
          if (route.isCurrent) {
            navigator.pop();
          } else if (route.isActive) {
            navigator.removeRoute(route);
          }
        }
      }
    }
  }

  @override
  void dispose() {
    CrashReports.track(CrashActivity.sessionClosing);
    _launchFailureExit?.cancel();
    _releaseQuickLaunch();
    _geometryRetry?.cancel();
    unawaited(_closeRequest?.cancel());
    unawaited(_fullscreenEvents?.cancel());
    unawaited(_bossKeyEvents?.cancel());
    _controlPosition.dispose();
    widget.window?.syncMappings(null);
    _syncInlineShellMapper(null);
    widget.window?.removeListener(_windowChanged);
    widget.window?.setClipboardWatch(false);
    if (_host?.shouldWatchClipboard == _hostClipboardWatch) {
      _host?.shouldWatchClipboard = _previousHostClipboardWatch;
    }
    _lifecycle.dispose();
    _focus.dispose();
    _session.removeListener(_onSessionChanged);
    if (!_closing) unawaited(_session.platformBridge.setPreventSleep(false));
    _hint?.finish();
    _session.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (_session.inkBoard.draws || !_windowAcceptsInput ||
        !_session.hasReceivedFirstFrame ||
        _session.phase != SessionPhase.streaming ||
        _session.viewOnly) {
      return KeyEventResult.ignored;
    }
    final bossKey = widget.window?.bossKey ?? _session.settings.bossKey;
    if (bossKey.matchesEvent(event, HardwareKeyboard.instance)) {
      return KeyEventResult.handled;
    }
    final usage = event.physicalKey.usbHidUsage;
    if (usage >> 16 != 7) return KeyEventResult.ignored;
    _session.sendHidKey(usage, event is! KeyUpEvent);
    return KeyEventResult.handled;
  }

  void _move(PointerEvent event, Size video, double? fullscreenHeight) {
    if (!_windowAcceptsInput ||
        _session.pointerCaptureActive ||
        video.isEmpty) {
      return;
    }
    if (!_session.settings.absoluteMouse) {
      _session.sendRelativeMouse(event.delta.dx, event.delta.dy);
      return;
    }
    _session.sendAbsoluteMouse(
      event.localPosition.dx / video.width,
      remotePointerY(event.localPosition.dy, video.height, fullscreenHeight),
    );
  }

  void _updateButtons(int buttons) {
    if (!_windowAcceptsInput) return;
    final map = [
      kPrimaryMouseButton,
      kMiddleMouseButton,
      kSecondaryMouseButton,
      kBackMouseButton,
      kForwardMouseButton,
    ];
    for (var i = 0; i < map.length; ++i) {
      if (((_buttons ^ buttons) & map[i]) == 0) continue;
      var button = i + 1;
      if (_session.settings.swapMouseButtons) {
        if (button == 1) {
          button = 3;
        } else if (button == 3) {
          button = 1;
        }
      }
      _session.sendMouseButton(button, buttons & map[i] != 0);
    }
    _buttons = buttons;
  }

  void _scroll(Offset delta) {
    if (!_windowAcceptsInput ||
        _closing ||
        _session.phase != SessionPhase.streaming ||
        _session.viewOnly) {
      _scrollRemainder = Offset.zero;
      return;
    }
    final platform = _session.hostStatus.platform;
    final windowsHost = platform.isEmpty || platform == 'windows';
    final pointsPerStep = windowsHost ? 40.0 : 1.0;
    final unitsPerStep = windowsHost ? 120 : 1;
    final maxSteps = windowsHost ? 127 : 32767;
    final sign = _session.settings.reverseScroll ? -1 : 1;
    _scrollRemainder += Offset(delta.dx * sign, -delta.dy * sign);
    final stepsX = (_scrollRemainder.dx / pointsPerStep).truncate();
    final stepsY = (_scrollRemainder.dy / pointsPerStep).truncate();
    if (stepsX == 0 && stepsY == 0) return;
    _scrollRemainder -= Offset(pointsPerStep * stepsX, pointsPerStep * stepsY);
    _session.sendMouseWheel(
      dx: stepsX.clamp(-maxSteps, maxSteps) * unitsPerStep,
      dy: stepsY.clamp(-maxSteps, maxSteps) * unitsPerStep,
    );
  }

  MouseCursor _remoteMouseCursor() {
    if (_session.pointerCaptureActive) return SystemMouseCursors.none;
    if (_session.viewOnly ||
        !_session.settings.absoluteMouse ||
        _session.hostStatus.requiresSecureDesktopInput) {
      return MouseCursor.defer;
    }
    return switch (_session.remoteCursorShape) {
      0 => SystemMouseCursors.none,
      32513 => SystemMouseCursors.text,
      32514 => SystemMouseCursors.wait,
      32515 => SystemMouseCursors.precise,
      32516 => SystemMouseCursors.resizeUp,
      32640 => SystemMouseCursors.move,
      32642 => SystemMouseCursors.resizeUpLeftDownRight,
      32643 => SystemMouseCursors.resizeUpRightDownLeft,
      32644 => SystemMouseCursors.resizeLeftRight,
      32645 => SystemMouseCursors.resizeUpDown,
      32646 => SystemMouseCursors.move,
      32648 => SystemMouseCursors.forbidden,
      32649 => SystemMouseCursors.click,
      32650 => SystemMouseCursors.progress,
      32651 => SystemMouseCursors.help,
      32652 || 32653 => SystemMouseCursors.click,
      _ => SystemMouseCursors.basic,
    };
  }

  void _presentAfterLayout(NativeVideoGeometryEvent geometry) {
    if (identical(_pendingGeometry, geometry)) return;
    _geometryRetry?.cancel();
    _pendingGeometry = geometry;

    bool current() =>
        mounted &&
        !_closing &&
        _session.textureId == geometry.textureId &&
        identical(_session.videoGeometry, geometry);

    Future<void> present(int attempt) async {
      if (!current()) return;
      final shouldFit =
          _fittedTexture != geometry.textureId &&
          !_fullScreen &&
          !_session.isExtendedDisplay &&
          _session.settings.sessionWindowMode != SessionWindowMode.fullScreen;
      final bridge = _session.platformBridge;
      final textureId = await bridge.presentVideoGeometry(
        geometry,
        fitToolbarHeight: shouldFit ? 46 : null,
      );
      if (!current()) return;
      if (textureId == null) {
        // Frames of the same size replace the pending buffer without a new event.
        if (attempt < 3) {
          _geometryRetry = Timer(
            Duration(milliseconds: 50 << attempt),
            () => present(attempt + 1),
          );
        } else {
          // Let the next session refresh retry even if the frame size hasn't changed.
          _pendingGeometry = null;
        }
        return;
      }
      if (shouldFit) _fittedTexture = geometry.textureId;
      setState(() {
        _presentedFrame = (geometry: geometry, textureId: textureId);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_closing &&
            identical(_presentedFrame?.geometry, geometry)) {
          unawaited(bridge.discardSupersededVideoTextures(geometry));
        }
      });
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => present(0));
  }

  Widget _video(BuildContext context) {
    final surface = _session.textureId;
    if (!_session.hasReceivedFirstFrame || surface == null) {
      return const SizedBox.shrink();
    }
    final next = _session.videoGeometry;
    final presented = _presentedFrame;
    final visible = presented?.geometry.textureId == surface ? presented : null;
    final switching = next != null && !identical(next, visible?.geometry);
    if (switching) {
      _presentAfterLayout(next);
      if (visible == null) return const SizedBox.shrink();
    }
    final geometry = visible?.geometry;
    final status = _session.hostStatus;
    final stats = _session.stats;
    final width =
        geometry?.width ??
        (stats.videoWidth > 0 ? stats.videoWidth : status.streamWidth);
    final height =
        geometry?.height ??
        (stats.videoHeight > 0 ? stats.videoHeight : status.streamHeight);
    return Center(
      child: AspectRatio(
        aspectRatio: width > 0 && height > 0 ? width / height : 16 / 9,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            final fullscreenHeight = Platform.isMacOS && _fullScreen
                ? MediaQuery.sizeOf(context).height
                : null;
            return Focus(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: _key,
              onFocusChange: (focused) {
                if (!focused) _releaseInput();
                widget.window?.setClipboardWatch(
                  _session.watchesLocalClipboard,
                );
              },
              child: Stack(fit: StackFit.expand, children: [
                MouseRegion(
                cursor: _remoteMouseCursor(),
                child: IgnorePointer(
                  ignoring: switching,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerHover: (e) => _move(e, size, fullscreenHeight),
                    onPointerMove: (e) {
                      _move(e, size, fullscreenHeight);
                      _updateButtons(e.buttons);
                    },
                    onPointerDown: (e) {
                      _focus.requestFocus();
                      _move(e, size, fullscreenHeight);
                      _updateButtons(e.buttons);
                    },
                    onPointerUp: (e) => _updateButtons(e.buttons),
                    onPointerCancel: (_) => _releaseInput(),
                    onPointerSignal: (e) {
                      if (e is PointerScrollEvent) _scroll(e.scrollDelta);
                    },
                    onPointerPanZoomUpdate: (e) {
                      if (e.panDelta != Offset.zero) _scroll(-e.panDelta);
                    },
                    child: RepaintBoundary(
                      child: Texture(textureId: visible?.textureId ?? surface),
                    ),
                  ),
                ),
              ),
              if (!switching) RemoteInkPad(board: _session.inkBoard),
              ]),
            );
          },
        ),
      ),
    );
  }

  Widget _item(
    String title,
    VoidCallback? action, {
    bool selected = false,
    IconData? icon,
    bool destructive = false,
  }) => material.MenuItemButton(
    onPressed: action,
    style: destructive && _fullScreen
        ? const material.ButtonStyle(
            foregroundColor: WidgetStatePropertyAll(Color(0xffb42333)),
            iconColor: WidgetStatePropertyAll(Color(0xffb42333)),
          )
        : null,
    leadingIcon: selected
        ? Icon(
            CupertinoIcons.check_mark,
            size: 16,
            color: _fullScreen
                ? OsmiumMacTheme.brandLight
                : OsmiumMacTheme.brand(context),
          )
        : icon == null
        ? null
        : Icon(icon, size: 16),
    child: Text(title),
  );

  Widget _submenu(String label, IconData icon, List<Widget> children) =>
      material.SubmenuButton(
        leadingIcon: Icon(
          icon,
          size: 16,
          color: _fullScreen ? const Color(0xff256099) : null,
        ),
        menuChildren: children,
        child: Text(label),
      );

  static const _panelWidth = 202.0;
  static const _panelPadding = 6.0;

  Widget _controlCenter(List<Widget> menu) {
    final dark = !_fullScreen && OsmiumMacTheme.isDark(context);
    final brand = _fullScreen
        ? const Color(0xff0067c0)
        : OsmiumMacTheme.brand(context);
    final theme = material.ThemeData(
      visualDensity: material.VisualDensity.compact,
      materialTapTargetSize: material.MaterialTapTargetSize.shrinkWrap,
      colorScheme: material.ColorScheme.fromSeed(
        seedColor: brand,
        brightness: dark ? Brightness.dark : Brightness.light,
      ),
      menuTheme: material.MenuThemeData(
        style: material.MenuStyle(
          minimumSize: WidgetStatePropertyAll(
            Size(_fullScreen ? _panelWidth : 222, 0),
          ),
          elevation: _fullScreen ? const WidgetStatePropertyAll(12) : null,
          surfaceTintColor: const WidgetStatePropertyAll(Color(0x00000000)),
          backgroundColor: WidgetStatePropertyAll(
            _fullScreen
                ? const Color(0xffffffff)
                : dark
                ? const Color(0xff2c2c2c)
                : const Color(0xfffafafa),
          ),
          padding: WidgetStatePropertyAll(
            EdgeInsets.all(_fullScreen ? _panelPadding : 4),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              side: BorderSide(
                color: _fullScreen
                    ? const Color(0x24193450)
                    : OsmiumMacTheme.cardStroke(context),
              ),
              borderRadius: BorderRadius.circular(_fullScreen ? 16 : 8),
            ),
          ),
        ),
      ),
      menuButtonTheme: material.MenuButtonThemeData(
        style: material.ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size(0, _fullScreen ? 42 : 34)),
          shape: _fullScreen
              ? WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                )
              : null,
          overlayColor: _fullScreen
              ? WidgetStateProperty.resolveWith(
                  (states) =>
                      states.contains(WidgetState.hovered) ||
                          states.contains(WidgetState.focused)
                      ? const Color(0x160067c0)
                      : null,
                )
              : null,
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12),
          ),
          textStyle: WidgetStatePropertyAll(
            MacosTheme.of(context).typography.body.copyWith(fontSize: 14),
          ),
        ),
      ),
    );
    final anchor = material.MenuAnchor(
      consumeOutsideTap: _fullScreen,
      alignmentOffset: const Offset(0, 4),
      style: _fullScreen
          ? const material.MenuStyle(
              fixedSize: WidgetStatePropertyAll(
                Size(_panelWidth, double.infinity),
              ),
            )
          : null,
      menuChildren: menu,
      builder: (context, controller, _) {
        void toggle() {
          if (controller.isOpen) {
            controller.close();
          } else if (_fullScreen) {
            // Open toward the center so the panel never covers the gear.
            final dx = _controlPosition.value.x > 0
                ? -_panelWidth - 10
                : FloatingSessionControl._size + 10;
            controller.open(position: Offset(dx, 0));
          } else {
            controller.open();
          }
        }

        if (_fullScreen) {
          return _FloatingControlButton(
            open: controller.isOpen,
            onPressed: toggle,
          );
        }
        return OsmiumButton(
          secondary: true,
          onPressed: toggle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              const Icon(CupertinoIcons.slider_horizontal_3, size: 14),
              Text(context.l10n.controlCenter),
            ],
          ),
        );
      },
    );
    return material.Theme(
      data: theme,
      child: _fullScreen
          ? FloatingSessionControl(position: _controlPosition, child: anchor)
          : anchor,
    );
  }

  void _settings(OsmiumSettings settings) {
    settings = settings.copyWith(
      allowSessionClipboard: _session.settings.allowSessionClipboard,
      connectionWarnings: _session.settings.connectionWarnings,
    );
    final changed = RemoteSessionProfile.diff(_session.settings, settings);
    _session.applySettings(settings, updateVideo: true);
    if (changed.isEmpty) return;
    _session.profile.settings.addAll(changed);
    if (widget.window case final window?) {
      unawaited(window.call<void>('profile', _session.profile.toJson()));
      unawaited(window.call<void>('settings', changed));
    } else {
      final app = _app!;
      unawaited(
        app.saveSessionProfile(widget.request.targetDeviceId, _session.profile),
      );
      unawaited(app.updateSettingsFromSession(changed));
    }
  }

  Widget _toolbar() {
    if (_fullScreen && _session.pointerCaptureActive) {
      return const SizedBox.shrink();
    }
    Localizations.localeOf(context);
    final streaming =
        _session.phase == SessionPhase.streaming &&
        _session.hasReceivedFirstFrame;
    final s = _session.settings;
    final window = widget.window;
    final app = window == null ? ref.watch(appControllerProvider) : null;
    final peer = window != null
        ? widget.windowPeer
        : app!.findAccountDevice(widget.request.targetDeviceId);
    final status = _session.hostStatus;
    final macHost =
        status.platform == 'macos' ||
        (peer?.osVersion.toLowerCase().startsWith('macos') ?? false);
    final canPower =
        widget.request.sameAccount &&
        peer?.allowRemotePower == true &&
        !_session.viewOnly;
    final isExtended = _session.isExtendedDisplay;
    final displays = (streaming && !isExtended)
        ? status.displays
        : const <HostDisplayDto>[];
    String displayName(HostDisplayDto d) {
      if (status.sessionVirtualDisplay != null &&
          d.index == status.sessionVirtualDisplay!.index) {
        final label = status.sessionVirtualDisplay!.exclusive
            ? context.l10n.superScreen
            : context.l10n.sessionVirtualDisplay;
        return displays.length > 1 ? '${d.index + 1}. $label' : label;
      }
      final base = d.deviceName.trim().isNotEmpty
          ? d.deviceName.trim()
          : d.name.trim().isNotEmpty
          ? d.name.trim()
          : 'DISPLAY${d.index + 1}';
      return displays.length > 1 ? '${d.index + 1}. $base' : base;
    }

    String displayLabel(HostDisplayDto display) {
      final name = displayName(display);
      return display.width > 0 && display.height > 0
          ? '$name (${display.width}×${display.height})'
          : name;
    }

    String displayDescription(HostDisplayDto display, {bool includeRefresh = false}) {
      final name = '${displayName(display)}${display.isPrimary ? context.l10n.primary : ''}';
      if (display.width <= 0 || display.height <= 0) return name;
      final mode = includeRefresh && display.refreshRate > 0
          ? context.l10n.nativeDisplayResolution(display.width, display.height, display.refreshRate)
          : '${display.width}×${display.height}';
      return '$name - $mode';
    }

    Future<void> configureSessionVirtualDisplay({bool exclusive = false}) async {
      final vd = _session.sessionVirtualDisplay;
      if (!_session.canUseSessionVirtualDisplay || vd == null) return;
      if (!vd.ready) {
        OsmiumToast.show(context, context.l10n.virtualDisplayDriverRequired);
        return;
      }
      _releaseInput();
      if (_session.pointerCaptureActive) {
        unawaited(_session.togglePointerCapture());
      }
      final request = _session.request;
      final result = await showMacosSheet<({int width, int height, int refreshRate})>(
        context: context,
        barrierDismissible: true,
        builder: (_) => _SessionVirtualDisplaySheet(
          exists: vd.exists,
          exclusive: exclusive,
          initialWidth: vd.exists ? vd.width : 1920,
          initialHeight: vd.exists ? vd.height : 1080,
          initialRefreshRate: vd.exists ? vd.refreshRate : 60,
        ),
      );
      if (result == null || !mounted || _closing || request != _session.request) return;
      _session.requestSessionVirtualDisplay(
        exclusive: exclusive,
        width: result.width,
        height: result.height,
        refreshRate: result.refreshRate,
      );
    }

    Future<void> changeSignOut() async {
      final enable = !_session.signOutAfterSession;
      if (enable && !await showOsmiumConfirm(
        context,
        title: context.l10n.sessionSignOut,
        message: context.l10n.sessionSignOutConfirm,
        confirmLabel: context.l10n.actionConfirm,
        cancelLabel: context.l10n.actionCancel,
        destructive: true,
      )) {
        return;
      }
      if (!mounted || _closing || !_session.canSetSignOutAfterSession) return;
      _session.setSignOutAfterSession(enable);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (mounted && !_closing && _session.signOutPending) {
        OsmiumToast.show(context, context.l10n.sessionSignOutPending);
      }
    }

    Future<void> power(String command, String label) async {
      if (peer == null ||
          !await showOsmiumConfirm(
            context,
            title: context.l10n.confirmTargetAction(
              label,
              widget.request.targetDeviceName,
            ),
            confirmLabel: label,
            destructive: true,
          ) ||
          !mounted ||
          _closing ||
          _session.viewOnly) {
        return;
      }
      final (bool, String) result;
      if (window != null) {
        final data = await window.call<Map>('power', command);
        result = (
          data?['ok'] == true,
          data?['message'] as String? ?? appStrings.deviceUnavailable,
        );
      } else {
        final response = await app!.executeRemotePowerAction(peer, command);
        result = (response.ok, response.message);
      }
      if (mounted && !_closing) {
        OsmiumToast.show(
          context,
          result.$1 ? appStrings.remoteCommandSent(label) : result.$2,
        );
      }
    }

    final clipboard = _showClipboardStatus ? _session.clipboard : null;
    final clipboardStatus = clipboard == null
        ? null
        : ClipboardSessionStatus(
            key: ObjectKey(clipboard),
            clipboard: clipboard,
            paused: _session.clipboardSharingPaused,
            syncEnabled: s.shareClipboard,
            chooseFileDestination:
                _session.platformBridge.chooseClipboardFileDestination,
          );
    final sessionVd = (streaming && !isExtended && !_session.viewOnly)
        ? _session.sessionVirtualDisplay
        : null;
    final canUseSessionVd = _session.canUseSessionVirtualDisplay;
    final sysDisplay = (streaming && !isExtended && !_session.viewOnly)
        ? _session.systemDisplay
        : null;
    final showHostDisplaySettings =
        sysDisplay != null && sysDisplay.isValid && sysDisplay.hasAnySetting;
    final canChangeHostDisplay = _session.canChangeHostDisplay;
    String orientationLabel(int dmdoValue) => switch (
      HostSystemDisplayDto.clockwiseQuarterTurns(dmdoValue)
    ) {
      1 => context.l10n.rotateClockwise,
      2 => context.l10n.rotateHalfTurn,
      3 => context.l10n.rotateCounterclockwise,
      _ => context.l10n.rotateDefault,
    };
    final hasDisplayExtras = sessionVd != null || showHostDisplaySettings;
    final menu = <Widget>[
      if (streaming) ...[
        if (!isExtended && (displays.isNotEmpty || hasDisplayExtras))
          _submenu(context.l10n.displayMenu, CupertinoIcons.desktopcomputer, [
            for (final d in displays)
              _item(
                displayDescription(d),
                () => _session.switchDisplay(d.index),
                selected: status.activeDisplayIndex == d.index,
              ),
            if (displays.isNotEmpty && hasDisplayExtras)
              material.Divider(
                height: 9,
                color: _fullScreen ? const Color(0x18193450) : null,
              ),
            if (_session.hasSuperScreen && sessionVd != null)
              _submenu(
                context.l10n.superScreen,
                CupertinoIcons.desktopcomputer,
                [
                  _item(
                    sessionVd.exclusive
                        ? context.l10n.superScreenAdjust
                        : context.l10n.superScreenStart,
                    canUseSessionVd
                        ? () => configureSessionVirtualDisplay(exclusive: true)
                        : null,
                  ),
                  if (sessionVd.exclusive)
                    _item(
                      context.l10n.superScreenExit,
                      _session.sessionVirtualDisplayPending
                          ? null
                          : () => _session.removeSessionVirtualDisplay(),
                    ),
                ],
              ),
            if (sessionVd != null && sessionVd.standardSupported && !sessionVd.exclusive)
              _submenu(
                context.l10n.sessionVirtualDisplay,
                CupertinoIcons.rectangle_on_rectangle,
                [
                  _item(
                    sessionVd.exists
                        ? context.l10n.configureVirtualDisplay
                        : context.l10n.createVirtualDisplay,
                    canUseSessionVd ? configureSessionVirtualDisplay : null,
                  ),
                  if (sessionVd.exists)
                    _item(
                      context.l10n.removeVirtualDisplay,
                      canUseSessionVd
                          ? () => _session.removeSessionVirtualDisplay()
                          : null,
                      destructive: true,
                    ),
                ],
              ),
            if (showHostDisplaySettings)
              _submenu(
                context.l10n.hostDisplaySettings,
                CupertinoIcons.slider_horizontal_below_rectangle,
                [
                  if (sysDisplay.scales.isNotEmpty)
                    _submenu(
                      context.l10n.hostDisplayScale,
                      CupertinoIcons.zoom_in,
                      [
                        for (final scale in sysDisplay.scales)
                          _item(
                            '$scale%',
                            canChangeHostDisplay
                                ? () => _session.setHostDisplaySetting(
                                      HostDisplaySetting.scale,
                                      scale,
                                    )
                                : null,
                            selected: sysDisplay.scale == scale,
                          ),
                      ],
                    ),
                  if (sysDisplay.refreshRates.isNotEmpty)
                    _submenu(
                      context.l10n.hostDisplayRefreshRate,
                      CupertinoIcons.speedometer,
                      [
                        for (final hz in sysDisplay.refreshRates)
                          _item(
                            '$hz Hz',
                            canChangeHostDisplay
                                ? () => _session.setHostDisplaySetting(
                                      HostDisplaySetting.refreshRate,
                                      hz,
                                    )
                                : null,
                            selected: sysDisplay.refreshRate == hz,
                          ),
                      ],
                    ),
                  if (sysDisplay.orientations.length > 1)
                    _submenu(
                      context.l10n.hostDisplayOrientation,
                      CupertinoIcons.rotate_right,
                      [
                        for (final ori in sysDisplay.orientations)
                          _item(
                            orientationLabel(ori),
                            canChangeHostDisplay
                                ? () => _session.setHostDisplaySetting(
                                      HostDisplaySetting.orientation,
                                      ori,
                                    )
                                : null,
                            selected: sysDisplay.orientation == ori,
                          ),
                      ],
                    ),
                  if (sysDisplay.hdrSupported)
                    _item(
                      context.l10n.hostDisplayHdr,
                      canChangeHostDisplay
                          ? () => _session.setHostDisplaySetting(
                                HostDisplaySetting.hdr,
                                sysDisplay.hdrEnabled ? 0 : 1,
                              )
                          : null,
                      selected: sysDisplay.hdrEnabled,
                    ),
                ],
              ),
          ]),
        _submenu(context.l10n.quality, CupertinoIcons.slider_horizontal_3, [
          if (sessionVd?.exclusive != true) ...[
            _submenu(context.l10n.resolution, CupertinoIcons.rectangle_expand_vertical, [
              for (final (w, h) in OsmiumConstants.resolutionPresets)
                _item(
                  '$w×$h',
                  () => _settings(s.copyWith(desiredWidth: w, desiredHeight: h)),
                  selected: s.desiredHeight == h && s.desiredWidth == w,
                ),
            ]),
            _submenu(context.l10n.frameRateLimit, CupertinoIcons.speedometer, [
              for (final fps in OsmiumConstants.fpsPresets)
                _item(
                  '$fps FPS',
                  () => _settings(s.copyWith(desiredFps: fps)),
                  selected: s.desiredFps == fps,
                ),
            ]),
          ],
          if (!Platform.isLinux)
            _item(
              'HDR${status.hdr ? context.l10n.active : ''}',
              () => _settings(s.copyWith(enableHdr: !s.enableHdr)),
              selected: s.enableHdr,
            ),
          _item(
            'YUV 4:4:4'
            '${s.enableYuv444 && _session.stats.yuv420FallbackActive ? context.l10n.yuv444FallbackSuffix : status.yuv444 ? context.l10n.active : ''}',
            () => _settings(s.copyWith(enableYuv444: !s.enableYuv444)),
            selected: s.enableYuv444,
          ),
        ]),
        _submenu(context.l10n.mouseInput, material.Icons.mouse_outlined, [
          _item(
            _session.viewOnlyLocked
                ? context.l10n.viewOnlyReconnectForInput
                : (_session.viewOnly ? context.l10n.enableInput : context.l10n.viewOnly),
            _session.viewOnlyLocked
                ? null
                : () {
                    _releaseInput();
                    if (_session.pointerCaptureActive) {
                      unawaited(_session.togglePointerCapture());
                    }
                    _session.toggleViewOnly();
                  },
          ),
          _item(
            context.l10n.smartMouseMode,
            _session.viewOnly
                ? null
                : () => _settings(s.copyWith(smartMouse: !s.smartMouse)),
            selected: s.smartMouse,
          ),
          _item(
            _session.pointerCaptureActive
                ? context.l10n.releaseMouse
                : context.l10n.lockMouse,
            _session.viewOnly
                ? null
                : () {
                    _focus.requestFocus();
                    unawaited(_session.togglePointerCapture());
                  },
          ),
          _item(
            context.l10n.enterTextLabel,
            _session.viewOnly
                ? null
                : () async {
                    final text = await showOsmiumTextInput(
                      context,
                      title: appStrings.enterText,
                    );
                    if (text != null && mounted && !_closing) {
                      _session.sendUnicodeText(text);
                    }
                  },
          ),
        ]),
        if (!isExtended) ...[
          _submenu(context.l10n.audio, CupertinoIcons.speaker_2, [
            _item(
              _session.audioMuted ? context.l10n.unmute : context.l10n.mutedLabel,
              _session.toggleMute,
            ),
            ListenableBuilder(
              listenable: _session,
              builder: (context, _) {
                final vol = _session.audioVolumePercent;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                  child: SizedBox(
                    width: 196,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              context.l10n.outputVolume,
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text(
                              '$vol%',
                              style: const TextStyle(
                                fontSize: 12,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        material.Slider(
                          value: vol.toDouble(),
                          min: 0,
                          max: 100,
                          divisions: 100,
                          onChanged: (v) =>
                              _session.setAudioVolumePercent(v.round()),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (status.supportsSpeakerToggle)
              _item(
                _session.virtualSpeaker ? context.l10n.restoreHostSpeakers : context.l10n.muteHostSpeakers,
                _session.canToggleVirtualSpeaker
                    ? _session.toggleVirtualSpeaker
                    : null,
              ),
            if (status.supportsMic)
              _item(
                _session.micEnabled
                    ? context.l10n.turnOffMicrophone
                    : status.supportsVirtualMic
                    ? context.l10n.microphonePassthrough
                    : status.micMode == HostMicMode.playback
                    ? context.l10n.playMicrophoneAudioOnHost
                    : context.l10n.enableMicrophoneMayPlayOnHost,
                _session.canUseMic ? _session.toggleMicPassthrough : null,
              ),
          ]),
        ],
        _submenu(context.l10n.clipboard, CupertinoIcons.doc_on_clipboard, [
          if (_fullScreen && clipboardStatus != null) clipboardStatus,
          _item(
            context.l10n.clipboardSyncStatusLabel(''),
            () => setState(() => _showClipboardStatus = !_showClipboardStatus),
            selected: _showClipboardStatus,
          ),
          _item(
            context.l10n.sendClipboard,
            _session.canPushClipboard ? _session.pushLocalClipboard : null,
          ),
        ]),
        if (!isExtended) ...[
          _submenu(context.l10n.tools, CupertinoIcons.hammer, [
            if (status.allowPrivacyScreen)
              _item(
                status.privacyScreenActive ? context.l10n.disablePrivacyScreen : context.l10n.enablePrivacyScreen,
                _session.canTogglePrivacyScreen
                    ? _session.togglePrivacyScreen
                    : null,
              ),
            if (_session.canConfigureLockPin)
              _item(
                context.l10n.lockPinMenu,
                () => unawaited(_configureLockPin()),
              ),
            if (!_session.viewOnlyLocked)
              _item(
                _session.canSetSignOutAfterSession
                    ? context.l10n.sessionSignOut
                    : context.l10n.sessionSignOutUnavailable,
                _session.canSetSignOutAfterSession ? () => unawaited(changeSignOut()) : null,
                selected: _session.canSetSignOutAfterSession && _session.signOutAfterSession,
              ),
            _item(
              context.l10n.inkMode,
              streaming ? () async {
                _releaseInput();
                if (_session.pointerCaptureActive) await _session.togglePointerCapture();
                if (mounted && !_closing) _session.inkBoard.start();
              } : null,
            ),
            _item(
              context.l10n.termList,
              !_session.viewOnly && _shellMapping != null ? () => unawaited(_openShellAssistance()) : null,
            ),
            if (!macHost)
              _item(
                'Ctrl+Alt+Del',
                _session.viewOnly ? null : () => _session.sendSystemAction(1),
              ),
            _item(
              macHost ? context.l10n.activityMonitor : context.l10n.taskManager,
              _session.viewOnly ? null : () => _session.sendSystemAction(2),
            ),
            if (macHost)
              _item(
                context.l10n.lockLabel,
                _session.viewOnly ? null : () => _session.sendSystemAction(3),
              ),
            _item(
              context.l10n.powerRestart,
              canPower ? () => power('restart', context.l10n.restart) : null,
            ),
            _item(
              context.l10n.shutDownLabel,
              canPower ? () => power('shutdown', context.l10n.shutDown) : null,
            ),
          ]),
        ],
        _submenu(context.l10n.more, CupertinoIcons.ellipsis_circle, [
          _submenu(context.l10n.performanceOverlay, CupertinoIcons.chart_bar, [
            _item(
              context.l10n.off,
              () => _settings(s.copyWith(osdLevel: OsdLevel.off)),
              selected: s.osdLevel == OsdLevel.off,
            ),
            _item(
              context.l10n.compact,
              () => _settings(s.copyWith(osdLevel: OsdLevel.compact)),
              selected: s.osdLevel == OsdLevel.compact,
            ),
            _item(
              context.l10n.standardMode,
              () => _settings(s.copyWith(osdLevel: OsdLevel.standard)),
              selected: s.osdLevel == OsdLevel.standard,
            ),
            _item(
              context.l10n.detailsMode,
              () => _settings(s.copyWith(osdLevel: OsdLevel.detailed)),
              selected: s.osdLevel == OsdLevel.detailed,
            ),
          ]),
          _item(
            context.l10n.networkOsd,
            () => _settings(s.copyWith(showNetworkOsd: !s.showNetworkOsd)),
            selected: s.showNetworkOsd,
          ),
          if (s.showNetworkOsd)
            _submenu(context.l10n.networkOsdSize, CupertinoIcons.resize, [
              _item(
                context.l10n.networkOsdSmall,
                () => _settings(s.copyWith(networkOsdSize: NetworkOsdSize.small)),
                selected: s.networkOsdSize == NetworkOsdSize.small,
              ),
              _item(
                context.l10n.networkOsdMedium,
                () => _settings(s.copyWith(networkOsdSize: NetworkOsdSize.medium)),
                selected: s.networkOsdSize == NetworkOsdSize.medium,
              ),
              _item(
                context.l10n.networkOsdLarge,
                () => _settings(s.copyWith(networkOsdSize: NetworkOsdSize.large)),
                selected: s.networkOsdSize == NetworkOsdSize.large,
              ),
            ]),
          _item(
            context.l10n.osdPositionLocked,
            () => _settings(
              s.copyWith(osdPositionLocked: !s.osdPositionLocked),
            ),
            selected: s.osdPositionLocked,
          ),
          _item(
            context.l10n.osdPositionReset,
            s.osdPositionLocked || _session.osdLayout.isEmpty
                ? null
                : _session.resetOsdLayout,
          ),
        ]),
        if (!_fullScreen) const material.Divider(height: 9),
      ],
      if (_fullScreen)
        SizedBox(
          width: _panelWidth - 2 * _panelPadding,
          child: streaming
              ? const material.Divider(height: 9, color: Color(0x18193450))
              : null,
        ),
      _item(
        _fullScreen ? context.l10n.exitFullscreen : context.l10n.fullscreenLabel,
        () => _setFullScreen(!_fullScreen),
        icon: CupertinoIcons.fullscreen,
      ),
      _item(
        context.l10n.disconnectLabel,
        _close,
        icon: CupertinoIcons.power,
        destructive: true,
      ),
    ];

    if (_fullScreen) return _controlCenter(menu);
    final divider = OsmiumMacTheme.divider(context);
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: MacosTheme.of(context).canvasColor,
        border: Border(bottom: BorderSide(color: divider)),
      ),
      child: Row(
        children: [
          const Image(
            image: AssetImage('assets/images/osmium_logo.png'),
            width: 17,
            height: 17,
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: OsmiumText(
              widget.request.targetDeviceName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          if (isExtended) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: MacosTheme.of(context).primaryColor
                    .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
              child: OsmiumText(
                context.l10n.extendedDisplay,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: MacosTheme.of(context).primaryColor,
                ),
              ),
            ),
          ],
          const SizedBox(width: 14),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final d in displays) ...[
                    _DisplayTab(
                      label: displayLabel(d),
                      tooltip: displayDescription(d, includeRefresh: true),
                      selected: status.activeDisplayIndex == d.index,
                      onTap: () => _session.switchDisplay(d.index),
                    ),
                    Container(width: 1, height: 14, color: divider),
                  ],
                ],
              ),
            ),
          ),
          if (streaming && !isExtended && status.privacyScreenActive)
            Padding(
              padding: EdgeInsets.only(right: 8),
              child: OsmiumText(context.l10n.privacyScreen),
            ),
          if (streaming && status.screenLocked) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: OsmiumMacTheme.danger.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
              child: OsmiumText(
                context.l10n.screenLocked,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: OsmiumMacTheme.danger,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (clipboardStatus != null) ...[
            clipboardStatus,
            const SizedBox(width: 6),
          ],
          _controlCenter(menu),
        ],
      ),
    );
  }

  Widget _status() {
    final failed =
        _session.phase == SessionPhase.failed ||
        _session.phase == SessionPhase.ended;
    if (!failed && _session.hasReceivedFirstFrame) {
      return const SizedBox.shrink();
    }
    return SessionConnectionPanel(
      message: _session.statusText.isEmpty ? context.l10n.connectingLabel : _session.statusText,
      failed: failed,
      onRetry: _connect,
      onClose: _close,
    );
  }

  Widget _hud() {
    final transfer = _session.lastTransferProgress;
    final hasTransfer =
        transfer != null && !transfer.completed && !transfer.failed;
    if (!_session.pointerCaptureActive && !hasTransfer) {
      return const SizedBox.shrink();
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xA0000000),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: DefaultTextStyle(
          style: const TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 12,
            fontFamily: '.AppleSystemUIFont',
            fontFeatures: OsmiumMacTheme.tabular,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_session.pointerCaptureActive)
                OsmiumText(context.l10n.escReleasesTheMouse),
              if (hasTransfer)
                OsmiumText(
                  '${transfer.summaryName}  ${(transfer.progress * 100).round()}%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_close());
    },
    child: !_windowAllowsControl
        ? ColoredBox(
            color: Color(0xFF000000),
            child: Center(child: Text(context.l10n.sessionActionsPaused)),
          )
        : ColoredBox(
            color: const Color(0xFF000000),
            child: Column(
              children: [
                if (!_fullScreen)
                  ListenableBuilder(
                    listenable: _session,
                    builder: (_, _) => _toolbar(),
                  ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ListenableBuilder(
                        listenable: _session,
                        builder: (context, _) => _video(context),
                      ),
                      ListenableBuilder(
                        listenable: _session,
                        builder: (_, _) => _status(),
                      ),
                      RemoteInkBar(board: _session.inkBoard, labels: inkLabels(context)),
                      Positioned(
                        top: 12,
                        left: 12,
                        right: 12,
                        child: ListenableBuilder(
                          listenable: _session,
                          builder: (context, _) => NetworkQualityWarning(
                            visible: _session.settings.connectionWarnings &&
                                !_weakNetworkDismissed &&
                                _session.weakNetwork,
                            onDismiss: () => setState(() => _weakNetworkDismissed = true),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 12,
                        left: 12,
                        right: 12,
                        child: IgnorePointer(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ListenableBuilder(
                              listenable: _session,
                              builder: (_, _) => _hud(),
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: ListenableBuilder(
                          listenable: _session,
                          builder: (_, _) => SessionOsdOverlay(
                            stats: _session.stats,
                            readouts: _session.osdStats,
                            settings: _session.settings,
                            hasReceivedFirstFrame:
                                _session.hasReceivedFirstFrame,
                            pointerCaptureActive:
                                _session.pointerCaptureActive,
                            layout: _session.osdLayout,
                            onLayoutChanged: _session.updateOsdLayout,
                          ),
                        ),
                      ),
                      if (_fullScreen)
                        ListenableBuilder(
                          listenable: _session,
                          builder: (_, _) => _toolbar(),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
  );
}

class _FloatingControlButton extends StatefulWidget {
  const _FloatingControlButton({required this.open, required this.onPressed});
  final bool open;
  final VoidCallback onPressed;

  @override
  State<_FloatingControlButton> createState() => _FloatingControlButtonState();
}

class _FloatingControlButtonState extends State<_FloatingControlButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.open || _hovered || _pressed;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        onPointerDown: (_) => setState(() => _pressed = true),
        onPointerUp: (_) => setState(() => _pressed = false),
        onPointerCancel: (_) => setState(() => _pressed = false),
        child: AnimatedOpacity(
          key: const ValueKey('control-opacity'),
          opacity: active ? 1 : 0.4,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: const Color(0xffffffff),
              border: Border.all(
                color: active
                    ? const Color(0xff72b5f3)
                    : const Color(0xffc8d4df),
              ),
              boxShadow: [
                const BoxShadow(
                  color: Color(0x40142334),
                  blurRadius: 7,
                  offset: Offset(0, 2),
                ),
                if (active)
                  const BoxShadow(color: Color(0x405dbfff), blurRadius: 10),
              ],
            ),
            child: material.IconButton(
              key: const ValueKey('floating-control-center'),
              onPressed: widget.onPressed,
              style: material.IconButton.styleFrom(
                foregroundColor: const Color(0xff20354c),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
                padding: EdgeInsets.zero,
              ),
              icon: Icon(
                CupertinoIcons.gear_alt,
                size: 22,
                semanticLabel: context.l10n.controlCenter,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Only the button participates in hit testing. Even when docked against a
/// side, it leaves the edge free for games that pan the camera there.
class FloatingSessionControl extends StatelessWidget {
  const FloatingSessionControl({
    super.key,
    required this.position,
    required this.child,
  });

  final ValueNotifier<Alignment> position;
  final Widget child;
  static const _size = 38.0;

  @override
  Widget build(BuildContext context) => SafeArea(
    minimum: const EdgeInsets.all(16),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - _size;
        final height = constraints.maxHeight - _size;
        return ValueListenableBuilder(
          valueListenable: position,
          builder: (_, alignment, button) =>
              Align(alignment: alignment, child: button),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onPanUpdate: (event) {
              if (width <= 0 || height <= 0) return;
              final current = position.value;
              position.value = Alignment(
                (current.x + 2 * event.delta.dx / width).clamp(-1.0, 1.0),
                (current.y + 2 * event.delta.dy / height).clamp(-1.0, 1.0),
              );
            },
            child: SizedBox.square(dimension: _size, child: child),
          ),
        );
      },
    ),
  );
}

/// Windows browser-style display tab: selected tab gets a filled top-rounded
/// background that merges into the video below.
class _DisplayTab extends StatefulWidget {
  const _DisplayTab({
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_DisplayTab> createState() => _DisplayTabState();
}

class _DisplayTabState extends State<_DisplayTab> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final fill = widget.selected
        ? OsmiumMacTheme.cardStroke(context)
        : _hover
        ? OsmiumMacTheme.divider(context)
        : const Color(0x00000000);
    return MacosTooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            height: 32,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                const MacosIcon(CupertinoIcons.desktopcomputer, size: 13),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: OsmiumText(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionVirtualDisplaySheet extends StatefulWidget {
  const _SessionVirtualDisplaySheet({
    required this.exists,
    required this.exclusive,
    required this.initialWidth,
    required this.initialHeight,
    required this.initialRefreshRate,
  });

  final bool exists;
  final bool exclusive;
  final int initialWidth;
  final int initialHeight;
  final int initialRefreshRate;

  @override
  State<_SessionVirtualDisplaySheet> createState() =>
      _SessionVirtualDisplaySheetState();
}

class _SessionVirtualDisplaySheetState
    extends State<_SessionVirtualDisplaySheet> {
  late final TextEditingController _widthCtrl = TextEditingController(
    text: '${widget.initialWidth}',
  );
  late final TextEditingController _heightCtrl = TextEditingController(
    text: '${widget.initialHeight}',
  );
  late final TextEditingController _refreshCtrl = TextEditingController(
    text: '${widget.initialRefreshRate}',
  );
  String? _error;

  @override
  void dispose() {
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    _refreshCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final w = int.tryParse(_widthCtrl.text.trim());
    final h = int.tryParse(_heightCtrl.text.trim());
    final hz = int.tryParse(_refreshCtrl.text.trim());
    if (w == null ||
        h == null ||
        hz == null ||
        !(widget.exclusive
            ? HostSessionVirtualDisplayDto.isValidSuperMode(w, h, hz)
            : HostSessionVirtualDisplayDto.isValidMode(w, h, hz))) {
      setState(() => _error = widget.exclusive
          ? context.l10n.superScreenInvalid
          : context.l10n.virtualDisplayInvalidMode);
      return;
    }
    Navigator.pop(context, (width: w, height: h, refreshRate: hz));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final view = View.of(context);
    final size = view.display.size;
    final rate = view.display.refreshRate;
    final local = (size.width.toInt() & ~1, size.height.toInt() & ~1,
        rate.isFinite && rate >= 30 ? rate.round().clamp(30, 240) : 60);
    return OsmiumSheet(
      title: widget.exclusive
          ? (widget.exists ? l10n.superScreenAdjust : l10n.superScreenStart)
          : (widget.exists ? l10n.configureVirtualDisplay : l10n.createVirtualDisplay),
      width: 440,
      actions: [
        OsmiumButton(
          secondary: true,
          onPressed: () => Navigator.pop(context),
          child: OsmiumText(l10n.actionCancel),
        ),
        OsmiumButton(
          onPressed: _submit,
          child: OsmiumText(l10n.actionOk),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          OsmiumText(
            widget.exclusive ? l10n.superScreenHint : l10n.virtualDisplayLimits,
            style: TextStyle(
              fontSize: 12.5,
              color: OsmiumMacTheme.secondaryText(context),
            ),
          ),
          if (widget.exclusive)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final mode in {
                  if (HostSessionVirtualDisplayDto.isValidMode(local.$1, local.$2, local.$3)) local,
                  (1920, 1080, 60),
                  (1920, 1080, 120),
                  (2560, 1440, 180),
                  (3840, 2160, 144),
                })
                  OsmiumButton(
                    secondary: true,
                    onPressed: () {
                      final limit = HostSessionVirtualDisplayDto.maxPixelsPerSecond ~/ (mode.$1 * mode.$2);
                      _widthCtrl.text = mode.$1.toString();
                      _heightCtrl.text = mode.$2.toString();
                      _refreshCtrl.text = mode.$3.clamp(30, limit).toString();
                      setState(() => _error = null);
                    },
                    child: OsmiumText(mode == local
                        ? l10n.superScreenLocal
                        : '${mode.$2}p ${mode.$3} Hz'),
                  ),
              ],
            ),
          if (widget.exists && !widget.exclusive)
            OsmiumText(
              l10n.virtualDisplayAdjustHint,
              style: const TextStyle(
                fontSize: 12.5,
                color: OsmiumMacTheme.warning,
              ),
            ),
          Row(
            spacing: 10,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    OsmiumText(
                      l10n.virtualDisplayWidth,
                      style: const TextStyle(fontSize: 12),
                    ),
                    OsmiumField(
                      controller: _widthCtrl,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      onSubmitted: (_) => _submit(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    OsmiumText(
                      l10n.virtualDisplayHeight,
                      style: const TextStyle(fontSize: 12),
                    ),
                    OsmiumField(
                      controller: _heightCtrl,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      onSubmitted: (_) => _submit(),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              OsmiumText(
                l10n.virtualDisplayRefresh,
                style: const TextStyle(fontSize: 12),
              ),
              OsmiumField(
                controller: _refreshCtrl,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
          if (_error != null)
            OsmiumText(
              _error!,
              style: const TextStyle(
                fontSize: 12,
                color: OsmiumMacTheme.danger,
              ),
            ),
        ],
      ),
    );
  }
}

/// The connection and its startup use the same view in the remote window.
class SessionConnectionPanel extends StatelessWidget {
  const SessionConnectionPanel({
    super.key,
    required this.message,
    required this.failed,
    this.onRetry,
    required this.onClose,
  });

  final String message;
  final bool failed;
  final VoidCallback? onRetry;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            if (failed)
              const Icon(
                CupertinoIcons.exclamationmark_circle,
                size: 28,
                color: Color(0xFFFFAD80),
              )
            else
              const ProgressCircle(),
            if (failed)
              Text(
                context.l10n.connectionFailed,
                style: TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFD4D8DE)),
            ),
            // The connection panel sits on the dark video canvas in both themes.
            GlassTheme(
              data: GlassThemeData.dark(),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 8,
                children: [
                  if (failed && onRetry != null)
                    OsmiumButton(onPressed: onRetry, child: Text(context.l10n.actionRetry)),
                  OsmiumButton(
                    secondary: true,
                    onPressed: onClose,
                    child: Text(failed ? context.l10n.off : context.l10n.actionCancel),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

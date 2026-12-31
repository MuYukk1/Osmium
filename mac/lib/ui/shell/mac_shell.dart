import 'dart:async';
import 'dart:io' show FileSystemException, Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoIcons, CupertinoPageRoute;
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_message_center/osmium_message_center.dart';
import 'package:osmium_network/feedback_webview.dart';
import 'package:osmium_network/lan_network.dart' show LanPeer;

import '../../core/strings.dart';
import '../network/port_mapping_page.dart';
import '../theme/osmium_typography.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../services/network/mac_update_service.dart';
import '../../services/network/lan_host_service.dart';
import '../../services/session/host_session_controller.dart';
import '../../services/session/remote_session_controller.dart';
import '../../services/signaling/signaling_client.dart';
import '../../state/app_controller.dart';
import '../account/account_page.dart';
import '../account/feedback_sheet.dart';
import '../account/feedback_webview_page.dart';
import '../connect/connect_page.dart';
import '../devices/peer_device_page.dart';
import '../devices/local_device_page.dart';
import '../devices/lan_devices_page.dart';
import '../devices/device_annotations.dart';
import '../files/file_transfer_windows.dart';
import '../gamepad/gamepad_page.dart';
import '../quick_launch/quick_launch_page.dart';
import '../messages/message_center_page.dart';
import '../session/captcha_webview_page.dart';
import '../session/remote_session_page.dart';
import '../session/session_windows.dart';
import '../settings/settings_page.dart';
import '../shared/extended_display_invite_dialog.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_card.dart';
import 'shell_scope.dart';

final messageRequestProvider = Provider<MessageRequest>((ref) {
  final proxy = ref.read(appControllerProvider).signaling.proxy;
  return (uri, token, body) => fetchMessageJson(
    uri,
    body: body,
    token: token,
    version: OsmiumConstants.protocolVersion,
    createClient: proxy.createClient,
  );
});

/// Main window: Windows-client navigation (same-account devices, remote
/// assistance tools, account and settings in the footer) in the Windows sidebar order.
class MacShell extends ConsumerStatefulWidget {
  const MacShell({super.key, this.disableWallpaperTinting = false});

  final bool disableWallpaperTinting;

  @override
  ConsumerState<MacShell> createState() => _MacShellState();
}

class _MacShellState extends ConsumerState<MacShell>
    with WidgetsBindingObserver {
  final ScrollController _sideScrollController = ScrollController();
  ShellDestination _destination = ShellDestination.localDevice;
  late final FileTransferWindows _fileWindows;
  List<LanPeer> _lanPeers = const [];
  bool _sessionOpen = false;
  Map<String, bool> _viewOnlyByTarget = const {};

  void _viewingChanged(String deviceId, bool? viewOnly) {
    final id = DeviceIdentity.normalizeDeviceId(deviceId);
    if (!mounted || id.isEmpty || _viewOnlyByTarget[id] == viewOnly) return;
    setState(() {
      _viewOnlyByTarget = Map.of(_viewOnlyByTarget);
      if (viewOnly == null) {
        _viewOnlyByTarget.remove(id);
      } else {
        _viewOnlyByTarget[id] = viewOnly;
      }
    });
  }
  late final SessionWindows? _sessionWindows;
  bool get _hasSession => _sessionOpen || _sessionWindows?.isNotEmpty == true;
  StreamSubscription<void>? _unreachableSub;
  StreamSubscription<Map<String, dynamic>>? _messagesSub;
  StreamSubscription<AccountSessionData?>? _messageAccountSub;
  StreamSubscription<void>? _reviewSub;
  late final _reviews = AvatarReviewMonitor(
    refresh: () async {
      if (mounted && _account.isLoggedIn) await _account.fetchAccountStatus();
    },
    report: (state) {
      if (!mounted) return;
      OsmiumToast.show(context, switch (state) {
        'approved' => appStrings.avatarReviewApproved,
        'rejected' => appStrings.avatarReviewRejected,
        _ => appStrings.avatarReviewUnavailable,
      });
    },
  );
  late final _messageCenter = MessageCenter(
    baseUrl: () => _account.apiBaseUrl,
    userId: () => _account.isLoggedIn && _account.session?.locked == false
        ? _account.session?.userId
        : null,
    token: (force) async => await _account.ensureAuthenticated(forceRotate: force)
        ? _account.currentLtoken
        : '',
    language: () => Localizations.localeOf(context).languageCode,
    shareTitle: () => layoutShareTitle(context),
    rejection: (kind) {
      if (kind == 'layout_icon_rejected') {
        return (title: appStrings.layoutIconRejectedTitle, body: appStrings.layoutIconRejectedBody);
      }
      return (title: appStrings.avatarReviewRejectedTitle, body: appStrings.avatarReviewRejectedBody);
    },
    request: ref.read(messageRequestProvider),
    dismiss: (id) async {
      if (mounted) await ref.read(platformBridgeProvider).dismissMessageNotification(id);
    },
    notify: (message) => ref.read(platformBridgeProvider)
      .postMessageNotification(message.id, message.title, message.preview),
  );
  StreamSubscription<ExtendedDisplayInviteEvent>? _extDisplayInviteSub;
  bool _showingExtDisplayInvite = false;
  bool _unreachableShown = false;
  bool _checkingUpdate = false;
  bool _storageCaptchaOpen = false;
  late final _host = ref.read(appControllerProvider).host;
  late final LanHostService _lan;
  late final _account = ref.read(accountServiceProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final app = ref.read(appControllerProvider);
    _fileWindows = FileTransferWindows(app);
    _sessionWindows = Platform.isMacOS ? SessionWindows(app, onViewingChanged: _viewingChanged) : null;
    _lan = LanHostService(_host, () => app.identity.deviceName, _approveLan);
    _unreachableSub = app.serverUnreachable.listen((_) => _showUnreachable());
    _reviews.update(_account.session?.avatarReview ?? AvatarReview.none);
    _reviewSub = app.signaling.avatarReviewChanges.listen((_) => _reviews.request());
    _messageAccountSub = _account.sessionStream.listen((session) {
      _reviews.update(session?.avatarReview ?? AvatarReview.none);
      if (mounted) _messageCenter.accountChanged();
    });
    _messagesSub = app.signaling.messageCenterChanges.listen((change) {
      unawaited(_messageCenter.inboxChanged(change));
    });
    _extDisplayInviteSub = app.signaling.extendedDisplayInviteStream.listen((
      invite,
    ) {
      unawaited(_handleExtendedDisplayInvite(invite));
    });
    _host.confirmIncoming = _confirmIncoming;
    _account.solveReadCaptcha = _solveReadCaptcha;
    _account.mailDelivery.onRejected = _showMailRejection;
    _host.confirmPortMapping = _confirmPortMapping;
    _host.confirmShell = _confirmShell;
    _host.confirmSystemTerminal = _confirmSystemTerminal;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await app.initialize();
      if (!mounted) return;
      unawaited(_lan.initialize());
      _applyGamepadConfig();
      unawaited(_checkForUpdate());
      unawaited(_messageCenter.refresh());
    });
  }

  void _showMailRejection() {
    if (mounted) OsmiumToast.show(context, appStrings.mailRejected);
  }

  @override
  void dispose() {
    if (_account.mailDelivery.onRejected == _showMailRejection) {
      _account.mailDelivery.onRejected = null;
      _account.mailDelivery.cancel();
    }
    _lan.dispose();
    _fileWindows.dispose();
    _sideScrollController.dispose();
    _sessionWindows?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _unreachableSub?.cancel();
    _messagesSub?.cancel();
    _reviewSub?.cancel();
    _reviews.dispose();
    _messageAccountSub?.cancel();
    _messageCenter.dispose();
    _extDisplayInviteSub?.cancel();
    if (_host.confirmIncoming == _confirmIncoming) _host.confirmIncoming = null;
    if (_account.solveReadCaptcha == _solveReadCaptcha) {
      _account.solveReadCaptcha = null;
    }
    if (_host.confirmPortMapping == _confirmPortMapping) {
      _host.confirmPortMapping = null;
    }
    if (_host.confirmShell == _confirmShell) _host.confirmShell = null;
    if (_host.confirmSystemTerminal == _confirmSystemTerminal) _host.confirmSystemTerminal = null;
    super.dispose();
  }

  Future<bool> _solveReadCaptcha(AccountChallengeInfo challenge) async {
    if (!mounted || _storageCaptchaOpen) return false;
    _storageCaptchaOpen = true;
    try {
      final result = await Navigator.of(context).push<Map<String, dynamic>>(
        CupertinoPageRoute(
          builder: (_) => CaptchaWebViewPage(
            challenge: challenge,
            accountService: _account,
          ),
        ),
      );
      return mounted && result != null;
    } finally {
      _storageCaptchaOpen = false;
    }
  }

  Future<void> _handleExtendedDisplayInvite(
    ExtendedDisplayInviteEvent invite,
  ) async {
    final app = ref.read(appControllerProvider);
    bool canAcceptInvite() =>
        !_hasSession &&
        !_host.windowLocked &&
        !_host.isControlledByDevice(invite.hostDeviceId);

    if (!mounted || _showingExtDisplayInvite || !canAcceptInvite()) {
      app.signaling.sendExtendedDisplayInviteReply(
        inviteId: invite.inviteId,
        hostDeviceId: invite.hostDeviceId,
        accepted: false,
        reason: 'BUSY',
      );
      return;
    }
    _showingExtDisplayInvite = true;
    try {
      await ref.read(platformBridgeProvider).showMainWindow();
      if (!mounted) return;
      final accepted = await showExtendedDisplayInviteDialog(context, invite);
      if (!mounted) return;
      if (!accepted || !canAcceptInvite()) {
        app.signaling.sendExtendedDisplayInviteReply(
          inviteId: invite.inviteId,
          hostDeviceId: invite.hostDeviceId,
          accepted: false,
          reason: accepted ? 'BUSY' : 'USER_DECLINED',
        );
        return;
      }
      final spec = RemoteSessionController.resolveNativeExtendedDisplaySpec();
      app.signaling.sendExtendedDisplayInviteReply(
        inviteId: invite.inviteId,
        hostDeviceId: invite.hostDeviceId,
        accepted: true,
        displaySpec: {
          'width': spec.width,
          'height': spec.height,
          'refreshRate': spec.refreshRate,
        },
      );
      await _openSession(
        SessionConnectRequest(
          targetDeviceId: invite.hostDeviceId,
          targetDeviceName: invite.hostDeviceName,
          sameAccount: true,
          extendedDisplay: true,
          extendedDisplayWidth: spec.width,
          extendedDisplayHeight: spec.height,
          extendedDisplayRefreshRate: spec.refreshRate,
          extendedDisplayInviteId: invite.inviteId,
        ),
      );
    } finally {
      _showingExtDisplayInvite = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final app = ref.read(appControllerProvider);
    if (state == AppLifecycleState.resumed) {
      app.setAppLifecycleState(true);
      unawaited(app.onAppResumed());
      unawaited(_messageCenter.refresh());
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      app.setAppLifecycleState(false);
    }
  }

  void _applyGamepadConfig() {
    final s = ref.read(appControllerProvider).settings;
    unawaited(
      ref
          .read(platformBridgeProvider)
          .configureGamepad(
            swapFaceButtons: s.swapFaceButtons,
            background: s.backgroundGamepad,
          ),
    );
  }

  Future<void> _showUnreachable() async {
    if (_unreachableShown || !mounted) return;
    _unreachableShown = true;
    final retry = await showOsmiumConfirm(
      context,
      title: appStrings.serverUnreachableTitle,
      confirmLabel: appStrings.actionRetry,
    );
    _unreachableShown = false;
    if (retry && mounted) ref.read(appControllerProvider).retrySignaling();
  }

  /// Windows `ConfirmIncomingConnectionOnUiAsync`.
  Future<bool> _confirmIncoming(
    IncomingConnectEvent request,
    bool viewOnly,
  ) async {
    final closed = request.sessionId.startsWith('LAN:') ? _host.lanSessionClosed : null;
    await ref.read(platformBridgeProvider).showMainWindow();
    if (!mounted) return false;
    if (closed != null && _host.controllerRequest != request) return false;
    final ip = request.observedClientIp.isEmpty
        ? appStrings.unknown
        : request.observedClientIp;
    return showOsmiumConfirm(
      context,
      title: viewOnly ? appStrings.viewRequest : appStrings.incomingRemoteControlRequest,
      dismissOn: closed,
      message: appStrings.incomingConnectionPrompt(request.clientName, DeviceIdentity.formatDeviceId(request.clientId), viewOnly ? appStrings.viewThisScreen : appStrings.controlThisDevice, ip),
      confirmLabel: appStrings.allowLabel,
      cancelLabel: appStrings.deny,
    );
  }

  Future<bool> _approveLan(String name, String address, String code, Future<void> closed) async {
    if (!mounted || _hasSession || !_host.canAcceptConnection) return false;
    await ref.read(platformBridgeProvider).showMainWindow();
    if (!mounted || _hasSession || !_host.canAcceptConnection) return false;
    return showLanPairing(context, name, address, code, closed, incoming: true);
  }

  void _navigate(ShellDestination d) {
    if (d == ShellDestination.messages) unawaited(_messageCenter.enter());
    if (d == _destination) return;
    setState(() => _destination = d);
  }

  Future<bool> _confirmPortMapping(
    IncomingConnectEvent request,
    String address,
    int port,
  ) async {
    await ref.read(platformBridgeProvider).showMainWindow();
    if (!mounted) return false;
    final device = request.clientName.isNotEmpty
        ? request.clientName
        : DeviceIdentity.formatDeviceId(request.clientId);
    final target = address.contains(':')
        ? '[$address]:$port'
        : '$address:$port';
    return showOsmiumConfirm(
      context,
      title: appStrings.allowPortMapping,
      message: appStrings.portAccessPrompt(device, target),
      confirmLabel: appStrings.allowMapping,
      cancelLabel: appStrings.deny,
    );
  }

  Future<bool> _confirmSystemTerminal(IncomingConnectEvent request, Future<void> closed) async {
    final dismiss = closed.timeout(const Duration(seconds: 55), onTimeout: () {});
    await ref.read(platformBridgeProvider).showMainWindow();
    if (!mounted || _host.controllerRequest != request) return false;
    return showOsmiumConfirm(
      context,
      dismissOn: dismiss,
      title: appStrings.termAdminHost,
      message: appStrings.termAdminPrompt,
      confirmLabel: appStrings.termAdminHost,
      cancelLabel: appStrings.deny,
    );
  }

  Future<bool> _confirmShell(IncomingConnectEvent request, Future<void> closed) async {
    final dismiss = closed.timeout(const Duration(seconds: 55), onTimeout: () {});
    await ref.read(platformBridgeProvider).showMainWindow();
    if (!mounted || _host.controllerRequest != request) return false;
    final device = request.clientName.isNotEmpty
        ? request.clientName
        : DeviceIdentity.formatDeviceId(request.clientId);
    return showOsmiumConfirm(
      context,
      dismissOn: dismiss,
      title: appStrings.allowRemoteShellAssistance,
      message: '${appStrings.terminalAccessPrompt(device)}\n\n${appStrings.termAuth}',
      confirmLabel: appStrings.allow,
      cancelLabel: appStrings.deny,
    );
  }

  Future<void> _openSession(SessionConnectRequest request) async {
    if (request.fileTransferOnly) {
      if (_host.windowLocked) return;
      try {
        if (await _fileWindows.open(request) || !mounted) return;
      } on PlatformException {
        if (!mounted) return;
      }
      OsmiumToast.show(context, appStrings.couldNotOpenFileTransfer);
      return;
    }
    if (_sessionOpen || _host.windowLocked) return;
    if (request.quickLaunch == null && _host.isControlledByDevice(request.targetDeviceId)) {
      OsmiumToast.show(context, reverseSessionMessage);
      return;
    }
    final windows = _sessionWindows;
    if (windows != null && !request.extendedDisplay && request.lanPeer == null) {
      if (windows.contains(request.targetDeviceId)) {
        OsmiumToast.show(context, appStrings.sessionWindowAlreadyOpen);
        return;
      }
      final opened = windows.open(request);
      setState(() {});
      try {
        if (!await opened && mounted) OsmiumToast.show(context, appStrings.couldNotOpenSessionWindow);
      } on PlatformException {
        if (mounted) OsmiumToast.show(context, appStrings.couldNotOpenSessionWindow);
      } finally {
        if (mounted) {
          setState(() {});
          unawaited(_checkForUpdate());
        }
      }
      return;
    }
    setState(() => _sessionOpen = true);
    try {
      await Navigator.of(context).push<void>(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: const Duration(milliseconds: 220),
          reverseTransitionDuration: const Duration(milliseconds: 160),
          pageBuilder: (_, _, _) => ListenableBuilder(
            listenable: _host,
            child: RemoteSessionPage(
              request: request,
              onViewingChanged: (value) => _viewingChanged(request.targetDeviceId, value),
            ),
            builder: (context, child) {
              final locked = _host.windowLocked;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Offstage(
                    offstage: locked,
                    child: ExcludeFocus(excluding: locked, child: child!),
                  ),
                  if (locked) _buildHostLockedWindow(context, _host),
                ],
              );
            },
          ),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );
    } finally {
      if (mounted) {
        _viewingChanged(request.targetDeviceId, null);
        setState(() => _sessionOpen = false);
        unawaited(_checkForUpdate());
      }
    }
  }

  /// Startup / post-session update notice; each version is announced once.
  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    _checkingUpdate = true;
    try {
      final app = ref.read(appControllerProvider);
      final platform = ref.read(platformBridgeProvider);
      final settings = ref.read(settingsRepositoryProvider);
      final installed = await platform.getAppVersion();
      if (installed == null || _hasSession) return;
      final update = await MacUpdate.check(
        installed,
        app.signaling.proxy,
        baseUrl: app.accountService.apiBaseUrl,
      );
      final download = update?.download;
      if (update == null ||
          download == null ||
          !mounted ||
          _hasSession ||
          app.host.controllerName != null ||
          await settings.loadLastAnnouncedUpdate() == update.version) {
        return;
      }
      await settings.saveLastAnnouncedUpdate(update.version);
      if (!mounted) return;
      final accepted = await showOsmiumConfirm(
        context,
        title: appStrings.newVersionAvailable(update.version),
        message: update.notes,
        confirmLabel: appStrings.download,
      );
      if (!accepted || !mounted) return;
      final opened = await platform.openExternalUrl(download.toString());
      if (!opened && mounted) OsmiumToast.show(context, appStrings.unableToOpenTheDownloadLink);
    } catch (_) {
      // Background check: stay silent; Settings offers a manual check.
    } finally {
      _checkingUpdate = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      appControllerProvider.select(
        (c) => (
          c.settings.swapFaceButtons,
          c.settings.backgroundGamepad,
          c.settings.multiController,
        ),
      ),
      (_, _) => _applyGamepadConfig(),
    );
    Localizations.localeOf(context);
    final peers = ref.watch(appControllerProvider.select(_sidebarPeers));
    final showLocal =
        ref.watch(
          appControllerProvider.select(
            (app) => app.settings.showLocalDeviceInSidebar,
          ),
        ) ||
        peers.isEmpty;
    if ((_destination.section == ShellSection.peerDevice &&
            !peers.any((p) => p.deviceId == _destination.deviceId)) ||
        (!showLocal && _destination == ShellDestination.localDevice)) {
      _destination = showLocal
          ? ShellDestination.localDevice
          : ShellDestination.peer(peers.first.deviceId);
    }

    final host = ref.watch(appControllerProvider.select((app) => app.host));
    final windowBg = ref.watch(
      appControllerProvider.select((c) => c.windowBackground),
    );
    final windowBgVersion = ref.watch(
      appControllerProvider.select((c) => c.windowBackgroundVersion),
    );
    final isDark = OsmiumMacTheme.isDark(context);
    return ShellScope(
      navigate: _navigate,
      openSession: _openSession,
      sessionOpen: _hasSession,
      viewOnlyByTarget: _viewOnlyByTarget,
      child: ListenableBuilder(
        listenable: host,
        child: ColoredBox(
          color: isDark
              ? OsmiumMacTheme.windowBackdropDark
              : OsmiumMacTheme.windowBackdropLight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 400),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeOut,
                    child: windowBg == null
                        ? const SizedBox.shrink(key: ValueKey('bg-none'))
                        : Opacity(
                            key: ValueKey('bg-$windowBgVersion'),
                            opacity: OsmiumMacTheme.backgroundOpacity(
                              dark: isDark,
                              brightness: windowBg.palette.brightness,
                            ),
                            child: SizedBox.expand(
                              child: Image.memory(
                                windowBg.bytes,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.medium,
                                errorBuilder: (_, _, _) =>
                                    const SizedBox.shrink(),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 44, child: _SidebarBrand()),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 218,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _SidebarList(
                              showLocal: showLocal,
                              lanPeers: _lanPeers,
                              scrollController: _sideScrollController,
                              peers: peers,
                              destination: _destination,
                              onSelect: _navigate,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            child: _SidebarFooter(
                              messageCenter: _messageCenter,
                              destination: _destination,
                              onSelect: _navigate,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Container(
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: OsmiumMacTheme.isDark(context)
                              ? const Color(0x08ffffff)
                              : const Color(0x55ffffff),
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(10),
                          ),
                          border: Border(
                            top: BorderSide(
                              color: OsmiumMacTheme.divider(context),
                            ),
                            left: BorderSide(
                              color: OsmiumMacTheme.divider(context),
                            ),
                          ),
                        ),
                        child: _buildPage(),
                      ),
                    ),
                  ],
                ),
              ),
              ListenableBuilder(
                listenable: host,
                builder: (context, _) {
                  final peer = host.controllerName;
                  if (peer == null) return const SizedBox.shrink();
                  final transfer = host.transfer;
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                    child: OsmiumCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          const MacosIcon(CupertinoIcons.desktopcomputer),
                          Expanded(
                            child: OsmiumText(
                              host.streaming
                                  ? context.l10n.screenSharingWith(peer)
                                  : context.l10n.connectingTo(peer),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (transfer != null)
                            Text(
                              transfer.failed
                                  ? context.l10n.transferFailed
                                  : transfer.completed
                                  ? (transfer.isOutgoing
                                        ? context.l10n.sent
                                        : context.l10n.received)
                                  : '${(transfer.progress * 100).round()}%',
                            ),
                          if (host.canSendClipboard)
                            MacosTooltip(
                              message: context.l10n.sendClipboard,
                              child: MacosIconButton(
                                icon: const MacosIcon(
                                  CupertinoIcons.doc_on_clipboard,
                                ),
                                onPressed: host.sendClipboard,
                              ),
                            ),
                          if (host.canSendFile)
                            MacosTooltip(
                              message: context.l10n.sendFile,
                              child: MacosIconButton(
                                icon: const MacosIcon(CupertinoIcons.paperclip),
                                onPressed: () async {
                                  final session = host.sessionId;
                                  final result = await FilePicker.platform
                                      .pickFiles(allowMultiple: true);
                                  final paths = result?.paths.nonNulls.toList();
                                  if (paths == null ||
                                      paths.isEmpty ||
                                      host.sessionId != session) {
                                    return;
                                  }
                                  try {
                                    await host.sendFiles(paths);
                                  } on FileSystemException catch (error) {
                                    if (context.mounted) {
                                      OsmiumToast.show(context, error.message);
                                    }
                                  }
                                },
                              ),
                            ),
                          OsmiumButton(
                            controlSize: ControlSize.regular,
                            secondary: true,
                            onPressed: host.disconnect,
                            child: OsmiumText(
                              host.streaming ? context.l10n.disconnectRemoteControl : context.l10n.cancelLabel,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
            ],
          ),
        ),
        builder: (context, child) =>
            host.windowLocked ? _buildHostLockedWindow(context, host) : child!,
      ),
    );
  }

  Widget _buildHostLockedWindow(
    BuildContext context,
    HostSessionController host,
  ) => MacosWindow(
    key: const ValueKey('host-window-locked'),
    disableWallpaperTinting: widget.disableWallpaperTinting,
    child: Center(
      child: OsmiumCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            const MacosIcon(CupertinoIcons.desktopcomputer, size: 28),
            Text(
              context.l10n.screenSharingWith(host.controllerName ?? ''),
              style: MacosTheme.of(context).typography.title2,
            ),
            OsmiumButton(onPressed: host.disconnect, child: Text(context.l10n.disconnectRemoteControl)),
          ],
        ),
      ),
    ),
  );

  Widget _buildPage() {
    return switch (_destination.section) {
      ShellSection.peerDevice => PeerDevicePage(
        key: ValueKey('peer-${_destination.deviceId}'),
        deviceId: _destination.deviceId!,
      ),
      ShellSection.localDevice => const LocalDevicePage(),
      ShellSection.connect => const ConnectPage(),
      ShellSection.quickLaunch => const QuickLaunchPage(),
      ShellSection.gamepad => const GamepadPage(),
      ShellSection.lan => LanDevicesPage(
        service: _lan,
        localName: ref.read(appControllerProvider).identity.deviceName,
        selected: _destination.deviceId,
        onResults: (peers) {
          if (!mounted || _destination.section != ShellSection.lan) return;
          setState(() {
            _lanPeers = peers;
            if (!peers.any((p) => p.fingerprint == _destination.deviceId)) {
              _destination = ShellDestination.lan;
            }
          });
        },
      ),
      ShellSection.portMapping => PortMappingPage(windows: _sessionWindows),
      ShellSection.messages => MacMessageCenterPage(
        center: _messageCenter,
        openLink: ref.read(platformBridgeProvider).openExternalUrl,
      ),
      ShellSection.account => const AccountPage(),
      ShellSection.settings => SettingsPage(
        key: ValueKey('settings-${_destination.tab}'),
        initialTab: _destination.tab,
      ),
    };
  }
}

/// Same-account devices shown in the sidebar, mirroring the Windows
/// `SyncSameAccountPeerNavItems`: logged in, enabled in settings, not this
/// Mac, not hidden, and able to host a remote session.
List<AccountDeviceDto> _sidebarPeers(AppController c) {
  if (!c.isLoggedIn || !c.settings.showSidebarDevices) return const [];
  final localId = DeviceIdentity.normalizeDeviceId(c.identity.deviceId);
  final hidden = c.settings.hiddenSidebarDeviceIds.toSet();
  return c.accountDevices.where((d) {
    final id = DeviceIdentity.normalizeDeviceId(d.deviceId);
    return d.supportsRemoteHost &&
        id.isNotEmpty &&
        id != localId &&
        !hidden.contains(id);
  }).toList();
}

class _SidebarBrand extends StatelessWidget {
  const _SidebarBrand();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Row(
        children: [
          const Image(
            image: AssetImage('assets/images/osmium_logo.png'),
            width: 18,
            height: 18,
          ),
          const SizedBox(width: 8),
          OsmiumText(
            'Osmium',
            style: MacosTheme.of(context).typography.headline
                .copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _SidebarList extends ConsumerWidget {
  const _SidebarList({
    required this.scrollController,
    required this.peers,
    required this.showLocal,
    required this.lanPeers,
    required this.destination,
    required this.onSelect,
  });

  final ScrollController scrollController;
  final List<AccountDeviceDto> peers;
  final bool showLocal;
  final List<LanPeer> lanPeers;
  final ShellDestination destination;
  final ValueChanged<ShellDestination> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(
      appControllerProvider.select(
        (c) => c.signalingState == SignalingConnectionState.connected,
      ),
    );
    final localName = ref.watch(
      appControllerProvider.select((app) => app.identity.deviceName),
    );
    final host = ref.watch(appControllerProvider.select((app) => app.host));
    final localTag = ref.watch(
      appControllerProvider.select((app) => app.localAccountDevice?.tagColor),
    );
    return ListView(
      key: const ValueKey('navigation'),
      controller: scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      children: [
        _SidebarHeader(showLocal ? context.l10n.myDevice : context.l10n.myDevices),
        if (showLocal)
          ListenableBuilder(
            listenable: host,
            builder: (context, _) => SidebarTile(
              icon: const IconData(0xf35a, fontFamily: 'OsmiumFluent'),
              label: localName,
              tagColor: localTag,
              deviceOnline: online,
              controlled: host.streaming,
              local: true,
              selected: destination == ShellDestination.localDevice,
              onTap: () => onSelect(ShellDestination.localDevice),
            ),
          ),
        if (peers.isNotEmpty) ...[
          for (final p in peers)
            SidebarTile(
              icon: const IconData(0xf35a, fontFamily: 'OsmiumFluent'),
              label: p.displayName,
              tagColor: p.tagColor,
              deviceOnline: p.isOnline,
              controlled: p.isBeingControlled,
              viewingOnly: ShellScope.of(context).viewingOnly(p),
              dimmed: !p.isOnline,
              selected: destination == ShellDestination.peer(p.deviceId),
              onTap: () => onSelect(ShellDestination.peer(p.deviceId)),
            ),
          const SizedBox(height: 10),
        ],
        _SidebarHeader(context.l10n.remoteAssist),
        SidebarTile(
          icon: const IconData(0xeabb, fontFamily: 'OsmiumFluent'),
          label: context.l10n.connectDevice,
          alignDeviceIcon: true,
          selected: destination == ShellDestination.connect,
          onTap: () => onSelect(ShellDestination.connect),
          trailing: online
              ? null
              : MacosIcon(
                  CupertinoIcons.wifi_slash,
                  size: 13,
                  color: OsmiumMacTheme.tertiaryText(context),
                ),
        ),
        SidebarTile(
          icon: CupertinoIcons.square_grid_2x2,
          label: context.l10n.quickLaunch,
          alignDeviceIcon: true,
          selected: destination == ShellDestination.quickLaunch,
          onTap: () => onSelect(ShellDestination.quickLaunch),
        ),
        SidebarTile(
          icon: const IconData(0xeeb9, fontFamily: 'OsmiumFluent'),
          label: context.l10n.gamepadMapper,
          alignDeviceIcon: true,
          selected: destination == ShellDestination.gamepad,
          onTap: () => onSelect(ShellDestination.gamepad),
        ),
        if (Platform.isMacOS)
          SidebarTile(
            icon: CupertinoIcons.arrow_right_arrow_left,
            label: context.l10n.portMapping,
            alignDeviceIcon: true,
            selected: destination == ShellDestination.portMapping,
            onTap: () => onSelect(ShellDestination.portMapping),
          ),
        _SidebarHeader(context.l10n.localNetworkDevices),
        SidebarTile(
          icon: CupertinoIcons.plus,
          label: context.l10n.addAndManage,
          selected: destination == ShellDestination.lan,
          onTap: () => onSelect(ShellDestination.lan),
        ),
        for (final peer in lanPeers)
          SidebarTile(
            icon: const IconData(0xf35a, fontFamily: 'OsmiumFluent'),
            label: peer.name,
            selected: destination == ShellDestination.lanPeer(peer.fingerprint),
            onTap: () => onSelect(ShellDestination.lanPeer(peer.fingerprint)),
          ),
      ],
    );
  }
}

class _SidebarDeviceTag extends StatelessWidget {
  const _SidebarDeviceTag(this.label, {this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final textColor = color ?? OsmiumMacTheme.secondaryText(context);
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color == OsmiumMacTheme.controlledStatusColor(context)
              ? OsmiumMacTheme.controlledStatusFill(context)
              : color?.withValues(alpha: 0.12) ?? OsmiumMacTheme.cardFill(context),
          border: Border.all(
            color: color ?? OsmiumMacTheme.cardStroke(context),
          ),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 100),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textColor, fontSize: 11),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarFooter extends ConsumerWidget {
  const _SidebarFooter({
    required this.destination,
    required this.onSelect,
    required this.messageCenter,
  });

  final MessageCenter messageCenter;
  final ShellDestination destination;
  final ValueChanged<ShellDestination> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(appControllerProvider.select((c) => c.account));
    final loggedIn = ref.watch(
      appControllerProvider.select((c) => c.isLoggedIn),
    );
    final label = loggedIn && account != null && account.username.isNotEmpty
        ? account.username
        : context.l10n.account;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SidebarTile(
          icon: CupertinoIcons.bubble_left_bubble_right,
          label: context.l10n.feedbackTitle,
          selected: false,
          onTap: () => showFeedbackSheet(context),
        ),
        FeedbackSuggestionAction(
          account: ref.watch(accountServiceProvider),
          present: openFeedbackWebView,
          onFailure: () => showOsmiumAlert(
            context,
            title: context.l10n.feedbackSuggest,
            message: context.l10n.feedbackOpenFailed,
          ),
          builder: (busy, open) => SidebarTile(
            icon: CupertinoIcons.lightbulb,
            label: context.l10n.feedbackSuggest,
            selected: false,
            trailing: busy ? const CupertinoActivityIndicator() : null,
            onTap: open,
          ),
        ),
        ListenableBuilder(
          listenable: messageCenter,
          builder: (context, _) => SidebarTile(
            icon: CupertinoIcons.envelope,
            label: messageCenterLabel(context),
            selected: destination == ShellDestination.messages,
            trailing: messageCenter.hasNew
                ? const Icon(
                    CupertinoIcons.circle_fill,
                    color: Color(0xFFE64444),
                    size: 8,
                  )
                : null,
            onTap: () => onSelect(ShellDestination.messages),
          ),
        ),
        SidebarTile(
          icon: const IconData(0xf5be, fontFamily: 'OsmiumFluent'),
          label: label,
          selected: destination == ShellDestination.account,
          onTap: () => onSelect(ShellDestination.account),
        ),
        SidebarTile(
          icon: const IconData(0xf6aa, fontFamily: 'OsmiumFluent'),
          label: context.l10n.settings,
          selected: destination.section == ShellSection.settings,
          onTap: () => onSelect(ShellDestination.settings),
        ),
      ],
    );
  }
}

class _SidebarHeader extends StatelessWidget {
  const _SidebarHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: OsmiumText(
        text,
        style: MacosTheme.of(context).typography.subheadline.copyWith(
          fontWeight: FontWeight.w600,
          color: OsmiumMacTheme.tertiaryText(context),
        ),
      ),
    );
  }
}

/// Windows navigation row with presence, tags and an inset selection bar.
class SidebarTile extends StatefulWidget {
  const SidebarTile({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailing,
    this.deviceOnline,
    this.controlled = false,
    this.viewingOnly,
    this.local = false,
    this.alignDeviceIcon = false,
    this.dimmed = false,
    this.tagColor,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool? deviceOnline;
  final bool controlled;
  final bool? viewingOnly;
  final bool local;
  final bool alignDeviceIcon;
  final bool dimmed;
  final String? tagColor;

  @override
  State<SidebarTile> createState() => _SidebarTileState();
}

class _SidebarTileState extends State<SidebarTile> {
  static const double _statusDotSize = 7;
  static const double _statusDotSpacing = 7;

  bool _hover = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = MacosTheme.of(context);
    final isDark = OsmiumMacTheme.isDark(context);
    final selectedFill = isDark
        ? const Color(0x18FFFFFF)
        : const Color(0x100067c0);
    final hoverFill = isDark
        ? const Color(0x0FFFFFFF)
        : const Color(0x0A000000);
    final fg = theme.typography.body.color;
    final taggedNameColor = deviceAnnotationTint(widget.tagColor, isDark);
    final color = widget.viewingOnly != null
        ? OsmiumMacTheme.controllingStatusColor(context)
        : widget.controlled ? OsmiumMacTheme.controlledStatusColor(context) : null;
    final badge = switch ((widget.local, widget.controlled)) {
      (false, _) when widget.viewingOnly == false => context.l10n.controlling,
      (false, _) when widget.viewingOnly == true => context.l10n.viewOnlyLabel,
      (true, true) => context.l10n.sharingThisPc,
      (true, false) => context.l10n.local,
      (false, true) => context.l10n.inUse,
      _ => null,
    };
    final status = widget.deviceOnline == true ? context.l10n.online : context.l10n.offline;

    Widget tile = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 42,
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: widget.selected
                ? selectedFill
                : ((_hover || _focused) ? hoverFill : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Opacity(
            opacity: widget.dimmed ? 0.55 : 1,
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 18,
                  margin: const EdgeInsets.only(right: 7),
                  decoration: BoxDecoration(
                    color: widget.selected
                        ? OsmiumMacTheme.brand(context)
                        : null,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                if (widget.deviceOnline case final deviceOnline?) ...[
                  Semantics(
                    label: color != null ? null : status,
                    child: SizedBox.square(
                      dimension: _statusDotSize,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: color ?? (deviceOnline
                              ? OsmiumMacTheme.success
                              : OsmiumMacTheme.secondaryText(context)),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: _statusDotSpacing),
                ] else if (widget.alignDeviceIcon)
                  const SizedBox(width: _statusDotSize + _statusDotSpacing),
                Icon(widget.icon, size: 20, color: fg),
                const SizedBox(width: 9),
                Expanded(
                  child: OsmiumText(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.copyWith(
                      color: taggedNameColor ?? fg,
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
                if (badge != null)
                  _SidebarDeviceTag(badge, color: color),
                ?widget.trailing,
              ],
            ),
          ),
        ),
      ),
    );
    if (widget.deviceOnline != null) {
      tile = MacosTooltip(
        message: '${widget.label} - ${color != null ? badge : status}',
        child: tile,
      );
    }
    return Semantics(
      button: true,
      selected: widget.selected,
      child: FocusableActionDetector(
        onShowFocusHighlight: (show) => setState(() => _focused = show),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: tile,
      ),
    );
  }
}

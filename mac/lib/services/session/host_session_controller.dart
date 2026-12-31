import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:osmium_network/feedback.dart';
import 'package:osmium_network/https_channel.dart';
import 'package:flutter/foundation.dart';
import 'package:osmium_network/lan_channel.dart';
import 'package:osmium_network/lan_network.dart';

import '../../core/strings.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/osmium_settings.dart';
import '../engine/osmium_engine.dart';
import '../engine/platform_bridge.dart';
import '../network/lan_media.dart';
import '../signaling/signaling_client.dart';
import 'aux_channel.dart';
import 'host_file_workspace.dart';
import 'community_relay_connection.dart';
import 'host_capture_config.dart';
import 'host_port_mapping.dart';
import 'host_terminals.dart';
import 'posix_terminal.dart';
import 'relay_packets.dart';
import 'session_clipboard.dart';
import 'standalone_file_channel.dart';

enum _HostAuthorization { systemSettings, waylandPortal, x11, unavailable }

class ExtendedDisplaySessionInfo {
  const ExtendedDisplaySessionInfo({
    required this.sessionId,
    required this.clientDeviceId,
    required this.clientDeviceName,
    required this.slotId,
    required this.displayId,
    required this.width,
    required this.height,
    required this.refreshRate,
    required this.startedAt,
    this.streaming = false,
  });

  final String sessionId;
  final String clientDeviceId;
  final String clientDeviceName;
  final int slotId;
  final int displayId;
  final int width;
  final int height;
  final int refreshRate;
  final DateTime startedAt;
  final bool streaming;

  ExtendedDisplaySessionInfo copyWith({
    int? displayId,
    int? width,
    int? height,
    int? refreshRate,
    bool? streaming,
  }) => ExtendedDisplaySessionInfo(
    sessionId: sessionId,
    clientDeviceId: clientDeviceId,
    clientDeviceName: clientDeviceName,
    slotId: slotId,
    displayId: displayId ?? this.displayId,
    width: width ?? this.width,
    height: height ?? this.height,
    refreshRate: refreshRate ?? this.refreshRate,
    startedAt: startedAt,
    streaming: streaming ?? this.streaming,
  );
}

class HostSessionController extends ChangeNotifier {
  static const int maxConcurrentExtendedDisplays = 8;

  HostSessionController(
    this._signaling,
    this._engine,
    this._platform,
    this._settings, {
    this._persistCode,
    this.feedbackJournal,
    this.terminalAccount,
    List<String> Function()? standaloneFileRoots,
    Future<(int, String)?> Function(String? stun, int port)? createTransport,
    Future<(int, String)?> Function()? createLocalTransport,
    Future<bool> Function(int address, Uint8List token, String candidates)?
    punchPeer,
    Future<VirtualDisplayCreateResult?> Function({
      required int slotId,
      required int width,
      required int height,
      required int refreshHz,
      int physicalWidthMm,
      int physicalHeightMm,
    })?
    createVirtualDisplay,
    void Function(int slotId)? destroyVirtualDisplay,
    Future<(int, int)> Function(
      int address,
      Uint8List tag,
      bool viewOnly,
      bool showCursor,
      int timeout,
      HostCaptureConfig capture,
      int targetDisplayId,
    )?
    startHostExtended,
    Future<void> Function(int address)? stopHost,
  }) : _standaloneFileRoots = standaloneFileRoots ??
           (() => _settings().standaloneFileTransferRoots),
       _createTransportFn = createTransport == null
           ? _createTransport
           : ((stun, port, _) => createTransport(stun, port)),
       _createLocalTransportFn = createLocalTransport == null
           ? ((ipv6) => _createTransport(null, 0, ipv6, interfaceOnly: true))
           : ((_) => createLocalTransport()),
       _punchFn = punchPeer ?? _punch,
       _createVirtualDisplayFn = createVirtualDisplay,
       _destroyVirtualDisplayFn = destroyVirtualDisplay,
       _startHostExtendedFn = startHostExtended ?? _startHostExtended,
       _stopHostFn = stopHost ?? _stopHost {
    _incoming = _signaling.incomingConnectStream.listen(_connect);
    _ended = _signaling.sessionEndedStream.listen((event) {
      final sid = event.$1.toUpperCase();
      final ext = _extendedDisplays[sid];
      if (ext != null) {
        if (event.$2 == SignalingClient.peerOfflineReason &&
            _isDirectRoute(ext.transport)) {
          return;
        }
        disconnectExtendedDisplay(sid, notifyPeer: false);
        return;
      }
      final owner = _attempt;
      final file = _standaloneAttempt;
      final attempt = file?.request.sessionId == sid
          ? file
          : owner?.request.sessionId == sid ? owner : _replacement;
      if (attempt == null || attempt.lan != null || attempt.request.sessionId != sid) return;
      if (event.$2 == SignalingClient.peerOfflineReason &&
          _isDirectRoute(attempt.transport)) {
        return;
      }
      attempt.interrupted = event.$2 == 'NETWORK_PATH_LOST' || event.$2 == 'LAN_PATH_LOST' ||
          event.$2 == SignalingClient.peerOfflineReason;
      _cancelAttempt(attempt, notifyPeer: false);
    });
  }

  bool _isDirectRoute(Pointer<Void>? transport) {
    final route = _engine.getTransportRoute(transport);
    return route >= 1 && route <= 3;
  }

  final SignalingClient _signaling;
  final OsmiumEngine _engine;
  final PlatformBridge _platform;
  final OsmiumSettings Function() _settings;
  final List<String> Function() _standaloneFileRoots;
  final Future<(int, String)?> Function(String? stun, int port, bool enableIpv6Direct)
  _createTransportFn;
  final Future<(int, String)?> Function(bool enableIpv6Direct) _createLocalTransportFn;
  final Future<bool> Function(int address, Uint8List token, String candidates)
  _punchFn;
  final Future<VirtualDisplayCreateResult?> Function({
    required int slotId,
    required int width,
    required int height,
    required int refreshHz,
    int physicalWidthMm,
    int physicalHeightMm,
  })?
  _createVirtualDisplayFn;
  final void Function(int slotId)? _destroyVirtualDisplayFn;
  final Future<(int, int)> Function(
    int address,
    Uint8List tag,
    bool viewOnly,
    bool showCursor,
    int timeout,
    HostCaptureConfig capture,
    int targetDisplayId,
  )
  _startHostExtendedFn;
  final Future<void> Function(int address) _stopHostFn;
  late final StreamSubscription<IncomingConnectEvent> _incoming;
  late final StreamSubscription<(String, String)> _ended;
  _HostAttempt? _attempt;
  _HostAttempt? _replacement;
  _HostAttempt? _standaloneAttempt;
  final Map<String, _ExtendedDisplayRuntime> _extendedDisplays = {};
  bool _enabled = false, _changing = false, _disposed = false;
  bool _inputEnabled = false;
  late final terminals = HostTerminals(
    () => _settings().terminalIdleMinutes,
    () => !_disposed && _enabled && _inputEnabled && _settings().allowRemoteControl && _settings().hostAllowInputControl,
  );
  _HostAuthorization _authorization = Platform.isMacOS
      ? _HostAuthorization.systemSettings
      : Platform.isLinux
      ? _HostAuthorization.x11
      : _HostAuthorization.unavailable;
  ({bool screen, bool input})? _macPermissions;
  bool _macPermissionReadFailed = false;
  bool _requestingPortal = false;
  ({bool screen, bool input})? _portalPermissions;
  StreamSubscription<void>? _portalPermissionChanges;
  bool _authorizationRefreshPending = false;
  String? _controllerTargetId;
  String _code = '';
  String? _error;

  final Future<void> Function(String)? _persistCode;
  final FeedbackJournal? Function()? feedbackJournal;
  final String? Function()? terminalAccount;
  Future<void> _codeWrite = Future.value();

  void initializeTemporaryCode(String saved) {
    if (_enabled || _code.isNotEmpty) return;
    if (_settings().accessCodeRefreshPolicy !=
            AccessCodeRefreshPolicy.onAppStartup &&
        RegExp(r'^[A-Z0-9]{6}$').hasMatch(saved)) {
      _code = saved;
    } else {
      _rotateCode();
    }
  }

  void _rotateCode() {
    final code = _code = DeviceIdentity.generateAccessCode();
    final persist = _persistCode;
    if (persist != null) {
      _codeWrite = _codeWrite
          .then((_) => persist(code))
          .catchError((Object _) {});
    }
  }

  bool get inputEnabled => _enabled && _inputEnabled;
  bool get needsMacScreenAccess =>
      _settings().allowRemoteControl && _macPermissions?.screen == false;
  bool get needsMacInputAccess =>
      _settings().allowRemoteControl &&
      _settings().hostAllowInputControl &&
      _macPermissions?.input == false;
  bool get needsViewConsent =>
      _macPermissions?.screen == true &&
      _macPermissions?.input == false &&
      _settings().allowRemoteControl &&
      !_settings().hostViewOnlyApproved;

  bool get enabled => _enabled;
  bool get standaloneFileTransferEnabled {
    final settings = _settings();
    // A grant to watch the screen must never implicitly expose files.
    return settings.standaloneFileTransferEnabled &&
        ((_enabled && _inputEnabled) || settings.standaloneFileTransferExplicit);
  }

  bool get standaloneFileTransferAvailable =>
      standaloneFileTransferEnabled && _standaloneFileRoots().isNotEmpty;

  bool get canAcceptConnection =>
      _enabled && _attempt == null && _replacement == null;
  bool get changing => _changing;
  bool get _usesSystemSettings =>
      _authorization == _HostAuthorization.systemSettings;
  bool get _usesWaylandPortal =>
      _authorization == _HostAuthorization.waylandPortal;
  bool get _usesLinuxAuthorization =>
      _usesWaylandPortal || _authorization == _HostAuthorization.x11;

  String? get authorizationPrompt {
    if (!_settings().allowRemoteControl) return null;
    if (_usesSystemSettings) {
      return _macPermissionReadFailed ? appStrings.checkRemoteAccessAgain : null;
    }
    if (!_usesWaylandPortal) {
      return _usesLinuxAuthorization && !_enabled && _error != null
          ? appStrings.checkRemoteAccessAgain
          : null;
    }
    if (_requestingPortal) return appStrings.waitingForSystemPermission;
    final permissions = _portalPermissions;
    if (permissions == null) return _enabled ? null : appStrings.authorizeRemoteAccess;
    final missing = [
      if (!permissions.screen) appStrings.screenSharing,
      if (_settings().hostAllowInputControl && !permissions.input) appStrings.keyboardAndMouse,
    ];
    if (missing.isEmpty) return _enabled ? null : appStrings.authorizeRemoteAccess;
    return appStrings.remotePermissionsRequired(
      missing.length,
      missing.join(appStrings.listSeparator),
    );
  }
  String get code => _enabled ? _code : '';
  String? get error => _error;
  String? get controllerName => _attempt?.request.clientName;
  IncomingConnectEvent? get controllerRequest => _attempt?.request;
  Future<void>? get lanSessionClosed => _attempt?.lan == null ? null : _attempt?.cancelled.future;

  /// Keychain-backed fixed code; used only with
  /// [OsmiumSettings.useFixedAccessCode].
  String fixedAccessCode = '';

  /// Shown on this Mac before a code-verified peer connects when
  /// [OsmiumSettings.requireApprovalDialog] is on; resolves true to allow.
  Future<bool> Function(IncomingConnectEvent request, bool viewOnly)? confirmIncoming;
  Future<bool> Function(IncomingConnectEvent request, String address, int port)?
  confirmPortMapping;
  Future<bool> Function(IncomingConnectEvent request, Future<void> closed)? confirmShell;
  Future<bool> Function(IncomingConnectEvent request, Future<void> closed)? confirmSystemTerminal;
  String? get sessionId => _attempt?.request.sessionId;
  bool get streaming => _attempt?.streaming == true;
  bool get windowLocked => _attempt?.lockWindow == true;
  DateTime? get streamingSince => _attempt?.streamingSince;
  bool get canSendClipboard =>
      streaming && _settings().allowHostClipboard && _attempt?.aux?.canSendClipboard == true;
  SessionClipboard? get clipboard => streaming ? _attempt?.clipboard : null;
  bool Function()? shouldWatchClipboard;
  void Function(IncomingConnectEvent request)? onDesktopStarted;
  void Function(String sessionId, bool interrupted)? onDesktopEnded;

  bool get clipboardSharingPaused => !_settings().allowHostClipboard;
  bool get canSendFile => streaming && _settings().allowHostClipboardFiles && _attempt?.aux?.canSendFile == true;
  AuxTransferProgressEvent? get transfer => _attempt?.transfer;

  bool get isVirtualDisplaySupported => _engine.isVirtualDisplaySupported;

  List<ExtendedDisplaySessionInfo> get activeExtendedDisplays {
    final list = _extendedDisplays.values.map((r) => r.info).toList()
      ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    return list;
  }

  bool isDeviceExtendedDisplayActive(String deviceId) {
    final norm = DeviceIdentity.normalizeDeviceId(deviceId);
    if (norm.isEmpty) return false;
    return _extendedDisplays.values.any(
      (r) =>
          DeviceIdentity.normalizeDeviceId(r.info.clientDeviceId) == norm &&
          r.active,
    );
  }

  ExtendedDisplaySessionInfo? findExtendedDisplayByDevice(String deviceId) {
    final norm = DeviceIdentity.normalizeDeviceId(deviceId);
    if (norm.isEmpty) return null;
    for (final r in _extendedDisplays.values) {
      if (DeviceIdentity.normalizeDeviceId(r.info.clientDeviceId) == norm &&
          r.active) {
        return r.info;
      }
    }
    return null;
  }

  Future<({bool hasScreen, bool hasInput})> _queryHostPermissions() async {
    final status = await _platform.hostPermissionStatus();
    if (status.isNotEmpty) {
      return (
        hasScreen: status['screen'] == true,
        hasInput: status['input'] == true,
      );
    }
    final perm = await _platform.hostPermissions();
    return (
      hasScreen: perm == 'ready' || perm == 'input',
      hasInput: perm == 'ready',
    );
  }

  Future<({bool ok, String code, String message})>
  inviteDeviceAsExtendedDisplay({
    required String targetDeviceId,
    String? localDeviceName,
    bool isLoggedIn = true,
    bool peerOnline = true,
    bool peerSupported = true,
  }) async {
    final normTarget = DeviceIdentity.normalizeDeviceId(targetDeviceId);
    if (normTarget.isEmpty) {
      return (ok: false, code: 'INVALID_DEVICE_ID', message: appStrings.invalidDeviceId);
    }
    if (!isLoggedIn || !_signaling.isAccountAuthenticated) {
      return (
        ok: false,
        code: 'ACCOUNT_AUTH_REQUIRED',
        message: appStrings.signInToTheSameAccountToUse,
      );
    }
    if (!peerOnline) {
      return (ok: false, code: 'DEVICE_OFFLINE', message: appStrings.theTargetDeviceIsCurrentlyOffline);
    }
    if (!peerSupported) {
      return (
        ok: false,
        code: 'UNSUPPORTED_TARGET_PLATFORM',
        message: appStrings.wirelessDisplayEligibility,
      );
    }
    if (isDeviceExtendedDisplayActive(normTarget)) {
      return (ok: true, code: 'ALREADY_CONNECTED', message: appStrings.displayAlreadyConnected);
    }
    if (_extendedDisplays.length >= maxConcurrentExtendedDisplays) {
      return (
        ok: false,
        code: 'LIMIT_REACHED',
        message: appStrings.wirelessDisplayLimit(maxConcurrentExtendedDisplays),
      );
    }
    final perms = await _queryHostPermissions();
    if (!_engine.isVirtualDisplaySupported || !perms.hasScreen) {
      return (
        ok: false,
        code: 'DRIVER_UNAVAILABLE',
        message: !_engine.isVirtualDisplaySupported
            ? appStrings.virtualDisplaysRequireMacos123OrLater
            : appStrings.screenRecordingPermissionHint,
      );
    }

    final rng = Random.secure();
    final inviteId = List<int>.generate(
      16,
      (_) => rng.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final replyComp = Completer<ExtendedDisplayInviteReplyEvent>();
    final sub = _signaling.extendedDisplayInviteReplyStream.listen((reply) {
      if (!replyComp.isCompleted &&
          reply.inviteId.toLowerCase() == inviteId.toLowerCase()) {
        replyComp.complete(reply);
      }
    });
    try {
      final sent = _signaling.sendExtendedDisplayInvite(
        inviteId: inviteId,
        targetDeviceId: normTarget,
        hostDeviceName: localDeviceName,
      );
      if (!sent) {
        return (ok: false, code: 'SIGNALING_OFFLINE', message: appStrings.signalingUnavailableTryAgain);
      }
      final reply = await replyComp.future.timeout(
        const Duration(seconds: 45),
        onTimeout: () => ExtendedDisplayInviteReplyEvent(
          inviteId: inviteId,
          targetDeviceId: normTarget,
          accepted: false,
          code: 'TIMEOUT',
          reason: 'TIMEOUT',
        ),
      );
      if (!reply.accepted) {
        final code = reply.reason.isNotEmpty
            ? reply.reason
            : (reply.code.isNotEmpty ? reply.code : 'DECLINED');
        final msg = switch (code.toUpperCase()) {
          'TIMEOUT' => appStrings.deviceConfirmationTimedOut,
          'USER_DECLINED' || 'DECLINED' => appStrings.displayInvitationDeclined,
          'BUSY' => appStrings.displayDeviceBusy,
          'DEVICE_OFFLINE' => appStrings.theTargetDeviceIsCurrentlyOffline,
          _ => appStrings.displayInviteFailed(code),
        };
        return (ok: false, code: code, message: msg);
      }
      return (ok: true, code: 'ACCEPTED', message: '');
    } finally {
      await sub.cancel();
    }
  }

  void disconnectExtendedDisplay(String sessionId, {bool notifyPeer = true}) {
    final sid = sessionId.toUpperCase();
    final rt = _extendedDisplays[sid];
    if (rt == null || !rt.active) return;
    rt.notifyPeerOnCleanup = notifyPeer;
    rt.cancelled.complete();
    final transport = rt.transport;
    if (transport != null) _engine.cancelHostTransport(transport);
    if (notifyPeer) {
      rt.notifyPeerOnCleanup = false;
      _signaling.sendSessionEnd(
        sessionId: rt.request.sessionId,
        targetDeviceId: rt.request.clientId,
        reason: 'Host disconnected extended display',
        role: 'host',
        failed: false,
      );
    }
  }

  void disconnectExtendedDisplayByDevice(
    String deviceId, {
    bool notifyPeer = true,
  }) {
    final norm = DeviceIdentity.normalizeDeviceId(deviceId);
    if (norm.isEmpty) return;
    final matching = _extendedDisplays.entries
        .where(
          (e) =>
              DeviceIdentity.normalizeDeviceId(e.value.info.clientDeviceId) ==
              norm,
        )
        .map((e) => e.key)
        .toList();
    for (final sid in matching) {
      disconnectExtendedDisplay(sid, notifyPeer: notifyPeer);
    }
  }

  void disconnectAllExtendedDisplays({bool notifyPeers = true}) {
    final keys = _extendedDisplays.keys.toList();
    for (final sid in keys) {
      disconnectExtendedDisplay(sid, notifyPeer: notifyPeers);
    }
    _engine.destroyAllVirtualDisplays();
  }

  void revokeInput() {
    if (_enabled && _inputEnabled) {
      _updateEnabled(true, inputGranted: false);
    } else {
      _disconnectInteractiveSessions();
    }
  }

  void _disconnectInteractiveSessions() {
    if (_replacement case final pending? when !pending.viewOnly) {
      _cancelAttempt(pending);
    }
    if (_attempt case final owner? when !owner.viewOnly) {
      _cancelAttempt(owner);
    }
    // Input is fixed when the native host starts. Keep read-only displays alive.
    for (final rt in _extendedDisplays.values.toList()) {
      if (!rt.viewOnly) disconnectExtendedDisplay(rt.info.sessionId);
    }
  }

  int? _allocateVirtualDisplaySlot() {
    final used = _extendedDisplays.values.map((r) => r.slotId).toSet();
    for (var slot = 1; slot <= maxConcurrentExtendedDisplays; slot++) {
      if (!used.contains(slot)) return slot;
    }
    return null;
  }

  Future<void> sendClipboard() async {
    if (canSendClipboard) await _attempt?.clipboard?.push();
  }

  Future<void> sendFiles(List<String> paths) async {
    if (canSendFile) await _attempt?.aux?.sendFiles(paths);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> setEnabled(bool enabled) async {
    if (_changing || _disposed) return;
    if (enabled) {
      await _checkHostAuthorization(
        request: _usesLinuxAuthorization,
        macPane: _usesSystemSettings ? 'screen' : null,
      );
      return;
    }
    _error = null;
    _changing = _usesLinuxAuthorization;
    _updateEnabled(false);
    _changed();
    if (_usesLinuxAuthorization) {
      await _releaseRemotePermissions();
      _changing = false;
      if (_authorizationRefreshPending) {
        await refreshAuthorization();
      } else {
        _changed();
      }
    }
  }

  Future<void> refreshAuthorization() async {
    if (_disposed) return;
    if (_changing) {
      if (_usesSystemSettings) _authorizationRefreshPending = true;
      return;
    }
    _authorizationRefreshPending = false;
    if (_usesSystemSettings) {
      if (_settings().allowRemoteControl) {
        await _checkHostAuthorization(request: false);
      } else {
        _updateEnabled(false);
        _changed();
      }
      return;
    }
    _changing = true;
    final status = await _platform.hostPermissionStatus();
    if (_disposed) return;
    switch (status['wayland']) {
      case true:
        _authorization = _HostAuthorization.waylandPortal;
        _portalPermissionChanges ??= _platform.hostPermissionChanges.listen(
          (_) {
            _authorizationRefreshPending = true;
            unawaited(refreshAuthorization());
          },
          onError: (Object _) {},
        );
        _portalPermissions = _readPermissions(status) ?? _portalPermissions;
      case false:
        _authorization = _HostAuthorization.x11;
    }
    _changing = false;
    if (_authorizationRefreshPending) {
      await refreshAuthorization();
      return;
    }
    if (!_settings().allowRemoteControl) {
      _updateEnabled(false);
    } else if (_authorization == _HostAuthorization.x11) {
      await _checkHostAuthorization(request: false);
      return;
    } else if (_usesWaylandPortal) {
      final ready = _portalReady && _engine.isAvailable;
      if (ready) _error = null;
      _updateEnabled(ready);
    }
    _changed();
  }

  Future<void> authorizeRemoteAccess({String? macPane}) async {
    if (!_settings().allowRemoteControl) return;
    await _checkHostAuthorization(
      request: _usesLinuxAuthorization,
      macPane: macPane,
    );
  }

  ({bool screen, bool input})? _readPermissions(
    Map<Object?, Object?> status,
  ) {
    final screen = status['screen'];
    final input = status['input'];
    return screen is bool && input is bool
        ? (screen: screen, input: input)
        : null;
  }

  bool get _portalReady =>
      _portalPermissions?.screen == true &&
      (!_settings().hostAllowInputControl || _portalPermissions?.input == true);

  Future<void> _releaseRemotePermissions() async {
    if (_usesWaylandPortal) _portalPermissions = (screen: false, input: false);
    await _platform.releaseHostPermissions();
  }

  String? _applyMacPermissions(Map<Object?, Object?> status, bool input) {
    final supported = status['supported'] != false;
    final access = supported ? _readPermissions(status) : null;
    _macPermissions = access;
    _macPermissionReadFailed = supported && access == null;
    if (!supported) return 'unsupported';
    if (access == null) return null;
    if (!access.screen) return 'screen';
    if (input && !access.input) return 'input';
    return 'ready';
  }

  Future<void> _checkHostAuthorization({
    required bool request,
    String? macPane,
  }) async {
    if (_changing || _disposed) return;
    _changing = true;
    _requestingPortal = request && _usesWaylandPortal;
    if (_requestingPortal) _updateEnabled(false);
    _changed();
    final input = _settings().hostAllowInputControl;
    // A saved default is not consent to start sharing a previously unavailable Mac.
    final needsConsent = _usesSystemSettings && !_settings().hostViewOnlyApproved;
    final String? permission;
    var settingsFailed = false;
    if (_usesSystemSettings) {
      var status = await _platform.hostPermissionStatus();
      if (_disposed) return;
      if (macPane != null &&
          status['supported'] != false &&
          status[macPane] == false) {
        settingsFailed = !await _platform.openHostPermissionSettings(macPane);
        if (_disposed) return;
        status = await _platform.hostPermissionStatus();
        if (_disposed) return;
        settingsFailed = settingsFailed && status[macPane] == false;
      }
      permission = _applyMacPermissions(status, input || needsConsent);
    } else {
      permission = await _platform.hostPermissions(
        request: request,
        input: input,
        remember: request && _settings().hostRememberAuthorization,
      );
      if (_disposed) return;
    }
    _error = switch (permission) {
      null when _usesSystemSettings =>
        appStrings.couldNotReadHostPermissionsTryAgain,
      'ready' when _engine.isAvailable => null,
      'input' when _usesSystemSettings && _engine.isAvailable => null,
      'screen' => appStrings.screenRecordingSettingsHint,
      'input' => appStrings.accessibilityPermissionHint,
      'wayland_cancelled' => appStrings.screenSharingCancelled,
      'wayland_screen' => appStrings.systemScreenPickerHint,
      'wayland_input' => appStrings.keyboardMousePermissionHint,
      'wayland_error' => appStrings.waylandPortalHint,
      'unsupported' =>
        _usesSystemSettings
            ? appStrings.hostingRequiresMacos123OrLater
            : appStrings.linuxDisplayRequirements,
      _ => appStrings.hostEngineUnavailable,
    };
    if (_error != null && _usesLinuxAuthorization) {
      await _releaseRemotePermissions();
    } else if (_usesWaylandPortal) {
      final status = await _platform.hostPermissionStatus();
      if (!_disposed) _portalPermissions = _readPermissions(status);
    }
    if (_disposed) return;
    _requestingPortal = false;
    _changing = false;
    if (_authorizationRefreshPending ||
        input != _settings().hostAllowInputControl) {
      await refreshAuthorization();
      return;
    }
    _updateEnabled(
      _error == null &&
          _settings().allowRemoteControl &&
          !needsViewConsent &&
          (!_usesWaylandPortal || _portalReady),
      inputGranted: permission == 'ready',
    );
    if (settingsFailed) _error = appStrings.couldNotOpenSystemSettings;
    _changed();
  }

  void _updateEnabled(bool enabled, {bool inputGranted = true}) {
    final input = enabled && inputGranted && _settings().hostAllowInputControl;
    if (_enabled == enabled && _inputEnabled == input) return;
    _inputEnabled = input;
    _enabled = enabled;
    if (enabled) {
      _signaling.hostInputAllowed = input;
      if (!input) _disconnectInteractiveSessions();
      if (_code.isEmpty) _rotateCode();
    } else {
      _end();
    }
    refreshHostAccess();
  }

  void refreshCode() {
    if (canAcceptConnection) {
      _rotateCode();
      _changed();
    }
  }

  void disconnect() => _end();

  bool isControlledByDevice(String deviceId) {
    if (deviceId.startsWith('lan:')) {
      final link = _attempt?.lan;
      return link != null && 'lan:${link.fingerprint}' == deviceId && !link.closed;
    }
    final target = DeviceIdentity.normalizeDeviceId(deviceId);
    if (target.isEmpty) return false;
    final attempt = _attempt;
    return (attempt != null &&
            attempt.active &&
            DeviceIdentity.normalizeDeviceId(attempt.request.clientId) ==
                target) ||
        isDeviceExtendedDisplayActive(target);
  }

  bool isControllingDevice(String deviceId) =>
      _controllerTargetId == (deviceId.startsWith('lan:') ? deviceId : DeviceIdentity.normalizeDeviceId(deviceId));

  VoidCallback? reserveControllerSession(String targetDeviceId) {
    if (_controllerTargetId != null || isControlledByDevice(targetDeviceId)) {
      return null;
    }
    _controllerTargetId = targetDeviceId.startsWith('lan:') ? targetDeviceId : DeviceIdentity.normalizeDeviceId(targetDeviceId);
    return () {
      _controllerTargetId = null;
    };
  }

  Timer? _lockGrace;
  (String, String?)? _recoveringPeer;
  bool _deferredSignOut = false;
  bool _deferredLock = false;

  (String, String?) _owner(_HostAttempt attempt) => (
    attempt.lan?.fingerprint ?? attempt.request.clientId,
    attempt.request.controllerUserId,
  );

  void _finishLockGrace({bool restored = false}) {
    if (_lockGrace == null) return;
    _lockGrace!.cancel();
    _lockGrace = null;
    _recoveringPeer = null;
    final signOut = _deferredSignOut;
    final lock = _deferredLock;
    _deferredSignOut = _deferredLock = false;
    if (!restored) unawaited(_finishDesktop(signOut, lock));
  }

  bool get _allowSignOut => !_disposed && inputEnabled &&
      _settings().allowRemoteControl && _settings().hostAllowInputControl;

  Future<void> _finishDesktop(bool signOut, bool lock) async {
    if (signOut && _allowSignOut) {
      if (await _platform.requestSystemSignOut()) return;
      _error = appStrings.sessionSignOutFailed;
      if (!_disposed) _changed();
    }
    if (lock && !_engine.requestScreenLock()) {
      _error = appStrings.screenLockFailed;
      if (!_disposed) _changed();
    }
  }

  void _finishDesktopAfterSession(_HostAttempt attempt) {
    final lock = Platform.isMacOS && _settings().hostLockScreenAfterSession;
    final signOut = _allowSignOut && attempt.streaming && !attempt.viewOnly &&
        attempt.aux?.acceptSessionSignOut == true && attempt.aux?.signOutAfterSession == true;
    if (!lock && !signOut) return;
    if (attempt.interrupted && _enabled && !_disposed) {
      _finishLockGrace();
      _recoveringPeer = _owner(attempt);
      _deferredSignOut = signOut;
      _deferredLock = lock;
      _lockGrace = Timer(const Duration(seconds: 15), () => _finishLockGrace());
    } else {
      unawaited(_finishDesktop(signOut, lock));
    }
  }

  void _end() {
    _finishLockGrace();
    if (_replacement case final pending?) _cancelAttempt(pending);
    if (_attempt case final owner?) _cancelAttempt(owner);
  }

  void refreshHostAccess() {
    final files = !_disposed && standaloneFileTransferAvailable;
    if (!files) disconnectStandaloneFiles();
    _signaling.setHostAccess(remote: _enabled, standaloneFiles: files);
  }

  void disconnectStandaloneFiles() {
    if (_standaloneAttempt case final active?) _cancelAttempt(active);
  }

  // macOS can revoke input while the app stays in the background. Only an
  // implicit file grant depends on that permission. Never prompt while checking.
  Future<void> _checkFileGrant(_HostAttempt attempt) async {
    if (!attempt.active || _settings().standaloneFileTransferExplicit) return;
    final permission = await _platform.hostPermissions(input: true);
    if (!attempt.active || _settings().standaloneFileTransferExplicit) return;
    if (permission != 'ready') {
      _cancelAttempt(attempt);
      await refreshAuthorization();
      return;
    }
    attempt.auxPoll = Timer(const Duration(seconds: 2), () => _checkFileGrant(attempt));
  }

  void _cancelAttempt(_HostAttempt attempt, {bool notifyPeer = true}) {
    if (!attempt.active) return;
    attempt.cancelled.complete();
    attempt.relay?.close();
    if (identical(_replacement, attempt)) {
      _replacement = null;
      _changed();
    }
    attempt.portMapping?.dispose();
    attempt.fileWorkspace?.dispose();
    attempt.standaloneFiles?.close();
    final transport = attempt.transport;
    if (transport != null) _engine.cancelHostTransport(transport);
    if (attempt.lan != null) {
      attempt.lan!.close();
    } else if (notifyPeer) {
      _signalEnd(attempt.request);
    }
  }

  void _signalEnd(
    IncomingConnectEvent request, {
    bool failed = false,
    String? reason,
  }) {
    _signaling.sendSessionEnd(
      sessionId: request.sessionId,
      targetDeviceId: request.clientId,
      reason:
          reason ?? (failed ? 'Mac host session failed' : 'Host stopped session'),
      role: 'host',
      failed: failed,
    );
  }

  void _reject(IncomingConnectEvent request, String code, String reason) {
    _signaling.sendJson({
      'type': 'connect_reject',
      'sessionId': request.sessionId,
      'targetClientDeviceId': request.clientId,
      'code': code,
      'reason': reason,
    });
  }

  Future<void> _connect(IncomingConnectEvent request) async {
    final sid = request.sessionId;
    if (_disposed || !_sessionId.hasMatch(sid) || request.clientId.isEmpty) return;
    final fileOnly = request.fileTransferOnly;
    final settings = _settings();
    final selectedRoots = fileOnly ? _standaloneFileRoots() : const <String>[];
    bool filesAllowed() =>
        standaloneFileTransferEnabled &&
        selectedRoots.isNotEmpty &&
        listEquals(_standaloneFileRoots(), selectedRoots);
    if (fileOnly) {
      if (request.relayOnly) {
        return _reject(request, 'FILE_TRANSFER_P2P_REQUIRED', fileWorkspaceP2pFailure);
      }
      if (!_engine.supportsStandaloneFileHost ||
          !_signaling.isAccountAuthenticated ||
          !request.sameAccountVerified ||
          request.sameAccountSecret?.trim().isNotEmpty != true ||
          !request.encrypted || request.viewOnly || request.extendedDisplay || request.webRtc) {
        return _reject(request, 'FILE_TRANSFER_UNSUPPORTED', 'Invalid standalone file session');
      }
      if (!filesAllowed()) {
        return _reject(request, 'FILE_TRANSFER_DISABLED', 'No folder authorized for file transfer');
      }
      if (_standaloneAttempt?.request.sessionId == sid ||
          _attempt?.request.sessionId == sid || _replacement?.request.sessionId == sid) {
        return;
      }
      if (_standaloneAttempt != null) {
        return _reject(request, 'HOST_BUSY', 'Host is serving another file session');
      }
    } else {
      if (_standaloneAttempt?.request.sessionId == sid) return;
      if (isControllingDevice(request.clientId)) {
        return _reject(request, OsmiumErrorCode.reverseSession.toString(), '');
      }
      if (request.extendedDisplay) {
        await _connectExtendedDisplay(request);
        return;
      }
      if (!_enabled) {
        return _reject(request, 'REMOTE_DISABLED', 'Mac host disabled remote control');
      }
      if (request.encrypted != (request.encryptionRequired || settings.enableEncryption)) {
        return _reject(request, 'ENCRYPTION_MISMATCH', 'Encryption setting mismatch');
      }
      if (request.webRtc) {
        return _reject(request, 'TRANSPORT_ERROR', 'Mac host does not support WebRTC');
      }
    }
    final previous = fileOnly ? null : _attempt;
    if (previous?.request.sessionId == sid || _replacement?.request.sessionId == sid) return;
    if (!fileOnly && (_replacement != null ||
        (previous != null &&
            (!previous.handshakeStarted || previous.request.clientId != request.clientId)))) {
      return _reject(request, 'HOST_BUSY', 'Mac host is busy');
    }
    final relayOnly = !fileOnly && (settings.relayOnly || request.relayOnly);
    final viewOnly = !fileOnly &&
        (request.viewOnly || !inputEnabled || !settings.hostAllowInputControl);
    final attempt = _HostAttempt(request, viewOnly);
    if (fileOnly) {
      _standaloneAttempt = attempt;
    } else if (previous == null) {
      _attempt = attempt;
      _error = null;
      _changed();
    } else {
      _replacement = attempt;
    }
    final token = Uint8List.fromList(
      List.generate(
        16,
        (i) => int.parse(sid.substring(i * 2, i * 2 + 2), radix: 16),
      ),
    );
    Pointer<Void>? host;
    DerivedSessionMaterial? material;
    Timer? retry;
    StreamSubscription<RelayFallbackEvent>? relaySub;
    Future<bool>? audioSetup;
    Future<(int, String)?>? pendingVideo;
    void discardProbe(Future<(int, String)?> probe) {
      probe.then((result) {
        if (result != null) {
          _engine.destroyTransport(Pointer<Void>.fromAddress(result.$1));
        }
      }).ignore();
    }
    var authenticated = false;
    var tunnelReady = false;
    String? endReason;
    var allowedRoots = const <String>[];
    var filePeerReady = false;
    try {
      if (fileOnly) {
        if (_usesSystemSettings && !settings.standaloneFileTransferExplicit &&
            await _platform.hostPermissions(input: true) != 'ready') {
          await refreshAuthorization();
          return _reject(request, 'FILE_TRANSFER_DISABLED', 'File access unavailable');
        }
        allowedRoots = [
          for (final path in selectedRoots)
            if (await canAccessStandaloneFileDirectory(path)) path,
        ];
        if (allowedRoots.isEmpty || !attempt.active || !filesAllowed()) {
          return _reject(
            request,
            'FILE_TRANSFER_DISABLED',
            'Authorized folder is unavailable',
          );
        }
      } else {
        final confirm = confirmIncoming;
        if (!request.sameAccountVerified &&
            settings.requireApprovalDialog &&
            confirm != null) {
          final allowed = await confirm(request, viewOnly);
          if (!attempt.active) return;
          if (!allowed) {
            return _reject(
              request,
              'USER_DECLINED',
              'Host user declined connection',
            );
          }
          if (!_enabled) {
            return _reject(
              request,
              'REMOTE_DISABLED',
              'Host disabled remote control',
            );
          }
        }
        final permission = await _platform.hostPermissions(input: !viewOnly);
        if (permission != 'ready') {
          if (!attempt.active) return;
          if (_usesSystemSettings) {
            final reason = switch (permission) {
              'input' => 'Keyboard and mouse access is unavailable',
              null => 'Could not verify Mac host permissions',
              _ => 'Mac host permissions are missing',
            };
            _reject(request, 'REMOTE_DISABLED', reason);
            _cancelAttempt(attempt, notifyPeer: false);
            await refreshAuthorization();
            return;
          }
          _enabled = false;
          refreshHostAccess();
          _error = _authorization == _HostAuthorization.x11
              ? appStrings.remoteAccessUnavailableCheckAgain
              : appStrings.hostPermissionsExpired;
          if (_usesLinuxAuthorization) unawaited(_releaseRemotePermissions());
          return _reject(
            request,
            'REMOTE_DISABLED',
            'Mac host permissions are missing',
          );
        }
      }
      if (!attempt.active) return;
      final random = Random.secure();
      final nonce = Uint8List.fromList(
        List.generate(16, (_) => random.nextInt(256)),
      );
      if (request.clientPublicKey.length > 256) throw const FormatException();
      final peerKey = base64Decode(request.clientPublicKey);
      final key = _engine.generateKeyPair();
      if (key == null) throw StateError('Key generation failed');
      Uint8List? fixedTag;
      try {
        final secret = request.sameAccountSecret;
        material = _engine.deriveSessionMaterial(
          keyHandle: key.handle,
          peerPubSpkiDer: peerKey,
          sessionToken16: token,
          challengeNonce: nonce,
          accessCode: fileOnly
              ? "$fileWorkspaceChallengePrefix$secret"
              : secret != null && secret.isNotEmpty ? secret : _code,
          localIsHost: true,
        );
        // Windows accepts the fixed code alongside the temporary one; the
        // AES key comes from ECDH alone, so only the auth tag differs.
        final fixed = !fileOnly && settings.useFixedAccessCode ? fixedAccessCode.trim() : '';
        if (fixed.isNotEmpty) {
          final alt = _engine.deriveSessionMaterial(
            keyHandle: key.handle,
            peerPubSpkiDer: peerKey,
            sessionToken16: token,
            challengeNonce: nonce,
            accessCode: fixed,
            localIsHost: true,
          );
          alt?.aesKey32.fillRange(0, 32, 0);
          fixedTag = alt?.authTag32;
        }
      } finally {
        _engine.destroyKeyPair(key.handle);
      }
      if (material == null) throw const FormatException();
      final auth = attempt.waitFor(
        _signaling.hostAuthStream,
        (e) => e.$1 == sid && e.$2 == request.clientId,
        const Duration(seconds: 15),
      );
      attempt.handshakeStarted = true;
      if (!_signaling.sendJson({
        'type': 'connect_challenge',
        'sessionId': sid,
        'targetClientDeviceId': request.clientId,
        'hostPublicKey': key.publicKeyBase64,
        'hostChallengeNonce': (fileOnly ? fileWorkspaceChallengePrefix : '') + base64Encode(nonce),
        if (viewOnly) 'viewOnly': true,
        'boundAuth': true,
        'enableEncryption': request.encrypted,
        'webrtcSupported': false,
        'relayOnly': relayOnly,
      })) {
        return;
      }
      _engine.setNatPunchConservative(settings.conservativeNatPunch);
      final (stunHost, stunPort) = _signaling.stunEndpoint(
        relayOnly: relayOnly,
        portOverride: settings.stunPortOverride,
      );
      final effectiveStunHost =
          (!relayOnly &&
              settings.stunPortOverride <= 0 &&
              request.stunHost.isNotEmpty)
          ? request.stunHost
          : stunHost;
      final effectiveStunPort =
          (!relayOnly &&
              settings.stunPortOverride <= 0 &&
              request.stunPort > 0)
          ? request.stunPort
          : stunPort;
      if (request.sameAccountVerified && !fileOnly && !relayOnly) {
        pendingVideo = _createTransportFn(effectiveStunHost, effectiveStunPort, settings.enableIpv6Direct);
        pendingVideo.ignore();
      }
      final proof = await auth;
      if (!attempt.active || proof == null) return;
      if (fileOnly && !filesAllowed()) {
        return _reject(request, 'FILE_TRANSFER_UNSUPPORTED', 'Bound file authorization required');
      }
      final expected = proof.$4 || fileOnly
          ? material.bindSignalingAuthTag()
          : material.authTag32;
      final expectedFixed = fixedTag != null && proof.$4
          ? material.bindSignalingAuthTag(fixedTag)
          : fixedTag;
      if (!_validTag(proof.$3, expected) &&
          (expectedFixed == null || !_validTag(proof.$3, expectedFixed))) {
        return _reject(
          request,
          'INVALID_ACCESS_CODE',
          'Invalid remote access code',
        );
      }
      authenticated = true;
      if (previous != null) {
        if (!_enabled || isControllingDevice(request.clientId)) {
          return _reject(request, 'HOST_BUSY', 'Mac host is busy');
        }
        previous.interrupted = _owner(previous) == _owner(attempt);
        _cancelAttempt(previous);
        final released = await attempt.race(
          previous.released.future,
          const Duration(seconds: 15),
        );
        if (!attempt.active) return;
        if (released != true || _attempt != null || !_enabled) {
          return _reject(request, 'HOST_BUSY', 'Mac host is busy');
        }
        _replacement = null;
        _attempt = attempt;
        _error = null;
        _changed();
      }
      Future<(int, String)?> claimHostTransport() async {
        final probe = pendingVideo ?? _createTransportFn(effectiveStunHost, effectiveStunPort, settings.enableIpv6Direct);
        pendingVideo = null;
        try {
          final res = relayOnly
              ? await probe
              : await probe.timeout(const Duration(milliseconds: 3500));
          if (res != null) return res;
        } on TimeoutException {
          discardProbe(probe);
        }
        if (!attempt.active) return null;
        if (!relayOnly) {
          final local = await _createLocalTransportFn(settings.enableIpv6Direct);
          if (local != null) return local;
        }
        return _createTransportFn(null, 0, settings.enableIpv6Direct);
      }

      final created = await claimHostTransport();
      if (created == null) throw StateError('Transport unavailable');
      final (address, candidates) = created;
      final transport = Pointer<Void>.fromAddress(address);
      attempt.transport = transport;
      if (!attempt.active) return;
      _engine.setHostRole(transport);
      if (fileOnly) {
        if (!_engine.setTransportKey(transport, material.aesKey32) ||
            !_engine.setTransportEncryption(transport, true)) {
          throw StateError('Encrypted file transport unavailable');
        }
      } else {
        _engine.configureTransportCrypto(
          transport: transport,
          aesKey32: material.aesKey32,
          enabled: request.encrypted,
        );
      }
      String audioCandidates = '[]';
      final captureAudio = !fileOnly &&
          settings.hostCaptureAudio &&
          await _platform.supportsHostAudio();
      if (captureAudio && !request.audioMuxOnly && attempt.active) {
        final audioKey = _engine.deriveAudioKey(material.aesKey32);
        if (audioKey != null) {
          try {
            final audio = await _createTransportFn(
              effectiveStunHost,
              effectiveStunPort,
              settings.enableIpv6Direct,
            );
            if (audio != null) {
              final pointer = Pointer<Void>.fromAddress(audio.$1);
              attempt.audioTransport = pointer;
              audioCandidates = audio.$2;
              _engine.setHostRole(pointer);
              _engine.configureTransportCrypto(
                transport: pointer,
                aesKey32: audioKey,
                enabled: request.encrypted,
              );
            }
          } catch (_) {
            _engine.destroyTransport(attempt.audioTransport);
            attempt.audioTransport = null;
          } finally {
            audioKey.fillRange(0, audioKey.length, 0);
          }
        }
      }
      material.aesKey32.fillRange(0, 32, 0);
      if (!attempt.active) return;

      final fallback = Completer<RelayFallbackEvent>();
      final audioFallback = Completer<RelayFallbackEvent>();
      if (!fileOnly) {
        relaySub = _signaling.relayFallbackStream.listen((event) {
          if (event.sessionId.toUpperCase() != sid) return;
          if (tunnelReady && event.channel == 'video') {
            if (request.encrypted) _acceptLiveRelay(event, transport, token, attempt);
            return;
          }
          final pending = event.channel == 'audio' ? audioFallback : fallback;
          if (!pending.isCompleted) pending.complete(event);
        });
      }
      final bridge = attempt.waitFor(
        _signaling.bridgeReadyStream,
        (e) =>
            e.sessionId.toUpperCase() == sid &&
            (e.peerDeviceId.isEmpty ||
                DeviceIdentity.normalizeDeviceId(e.peerDeviceId) ==
                    request.clientId),
        const Duration(seconds: 18),
      );
      void publishCandidates() {
        _signaling.sendBridgeCandidates(
          sessionId: sid,
          candidatesJson: relayOnly ? '[]' : candidates,
          audioCandidatesJson: relayOnly ? '[]' : audioCandidates,
          fileWorkspace: fileOnly,
        independentAudio: attempt.audioTransport != null,
        );
      }

      // Fast 2-RTT handshake: piggyback host candidates inside connect_auth_verified so
      // OsmiumServer dispatches bridge_ready to both peers immediately.
      if (!_signaling.sendConnectAuthVerified(
        sessionId: sid,
        targetClientDeviceId: request.clientId,
        candidatesJson: relayOnly ? '[]' : candidates,
        audioCandidatesJson: relayOnly ? '[]' : audioCandidates,
        fileWorkspace: fileOnly,
        independentAudio: attempt.audioTransport != null,
      )) {
        return;
      }
      retry = Timer.periodic(const Duration(seconds: 4), (_) {
        if (attempt.active) publishCandidates();
      });
      final route = await bridge;
      retry.cancel();
      if (!attempt.active || route == null) return;
      final qualityHint = route.p2pQualityHint;
      if (qualityHint != null && !fileOnly && !relayOnly) {
        _engine.mainlandP2pMonitor?.configure(transport, qualityHint);
      }
      _engine.setTransportPunchHint(
        transport: transport,
        punchDelayMs: route.punchDelayMs,
        samePublicNetwork: route.samePublicNetwork,
      );
      final audioTransport = route.separateAudioNegotiated
          ? attempt.audioTransport
          : null;
      if (audioTransport != null) {
        _engine.setTransportPunchHint(
          transport: audioTransport,
          punchDelayMs: 0,
          samePublicNetwork: route.samePublicNetwork,
        );
        final audioToken = Uint8List.fromList(token);
        audioToken[15] ^= 0xA5;
        audioSetup = _connectAudio(
          attempt,
          audioTransport,
          audioToken,
          route,
          relayOnly,
          audioFallback,
        );
      }
      final direct =
          !relayOnly &&
          route.candidatesJson != '[]' &&
          route.candidatesJson.isNotEmpty;
      Future<bool> tryDirectVideo() async {
        var punched = false;
        for (var i = 0; direct && attempt.active && i < 2; i++) {
          if (i != 0) publishCandidates();
          punched = await _punch(address, token, route.candidatesJson);
          if (punched || fallback.isCompleted) break;
        }
        return punched;
      }

      Future<bool> switchToRelay() async {
        if (!fallback.isCompleted) {
          _signaling.sendRelayFallback(sessionId: sid);
        }
        final initial = await _signaling
            .waitForRelayAllocation(
              fallback.future,
              sessionId: sid,
              channel: 'video',
              cancelled: () => !attempt.active,
            )
            .then<RelayFallbackEvent?>(
              (event) => event,
              onError: (Object _) => null,
            );
        if (!attempt.active || initial == null || initial.routeId.isEmpty || initial.relayToken.isEmpty) {
          return false;
        }
        attempt.relay = _HostRelay(_engine, transport, _signaling);
        final connected = await attempt.relay!.follow(_signaling, initial, token, attempt);
        return connected;
      }

      _engine.configureTransportP2pUpgrade(
        transport: transport,
        enabled: !fileOnly && !relayOnly,
        stunHost: relayOnly ? null : effectiveStunHost,
        stunPort: relayOnly ? 0 : effectiveStunPort,
        initialDelayMs: 1000,
        intervalMs: 15000,
      );

      final punched = await tryDirectVideo();
      if (!attempt.active) return;
      if (fileOnly &&
          (!punched || !StandaloneFileChannel.isP2pRoute(_engine.getTransportRoute(transport)))) {
        return _reject(request, 'FILE_TRANSFER_P2P_REQUIRED', fileWorkspaceP2pFailure);
      }
      final usedRelay = !punched && await switchToRelay();
      if (!attempt.active) return;
      if (!punched && !usedRelay) {
        if (attempt.active) throw StateError('Relay unavailable');
        return;
      }
      if (!attempt.active) return;
      _engine.setTransportKcpEnabled(
        transport: transport,
        enabled: !fileOnly && punched && route.kcpEnabled,
      );
      if (fileOnly) {
        final tag = material.authTag32;
        final verified = await _waitFileHostAuth(address, tag, 5500);
        if (!attempt.active || !filesAllowed()) return;
        if (verified == 0) {
          return _reject(request, 'FILE_TRANSFER_P2P_REQUIRED', fileWorkspaceP2pFailure);
        }
        if (verified != 1) {
          return _reject(request, 'INVALID_ACCESS_CODE', 'File session authentication failed');
        }
        if (_usesSystemSettings) {
          await _checkFileGrant(attempt);
          if (!attempt.active || !filesAllowed()) return;
        }
        final workspace = attempt.standaloneFiles = StandaloneFileChannel(
          isHost: true,
          send: (type, bytes) => _engine.sendTransportPacket(transport, type, bytes),
          receive: (limit) => _engine.receiveTransportPacket(transport, limit, 0),
          allowed: () => attempt.active && filesAllowed(),
          route: () => _engine.getTransportRoute(transport),
          onPeerReady: () => filePeerReady = true,
        );
        attempt.fileWorkspace = HostFileWorkspace(
          workspace.aux,
          direct: () => attempt.active,
          fileAllowed: filesAllowed,
          roots: allowedRoots,
        );
        tunnelReady = true;
        workspace.start();
        await workspace.ended;
        if (workspace.interrupted) endReason = 'NETWORK_PATH_LOST';
        return;
      }
      final tag = material.authTag32;
      int? macDisplayId;
      if (Platform.isMacOS && settings.hostMacDisplayUuid.isNotEmpty) {
        // Zero requests the primary display without reusing the UUID's old index.
        macDisplayId =
            await _platform.macDisplayId(settings.hostMacDisplayUuid) ?? 0;
        if (!attempt.active) return;
      }
      final capture = HostCaptureConfig.fromSettings(
        settings,
        macDisplayId: macDisplayId,
        viewOnly: viewOnly,
        privacyWallpaperPath:
            settings.hostAllowPrivacyScreen &&
                settings.hostUsePrivacyWallpaper &&
                !viewOnly
            ? await _platform.privacyWallpaperPath()
            : null,
      );
      if (!attempt.active) return;
      var (result, hostAddress) = await _startHost(
        address,
        tag,
        viewOnly,
        settings.hostCaptureCursor,
        captureAudio,
        punched ? 5500 : 12000,
        capture,
      );
      if (result == 0 &&
          punched &&
          attempt.active &&
          await switchToRelay() &&
          attempt.active) {
        _engine.setTransportKcpEnabled(transport: transport, enabled: false);
        (result, hostAddress) = await _startHost(
          address,
          tag,
          viewOnly,
          settings.hostCaptureCursor,
          captureAudio,
          12000,
          capture,
        );
      }
      if (hostAddress != 0) host = Pointer<Void>.fromAddress(hostAddress);
      if (!attempt.active) return;
      if (host == null || result != 1) {
        if (result == -1) {
          return _reject(
            request,
            'INVALID_ACCESS_CODE',
            'Tunnel authentication failed',
          );
        }
        throw StateError('Host engine unavailable');
      }
      tunnelReady = true;
      if (punched && request.encrypted && fallback.isCompleted) {
        final offer = await fallback.future;
        if (!attempt.active) return;
        _acceptLiveRelay(offer, transport, token, attempt);
      }
      final handle = host;
      if (audioSetup != null && audioTransport != null) {
        audioSetup = audioSetup.then((connected) {
          if (connected && attempt.active) {
            _engine.attachHostAudio(handle, audioTransport);
          }
          return connected;
        });
      }
      if (!viewOnly) {
        _attachHostAux(attempt, handle, reliable: attempt.relay != null || route.kcpEnabled);
      }
      final clock = Stopwatch()..start();
      var lastConfirm = -2000;
      while (attempt.active) {
        final status = _engine.hostStatus(host);
        if (status < 0) {
          if (status == -3) {
            attempt.interrupted = true;
            endReason = 'NETWORK_PATH_LOST';
          }
          if (status == -2) {
            if (_usesSystemSettings) await refreshAuthorization();
            if (Platform.isMacOS) endReason = 'HOST_CAPTURE_INIT_FAILED';
            _error = Platform.isLinux
                ? appStrings.screenSharingStopped
                : appStrings.screenSharingFailed;
          }
          break;
        }
        if (!attempt.streaming && status == 1) {
          _markStreaming(attempt);
        }
        attempt.feedback?.sample(_engine.getTransportRoute(attempt.transport));
        if (attempt.streaming &&
            clock.elapsedMilliseconds - lastConfirm >= 2000 &&
            clock.elapsedMilliseconds <= 15000) {
          _signaling.sendSessionConfirm(sessionId: sid);
          lastConfirm = clock.elapsedMilliseconds;
        }
        if (!attempt.streaming && clock.elapsedMilliseconds >= 15000) {
          _error = appStrings.screenCaptureTimedOut;
          if (Platform.isMacOS) endReason = 'HOST_CAPTURE_INIT_FAILED';
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    } on FormatException {
      if (attempt.active) {
        _reject(request, 'BAD_TOKEN', 'Invalid connection request');
      }
    } catch (_) {
      if (attempt.active) {
        if (identical(_attempt, attempt)) _error = appStrings.couldNotConnectToTheRemoteDevice;
        if (!tunnelReady) {
          _reject(request, 'TRANSPORT_ERROR', fileOnly ? 'Cannot start file session' : 'Cannot start Mac host session');
        }
      }
    } finally {
      attempt.feedback?.finish(interrupted: attempt.interrupted);
      if (attempt.active) {
        if (authenticated) {
          _signalEnd(request,
            failed: fileOnly ? !filePeerReady : !attempt.streaming,
            reason: endReason,
          );
        }
        attempt.cancelled.complete();
      }
      if (pendingVideo != null) discardProbe(pendingVideo!);
      retry?.cancel();
      attempt.auxPoll?.cancel();
      attempt.clipboard?.dispose();
      if (attempt.aux != null) await _platform.setHostGamepadReports(const []);
      attempt.portMapping?.dispose();
      attempt.fileWorkspace?.dispose();
      attempt.standaloneFiles?.close();
      attempt.aux?.dispose();
      await relaySub?.cancel();
      attempt.relay?.close();
      attempt.audioRelay?.close();
      if (host != null) await _stopHost(host.address);
      if (attempt.streaming) {
        onDesktopEnded?.call(request.sessionId, attempt.interrupted && _enabled && !_disposed);
        await _platform.hostSessionEnded();
        attempt.lockWindow = false;
        _finishDesktopAfterSession(attempt);
        _changed();
      }
      await audioSetup;
      _engine.destroyTransport(attempt.audioTransport);
      final transport = attempt.transport;
      attempt.transport = null;
      _engine.destroyTransport(transport);
      material?.aesKey32.fillRange(0, 32, 0);
      material?.authTag32.fillRange(0, 32, 0);
      if (identical(_standaloneAttempt, attempt)) _standaloneAttempt = null;
      if (identical(_replacement, attempt)) _replacement = null;
      if (identical(_attempt, attempt)) {
        _attempt = null;
        if (tunnelReady &&
            refreshesCodeAfterSession(
              _settings().accessCodeRefreshPolicy,
              sameAccount: request.sameAccountVerified,
            )) {
          _rotateCode();
        }
      }
      attempt.released.complete(true);
      _changed();
    }
  }

  Future<void> acceptLan(LanChannel link, String name, String ip, int port, bool Function() authorized) async {
    if (_disposed || !canAcceptConnection || !authorized() || isControllingDevice('lan:${link.fingerprint}')) {
      await link.reject(LanError.busy);
      return;
    }
    final settings = _settings();
    final viewOnly = !inputEnabled || !settings.hostAllowInputControl;
    final request = IncomingConnectEvent({
      'sessionId': 'LAN:${LanNetwork.hex(LanNetwork.randomBytes(16))}',
      'clientName': name,
      'observedClientIp': ip,
      'enableEncryption': true,
      'viewOnlyRequested': viewOnly,
    });
    final attempt = _HostAttempt(request, viewOnly, lan: link);
    _attempt = attempt;
    _error = null;
    _changed();
    bool active() => !_disposed && attempt.active && _enabled && !link.closed && authorized() &&
        (viewOnly || (inputEnabled && _settings().hostAllowInputControl));
    Pointer<Void>? handle;
    final setup = Timer(const Duration(seconds: 45), () => _cancelAttempt(attempt));
    try {
      if (settings.requireApprovalDialog) {
        final confirm = confirmIncoming;
        if (confirm == null ||
            await attempt.race(confirm(request, viewOnly), const Duration(seconds: 45)) != true) {
          if (active()) await link.reject(LanError.declined);
          return;
        }
      }
      if (!active()) return;
      final permission = await _platform.hostPermissions(input: !viewOnly);
      if (!active()) return;
      if (permission != 'ready') {
        await link.reject(LanError.unavailable);
        await refreshAuthorization();
        return;
      }
      final displayId = Platform.isMacOS && settings.hostMacDisplayUuid.isNotEmpty
          ? await _platform.macDisplayId(settings.hostMacDisplayUuid) ?? 0 : null;
      final audio = settings.hostCaptureAudio && await _platform.supportsHostAudio();
      final capture = HostCaptureConfig.fromSettings(settings, macDisplayId: displayId, viewOnly: viewOnly,
          privacyWallpaperPath: !viewOnly && settings.hostAllowPrivacyScreen && settings.hostUsePrivacyWallpaper
              ? await _platform.privacyWallpaperPath() : null);
      if (!active()) return;
      final (transport, localPort) = LanMedia.create(link.localIp);
      attempt.transport = transport;
      _engine.setTransportHostRole(transport);
      final offer = LanNetwork.randomBytes(34);
      ByteData.sublistView(offer).setUint16(0, localPort);
      Uint8List? tag;
      try {
        tag = LanMedia.connect(transport, link.remoteIp, port, Uint8List.sublistView(offer, 2));
        await link.send(LanMessage.mediaOffer, offer);
        if (!active()) return;
        final (result, address) = await _startHost(
            transport.address, tag, viewOnly, settings.hostCaptureCursor, audio, 4000, capture);
        if (address != 0) handle = Pointer<Void>.fromAddress(address);
        if (!active() || result != 1 || handle == null) return;
      } finally {
        offer.fillRange(0, offer.length, 0);
        tag?.fillRange(0, 32, 0);
      }
      await link.expect(LanMessage.ready, seconds: 45);
      if (!active() || _engine.hostStatus(handle) < 0) return;
      setup.cancel();
      if (!viewOnly) _attachHostAux(attempt, handle, reliable: false);
      _markStreaming(attempt);
      await link.send(LanMessage.established);
      unawaited(link.waitForClose().then<void>(
        (_) => _cancelAttempt(attempt),
        onError: (Object error) {
          if (attempt.active && error is SocketException) attempt.interrupted = true;
          _cancelAttempt(attempt);
        },
      ));
      while (active() && _engine.hostStatus(handle) >= 0) {
        attempt.feedback?.sample(1);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (active() && _engine.hostStatus(handle) == -3) attempt.interrupted = true;
    } finally {
      attempt.feedback?.finish(interrupted: attempt.interrupted);
      setup.cancel();
      if (attempt.active) attempt.cancelled.complete();
      link.close();
      attempt.auxPoll?.cancel();
      attempt.clipboard?.dispose();
      attempt.aux?.dispose();
      try {
        if (handle != null) await _stopHost(handle.address);
        if (attempt.aux != null) await _platform.setHostGamepadReports(const []);
        if (attempt.streaming) {
          await _platform.hostSessionEnded();
          _finishDesktopAfterSession(attempt);
        }
      } finally {
        _engine.destroyTransport(attempt.transport);
        if (identical(_attempt, attempt)) _attempt = null;
        attempt.released.complete(true);
        _changed();
      }
    }
  }

  void refreshClipboardPolicy() {
    final attempt = _attempt;
    if (attempt == null || !attempt.active) return;
    final aux = attempt.aux;
    if (aux != null) _sendClipboardPolicy(aux);
  }

  void _sendClipboardPolicy(AuxTransferChannel aux) {
    final settings = _settings();
    aux.sendFeatureConfig(
      sharedClipboard: settings.allowHostClipboard,
      fileTransfer: settings.allowHostClipboardFiles,
      clipboardInlineLimitBytes: settings.clipboardInlineLimitBytes,
    );
  }

  void _attachHostAux(_HostAttempt attempt, Pointer<Void> handle, {required bool reliable}) {
    final request = attempt.request;
    final lan = attempt.lan != null;
    final aux = attempt.aux = AuxTransferChannel(
      isHost: true,
      clipboardOnly: lan,
      sendRaw: (bytes) =>
          attempt.active && _engine.sendHostAux(handle, bytes),
      reliableUnderlyingTransport: reliable,
    );
    aux.acceptSessionSignOut = !request.webRtc && !request.extendedDisplay && !request.fileTransferOnly &&
        !attempt.viewOnly && (lan || request.encrypted) && _allowSignOut &&
        (Platform.isMacOS || (Platform.isLinux &&
            RegExp(r'gnome|cinnamon|mate|xfce|kde|plasma', caseSensitive: false)
                .hasMatch(Platform.environment['XDG_CURRENT_DESKTOP'] ?? '')));
    if (request.encrypted || lan) {
      attempt.portMapping = HostPortMapping(
        aux,
        (address, port) async {
          final confirm = confirmPortMapping;
          if (confirm == null || !attempt.active) return false;
          return await confirm(request, address, port) && attempt.active;
        },
        pool: terminals,
        owner: _owner(attempt),
        terminalOnly: lan,
        requestAdmin: (released, current) async {
          final confirm = confirmSystemTerminal;
          if (!current() || confirm == null) return false;
          return PosixTerminal.confirmLocally(() async {
            final accepted = await confirm(request, released)
                .timeout(const Duration(seconds: 55), onTimeout: () => false);
            return accepted && current();
          });
        },
        terminalAllowed: () => !_disposed && _enabled && _inputEnabled && attempt.active && attempt.streaming &&
            _attempt == attempt && !attempt.interrupted && !attempt.lockWindow && _settings().hostAllowInputControl,
        approveShell: Platform.isLinux || Platform.isMacOS
            ? () async {
                if (!attempt.active || !attempt.streaming || _attempt != attempt ||
                    !_settings().hostAllowInputControl || !_inputEnabled || attempt.lockWindow) {
                  return false;
                }
                if (!lan && !request.webRtc && !request.viewOnly && request.encrypted &&
                    request.sameAccountVerified && _signaling.isAccountAuthenticated &&
                    request.sameAccountSecret?.trim().isNotEmpty == true &&
                    request.controllerUserId?.isNotEmpty == true &&
                    request.controllerUserId == terminalAccount?.call()) {
                  return true;
                }
                final confirm = confirmShell;
                if (confirm == null) return false;
                return await PosixTerminal.confirmLocally(
                  () => confirm(request, attempt.cancelled.future)
                      .timeout(const Duration(seconds: 55), onTimeout: () => false),
                ) &&
                    attempt.active &&
                    attempt.streaming &&
                    _settings().hostAllowInputControl;
              }
            : null,
      );
    }
    _sendClipboardPolicy(aux);
    attempt.clipboard = SessionClipboard(
      platform: _platform,
      channel: aux,
      canShare: () => attempt.active && attempt.streaming && _settings().allowHostClipboard,
      canWatch: () => shouldWatchClipboard?.call() ?? true,
      onChanged: () {
        if (attempt.active) _changed();
      },
    );
    aux.progressStream.listen((progress) {
      if (!attempt.active) return;
      attempt.transfer = progress;
      _changed();
    });
    var drainingAux = false;
    void drainAux() {
      if (!attempt.active) return;
      drainingAux = _engine.pollHostAux(handle, aux.handleIncomingPacket);
      if (drainingAux) Timer.run(drainAux);
    }

    aux.pollHostPackets = () {
      if (!attempt.active) return;
      final old = (aux.canSendClipboard, aux.canSendFile);
      _sendClipboardPolicy(aux);
      if (!drainingAux) drainAux();
      final reports = _engine.pollHostGamepads(handle);
      if (reports.isNotEmpty) {
        unawaited(_platform.setHostGamepadReports(reports));
      }
      if (old != (aux.canSendClipboard, aux.canSendFile)) _changed();
    };
  }

  Future<void> _sendDesktopWallpaper(_HostAttempt attempt, AuxTransferChannel aux) async {
    if (!attempt.active || !attempt.streaming) return;
    final bytes = await _platform.desktopWallpaperPreview();
    if (attempt.active && attempt.streaming && bytes != null) {
      aux.sendDesktopWallpaper(bytes);
    }
  }

  void _markStreaming(_HostAttempt attempt) {
    _finishLockGrace(restored: _recoveringPeer == _owner(attempt));
    final request = attempt.request;
    attempt.streaming = true;
    attempt.streamingSince = DateTime.now();
    attempt.feedback = feedbackJournal?.call()?..mark(5);
    onDesktopStarted?.call(request);
    final aux = attempt.aux;
    if (Platform.isMacOS && aux != null && request.encrypted) {
      if (attempt.lan != null) {
        aux.onDesktopWallpaperRequested = () => unawaited(_sendDesktopWallpaper(attempt, aux));
      } else if (request.sameAccountVerified) {
        unawaited(_sendDesktopWallpaper(attempt, aux));
      }
    }
    final current = _settings();
    attempt.lockWindow = current.hostLockWindowDuringRemote;
    unawaited(
      _platform.hostSessionStarted(
        controllerName: request.clientName.trim().isEmpty
            ? request.clientId
            : request.clientName,
        notify: current.hostNotifyOnConnect,
        dockAttention: current.hostFlashDockOnConnect,
        lockWindow: attempt.lockWindow,
      ),
    );
    _changed();
  }

  Future<bool> _connectAudio(
    _HostAttempt attempt,
    Pointer<Void> transport,
    Uint8List token,
    BridgeReadyEvent route,
    bool relayOnly,
    Completer<RelayFallbackEvent> fallback,
  ) async {
    final sid = attempt.request.sessionId;
    try {
      final candidates = route.audioCandidatesJson.trim();
      final direct = !relayOnly && candidates.isNotEmpty && candidates != '[]';
      for (var i = 0; direct && attempt.active && i < 2; i++) {
        if (await _punch(transport.address, token, candidates)) {
          return attempt.active;
        }
        if (fallback.isCompleted) break;
      }
      if (!attempt.active) return false;
      if (!fallback.isCompleted) {
        _signaling.sendRelayFallback(sessionId: sid, channel: 'audio');
      }
      final initial = await _signaling
          .waitForRelayAllocation(
            fallback.future,
            sessionId: sid,
            channel: 'audio',
            cancelled: () => !attempt.active,
          )
          .then<RelayFallbackEvent?>(
            (event) => event,
            onError: (Object _) => null,
          );
      if (!attempt.active || initial == null || initial.routeId.isEmpty || initial.audioRelayToken.isEmpty) {
        return false;
      }
      final relay = attempt.audioRelay = _HostRelay(
        _engine,
        transport,
        _signaling,
      );
      final connected = await relay.follow(_signaling, initial, token, attempt);
      if (!connected) relay.close();
      return connected;
    } catch (_) {
      attempt.audioRelay?.close();
      return false;
    }
  }

  static final _sessionId = RegExp(r'^[0-9A-F]{32}$');

  static bool _validTag(String encoded, Uint8List expected) {
    if (encoded.length != 44) return false;
    try {
      final actual = base64Decode(encoded);
      if (actual.length != 32) return false;
      var diff = 0;
      for (var i = 0; i < 32; i++) {
        diff |= actual[i] ^ expected[i];
      }
      return diff == 0;
    } on FormatException {
      return false;
    }
  }

  Future<void> _connectExtendedDisplay(IncomingConnectEvent request) async {
    final sid = request.sessionId;
    if (!request.sameAccountVerified ||
        request.sameAccountSecret == null ||
        request.sameAccountSecret!.trim().isEmpty) {
      return _reject(
        request,
        'FORBIDDEN',
        'Extended display requires the same logged-in account',
      );
    }
    if (_extendedDisplays.containsKey(sid)) return;

    final settings = _settings();
    final relayOnly = settings.relayOnly || request.relayOnly;
    final hostEncrypt = request.encryptionRequired || settings.enableEncryption;
    if (request.encrypted != hostEncrypt) {
      return _reject(
        request,
        'ENCRYPTION_MISMATCH',
        'Encryption setting mismatch between host and device',
      );
    }
    if (request.webRtc) {
      return _reject(
        request,
        'TRANSPORT_ERROR',
        'Mac host does not support WebRTC',
      );
    }

    final perms = await _queryHostPermissions();
    if (_disposed) return;
    if (isControllingDevice(request.clientId)) {
      return _reject(request, OsmiumErrorCode.reverseSession.toString(), '');
    }
    if (!_engine.isVirtualDisplaySupported || !perms.hasScreen) {
      return _reject(
        request,
        'VIRTUAL_DISPLAY_DRIVER_UNAVAILABLE',
        'Virtual display is unavailable or screen capture permission is missing on host',
      );
    }

    if (isDeviceExtendedDisplayActive(request.clientId)) {
      disconnectExtendedDisplayByDevice(request.clientId, notifyPeer: false);
    }

    final activeCount = _extendedDisplays.values.where((r) => r.active).length;
    if (activeCount >= maxConcurrentExtendedDisplays) {
      return _reject(
        request,
        'HOST_BUSY',
        'Maximum wireless extended displays already connected',
      );
    }

    final slotId = _allocateVirtualDisplaySlot();
    if (slotId == null) {
      return _reject(
        request,
        'HOST_BUSY',
        'Maximum wireless extended displays already connected',
      );
    }

    final spec = request.extendedDisplaySpec ?? const ExtendedDisplaySpec();
    final reqW = (spec.width > 0 ? spec.width : 1920).clamp(320, OsmiumConstants.maxStreamWidth) & ~1;
    final reqH = (spec.height > 0 ? spec.height : 1080).clamp(320, OsmiumConstants.maxStreamHeight) & ~1;
    final reqHz = spec.refreshRate.clamp(30, OsmiumConstants.maxStreamFps);
    final deviceLabel =
        (request.controllerDeviceName != null &&
            request.controllerDeviceName!.trim().isNotEmpty)
        ? request.controllerDeviceName!.trim()
        : (request.clientName.trim().isNotEmpty
              ? request.clientName.trim()
              : DeviceIdentity.formatDeviceId(request.clientId));

    final rt = _ExtendedDisplayRuntime(
      request: request,
      viewOnly: request.viewOnly ||
          !settings.hostAllowInputControl ||
          !_settings().hostAllowInputControl ||
          !perms.hasInput,
      slotId: slotId,
      info: ExtendedDisplaySessionInfo(
        sessionId: sid,
        clientDeviceId: request.clientId,
        clientDeviceName: deviceLabel,
        slotId: slotId,
        displayId: 0,
        width: reqW,
        height: reqH,
        refreshRate: reqHz,
        startedAt: DateTime.now(),
      ),
    );
    _extendedDisplays[sid] = rt;
    _changed();

    final token = Uint8List.fromList(
      List.generate(
        16,
        (i) => int.parse(sid.substring(i * 2, i * 2 + 2), radix: 16),
      ),
    );
    Pointer<Void>? host;
    DerivedSessionMaterial? material;
    Timer? retry;
    StreamSubscription<RelayFallbackEvent>? relaySub;
    var authenticated = false;
    var tunnelReady = false;
    try {
      final random = Random.secure();
      final nonce = Uint8List.fromList(
        List.generate(16, (_) => random.nextInt(256)),
      );
      if (request.clientPublicKey.length > 256) throw const FormatException();
      final peerKey = base64Decode(request.clientPublicKey);
      final key = _engine.generateKeyPair();
      if (key == null) throw StateError('Key generation failed');
      try {
        material = _engine.deriveSessionMaterial(
          keyHandle: key.handle,
          peerPubSpkiDer: peerKey,
          sessionToken16: token,
          challengeNonce: nonce,
          accessCode: request.sameAccountSecret!,
          localIsHost: true,
        );
      } finally {
        _engine.destroyKeyPair(key.handle);
      }
      if (material == null) throw const FormatException();

      final auth = rt.waitFor(
        _signaling.hostAuthStream,
        (e) => e.$1 == sid && e.$2 == request.clientId,
        const Duration(seconds: 15),
      );
      if (!_signaling.sendJson({
        'type': 'connect_challenge',
        'sessionId': sid,
        'targetClientDeviceId': request.clientId,
        'hostPublicKey': key.publicKeyBase64,
        'hostChallengeNonce': base64Encode(nonce),
        'boundAuth': true,
        'enableEncryption': request.encrypted,
        'webrtcSupported': false,
        'relayOnly': relayOnly,
      })) {
        return;
      }
      final proof = await auth;
      if (!rt.active || proof == null) return;
      final expected = proof.$4
          ? material.bindSignalingAuthTag()
          : material.authTag32;
      if (!_validTag(proof.$3, expected)) {
        return _reject(
          request,
          'INVALID_ACCESS_CODE',
          'Invalid extended display auth proof',
        );
      }
      authenticated = true;

      _engine.setNatPunchConservative(settings.conservativeNatPunch);
      final (stunHost, stunPort) = _signaling.stunEndpoint(
        relayOnly: relayOnly,
        portOverride: settings.stunPortOverride,
      );
      final effectiveStunHost =
          (!relayOnly &&
              settings.stunPortOverride <= 0 &&
              request.stunHost.isNotEmpty)
          ? request.stunHost
          : stunHost;
      final effectiveStunPort =
          (!relayOnly && settings.stunPortOverride <= 0 && request.stunPort > 0)
          ? request.stunPort
          : stunPort;

      Future<(int, String)?> claimHostTransport() async {
        final probe = _createTransportFn(effectiveStunHost, effectiveStunPort, settings.enableIpv6Direct);
        try {
          final res = relayOnly
              ? await probe
              : await probe.timeout(const Duration(milliseconds: 3500));
          if (res != null) return res;
        } on TimeoutException {
          unawaited(
            probe.then((late) {
              if (late != null) {
                _engine.destroyTransport(Pointer<Void>.fromAddress(late.$1));
              }
            }),
          );
        }
        if (!rt.active) return null;
        if (!relayOnly) {
          final local = await _createLocalTransportFn(settings.enableIpv6Direct);
          if (local != null) return local;
        }
        return _createTransportFn(null, 0, settings.enableIpv6Direct);
      }

      final created = await claimHostTransport();
      if (created == null) throw StateError('Transport unavailable');
      final (address, candidates) = created;
      final transport = Pointer<Void>.fromAddress(address);
      rt.transport = transport;
      if (!rt.active) return;
      _engine.setHostRole(transport);
      _engine.configureTransportCrypto(
        transport: transport,
        aesKey32: material.aesKey32,
        enabled: request.encrypted,
      );
      material.aesKey32.fillRange(0, 32, 0);

      final fallback = Completer<RelayFallbackEvent>();
      relaySub = _signaling.relayFallbackStream.listen((event) {
        if (event.sessionId.toUpperCase() != sid || event.channel == 'audio') {
          return;
        }
        if (tunnelReady) {
          if (request.encrypted) _acceptLiveRelay(event, transport, token, rt);
          return;
        }
        if (!fallback.isCompleted) fallback.complete(event);
      });
      final bridge = rt.waitFor(
        _signaling.bridgeReadyStream,
        (e) =>
            e.sessionId.toUpperCase() == sid &&
            (e.peerDeviceId.isEmpty ||
                DeviceIdentity.normalizeDeviceId(e.peerDeviceId) ==
                    request.clientId),
        const Duration(seconds: 18),
      );
      void publishCandidates() {
        _signaling.sendBridgeCandidates(
          sessionId: sid,
          candidatesJson: relayOnly ? '[]' : candidates,
          audioCandidatesJson: '[]',
          independentAudio: false,
        );
      }

      if (!_signaling.sendConnectAuthVerified(
        sessionId: sid,
        targetClientDeviceId: request.clientId,
        candidatesJson: relayOnly ? '[]' : candidates,
        audioCandidatesJson: '[]',
        independentAudio: false,
      )) {
        return;
      }
      retry = Timer.periodic(const Duration(seconds: 4), (_) {
        if (rt.active) publishCandidates();
      });
      final route = await bridge;
      retry.cancel();
      if (!rt.active || route == null) return;
      final qualityHint = route.p2pQualityHint;
      if (qualityHint != null && !relayOnly) {
        _engine.mainlandP2pMonitor?.configure(transport, qualityHint);
      }
      _engine.setTransportPunchHint(
        transport: transport,
        punchDelayMs: route.punchDelayMs,
        samePublicNetwork: route.samePublicNetwork,
      );

      final direct =
          !relayOnly &&
          route.candidatesJson != '[]' &&
          route.candidatesJson.isNotEmpty;
      Future<bool> tryDirectVideo() async {
        var punched = false;
        for (var i = 0; direct && rt.active && i < 2; i++) {
          if (i != 0) publishCandidates();
          punched = await _punchFn(address, token, route.candidatesJson);
          if (punched || fallback.isCompleted) break;
        }
        return punched;
      }

      Future<bool> switchToRelay() async {
        if (!fallback.isCompleted) {
          _signaling.sendRelayFallback(sessionId: sid);
        }
        final initial = await _signaling
            .waitForRelayAllocation(
              fallback.future,
              sessionId: sid,
              channel: 'video',
              cancelled: () => !rt.active,
            )
            .then<RelayFallbackEvent?>(
              (event) => event,
              onError: (Object _) => null,
            );
        if (!rt.active || initial == null || initial.routeId.isEmpty || initial.relayToken.isEmpty) {
          return false;
        }
        rt.relay = _HostRelay(_engine, transport, _signaling);
        final connected = await rt.relay!.follow(_signaling, initial, token, rt);
        return connected;
      }

      _engine.configureTransportP2pUpgrade(
        transport: transport,
        enabled: !relayOnly,
        stunHost: relayOnly ? null : effectiveStunHost,
        stunPort: relayOnly ? 0 : effectiveStunPort,
        initialDelayMs: 1000,
        intervalMs: 15000,
      );

      final punched = await tryDirectVideo();
      if (!rt.active) return;
      final usedRelay = !punched && await switchToRelay();
      if (!rt.active) return;
      if (!punched && !usedRelay) {
        if (rt.active) throw StateError('Relay unavailable');
        return;
      }
      if (!rt.active) return;
      _engine.setTransportKcpEnabled(
        transport: transport,
        enabled: punched && route.kcpEnabled,
      );

      final vdd = _createVirtualDisplayFn != null
          ? await _createVirtualDisplayFn(
              slotId: slotId,
              width: reqW,
              height: reqH,
              refreshHz: reqHz,
              physicalWidthMm: spec.physicalWidthMm,
              physicalHeightMm: spec.physicalHeightMm,
            )
          : _engine.createVirtualDisplay(
              slotId: slotId,
              width: reqW,
              height: reqH,
              refreshHz: reqHz,
              physicalWidthMm: spec.physicalWidthMm,
              physicalHeightMm: spec.physicalHeightMm,
            );
      if (!rt.active) {
        if (vdd != null) {
          (_destroyVirtualDisplayFn ?? _engine.destroyVirtualDisplay)(slotId);
        }
        return;
      }
      if (vdd == null || vdd.displayId <= 0) {
        return _reject(
          request,
          'VIRTUAL_DISPLAY_PLUG_FAILED',
          'Failed to create virtual extended display',
        );
      }
      rt.vddCreated = true;
      rt.info = rt.info.copyWith(
        displayId: vdd.displayId,
        width: vdd.actualWidth > 0 ? vdd.actualWidth : reqW,
        height: vdd.actualHeight > 0 ? vdd.actualHeight : reqH,
        refreshRate: reqHz,
      );
      _changed();

      final maxBitrateKbps = settings.hostLimitVideoRates
          ? settings.hostMaxBitrateKbps
          : 0;
      final capture = HostCaptureConfig(
        displayIndex: 0,
        maxWidth: rt.info.width,
        maxHeight: rt.info.height,
        maxFps: reqHz,
        maxBitrateKbps:
            !punched && (maxBitrateKbps <= 0 || maxBitrateKbps > 16000)
            ? 16000
            : maxBitrateKbps,
        codec: HostCaptureConfig.codecId(settings.hostCodec),
        encoder: settings.hostEncoderMode.index,
        udpVideoMtu: settings.udpVideoMtu == 0
            ? 0
            : settings.udpVideoMtu.clamp(
                HostCaptureConfig.minUdpVideoMtu,
                HostCaptureConfig.maxUdpVideoMtu,
              ),
        fixedFrameRate: settings.hostFixedFrameRate,
        allowPrivacyScreen: false,
      );
      final tag = material.authTag32;

      var (result, hostAddress) = await _startHostExtendedFn(
        address,
        tag,
        rt.viewOnly,
        true,
        punched ? 5500 : 12000,
        capture,
        vdd.displayId,
      );
      if (result == 0 &&
          punched &&
          rt.active &&
          await switchToRelay() &&
          rt.active) {
        _engine.setTransportKcpEnabled(transport: transport, enabled: false);
        (result, hostAddress) = await _startHostExtendedFn(
          address,
          tag,
          rt.viewOnly,
          true,
          12000,
          capture,
          vdd.displayId,
        );
      }
      if (hostAddress != 0) host = Pointer<Void>.fromAddress(hostAddress);
      if (!rt.active) return;
      if (host == null || result != 1) {
        if (result == -1) {
          return _reject(
            request,
            'INVALID_ACCESS_CODE',
            'Tunnel authentication failed',
          );
        }
        return _reject(
          request,
          'HOST_START_FAILED',
          'Failed to start extended display streaming session',
        );
      }
      tunnelReady = true;
      if (punched && request.encrypted && fallback.isCompleted) {
        final offer = await fallback.future;
        if (!rt.active) return;
        _acceptLiveRelay(offer, transport, token, rt);
      }

      final clock = Stopwatch()..start();
      var lastConfirm = -2000;
      while (rt.active) {
        final status = _engine.hostStatus(host);
        if (status < 0) break;
        if (!rt.streaming && status == 1) {
          rt.streaming = true;
          rt.feedback = feedbackJournal?.call()?..mark(5);
          rt.info = rt.info.copyWith(streaming: true);
          _changed();
        }
        rt.feedback?.sample(_engine.getTransportRoute(rt.transport));
        if (rt.streaming &&
            clock.elapsedMilliseconds - lastConfirm >= 2000 &&
            clock.elapsedMilliseconds <= 15000) {
          _signaling.sendSessionConfirm(sessionId: sid);
          lastConfirm = clock.elapsedMilliseconds;
        }
        if (!rt.streaming && clock.elapsedMilliseconds >= 15000) {
          break;
        }
        await Future.any<void>([
          Future<void>.delayed(const Duration(milliseconds: 200)),
          rt.cancelled.future,
        ]);
      }
    } on FormatException {
      if (rt.active) {
        _reject(request, 'BAD_TOKEN', 'Invalid connection request');
      }
    } catch (_) {
      if (rt.active && !tunnelReady) {
        _reject(
          request,
          'TRANSPORT_ERROR',
          'Cannot start extended display host session',
        );
      }
    } finally {
      rt.feedback?.finish();
      if (rt.active) {
        if (authenticated && rt.notifyPeerOnCleanup) {
          _signaling.sendSessionEnd(
            sessionId: request.sessionId,
            targetDeviceId: request.clientId,
            reason: rt.streaming
                ? 'Host disconnected extended display'
                : 'Extended display session failed',
            role: 'host',
            failed: !rt.streaming,
          );
        }
        rt.cancelled.complete();
      }
      retry?.cancel();
      await relaySub?.cancel();
      rt.relay?.close();
      if (host != null) await _stopHostFn(host.address);
      final transport = rt.transport;
      rt.transport = null;
      _engine.destroyTransport(transport);
      if (rt.vddCreated) {
        rt.vddCreated = false;
        (_destroyVirtualDisplayFn ?? _engine.destroyVirtualDisplay)(slotId);
      }
      material?.aesKey32.fillRange(0, 32, 0);
      material?.authTag32.fillRange(0, 32, 0);
      if (identical(_extendedDisplays[sid], rt)) {
        _extendedDisplays.remove(sid);
      }
      _changed();
    }
  }

  void _acceptLiveRelay(RelayFallbackEvent offer, Pointer<Void> transport,
      Uint8List token, _ActiveSignal attempt) {
    if (!attempt.active || attempt.relay != null || offer.unavailable || _engine.getTransportRoute(transport) == 1 ||
        offer.routeId.isEmpty || offer.relayToken.isEmpty) {
      return;
    }
    final relay = attempt.relay = _HostRelay(_engine, transport, _signaling, requirePeerReady: true);
    unawaited(() async {
      var ready = false;
      try {
        ready = await relay.follow(_signaling, offer, token, attempt);
      } on Exception catch (error) {
        debugPrint('[OsmiumRelay] Host live switch failed: ${error.runtimeType}');
      } finally {
        if (!ready && identical(attempt.relay, relay)) {
          attempt.relay = null;
          relay.close();
        }
      }
    }());
  }

  @override
  void dispose() {
    _disposed = true;
    terminals.clear();
    _enabled = false;
    unawaited(_portalPermissionChanges?.cancel());
    if (_usesLinuxAuthorization) unawaited(_releaseRemotePermissions());
    refreshHostAccess();
    disconnectAllExtendedDisplays(notifyPeers: true);
    _end();
    unawaited(_incoming.cancel());
    unawaited(_ended.cancel());
    super.dispose();
  }
}

abstract class _ActiveSignal {
  bool get active;
  _HostRelay? get relay;
  set relay(_HostRelay? value);
  Future<T?> race<T>(Future<T> future, Duration timeout);
}

class _ExtendedDisplayRuntime implements _ActiveSignal {
  _ExtendedDisplayRuntime({
    required this.request,
    required this.viewOnly,
    required this.slotId,
    required this.info,
  });

  final IncomingConnectEvent request;
  final bool viewOnly;
  final int slotId;
  ExtendedDisplaySessionInfo info;
  FeedbackJournal? feedback;
  final cancelled = Completer<void>();
  @override
  bool get active => !cancelled.isCompleted;
  bool streaming = false;
  bool vddCreated = false;
  bool notifyPeerOnCleanup = true;
  Pointer<Void>? transport;
  @override
  _HostRelay? relay;

  @override
  Future<T?> race<T>(Future<T> future, Duration timeout) =>
      Future.any<T?>([future, cancelled.future.then((_) => null)])
          .timeout(timeout, onTimeout: () => null);

  Future<T?> waitFor<T>(
    Stream<T> stream,
    bool Function(T) match,
    Duration timeout,
  ) async {
    final result = Completer<T>();
    final sub = stream.listen((event) {
      if (!result.isCompleted && match(event)) result.complete(event);
    });
    try {
      return await race(result.future, timeout);
    } finally {
      await sub.cancel();
    }
  }
}

class _HostAttempt implements _ActiveSignal {
  _HostAttempt(this.request, this.viewOnly, {this.lan});
  final LanChannel? lan;
  final IncomingConnectEvent request;
  final bool viewOnly;
  final cancelled = Completer<void>();
  final released = Completer<bool>();
  FeedbackJournal? feedback;
  bool handshakeStarted = false;
  @override
  bool get active => !cancelled.isCompleted;
  bool streaming = false;
  bool interrupted = false;
  bool lockWindow = false;
  DateTime? streamingSince;
  Pointer<Void>? transport;
  @override
  _HostRelay? relay;
  Pointer<Void>? audioTransport;
  _HostRelay? audioRelay;
  AuxTransferChannel? aux;
  HostPortMapping? portMapping;
  HostFileWorkspace? fileWorkspace;
  AuxTransferProgressEvent? transfer;
  StandaloneFileChannel? standaloneFiles;
  Timer? auxPoll;
  SessionClipboard? clipboard;

  @override
  Future<T?> race<T>(Future<T> future, Duration timeout) =>
      Future.any<T?>([future, cancelled.future.then((_) => null)])
          .timeout(timeout, onTimeout: () => null);

  Future<T?> waitFor<T>(
    Stream<T> stream,
    bool Function(T) match,
    Duration timeout,
  ) async {
    final result = Completer<T>();
    final sub = stream.listen((event) {
      if (!result.isCompleted && match(event)) result.complete(event);
    });
    try {
      return await race(result.future, timeout);
    } finally {
      await sub.cancel();
    }
  }
}

// Keep isolate closures outside the controller so they copy only FFI arguments.
Future<(int, String)?> _createTransport(
  String? stun,
  int port,
  bool enableIpv6Direct, {
  bool interfaceOnly = false,
}) => Isolate.run(() {
  final created = OsmiumEngine().createTransport(
    stunHost: stun,
    stunPort: port,
    enableIpv6Direct: enableIpv6Direct,
    interfaceOnly: interfaceOnly,
  );
  return created == null
      ? null
      : (created.handle.address, created.candidatesJson);
});

Future<bool> _punch(int address, Uint8List token, String candidates) =>
    Isolate.run(
      () => OsmiumEngine()
          .connectPeerP2P(
            transport: Pointer<Void>.fromAddress(address),
            sessionToken16: token,
            peerCandidatesJson: candidates,
            timeoutMs: 1800,
          )
          .success,
    );

Future<int> _waitFileHostAuth(int address, Uint8List tag, int timeoutMs) =>
    Isolate.run(() => OsmiumEngine().waitFileHostAuth(
      Pointer<Void>.fromAddress(address), tag, timeoutMs,
    ));

Future<(int, int)> _startHost(
  int address,
  Uint8List tag,
  bool view,
  bool showCursor,
  bool captureAudio,
  int timeout,
  HostCaptureConfig capture,
) => Isolate.run(
  () => OsmiumEngine().startHost(
    Pointer<Void>.fromAddress(address),
    tag,
    view,
    timeout,
    showCursor: showCursor,
    captureAudio: captureAudio,
    capture: capture,
  ),
);

Future<(int, int)> _startHostExtended(
  int address,
  Uint8List tag,
  bool view,
  bool showCursor,
  int timeout,
  HostCaptureConfig capture,
  int targetDisplayId,
) => Isolate.run(
  () => OsmiumEngine().startHostExtended(
    Pointer<Void>.fromAddress(address),
    tag,
    view,
    timeout,
    targetDisplayId: targetDisplayId,
    showCursor: showCursor,
    capture: capture,
  ),
);

Future<void> _stopHost(int address) => Isolate.run(
  () => OsmiumEngine().stopHost(Pointer<Void>.fromAddress(address)),
);

class _HostRelay {
  _HostRelay(this.engine, this.transport, this._signaling, {this.requirePeerReady = false});
  final bool requirePeerReady;
  final SignalingClient _signaling;
  final OsmiumEngine engine;
  final Pointer<Void> transport;
  HttpsChannel? _ws;
  Timer? _pump;
  Timer? _silenceTimer;

  CommunityRelayConnection? _community;
  bool _bound = false;

  Future<bool> follow(
    SignalingClient signaling,
    RelayFallbackEvent initial,
    Uint8List token,
    _ActiveSignal attempt,
  ) {
    final connection = _community = CommunityRelayConnection(signaling, (
      offer,
      cancelled,
      lost,
      commit,
      _,
    ) {
      final audio = offer.channel == 'audio';
      final ticket = audio ? offer.audioRelayToken : offer.relayToken;
      return open(
        buildRelayUri(
          signaling.serverUrl,
          audio ? offer.audioRelayPath : offer.relayPath,
          offer.sessionId,
          ticket,
          role: 'host',
          routeId: offer.routeId,
        ),
        token,
        attempt,
        cancelled: cancelled,
        connectionLost: lost,
        allocation: offer,
        ticket: ticket,
        commit: commit,
      );
    }, (defer) => _closeSocket(defer: defer));
    return connection.start(initial);
  }

  Future<bool> open(
    Uri uri,
    Uint8List token,
    _ActiveSignal attempt, {
    bool Function()? cancelled,
    void Function(String reason)? connectionLost,
    RelayFallbackEvent? allocation,
    CommitRelay? commit,
    String ticket = '',
  }) async {
    bool closed() => !attempt.active || _closed || cancelled?.call() == true;
    HttpsChannel? opened;
    try {
      final headers = relayAdmissionHeaders(allocation, ticket);
      final ws = await openHttpsRelay(
        uri,
        allocation?.node?.address,
        () => _signaling.connectSocket(uri, headers: headers),
        headers,
      );
      if (closed()) {
        await ws.close();
        return false;
      }
      opened = ws;
      if (commit == null) _ws = ws;
      var socketBound = false;
      bool bindNative() {
        if (socketBound) return true;
        if (closed()) return false;
        if (!_bound &&
            !engine.enableRelay(
              transport: transport,
              sessionToken16: token,
              label: ws.protocol == 'WSS' ? 'wss-relay' : 'https-relay',
            )) {
          return false;
        }
        _bound = true;
        socketBound = true;
        return true;
      }

      final inbound = await openRelayInbound(
        _signaling, ws, allocation,
        beforeProof: () => !closed(),
        commit: commit == null ? null : () => commit(
          () => !closed() && ws.readyState == HttpsChannel.open && bindNative(),
        ),
      );
      if (inbound == null || closed() ||
          (commit == null && !identical(_ws, ws))) {
        await ws.close();
        return false;
      }
      _ws = ws;

      final ready = Completer<bool>();
      if (commit != null) ready.complete(true);
      var mediaAllowed = allocation == null || commit != null;
      var flow = inbound.flowControl ?? false;
      var sent = 0, acked = 0, received = 0;
      var mediaStarted = false;
      var hasEnded = false;
      final rxClock = Stopwatch()..start();
      var lastRxMs = rxClock.elapsedMilliseconds;
      void ended(String reason) {
        if (hasEnded) return;
        hasEnded = true;
        if (!ready.isCompleted) {
          ready.complete(false);
        } else if (socketBound && !closed() && identical(_ws, ws)) {
          connectionLost?.call(reason);
        }
      }

      inbound.stream.listen(
        (dynamic raw) {
          if (closed() || !identical(_ws, ws)) return;
          lastRxMs = rxClock.elapsedMilliseconds;
          if (raw is String) {
            try {
              final message = jsonDecode(raw) as Map<String, dynamic>;
              if (message['type'] == 'relay_peer_ready' &&
                  (allocation == null ||
                      message['routeId'] == allocation.routeId)) {
                mediaAllowed = true;
                flow = message['flowControl'] == true;
                if (!ready.isCompleted) ready.complete(bindNative());
              } else if (mediaAllowed && message['type'] == 'relay_ack') {
                final value = message['bytes'];
                if (value is int && value > acked && value <= sent) {
                  acked = value;
                }
              }
            } catch (_) {}
          } else if (raw is List<int>) {
            if (!ready.isCompleted && raw.length >= 10) {
              mediaAllowed = true;
              ready.complete(bindNative());
            }
            if (!mediaAllowed) return;
            mediaStarted = true;
            if (!socketBound) return;
            engine.pushRelayBatch(
              transport,
              raw is Uint8List ? raw : Uint8List.fromList(raw),
            );
            received += raw.length;
            if (flow && ws.readyState == HttpsChannel.open) {
              ws.add('{"type":"relay_ack","bytes":$received}');
            }
          }
        },
        onDone: () => ended(
          ws.closeCode == 1000 ? 'transport_closed' : 'relay_unreachable',
        ),
        onError: (Object _) => ended('relay_unreachable'),
        cancelOnError: true,
      );
      _pump = Timer.periodic(const Duration(milliseconds: 2), (_) {
        // Keep at most one extra batch beyond the acknowledgement window.
        if (!mediaAllowed ||
            closed() ||
            !identical(_ws, ws) ||
            ws.readyState != HttpsChannel.open ||
            (flow && sent - acked >= 768 * 1024)) {
          return;
        }
        final batch = pollRelayBatch(engine, transport);
        if (batch == null) return;
        try {
          ws.add(batch);
          sent += batch.length;
        } catch (_) {}
      });
      var paired = await attempt.race(ready.future, const Duration(seconds: 12));
      if (paired == null && !requirePeerReady && attempt.active && !closed() && identical(_ws, ws)) {
        debugPrint('[OsmiumRelay] host peer not ready after 12s; keeping route open');
        mediaAllowed = true;
        paired = bindNative();
        if (!ready.isCompleted) ready.complete(paired);
      }
      final routeReady = paired == true;
      if (!routeReady) {
        if (attempt.active && !closed()) {
          debugPrint(
            '[OsmiumRelay] host peer_ready_timeout (node=${uri.scheme}://${uri.authority}${uri.path}, session=${uri.queryParameters['sessionId'] ?? ''})',
          );
        }
        if (identical(_ws, ws)) _closeSocket();
      } else if (allocation != null && !closed() && identical(_ws, ws)) {
        _silenceTimer?.cancel();
        _silenceTimer = Timer.periodic(const Duration(milliseconds: 500), (
          timer,
        ) {
          if (closed() || !identical(_ws, ws)) {
            timer.cancel();
            return;
          }
          final idleLimitMs = mediaStarted ? 4000 : 15000;
          if (mediaAllowed && rxClock.elapsedMilliseconds - lastRxMs >= idleLimitMs) {
            timer.cancel();
            debugPrint(
              '[OsmiumRelay] host silent for >= ${idleLimitMs}ms; requesting replacement route',
            );
            unawaited(ws.close());
            ended('media_timeout');
          }
        });
      }
      return routeReady && !closed();
    } catch (e) {
      if (opened != null && identical(_ws, opened)) _closeSocket();
      final sanitized = e.toString().replaceAll(
        RegExp("([?&]token=)[^&\\s\"']+", caseSensitive: false),
        r'$1<redacted>',
      );
      debugPrint(
        '[OsmiumRelay] host connect failed (node=${uri.scheme}://${uri.authority}${uri.path}, session=${uri.queryParameters['sessionId'] ?? ''}): $sanitized',
      );
      return false;
    }
  }

  bool _closed = false;
  void close() {
    _closed = true;
    _community?.close();
    _closeSocket();
  }

  void _closeSocket({bool defer = false}) {
    _pump?.cancel();
    _silenceTimer?.cancel();
    closeRelaySocket(_ws, defer);
    _ws = null;
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/services.dart';
import 'package:osmium_network/session_hint.dart';
import 'package:flutter/widgets.dart';

import '../../core/strings.dart';
import '../shell/window_language.dart';
import '../../core/models/account_models.dart';
import '../../core/models/boss_key.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/osmium_settings.dart';
import '../../core/models/remote_session_profile.dart';
import '../../services/account/account_service.dart';
import '../../services/session/remote_session_controller.dart';
import '../../services/signaling/signaling_client.dart';
import '../../services/storage/secure_storage_service.dart';
import '../../state/app_controller.dart';
import '../../core/models/port_rule.dart';
import '../../services/session/port_mapping_client.dart';
import 'remote_session_page.dart';

const _windowChannel = MethodChannel('com.osmium.mac/session_window');
const _native = MethodChannel('com.osmium.mac/native');

/// The main isolate owns the registration and all writes to account settings.
/// Session isolates have a private port and can only signal sessions they opened.
class SessionWindows {
  SessionWindows(this._app, {this.onViewingChanged}) {
    _app.signaling.forwardSessionWindowMessage = _forward;
    _state = _app.signaling.stateStream.listen((_) => _publishState());
    _app.addListener(_publishState);
    _app.host.addListener(_publishState);
    _previousHostClipboardWatch = _app.host.shouldWatchClipboard;
    _watchHostClipboard = () =>
        (_previousHostClipboardWatch?.call() ?? true) &&
        !_windows.values.any((window) => window.watchesClipboard);
    _app.host.shouldWatchClipboard = _watchHostClipboard;
  }

  final AppController _app;
  final void Function(String target, bool? viewOnly)? onViewingChanged;
  final _windows = <String, _Window>{};
  final _sessions = <String, _Window>{};
  late final StreamSubscription<SignalingConnectionState> _state;
  late final bool Function()? _previousHostClipboardWatch;
  late final bool Function() _watchHostClipboard;

  final mappingChanges = ValueNotifier<int>(0);
  Map<String, String> get devices => {
    for (final w in _windows.values) w.target: w.request.targetDeviceName,
  };
  String? route(String device) => switch (_windows[device]?.route) {
    'direct' => appStrings.p2PDirect,
    'relay' => appStrings.relay,
    _ => null,
  };
  String? status(PortRule rule) => _windows[rule.device]?.states[rule.key];
  void toggle(PortRule rule, bool enable) {
    final w = _windows[rule.device];
    if (w?.route != null && (!enable || !_app.host.windowLocked)) {
      w?.client?.send(['mapping', rule.toJson(), enable]);
    }
  }

  bool get isNotEmpty => _windows.isNotEmpty;
  bool contains(String deviceId) =>
      _windows.containsKey(DeviceIdentity.normalizeDeviceId(deviceId));

  Future<bool> open(SessionConnectRequest request) async {
    final target = DeviceIdentity.normalizeDeviceId(request.targetDeviceId);
    if (_windows.containsKey(target)) return true;
    final port = ReceivePort();
    final name = 'osmium-session-${DeviceIdentity.generateDeviceSecret()}';
    if (!IsolateNameServer.registerPortWithName(port.sendPort, name)) {
      port.close();
      return false;
    }
    final window = _Window(target, request, name, port,
        (_app.accountService.session?.userId, _app.accountService.apiBaseUrl));
    _windows[target] = window;
    mappingChanges.value++;
    port.listen((message) => unawaited(_receive(window, message)));
    try {
      return await _native.invokeMethod<bool>('openSessionWindow', {
            'port': name,
            'title': request.targetDeviceName,
          }) ??
          false;
    } finally {
      _detach(window);
    }
  }

  Map<String, Object> _sharedState() => {
    'language': _app.settings.languagePreference.name,
    'signaling': _app.signaling.sessionWindowState,
    'hostLocked': _app.host.windowLocked,
    'confirmClose': _app.settings.confirmCloseSessionWindow,
    'connectionWarnings': _app.settings.connectionWarnings,
    'allowSessionClipboard': _app.settings.allowSessionClipboard,
    'clipboardLimitMiB': _app.settings.clipboardInlineLimitMiB,
    'bossKeyModifiers': _app.settings.bossKey.modifiers,
    'bossKeyKeyCode': _app.settings.bossKey.keyCode,
    'systemProxy': _app.signaling.proxy.systemProxy,
    'bypassProxy': _app.signaling.proxy.bypass,
  };

  void _publishState() {
    if (_windows.isEmpty) return;
    final data = jsonEncode(_sharedState());
    for (final window in _windows.values) {
      window.client?.send(['state', data]);
    }
  }

  bool _forward(String session, String raw) {
    final window = _sessions[session.toUpperCase()];
    final client = window?.client;
    if (client == null) return false;
    client.send(['signal', raw]);
    return true;
  }

  bool _current(_Window window) => identical(_windows[window.target], window);

  Future<void> _receive(_Window window, Object? message) async {
    if (!_current(window)) return;
    if (message case ['hello', final SendPort port]) {
      if (window.client != null) return;
      window.client = port;
      final req = window.request;
      final peer = _app.findAccountDevice(window.target);
      port.send([
        'ready',
        jsonEncode(<String, Object?>{
          ..._sharedState(),
          'target': window.target,
          'name': req.targetDeviceName,
          'code': req.accessCode,
          'sameAccount': req.sameAccount,
          'quickLaunchName': req.quickLaunch?.name,
          'viewOnly': req.viewOnly,
          'openTerminal': req.openTerminal,
          'settings': _app.settings.toJson(),
          'profile': _app.sessionProfileFor(window.target).toJson(),
          'osVersion': peer?.osVersion,
          'allowRemotePower': peer?.allowRemotePower ?? false,
        }),
      ]);
    } else if (message case [
      'mappingState',
      final String? route,
      final Map states,
    ]) {
      window.route = route;
      window.states = Map<String, String>.from(states);
      mappingChanges.value++;
    } else if (message case ['viewing', final bool? viewOnly]) {
      onViewingChanged?.call(window.target, viewOnly);
    } else if (message case ['clipboardWatch', final bool selected]) {
      window.watchesClipboard = selected;
    } else if (message case ['send', final String payload]) {
      _send(window, jsonDecode(payload) as Map<String, dynamic>);
    } else if (message case [
      'call',
      final String action,
      final Object? value,
      final SendPort reply,
    ]) {
      try {
        final result = await _call(window, action, value);
        reply.send([true, result]);
      } catch (_) {
        reply.send([false, null]);
      }
    }
  }

  void _send(_Window window, Map<String, dynamic> message) {
    final sid = message['sessionId'];
    if (sid is! String || sid.isEmpty) return;
    final key = sid.toUpperCase();
    final type = message['type'];
    final signaling = _app.signaling;
    if (type == 'connect_request') {
      final owner = _sessions[key];
      if (_app.host.windowLocked ||
          _app.host.isControlledByDevice(window.target) ||
          message['targetDeviceId'] != window.target ||
          (owner != null && !identical(owner, window))) {
        window.client?.send([
          'signal',
          jsonEncode({
            'type': 'connect_reject',
            'sessionId': sid,
            'code': 'HOST_BUSY',
            'reason': appStrings.sessionStartUnavailable,
          }),
        ]);
        return;
      }
      _sessions[key] = window;
      window.sessions[key] = sid;
    }
    if (!identical(_sessions[key], window)) return;
    switch (type) {
      case 'session_confirm':
        signaling.sendSessionConfirm(sessionId: sid);
      case 'session_end':
        signaling.sendSessionEnd(
          sessionId: sid,
          targetDeviceId: window.target,
          reason: (message['reason'] as String?) ?? 'client_disconnect',
          failed: message['failed'] == true,
        );
        _sessions.remove(key);
        window.sessions.remove(key);
      case 'connect_request':
      case 'connect_auth':
      case 'bridge_candidates':
      case 'relay_fallback':
      case 'relay_auth_verify':
      case 'relay_route_status':
        signaling.sendJson(message);
    }
  }

  Future<Object?> _call(_Window window, String action, Object? value) async {
    switch (action) {
      case 'quickLaunch':
        final entry = window.request.quickLaunch;
        final owner = (_app.accountService.session?.userId, _app.accountService.apiBaseUrl);
        if (entry == null || window.owner != owner || window.launchLifetime != null) {
          return appStrings.quickLaunchFailed;
        }
        final lifetime = window.launchLifetime = ValueNotifier(false);
        final result = await _app.launchQuickApp(
          entry,
          cancelled: lifetime,
          onStage: (stage) {
            if (_current(window) && !lifetime.value) window.client?.send(['launchStage', stage]);
          },
        );
        if (lifetime.value || window.owner != (_app.accountService.session?.userId, _app.accountService.apiBaseUrl)) {
          return appStrings.quickLaunchFailed;
        }
        if (result.cancelled) return appStrings.quickLaunchFailed;
        return result.ok ? '' : result.message;
      case 'cancelQuickLaunch':
        window.releaseQuickLaunch();
        return null;
      case 'ensure':
        return _app.signaling.ensureConnectedAndResponsive(
          timeout: Duration(milliseconds: value as int),
        );
      case 'recoveryToken':
        final account = _app.accountService;
        if (!account.isLoggedIn || (account.session?.userId, account.apiBaseUrl) != window.owner) {
          return null;
        }
        return account.currentLtoken;
      case 'token':
        return await _app.refreshLtokenForRemoteConnect() ??
            _app.accountService.currentLtoken;
      case 'markActive':
        window.hint ??= SessionHint(window.target, SessionHint.scope(window.owner.$1, window.owner.$2),
            value != false || window.request.viewOnly, null)..begin();
        return null;
      case 'clearActive':
        window.hint?.finish();
        window.hint = null;
        return null;
      case 'history':
        final req = window.request;
        await _app.recordConnectionHistory(
          deviceId: window.target,
          deviceName: req.targetDeviceName,
          sameAccount: req.sameAccount,
        );
        return null;
      case 'profile':
        await _app.saveSessionProfile(
          window.target,
          RemoteSessionProfile.fromJson(value as Map<String, dynamic>),
        );
        return null;
      case 'settings':
        await _app.updateSettingsFromSession(value as Map<String, dynamic>);
        return null;
      case 'wallpaper':
        await _app.saveDeviceWallpaper(window.target, value as Uint8List);
        return null;
      case 'power':
        final peer = _app.findAccountDevice(window.target);
        if (peer == null || !window.request.sameAccount) {
          return {'ok': false, 'message': appStrings.deviceUnavailable};
        }
        final res = await _app.executeRemotePowerAction(peer, value as String);
        return {'ok': res.ok, 'message': res.message};
    }
    return null;
  }

  void _detach(_Window window, {bool disposing = false}) {
    if (!_current(window)) return;
    window.releaseQuickLaunch();
    window.hint?.finish();
    _windows.remove(window.target);
    if (!disposing) onViewingChanged?.call(window.target, null);
    mappingChanges.value++;
    IsolateNameServer.removePortNameMapping(window.portName);
    window.port.close();
    for (final entry in window.sessions.entries) {
      _sessions.remove(entry.key);
      _app.signaling.sendSessionEnd(
        sessionId: entry.value,
        targetDeviceId: window.target,
        reason: 'client_disconnect',
      );
    }
  }

  void dispose() {
    _app.signaling.forwardSessionWindowMessage = null;
    unawaited(_state.cancel());
    _app.removeListener(_publishState);
    _app.host.removeListener(_publishState);
    if (_app.host.shouldWatchClipboard == _watchHostClipboard) {
      _app.host.shouldWatchClipboard = _previousHostClipboardWatch;
    }
    for (final window in _windows.values.toList()) {
      _detach(window, disposing: true);
    }
    mappingChanges.dispose();
  }
}

class _Window {
  _Window(this.target, this.request, this.portName, this.port, this.owner);
  final (String?, String) owner;
  SessionHint? hint;
  final String target;
  final SessionConnectRequest request;
  ValueNotifier<bool>? launchLifetime;

  void releaseQuickLaunch() {
    final lifetime = launchLifetime;
    launchLifetime = null;
    lifetime?.value = true;
    lifetime?.dispose();
  }

  final String portName;
  final ReceivePort port;
  SendPort? client;
  String? route;
  Map<String, String> states = {};
  bool watchesClipboard = false;
  final sessions = <String, String>{};
}

class SessionWindowClient extends ChangeNotifier {
  SessionWindowClient(this._main) {
    signaling = SignalingClient.sessionWindow(
      send: (message) {
        _main.send(['send', jsonEncode(message)]);
        return signaling.state == SignalingConnectionState.connected;
      },
      ensureConnected: (timeout) async =>
          await call<bool>('ensure', timeout.inMilliseconds) ?? false,
    );
  }

  final SendPort _main;
  late final SignalingClient signaling;
  final boot = Completer<Map<String, Object?>>();
  String? quickLaunchName;
  ValueChanged<String>? onLaunchStage;
  final closeRequests = StreamController<void>.broadcast();
  final fullScreenChanges = StreamController<bool>.broadcast();
  bool focused = false;
  bool hostLocked = false;
  bool confirmClose = true;
  bool connectionWarnings = true;
  bool allowSessionClipboard = false;
  int clipboardLimitMiB = OsmiumSettings.defaultClipboardInlineLimitMiB;
  BossKeyShortcut bossKey = BossKeyShortcut.defaultShortcut;
  final bossKeyHiddenChanges = StreamController<bool>.broadcast();
  bool _watchingClipboard = false;

  PortMappingClient? _mapper;
  String? _route;
  PortMappingClient? get shellMapping => hostLocked ? null : _mapper;
  void _publishMappings() => _main.send([
    'mappingState',
    _route,
    _mapper?.states ?? <String, String>{},
  ]);
  void syncMappings(RemoteSessionController? session) {
    final mappingChannel = hostLocked ? null : session?.mappingChannel;
    final channel = hostLocked
        ? null
        : (session?.shellChannel ?? mappingChannel);
    final route = mappingChannel == null
        ? null
        : session!.mappingRelay
        ? 'relay'
        : 'direct';
    if (_mapper?.channel == channel && _route == route) return;
    _route = route;
    if (_mapper?.channel != channel) {
      final old = _mapper;
      _mapper = null;
      old?.dispose();
      if (channel != null) {
        _mapper = PortMappingClient(channel, _publishMappings);
      }
    }
    _publishMappings();
  }

  void accept(Object? message) {
    if (message case ['mapping', final Map data, final bool enable]) {
      final rule = PortRule.parse(data);
      if (rule == null || hostLocked) return;
      if (enable) {
        unawaited(_mapper?.start(rule));
      } else {
        _mapper?.stop(rule.key);
      }
      return;
    }
    if (message case ['state' || 'ready', final String payload]) {
      if (message case ['ready', _] when boot.isCompleted) return;
      final state = jsonDecode(payload) as Map<String, Object?>;
      updateWindowLanguage(state['language']);
      _applyState(state);
      if (message case ['ready', _] when !boot.isCompleted) {
        quickLaunchName = state['quickLaunchName'] as String?;
        boot.complete(state);
      } else {
        notifyListeners();
      }
    } else if (message case ['launchStage', final String stage]) {
      onLaunchStage?.call(stage);
    } else if (message case ['signal', final String raw]) {
      signaling.receiveSessionWindowMessage(raw);
    }
  }

  void _applyState(Map<String, Object?> state) {
    signaling.updateSessionWindowState(
      state['signaling'] as Map<String, dynamic>,
    );
    signaling.proxy.systemProxy = Map<String, String>.from(
      state['systemProxy'] as Map,
    );
    signaling.proxy.bypass = state['bypassProxy'] == true;
    hostLocked = state['hostLocked'] == true;
    confirmClose = state['confirmClose'] != false;
    connectionWarnings = state['connectionWarnings'] != false;
    allowSessionClipboard = state['allowSessionClipboard'] == true;
    clipboardLimitMiB = state['clipboardLimitMiB'] as int;
    bossKey = BossKeyShortcut.sanitized(
      (state['bossKeyModifiers'] as num?)?.toInt(),
      (state['bossKeyKeyCode'] as num?)?.toInt(),
    );
  }

  Future<T?> call<T>(String action, [Object? value]) async {
    final reply = ReceivePort();
    try {
      _main.send([
        'call',
        action,
        value is Map ? jsonDecode(jsonEncode(value)) : value,
        reply.sendPort,
      ]);
      final timeout = Duration(seconds: action == 'quickLaunch' ? 45 : 20);
      return switch (await reply.first.timeout(timeout)) {
        [true, final T response] => response,
        _ => null,
      };
    } on TimeoutException {
      return null;
    } finally {
      reply.close();
    }
  }

  void setViewing(bool? viewOnly) => _main.send(['viewing', viewOnly]);

  void setClipboardWatch(bool value) {
    if (_watchingClipboard == value) return;
    _watchingClipboard = value;
    _main.send(['clipboardWatch', value]);
  }

  void setFocused(bool value) {
    if (focused == value) return;
    focused = value;
    notifyListeners();
  }

  void ready() => unawaited(
    _windowChannel.invokeMethod<bool>('ready').then((value) {
      setFocused(value ?? false);
    }),
  );

  void cancelClose() =>
      unawaited(_windowChannel.invokeMethod<void>('cancelClose'));

  void close() => unawaited(_windowChannel.invokeMethod<void>('close'));
}

/// Called by an independent native engine; no host or account registration.
Future<(Widget, ThemePreference)?> startSessionWindow(List<String> args) async {
  if (args.length != 1) return null;
  final main = IsolateNameServer.lookupPortByName(args.single);
  if (main == null) return null;
  final client = SessionWindowClient(main);
  final receive = ReceivePort();
  receive.listen(client.accept);
  _windowChannel.setMethodCallHandler((call) async {
    if (call.method == 'closeRequested') client.closeRequests.add(null);
    if (call.method == 'fullScreen') {
      client.fullScreenChanges.add(call.arguments == true);
    }
    if (call.method == 'focus') {
      client.setFocused(call.arguments == true);
    }
    if (call.method == 'bossKeyHidden') {
      client.bossKeyHiddenChanges.add(call.arguments == true);
    }
  });
  main.send(['hello', receive.sendPort]);
  final Map<String, Object?> data;
  try {
    data = await client.boot.future.timeout(const Duration(seconds: 10));
  } on TimeoutException {
    receive.close();
    _windowChannel.setMethodCallHandler(null);
    return null;
  }
  final storage = SecureStorageService();
  final savedAccount = await storage.loadAccountSession().timeout(
    const Duration(seconds: 2),
    onTimeout: () => null,
  );
  final account = AccountService(storage, savedSession: savedAccount)
    ..setApiBaseUrl(
      SignalingClient.apiBaseUrlFromSignaling(client.signaling.serverUrl),
    )
    ..useProxyPolicy(client.signaling.proxy);
  final profile = RemoteSessionProfile.fromJson(
    data['profile'] as Map<String, dynamic>,
  );
  final settings = OsmiumSettings.fromJson(
    data['settings'] as Map<String, dynamic>,
  );
  return (
    RemoteSessionPage(
      request: SessionConnectRequest(
        targetDeviceId: data['target'] as String,
        targetDeviceName: data['name'] as String,
        accessCode: data['code'] as String,
        sameAccount: data['sameAccount'] as bool,
        viewOnly: data['viewOnly'] as bool,
        openTerminal: data['openTerminal'] == true,
      ),
      window: client,
      windowSettings: settings,
      windowProfile: profile,
      windowAccount: account,
      windowPeer: AccountDeviceDto(
        deviceId: data['target'] as String,
        deviceName: data['name'] as String,
        osVersion: data['osVersion'] as String? ?? '',
        allowRemotePower: data['allowRemotePower'] == true,
      ),
    ),
    settings.themePreference,
  );
}

Future<void> closeSessionWindow() => _windowChannel.invokeMethod<void>('close');

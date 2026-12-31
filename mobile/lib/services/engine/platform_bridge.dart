import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';

class NativeSurfaceInfo {
  const NativeSurfaceInfo({
    required this.textureId,
    required this.surfaceHandleId,
  });

  final int textureId;
  final int surfaceHandleId;
}

/// Physical screen characteristics reported by the native Android layer.
class NativeDisplayMetrics {
  const NativeDisplayMetrics({
    required this.widthPx,
    required this.heightPx,
    required this.xdpi,
    required this.ydpi,
    required this.density,
    required this.refreshRate,
    required this.physicalWidthMm,
    required this.physicalHeightMm,
    required this.isPortrait,
  });

  final int widthPx;
  final int heightPx;
  final double xdpi;
  final double ydpi;
  final double density;
  final double refreshRate;
  final double physicalWidthMm;
  final double physicalHeightMm;
  final bool isPortrait;
}

sealed class NativeInputEvent {
  const NativeInputEvent();
}

class NativeRemoteDisconnectRequestedEvent extends NativeInputEvent {
  const NativeRemoteDisconnectRequestedEvent(this.sessionId);

  final String sessionId;
}

class NativeFloatingInputEvent extends NativeInputEvent {
  const NativeFloatingInputEvent(this.textureId, this.action, this.x, this.y, this.wheel);
  final int textureId;
  final String action;
  final double x;
  final double y;
  final double wheel;
}

class NativeSurfaceChangedEvent extends NativeInputEvent {
  const NativeSurfaceChangedEvent(this.surfaceHandleId);
  final int surfaceHandleId;
}

class NativeDisplayRateEvent extends NativeInputEvent {
  const NativeDisplayRateEvent(this.metrics);
  final Map<String, num> metrics;
}

class NativePointerDeltaEvent extends NativeInputEvent {
  const NativePointerDeltaEvent(this.dx, this.dy);
  final double dx;
  final double dy;
}

class NativePointerCaptureEvent extends NativeInputEvent {
  const NativePointerCaptureEvent(this.active);
  final bool active;
}

class NativePointerButtonEvent extends NativeInputEvent {
  const NativePointerButtonEvent(this.button, this.isDown);
  final int button;
  final bool isDown;
}

class NativePointerWheelEvent extends NativeInputEvent {
  const NativePointerWheelEvent(this.dx, this.dy);
  final double dx;
  final double dy;
}

class NativePhysicalKeyEvent extends NativeInputEvent {
  const NativePhysicalKeyEvent({
    required this.deviceId,
    required this.scanCode,
    required this.keyCode,
    required this.isDown,
  });

  final int deviceId;
  final int scanCode;
  final int keyCode;
  final bool isDown;
}

class NativeKeyboardCaptureEvent extends NativeInputEvent {
  const NativeKeyboardCaptureEvent(this.active);

  final bool active;
}

class NativePhysicalHidKeyEvent extends NativeInputEvent {
  const NativePhysicalHidKeyEvent(this.usage, this.isDown);

  final int usage;
  final bool isDown;
}

class NativeGamepadEvent extends NativeInputEvent {
  const NativeGamepadEvent({
    required this.controllerIndex,
    required this.connected,
    required this.buttonsMask,
    required this.leftTrigger,
    required this.rightTrigger,
    required this.leftThumbX,
    required this.leftThumbY,
    required this.rightThumbX,
    required this.rightThumbY,
  });

  final int controllerIndex;
  final bool connected;
  final int buttonsMask;
  final int leftTrigger;
  final int rightTrigger;
  final int leftThumbX;
  final int leftThumbY;
  final int rightThumbX;
  final int rightThumbY;
}

class PlatformBridge {
  static const _methodChannel = MethodChannel('com.osmium.mobile/native');

  static Future<void> setFeedbackVisible(bool visible) async {
    if (!Platform.isAndroid || isHarmonyOS) return;
    try {
      await _methodChannel.invokeMethod<void>('setFeedbackVisible', {'visible': visible});
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  Future<void> dismissMessageNotification(int id) =>
      _methodChannel.invokeMethod<void>('dismissMessageNotification', {'id': id});

  Future<void> postMessageNotification(int id, String title, String preview, String channelName) =>
      _methodChannel.invokeMethod<void>('postMessageNotification', {
        'id': id, 'title': title, 'preview': preview, 'channelName': channelName,
      });
  static const _eventChannel = EventChannel('com.osmium.mobile/input_events');
  static const _deepLinkChannel = EventChannel('com.osmium.mobile/deep_links');
  static const _vpnChannel = EventChannel('com.osmium.mobile/vpn_status');
  static bool get _hasMobileBridge => Platform.isAndroid || Platform.isIOS || isHarmonyOS;

  Future<void> setConnectionPresence({
    required bool enabled,
    required bool sessionActive,
  }) async {
    if (!Platform.isAndroid && !isHarmonyOS) return;
    try {
      await _methodChannel.invokeMethod<bool>('setConnectionPresence', {
        'enabled': enabled,
        'sessionActive': sessionActive,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> setRemotePlayback(String sessionId, {required bool active}) async {
    if ((!Platform.isAndroid && !isHarmonyOS) || sessionId.isEmpty) return;
    try {
      await _methodChannel.invokeMethod<void>('setRemotePlayback', {
        'sessionId': sessionId,
        'active': active,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> cancelPendingClipboardWrite() async {
    if (!_hasMobileBridge) return;
    try {
      await _methodChannel.invokeMethod<void>('cancelPendingClipboardWrite');
    } on Exception {
      return;
    }
  }

  Future<int?> clipboardRevision() async {
    if (!_hasMobileBridge) return null;
    return _methodChannel.invokeMethod<int>('clipboardRevision');
  }

  Future<Map<String, Object?>?> readLocalClipboardContent({
    required int maxBytes,
  }) async {
    if (!_hasMobileBridge) return null;
    return _methodChannel.invokeMapMethod<String, Object?>(
      'readLocalClipboardContent',
      {'maxBytes': maxBytes},
    );
  }

  Future<void> clipboardSourceConnected(Uint8List sourceUuid) =>
      _notifyClipboardSource('clipboardSourceConnected', sourceUuid);

  Future<void> clearSessionClipboard(Uint8List sourceUuid) =>
      _notifyClipboardSource('clearSessionClipboard', sourceUuid);

  Future<void> _notifyClipboardSource(
    String method,
    Uint8List sourceUuid,
  ) async {
    if (!_hasMobileBridge) return;
    try {
      await _methodChannel.invokeMethod<void>(method, {
        'sourceUuid': sourceUuid,
      });
    } on Exception {
      return;
    }
  }

  Future<bool> writeRemoteClipboardContent({
    required Map<String, Uint8List> formats,
    required Uint8List stamp,
    required int expectedRevision,
    required int maxBytes,
  }) async {
    if (!_hasMobileBridge) return false;
    return await _methodChannel.invokeMethod<bool>(
          'writeRemoteClipboardContent',
          {
            'formats': formats,
            'stamp': stamp,
            'expectedRevision': expectedRevision,
            'maxBytes': maxBytes,
          },
        ) ??
        false;
  }

  Stream<NativeInputEvent>? _events;
  Stream<String>? _deepLinks;

  late final Stream<dynamic> _networkEvents = (Platform.isAndroid || isHarmonyOS)
      ? _vpnChannel.receiveBroadcastStream()
      : const Stream.empty();

  Stream<bool> get vpnStatus => _networkEvents
      .map((event) => event is bool ? event : event is Map && event['vpn'] == true)
      .distinct();

  Stream<void> get defaultNetworkChanges =>
      _networkEvents.where((event) => event is Map && event['changed'] == true).map<void>((_) {});

  Stream<String> get deepLinks {
    if (!_hasMobileBridge) {
      return const Stream.empty();
    }
    _deepLinks ??= _deepLinkChannel
        .receiveBroadcastStream()
        .where((e) => e is String && e.isNotEmpty)
        .cast<String>();
    return _deepLinks!;
  }

  Future<String?> getInitialDeepLink() async {
    if (!_hasMobileBridge) return null;
    try {
      final res = await _methodChannel.invokeMethod<String>(
        'getInitialDeepLink',
      );
      if (res == null || res.isEmpty) return null;
      return res;
    } catch (_) {
      return null;
    }
  }

  Future<bool> openExternalUrl(String url) async {
    if (!_hasMobileBridge || url.trim().isEmpty) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('openExternalUrl', {
            'url': url.trim(),
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> shareSessionDebugLog(String name) async {
    if (!_hasMobileBridge) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('shareSessionDebugLog', {
            'name': name,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<int?> getAppVersionCode() async {
    if (!_hasMobileBridge) return null;
    return _methodChannel.invokeMethod<int>('getAppVersionCode');
  }

  Future<({String version, String gitCommitHash})?> getAppBuildInfo() async {
    if (!_hasMobileBridge) return null;
    try {
      final info = await _methodChannel.invokeMapMethod<String, String>(
        'getAppBuildInfo',
      );
      final version = info?['version'];
      if (version == null || version.isEmpty) return null;
      final displayVersion = RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)
          ? '$version.0'
          : version;
      return (
        version: displayVersion,
        gitCommitHash: info?['gitCommitHash'] ?? const String.fromEnvironment('OSMIUM_GIT_HASH'),
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<int?> getAndroidSdkInt() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _methodChannel.invokeMethod<int>('getAndroidSdkInt');
    } catch (_) {
      return null;
    }
  }

  Future<({int width, int height})?> getDisplayPixelSize() async {
    if (!_hasMobileBridge) return null;
    try {
      final size = await _methodChannel.invokeMapMethod<String, int>(
        'getDisplayPixelSize',
      );
      final width = size?['width'] ?? 0;
      final height = size?['height'] ?? 0;
      if (width > 0 && height > 0) return (width: width, height: height);
    } catch (_) {}
    return null;
  }

  Future<NativeDisplayMetrics?> getDisplayMetrics() async {
    if (!_hasMobileBridge) return null;
    try {
      final res = await _methodChannel.invokeMapMethod<String, dynamic>(
        'getDisplayMetrics',
      );
      if (res == null) return null;
      return NativeDisplayMetrics(
        widthPx: (res['widthPx'] as num?)?.toInt() ?? 0,
        heightPx: (res['heightPx'] as num?)?.toInt() ?? 0,
        xdpi: (res['xdpi'] as num?)?.toDouble() ?? 0,
        ydpi: (res['ydpi'] as num?)?.toDouble() ?? 0,
        density: (res['density'] as num?)?.toDouble() ?? 0,
        refreshRate: (res['refreshRate'] as num?)?.toDouble() ?? 0,
        physicalWidthMm: (res['physicalWidthMm'] as num?)?.toDouble() ?? 0,
        physicalHeightMm: (res['physicalHeightMm'] as num?)?.toDouble() ?? 0,
        isPortrait: res['isPortrait'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> getDeviceBrandModel() async {
    if (!_hasMobileBridge) return null;
    try {
      final res = await _methodChannel.invokeMethod<String>(
        'getDeviceBrandModel',
      );
      if (res == null || res.trim().isEmpty) return null;
      return res.trim();
    } catch (_) {
      return null;
    }
  }

  Future<void> setGamepadRumble(int left, int right) async {
    if (!_hasMobileBridge) return;
    await _methodChannel.invokeMethod<void>('setGamepadRumble', {
      'left': left,
      'right': right,
    });
  }

  Stream<NativeInputEvent> get events {
    if (!_hasMobileBridge) {
      return const Stream.empty();
    }
    _events ??= _eventChannel
        .receiveBroadcastStream()
        .map(_parseEvent)
        .where((e) => e != null)
        .cast<NativeInputEvent>();
    return _events!;
  }

  NativeInputEvent? _parseEvent(dynamic raw) {
    if (raw is! Map) return null;
    final kind = raw['kind']?.toString() ?? '';
    switch (kind) {
      case 'floating_input':
        final texture = raw['texture'];
        final action = raw['action'];
        final x = raw['x'];
        final y = raw['y'];
        final wheel = raw['wheel'];
        if (texture is! int || action is! String ||
            x is! num || y is! num || wheel is! num ||
            !x.isFinite || !y.isFinite || !wheel.isFinite) {
          return null;
        }
        return NativeFloatingInputEvent(
          texture, action, x.toDouble(), y.toDouble(), wheel.toDouble(),
        );
      case 'remote_disconnect_requested':
        final sessionId = raw['sessionId'];
        return sessionId is String && sessionId.isNotEmpty
            ? NativeRemoteDisconnectRequestedEvent(sessionId)
            : null;
      case 'display_rate':
        final metrics = raw['metrics'];
        if (metrics is! Map) return null;
        return NativeDisplayRateEvent({
          for (final entry in metrics.entries)
            if (entry.key is String && entry.value is num && (entry.value as num).isFinite)
              entry.key as String: entry.value as num,
        });
      case 'surface_changed':
        return NativeSurfaceChangedEvent(
          (raw['surfaceHandleId'] as num?)?.toInt() ?? 0,
        );
      case 'pointer_delta':
        return NativePointerDeltaEvent(
          (raw['dx'] as num?)?.toDouble() ?? 0.0,
          (raw['dy'] as num?)?.toDouble() ?? 0.0,
        );
      case 'pointer_capture':
        return NativePointerCaptureEvent(raw['active'] == true);
      case 'pointer_button':
        return NativePointerButtonEvent(
          (raw['button'] as num?)?.toInt() ?? 1,
          raw['isDown'] == true,
        );
      case 'pointer_wheel':
        return NativePointerWheelEvent(
          (raw['dx'] as num?)?.toDouble() ?? 0,
          (raw['dy'] as num?)?.toDouble() ?? 0,
        );
      case 'keyboard_capture':
        return NativeKeyboardCaptureEvent(raw['active'] == true);
      case 'physical_hid_key':
        final usage = raw['usage'];
        final isDown = raw['isDown'];
        if (usage is! int || usage <= 0 || usage > 0xffff || isDown is! bool) {
          return null;
        }
        return NativePhysicalHidKeyEvent(usage, isDown);
      case 'physical_key':
        final deviceId = raw['deviceId'];
        final scanCode = raw['scanCode'];
        final keyCode = raw['keyCode'];
        final isDown = raw['isDown'];
        if (deviceId is! int ||
            scanCode is! int ||
            keyCode is! int ||
            isDown is! bool) {
          return null;
        }
        return NativePhysicalKeyEvent(
          deviceId: deviceId,
          scanCode: scanCode,
          keyCode: keyCode,
          isDown: isDown,
        );
      case 'gamepad':
        return NativeGamepadEvent(
          controllerIndex: (raw['controllerIndex'] as num?)?.toInt() ?? 0,
          connected: ((raw['connected'] as num?)?.toInt() ?? 0) != 0,
          buttonsMask: (raw['buttonsMask'] as num?)?.toInt() ?? 0,
          leftTrigger: (raw['leftTrigger'] as num?)?.toInt() ?? 0,
          rightTrigger: (raw['rightTrigger'] as num?)?.toInt() ?? 0,
          leftThumbX: (raw['leftThumbX'] as num?)?.toInt() ?? 0,
          leftThumbY: (raw['leftThumbY'] as num?)?.toInt() ?? 0,
          rightThumbX: (raw['rightThumbX'] as num?)?.toInt() ?? 0,
          rightThumbY: (raw['rightThumbY'] as num?)?.toInt() ?? 0,
        );
      default:
        return null;
    }
  }

  Future<bool> floatingPermission({bool request = false}) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>(
        request ? 'requestFloatingPermission' : 'hasFloatingPermission',
      ) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> showFloatingSession(int textureId, int width, int height) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('showFloatingSession', {
        'textureId': textureId,
        'width': width,
        'height': height,
      }) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<NativeSurfaceInfo?> createSurface({
    int width = 1920,
    int height = 1080,
  }) async {
    if (!_hasMobileBridge) return null;
    try {
      final res = await _methodChannel.invokeMapMethod<String, dynamic>(
        'createSurface',
        {'width': width, 'height': height},
      );
      if (res == null) return null;
      return NativeSurfaceInfo(
        textureId: (res['textureId'] as num?)?.toInt() ?? -1,
        surfaceHandleId: (res['surfaceHandleId'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> resizeSurface({required int width, required int height}) async {
    if (!Platform.isAndroid && !isHarmonyOS) return;
    try {
      await _methodChannel.invokeMethod('resizeSurface', {
        'width': width,
        'height': height,
      });
    } catch (_) {}
  }

  Future<int> rebindSurface() async {
    if (!_hasMobileBridge) return 0;
    try {
      return await _methodChannel.invokeMethod<int>('rebindSurface') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> setVideoFrameRate({
    required int textureId,
    required int fps,
  }) async {
    if (!Platform.isAndroid && !isHarmonyOS) return;
    try {
      await _methodChannel.invokeMethod<void>('setVideoFrameRate', {
        'textureId': textureId,
        'fps': fps,
      });
    } catch (_) {}
  }

  Future<void> destroySurface(int textureId) async {
    if (!_hasMobileBridge) return;
    try {
      await _methodChannel.invokeMethod('destroySurface', {'textureId': textureId});
    } catch (_) {}
  }

  Future<bool> setPointerCapture(bool enabled) async {
    if (!_hasMobileBridge) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('setPointerCapture', {
            'enabled': enabled,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setPhysicalKeyboardCapture({
    required bool enabled,
    required List<int> scanCodes,
    required List<int> keyCodes,
  }) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      await _methodChannel.invokeMethod<void>('setPhysicalKeyboardCapture', {
        'enabled': enabled,
        'scanCodes': scanCodes,
        'keyCodes': keyCodes,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<bool> isPhysicalKeyboardAccessibilityEnabled() =>
      _physicalKeyboardAccessibilityCall(
        'isPhysicalKeyboardAccessibilityEnabled',
      );

  Future<bool> openPhysicalKeyboardAccessibilitySettings() =>
      _physicalKeyboardAccessibilityCall(
        'openPhysicalKeyboardAccessibilitySettings',
      );

  Future<bool> _physicalKeyboardAccessibilityCall(String method) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>(method) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> setImmersiveMode(bool enabled) async {
    if (Platform.isIOS) {
      await SystemChrome.setEnabledSystemUIMode(
        enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
      return;
    }
    if (!Platform.isAndroid && !isHarmonyOS) return;
    try {
      await _methodChannel.invokeMethod('setImmersiveMode', {
        'enabled': enabled,
      });
    } catch (_) {}
  }

  /// 0 = follow the system rotation setting, 1 = portrait, 2 = landscape.
  Future<void> setOrientationLock(int mode) async {
    if (Platform.isIOS) {
      await SystemChrome.setPreferredOrientations(switch (mode) {
        1 => const [DeviceOrientation.portraitUp],
        2 => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
        _ => const [],
      });
      return;
    }
    if (!Platform.isAndroid && !isHarmonyOS) return;
    try {
      await _methodChannel.invokeMethod('setOrientationLock', {'mode': mode});
    } catch (_) {}
  }

  Future<bool> setMicrophoneAudioSession(bool enabled) async {
    if (!Platform.isIOS) return true;
    try {
      return await _methodChannel.invokeMethod<bool>(
            'setMicrophoneAudioSession',
            {'enabled': enabled},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Center-crops and compresses raw image bytes into a 128x128 JPEG data URI
  /// within the server's avatar size limit (<= 48 KiB target, <= 64 KiB max).
  Future<String?> compressAvatar(Uint8List bytes) async {
    if (!_hasMobileBridge || bytes.isEmpty) return null;
    try {
      final res = await _methodChannel.invokeMethod<String>('compressAvatar', {
        'bytes': bytes,
      });
      if (res == null || res.isEmpty) return null;
      return res;
    } catch (_) {
      return null;
    }
  }

}

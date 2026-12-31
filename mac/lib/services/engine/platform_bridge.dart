import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:osmium_network/feedback.dart';

import '../../core/constants/osmium_constants.dart';
import '../storage/unattended_host_snapshot.dart';

typedef HostDisplayOption = ({
  String label,
  String? key,
  int? macDisplayId,
  String? legacyUuid,
});

class NativeSurfaceInfo {
  const NativeSurfaceInfo({
    required this.textureId,
    required this.surfaceHandleId,
  });

  final int textureId;
  final int surfaceHandleId;
}

sealed class NativeInputEvent {
  const NativeInputEvent();
}

class NativeSurfaceChangedEvent extends NativeInputEvent {
  const NativeSurfaceChangedEvent(this.surfaceHandleId);
  final int surfaceHandleId;
}

class NativeVideoGeometryEvent extends NativeInputEvent {
  const NativeVideoGeometryEvent(this.textureId, this.generation, this.width, this.height);

  final int textureId;
  final int generation;
  final int width;
  final int height;
}

class NativePointerDeltaEvent extends NativeInputEvent {
  const NativePointerDeltaEvent(this.dx, this.dy);
  final double dx;
  final double dy;
}

class NativePointerButtonEvent extends NativeInputEvent {
  const NativePointerButtonEvent(this.button, this.isDown);
  final int button;
  final bool isDown;
}

class NativePointerWheelEvent extends NativeInputEvent {
  const NativePointerWheelEvent(this.dx, this.dy);
  final int dx;
  final int dy;
}

/// Pointer capture ended on the native side (Esc chord, window lost focus).
class NativePointerCaptureLostEvent extends NativeInputEvent {
  const NativePointerCaptureLostEvent();
}

/// Native BossKey hid or restored the application windows.
class NativeBossKeyEvent extends NativeInputEvent {
  const NativeBossKeyEvent(this.hidden);
  final bool hidden;
}

/// A key swallowed by the system-shortcut event tap (Cmd+Tab, Cmd+Space, ...).
/// [usage] is the USB HID usage on page 0x07, the same space as
/// `PhysicalKeyboardKey.usbHidUsage & 0xFFFF`.
class NativeSystemKeyEvent extends NativeInputEvent {
  const NativeSystemKeyEvent(this.usage, this.isDown);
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
    this.profile = '',
  });

  final int controllerIndex;
  final String profile;
  final bool connected;
  final int buttonsMask;
  final int leftTrigger;
  final int rightTrigger;
  final int leftThumbX;
  final int leftThumbY;
  final int rightThumbX;
  final int rightThumbY;
}

class GamepadInfo {
  const GamepadInfo({
    required this.index,
    required this.name,
    required this.vendor,
    this.profile = '',
  });

  final int index;
  final String name;
  final String vendor;
  final String profile;
}

/// Shared desktop channels implemented by the macOS and Linux runners.
class PlatformBridge {
  static const _methodChannel = MethodChannel('com.osmium.mac/native');
  static const _eventChannel = EventChannel('com.osmium.mac/input_events');
  static const _deepLinkChannel = EventChannel('com.osmium.mac/deep_links');
  static const _clipboardFilesChannel = EventChannel('com.osmium.mac/clipboard_files');
  static Stream<Map<Object?, Object?>>? _clipboardFiles;

  Stream<Map<Object?, Object?>> get clipboardFileEvents => _clipboardFiles ??=
      _clipboardFilesChannel.receiveBroadcastStream().where((event) => event is Map)
          .cast<Map<Object?, Object?>>();

  Future<bool> clipboardFilePasteAvailable() async =>
      Platform.isMacOS && (await _invoke<bool>('clipboardFilePasteAvailable') ?? false);

  Future<void> openClipboardFileProviderSettings() =>
      _invoke<void>('openClipboardFileProviderSettings');

  Future<int?> publishClipboardFileOffer(
    int offerRevision,
    List<Map<String, Object>> files,
    int expectedRevision, {
    required Uint8List stamp,
  }) => _invoke<int>('publishClipboardFileOffer', {
    'offerRevision': offerRevision,
    'files': files,
    'expectedRevision': expectedRevision,
    'stamp': stamp,
  });

  Future<void> withdrawClipboardFileOffer(int offerRevision) =>
      _invoke<void>('withdrawClipboardFileOffer', {'offerRevision': offerRevision});

  Future<bool> completeClipboardFilePaste(String requestID, bool success) async =>
      await _invoke<bool>('completeClipboardFilePaste', {'requestID': requestID, 'success': success}) ?? false;

  Future<bool> claimClipboardFilePaste(String requestID) async =>
      await _invoke<bool>('claimClipboardFilePaste', {'requestID': requestID}) ?? false;

  Future<bool> appendClipboardFilePaste(String requestID, Uint8List bytes) async =>
      await _invoke<bool>('appendClipboardFilePaste', {'requestID': requestID, 'bytes': bytes}) ?? false;

  Future<String?> chooseClipboardFileDestination() =>
      _invoke<String>('chooseClipboardFileDestination');

  Future<bool> publishStagedClipboardFiles(
    String targetDirectory,
    String stagingName,
    List<String> roots,
  ) async =>
      await _invoke<bool>('publishStagedClipboardFiles', {
        'targetDirectory': targetDirectory,
        'stagingName': stagingName,
        'roots': roots,
      }) ?? false;

  Stream<NativeInputEvent>? _events;
  Stream<String>? _deepLinks;

  Stream<String> get deepLinks {
    _deepLinks ??= _deepLinkChannel
        .receiveBroadcastStream()
        .where((e) => e is String && e.isNotEmpty)
        .cast<String>();
    return _deepLinks!;
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _methodChannel.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  Future<String?> chooseStandaloneFileDirectory(String? initialDirectory) =>
      _methodChannel.invokeMethod<String>('chooseStandaloneFileDirectory', {
        'initialDirectory': initialDirectory,
      });

  Future<List<Object?>?> mountedFileVolumes() =>
      _invoke<List<Object?>>('mountedFileVolumes');

  Future<String?> getInitialDeepLink() async {
    final res = await _invoke<String>('getInitialDeepLink');
    return (res == null || res.isEmpty) ? null : res;
  }

  Future<bool> openAgreementWebView(Uri document, String title) async =>
      await _invoke<bool>('openAgreementWebView', {
        'url': document.toString(),
        'title': title,
      }) ?? false;

  Future<bool> openFeedbackWebView(FeedbackEntry entry, String title) async =>
      await _invoke<bool>('openFeedbackWebView', {
        'title': title,
        'ticket': entry.ticket ?? '',
        'target': entry.target.name,
        'payload': entry.payload ?? Uint8List(0),
      }) ?? false;

  Future<void> closeFeedbackWebView() => _invoke<void>('closeFeedbackWebView');

  Future<bool> openExternalUrl(String url) async {
    if (url.trim().isEmpty) return false;
    return await _invoke<bool>('openExternalUrl', {'url': url.trim()}) ?? false;
  }

  Future<void> revealInFinder(String path) =>
      _invoke<void>('revealInFinder', {'path': path});

  Future<String?> getComputerName() => _invoke<String>('getComputerName');

  Future<void> showMainWindow() => _invoke<void>('showMainWindow');

  Future<void> dismissMessageNotification(int id) async {
    await _invoke<void>('dismissMessageNotification', {'id': id});
  }

  Future<void> postMessageNotification(int id, String title, String preview) async {
    await _invoke<void>('postMessageNotification', {'id': id, 'title': title, 'preview': preview});
  }

  Future<void> hostSessionStarted({
    required String controllerName,
    required bool notify,
    required bool dockAttention,
    required bool lockWindow,
  }) => _invoke<void>('hostSessionStarted', {
    'controllerName': controllerName,
    'notify': notify,
    'dockAttention': dockAttention,
    'lockWindow': lockWindow,
  });

  Future<void> hostSessionEnded() => _invoke<void>('hostSessionEnded');

  /// Returns null when the picker is canceled and false if import fails.
  Future<bool?> choosePrivacyWallpaper() =>
      _invoke<bool>('choosePrivacyWallpaper');

  Future<String?> privacyWallpaperPath() =>
      _invoke<String>('privacyWallpaperPath');

  Future<String?> desktopWallpaperPath() =>
      _invoke<String>('desktopWallpaperPath');

  Future<Uint8List?> desktopWallpaperPreview() =>
      _invoke<Uint8List>('desktopWallpaperPreview');

  Future<List<HostDisplayOption>> hostDisplays() async {
    final items = await _invoke<List<Object?>>('hostDisplays') ?? const [];
    return [
      for (final item in items)
        if (item is String)
          (label: item, key: null, macDisplayId: null, legacyUuid: null)
        else if (item case {'label': String label, 'x11Monitor': String name})
          (label: label, key: name, macDisplayId: null, legacyUuid: null)
        else if (item case {
          'label': String label,
          'displayUUID': String uuid,
          'displayID': int id,
        })
          (
            label: label,
            key: item['displayKey'] as String? ?? uuid,
            macDisplayId: id,
            legacyUuid: uuid,
          ),
    ];
  }

  Future<int?> macDisplayId(String key) async {
    if (key.isEmpty) return null;
    final displays = await hostDisplays();
    return displays
        .where((d) => d.key == key || d.legacyUuid == key)
        .singleOrNull
        ?.macDisplayId;
  }

  static const _hostPermissionChannel = EventChannel(
    'com.osmium.mac/host_permission_changes',
  );
  Stream<void>? _hostPermissionChanges;

  Stream<void> get hostPermissionChanges => _hostPermissionChanges ??=
      _hostPermissionChannel.receiveBroadcastStream().map<void>((_) {});

  Future<Map<Object?, Object?>> hostPermissionStatus() async =>
      await _invoke<Map<Object?, Object?>>('hostPermissionStatus') ?? const {};

  Future<bool> openHostPermissionSettings(String permission) async =>
      await _invoke<bool>('openHostPermissionSettings', {
        'permission': permission,
      }) ??
      false;

  Future<bool> openDisplaySettings() async =>
      await _invoke<bool>('openDisplaySettings') ?? false;

  Future<String?> hostPermissions({
    bool request = false,
    bool input = true,
    bool remember = false,
  }) => _invoke<String>('hostPermissions', {
    'request': request,
    'input': input,
    'remember': remember,
  });

  Future<void> releaseHostPermissions() =>
      _invoke<void>('releaseHostPermissions');

  Future<String?> systemProxyForUrl(String url) =>
      _invoke<String>('systemProxyForUrl', {'url': url});

  Future<void> setHostGamepadReports(List<Uint8List> reports) =>
      _invoke<void>('hostGamepadReports', {'reports': reports});

  Future<bool> supportsHostAudio() async =>
      await _invoke<bool>('supportsHostAudio') ?? false;

  Future<Map<Object?, Object?>?> readSessionClipboard({
    int? previousRevision,
    bool manual = false,
    bool includeTextAndImage = true,
    bool includeFiles = false,
    int? maxBytes,
  }) => _invoke<Map<Object?, Object?>>('readSessionClipboard', {
      'previousRevision': previousRevision,
      'manual': manual,
      'includeTextAndImage': includeTextAndImage,
      'includeFiles': includeFiles,
      'maxBytes': ?maxBytes,
    });

  Future<int?> readClipboardRevision() async {
    final snapshot = await readSessionClipboard(includeTextAndImage: false);
    return snapshot?['revision'] as int?;
  }

  Future<bool?> writeSessionClipboard(
    Object value, {
    int? expectedRevision,
    Uint8List? stamp,
  }) async {
    if (Platform.isLinux && value is List<String>) return false;
    final result = await _invoke<int>('writeSessionClipboard', {
      'value': value,
      'expectedRevision': ?expectedRevision,
      'stamp': ?stamp,
    });
    return result == 2 ? null : result == 1;
  }

  Future<void> clearSessionClipboard(Uint8List sourceUuid) =>
      _invoke<void>('clearSessionClipboard', {'sourceUuid': sourceUuid});

  Future<int?> launchApplication(String path, {String? launchKey}) =>
      _invoke<int>('launchApplication', {
        'path': path,
        'launchKey': ?launchKey,
      });

  Future<void> endQuickLaunch(String launchKey) =>
      _invoke<void>('endQuickLaunch', {'launchKey': launchKey});

  Future<Map<Object?, Object?>?> desktopOptions() =>
      _invoke<Map<Object?, Object?>>('desktopOptions');

  Future<void> setEnglish(bool enabled) => _invoke<void>('setEnglish', {'enabled':enabled});

  Future<bool> setMenuBarEnabled(bool enabled) async =>
      await _invoke<bool>('setMenuBarEnabled', {'enabled': enabled}) ?? false;

  Future<bool> setLaunchAtLogin(bool enabled) async =>
      await _invoke<bool>('setLaunchAtLogin', {'enabled': enabled}) ?? false;

  Future<void> openLoginItemsSettings() =>
      _invoke<void>('openLoginItemsSettings');

  Future<MacSystemServiceStatus> systemServiceStatus() async {
    if (!Platform.isMacOS) return MacSystemServiceStatus.unsupported;
    return MacSystemServiceStatus.fromMap(
      await _invoke<Map<Object?, Object?>>('systemServiceStatus'),
    );
  }

  Future<MacSystemServiceActionResult> installSystemService({
    required String loginWindowPlist,
    required String aquaAgentPlist,
    String? snapshotJson,
  }) async {
    if (!Platform.isMacOS) {
      return const MacSystemServiceActionResult(ok: false, code: 'unsupported');
    }
    return MacSystemServiceActionResult.fromMap(
      await _invoke<Map<Object?, Object?>>('installSystemService', {
        'loginWindowPlist': loginWindowPlist,
        'aquaAgentPlist': aquaAgentPlist,
        if (snapshotJson != null && snapshotJson.isNotEmpty)
          'snapshotJson': snapshotJson,
      }),
    );
  }

  Future<MacSystemServiceActionResult> uninstallSystemService() async {
    if (!Platform.isMacOS) {
      return const MacSystemServiceActionResult(ok: false, code: 'unsupported');
    }
    return MacSystemServiceActionResult.fromMap(
      await _invoke<Map<Object?, Object?>>('uninstallSystemService'),
    );
  }

  Future<Map<Object?, Object?>?> ethernetWakeAddresses() =>
      _invoke<Map<Object?, Object?>>('ethernetWakeAddresses');

  Future<bool> requestPowerAuthorization() async =>
      await _invoke<bool>('requestPowerAuthorization') ?? false;

  Future<void> performPowerAction(String action) =>
      _invoke<void>('performPowerAction', {'action': action});

  Future<bool> requestSystemSignOut() async =>
      await _invoke<bool>('requestSystemSignOut') ?? false;

  Future<String?> getAppVersion() async {
    final raw = (await _invoke<String>('getAppVersion'))?.trim();
    if (raw != null && raw.isNotEmpty) return raw;
    return Platform.isLinux ? OsmiumConstants.protocolVersion : null;
  }

  Stream<NativeInputEvent> get events {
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
    int i(String k, [int d = 0]) => (raw[k] as num?)?.toInt() ?? d;
    switch (kind) {
      case 'video_geometry':
        return NativeVideoGeometryEvent(i('textureId'), i('generation'), i('width'), i('height'));
      case 'surface_changed':
        return NativeSurfaceChangedEvent(i('surfaceHandleId'));
      case 'pointer_delta':
        return NativePointerDeltaEvent(
          (raw['dx'] as num?)?.toDouble() ?? 0.0,
          (raw['dy'] as num?)?.toDouble() ?? 0.0,
        );
      case 'pointer_button':
        return NativePointerButtonEvent(i('button', 1), raw['isDown'] == true);
      case 'pointer_wheel':
        return NativePointerWheelEvent(i('dx'), i('dy'));
      case 'pointer_capture_lost':
        return const NativePointerCaptureLostEvent();
      case 'boss_key':
        return NativeBossKeyEvent(raw['hidden'] == true);
      case 'system_key':
        return NativeSystemKeyEvent(i('usage'), raw['isDown'] == true);
      case 'gamepad':
        return NativeGamepadEvent(
          controllerIndex: i('controllerIndex'),
          profile: raw['profile']?.toString() ?? '',
          connected: i('connected') != 0,
          buttonsMask: i('buttonsMask'),
          leftTrigger: i('leftTrigger'),
          rightTrigger: i('rightTrigger'),
          leftThumbX: i('leftThumbX'),
          leftThumbY: i('leftThumbY'),
          rightThumbX: i('rightThumbX'),
          rightThumbY: i('rightThumbY'),
        );
      default:
        return null;
    }
  }

  Future<NativeSurfaceInfo?> createSurface({
    int width = 1920,
    int height = 1080,
  }) async {
    final res = await _invoke<Map<Object?, Object?>>('createSurface', {
      'width': width,
      'height': height,
    });
    if (res == null) return null;
    return NativeSurfaceInfo(
      textureId: (res['textureId'] as num?)?.toInt() ?? -1,
      surfaceHandleId: (res['surfaceHandleId'] as num?)?.toInt() ?? 0,
    );
  }

  /// The video texture follows the decoded frame size, so nothing to resize.
  Future<void> resizeSurface({required int width, required int height}) async {}

  Future<int?> presentVideoGeometry(
    NativeVideoGeometryEvent geometry, {
    double? fitToolbarHeight,
  }) => _invoke<int>('presentVideoGeometry', {
    'textureId': geometry.textureId,
    'generation': geometry.generation,
    'fitToolbarHeight': ?fitToolbarHeight,
  });

  Future<void> discardSupersededVideoTextures(NativeVideoGeometryEvent geometry) =>
      _invoke<void>('discardSupersededVideoTextures', {
        'textureId': geometry.textureId,
        'generation': geometry.generation,
      });

  Future<int> rebindSurface() async => await _invoke<int>('rebindSurface') ?? 0;

  Future<void> destroySurface() => _invoke<void>('destroySurface');

  /// Hides and locks the cursor; deltas arrive as [NativePointerDeltaEvent].
  Future<bool> setPointerCapture(bool enabled) async =>
      await _invoke<bool>('setPointerCapture', {'enabled': enabled}) ?? false;

  /// Swallows system shortcuts (Cmd+Tab, Cmd+Space, Mission Control keys)
  /// while the session window is key. Needs the Accessibility permission;
  /// returns false when it is not granted.
  Future<bool> setSystemKeyCapture(bool enabled) async =>
      await _invoke<bool>('setSystemKeyCapture', {'enabled': enabled}) ?? false;

  Future<bool> isAccessibilityTrusted({bool prompt = false}) async =>
      await _invoke<bool>('isAccessibilityTrusted', {'prompt': prompt}) ??
      false;

  Future<bool> requestMicrophonePermission() async =>
      await _invoke<bool>('requestMicrophonePermission') ?? false;

  /// Prepare first-frame sizing and return the pre-session fullscreen state.
  Future<bool> beginSessionWindow() async =>
      await _invoke<bool>(Platform.isMacOS ? 'beginSessionWindow' : 'isFullScreen') ?? false;

  Future<void> setFullScreen(bool enabled) =>
      _invoke<void>('setFullScreen', {'enabled': enabled});

  /// Keeps the display awake and blocks idle sleep while streaming.
  Future<void> setPreventSleep(bool enabled) =>
      _invoke<void>('setPreventSleep', {'enabled': enabled});

  Future<List<GamepadInfo>> listGamepads() async {
    final res = await _invoke<List<Object?>>('listGamepads');
    if (res == null) return const [];
    return res.whereType<Map<Object?, Object?>>().map((m) {
      return GamepadInfo(
        index: (m['index'] as num?)?.toInt() ?? 0,
        name: m['name']?.toString() ?? '',
        vendor: m['vendor']?.toString() ?? '',
        profile: m['profile']?.toString() ?? '',
      );
    }).toList();
  }

  /// Gamepad state is sent on [events] whenever someone listens.
  /// [swapFaceButtons] swaps A/B and X/Y (Nintendo layout).
  /// [background] keeps reading controllers while the app is inactive.
  Future<void> configureGamepad({
    required bool swapFaceButtons,
    required bool background,
  }) => _invoke<void>('configureGamepad', {
    'swapFaceButtons': swapFaceButtons,
    'background': background,
  });

  Future<bool> setBossKey(int modifiers, int keyCode) async =>
      await _invoke<bool>('setBossKey', {
        'modifiers': modifiers,
        'keyCode': keyCode,
      }) ??
      false;

  Future<void> toggleBossKey() => _invoke<void>('toggleBossKey');

  /// Center-crops and compresses raw image bytes into a 128x128 JPEG data URI
  /// within the server's avatar size limit (<= 48 KiB target, <= 64 KiB max).
  Future<String?> compressAvatar(Uint8List bytes) async {
    if (bytes.isEmpty) return null;
    final res = await _invoke<String>('compressAvatar', {'bytes': bytes});
    return (res == null || res.isEmpty) ? null : res;
  }
}

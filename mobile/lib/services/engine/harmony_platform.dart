import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:osmium_network/feedback.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

class HarmonyPlatform {
  static void registerPlugins() {
    FilePicker.platform = HarmonyFilePicker();
    SharedPreferencesAsyncPlatform.instance = _HarmonyPreferences();
  }

  static const channel = MethodChannel('com.osmium.mobile/native');

  static Future<void> keepAwake(bool enabled) =>
      channel.invokeMethod<void>('keepAwake', {'enabled': enabled});

  static Future<bool> requestMicrophone() async =>
      await channel.invokeMethod<bool>('requestMicrophone') ?? false;

  static Future<List<File>> receivedFiles() async {
    final root = await getApplicationDocumentsDirectory();
    final received = Directory('${root.path}/OsmiumReceived');
    if (!await received.exists()) return [];
    final batches = <({Directory directory, DateTime modified})>[];
    await for (final item in received.list(followLinks: false)) {
      if (item is Directory) {
        batches.add((directory: item, modified: (await item.stat()).modified));
      }
    }
    batches.sort((a, b) => b.modified.compareTo(a.modified));
    final files = <File>[];
    for (final batch in batches) {
      await for (final file in batch.directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (file is File) files.add(file);
      }
    }
    return files;
  }

  static Future<bool> exportFile(File file) async =>
      await channel.invokeMethod<bool>('exportFile', {'path': file.path}) ??
      false;

  static Future<String?> scan() => channel.invokeMethod<String>('scanQr');

  static Future<bool> verify(Uri url) async =>
      await channel.invokeMethod<bool>('verify', {'url': url.toString()}) ??
      false;

  static Future<bool> openAgreementWebView(Uri document, String title) async =>
      await channel.invokeMethod<bool>('openAgreementWebView', {
        'url': document.toString(),
        'title': title,
      }) ?? false;

  static Future<bool> openFeedbackWebView(FeedbackEntry entry) async =>
      await channel.invokeMethod<bool>('openFeedbackWebView', {
        'ticket': entry.ticket ?? '',
        'target': entry.target.name,
        'payload': entry.payload ?? Uint8List(0),
      }) ?? false;

  static Future<void> closeFeedbackWebView() =>
      channel.invokeMethod<void>('closeFeedbackWebView');
}

final class _HarmonyPreferences extends SharedPreferencesAsyncPlatform {
  static const _prefix = 'async.';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions options) async =>
      (await _prefs).getBool(_prefix + key);

  @override
  Future<int?> getInt(String key, SharedPreferencesOptions options) async =>
      (await _prefs).getInt(_prefix + key);

  @override
  Future<double?> getDouble(
    String key,
    SharedPreferencesOptions options,
  ) async => ((await _prefs).get(_prefix + key) as num?)?.toDouble();

  @override
  Future<String?> getString(
    String key,
    SharedPreferencesOptions options,
  ) async => (await _prefs).getString(_prefix + key);

  @override
  Future<List<String>?> getStringList(
    String key,
    SharedPreferencesOptions options,
  ) async => (await _prefs).getStringList(_prefix + key);

  @override
  Future<void> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) async {
    await (await _prefs).setBool(_prefix + key, value);
  }

  @override
  Future<void> setDouble(
    String key,
    double value,
    SharedPreferencesOptions options,
  ) async {
    await (await _prefs).setDouble(_prefix + key, value);
  }

  @override
  Future<void> setInt(
    String key,
    int value,
    SharedPreferencesOptions options,
  ) async {
    await (await _prefs).setInt(_prefix + key, value);
  }

  @override
  Future<void> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    await (await _prefs).setString(_prefix + key, value);
  }

  @override
  Future<void> setStringList(
    String key,
    List<String> value,
    SharedPreferencesOptions options,
  ) async {
    await (await _prefs).setStringList(_prefix + key, value);
  }

  Set<String> _keys(SharedPreferences prefs, PreferencesFilters filter) => prefs
      .getKeys()
      .where((key) => key.startsWith(_prefix))
      .map((key) => key.substring(_prefix.length))
      .where((key) => filter.allowList?.contains(key) ?? true)
      .toSet();

  @override
  Future<Set<String>> getKeys(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async => _keys(await _prefs, parameters.filter);

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async {
    final prefs = await _prefs;
    return {
      for (final key in _keys(prefs, parameters.filter))
        key: prefs.get(_prefix + key)!,
    };
  }

  @override
  Future<void> clear(
    ClearPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async {
    final prefs = await _prefs;
    for (final key in _keys(prefs, parameters.filter)) {
      await prefs.remove(_prefix + key);
    }
  }
}

class HarmonyFilePicker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    onFileLoading?.call(FilePickerStatus.picking);
    try {
      final paths = await HarmonyPlatform.channel.invokeListMethod<String>(
        'pickFiles',
        {
          'images': type == FileType.image,
          'extensions': allowedExtensions ?? const <String>[],
          'multiple': allowMultiple,
        },
      );
      if (paths == null || paths.isEmpty) return null;
      final picked = <PlatformFile>[];
      for (final path in paths) {
        final file = File(path);
        final size = await file.length();
        if (withData && size > 64 * 1024 * 1024) {
          throw const FileSystemException('Image too large');
        }
        picked.add(
          PlatformFile(
            path: path,
            name: file.uri.pathSegments.last,
            size: size,
            bytes: withData ? await file.readAsBytes() : null,
            readStream: withReadStream ? file.openRead() : null,
          ),
        );
      }
      return FilePickerResult(picked);
    } finally {
      onFileLoading?.call(FilePickerStatus.done);
    }
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) => HarmonyPlatform.channel.invokeMethod<String>('saveFile', {
    'name': fileName ?? 'Osmium',
    'bytes': bytes,
  });
}

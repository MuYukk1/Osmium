import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:osmium_network/feedback.dart';
import 'package:path_provider/path_provider.dart';

typedef SavedSessionDebugLog = ({String name, DateTime startedAt});

class SessionDebugLog {
  SessionDebugLog() : _file = _createFile();

  static final _namePattern = RegExp(r'^osmium-session-(\d{1,18})\.log$');
  static const _flushIntervalMs = 3000;
  static const _sampleIntervalMs = 1000;
  static int _lastFileId = 0;
  static final _activeNames = <String>{};

  static Future<Directory> _directory() async {
    final root = Platform.isIOS
        ? await getApplicationDocumentsDirectory()
        : await getApplicationSupportDirectory();
    return Directory('${root.path}/session-logs');
  }

  static Future<File?> _createFile() async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final id = now > _lastFileId ? now : _lastFileId + 1;
    _lastFileId = id;
    try {
      final directory = await _directory();
      await directory.create(recursive: true);
      final name = 'osmium-session-$id.log';
      _activeNames.add(name);
      return File('${directory.path}/$name');
    } catch (_) {
      return null;
    }
  }

  static Future<List<FeedbackRecord>> feedbackRecords(String userId) async =>
      FeedbackRecord.load(await _directory(), userId, active: _activeNames);

  static Future<List<SavedSessionDebugLog>> listSaved() async {
    final directory = await _directory();
    if (!await directory.exists()) return [];

    final logs = <SavedSessionDebugLog>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      final match = _namePattern.firstMatch(name);
      if (match == null || _activeNames.contains(name)) continue;
      final stat = await entry.stat();
      if (stat.type != FileSystemEntityType.file || stat.size == 0) continue;
      logs.add((
        name: name,
        startedAt: DateTime.fromMicrosecondsSinceEpoch(int.parse(match[1]!)),
      ));
    }
    logs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return logs;
  }

  static Future<bool> deleteSaved(String name) async {
    if (_namePattern.firstMatch(name)?.end != name.length ||
        _activeNames.contains(name)) {
      return false;
    }
    try {
      final directory = await _directory();
      final file = File('${directory.path}/$name');
      switch (await FileSystemEntity.type(file.path, followLinks: false)) {
        case FileSystemEntityType.file:
          await file.delete();
          return true;
        case FileSystemEntityType.notFound:
          return true;
        default:
          return false;
      }
    } on PathNotFoundException {
      return true;
    } on FileSystemException {
      return false;
    }
  }

  final Future<File?> _file;
  final _clock = Stopwatch()..start();
  final _pending = StringBuffer();
  Future<void> _writes = Future.value();
  int _nextSampleMs = 0;
  int _nextFlushMs = 0;
  bool _closed = false;
  bool _writeFailed = false;

  bool shouldSample({bool force = false}) {
    if (_closed || _writeFailed) return false;
    final now = _clock.elapsedMilliseconds;
    if (!force && now < _nextSampleMs) return false;
    _nextSampleMs = now + _sampleIntervalMs;
    return true;
  }

  void record(String event, [Map<String, Object?> details = const {}]) {
    if (_closed || _writeFailed) return;
    final elapsed = _clock.elapsedMilliseconds;
    _pending.writeln(
      jsonEncode({
        'time': DateTime.now().toIso8601String(),
        'elapsedMs': elapsed,
        'event': event,
        ...details,
      }),
    );
    if (elapsed >= _nextFlushMs) {
      _nextFlushMs = elapsed + _flushIntervalMs;
      unawaited(_flush());
    }
  }

  Future<void> close() async {
    _closed = true;
    try {
      await _flush();
    } finally {
      final file = await _file;
      if (file != null) _activeNames.remove(file.uri.pathSegments.last);
    }
  }

  Future<void> _flush() {
    if (_pending.isEmpty) return _writes;
    final text = _pending.toString();
    _pending.clear();
    _writes = _writes.then((_) async {
      if (_writeFailed) return;
      final file = await _file;
      if (file == null) {
        _writeFailed = true;
        return;
      }
      try {
        await file.writeAsString(text, mode: FileMode.append, flush: true);
      } on FileSystemException {
        _writeFailed = true;
      }
    });
    return _writes;
  }
}

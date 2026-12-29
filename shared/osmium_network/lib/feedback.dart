import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

String feedbackOwner(String userId) =>
    sha256.convert(utf8.encode(userId)).toString().substring(0, 24);

const _limits = [
  0,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1000,
  60000,
  1000,
  1000000,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
];

class FeedbackRecord {
  FeedbackRecord._(
    this.started,
    this._owner, {
    this.host = false,
    this.legacy = false,
    this._path,
  });

  final String? _path;
  final DateTime started;
  final bool host;
  final bool legacy;
  final String _owner;
  final _events = <List<int>>[];
  int _duration = 0;
  int _route = 0;
  int _sampleAt = -5;
  int get seconds => _duration;

  bool belongsTo(String userId) =>
      userId.isNotEmpty && feedbackOwner(userId) == _owner;

  String get displayTime {
    final date = started.toLocal().toString().split('.').first;
    final duration = Duration(seconds: seconds).toString().split('.').first;
    return '$date - $duration';
  }

  void _add(int offset, int code, [int value = 1]) {
    if (offset < 0 ||
        offset > 604800 ||
        code < 1 ||
        code >= _limits.length ||
        value < 0 ||
        value > _limits[code]) {
      return;
    }
    if (_events.length == 48) _events.removeAt(4);
    _events.add([offset, code, value]);
    if (offset > _duration) _duration = offset;
  }

  void _routeChanged(int elapsed, int route) {
    if (_route == route || route < 1 || route > 4) return;
    if (_route != 0) _add(elapsed, 20);
    _route = route;
    _add(elapsed, switch (route) {
      1 => 2,
      4 => 4,
      _ => 3,
    });
  }

  void _sample(
    int elapsed, {
    int? route,
    num? loss,
    num? rttMs,
    num? fps,
    num? bitrateKbps,
  }) {
    if (route != null) _routeChanged(elapsed, route);
    if (elapsed - _sampleAt < 5) return;
    _sampleAt = elapsed;
    void measure(int code, num? value) {
      if (value != null && value.isFinite && value >= 0) {
        _add(elapsed, code, value.clamp(0, _limits[code]).round());
      }
    }

    measure(10, loss == null ? null : loss * 10);
    measure(11, rttMs);
    measure(12, fps);
    measure(13, bitrateKbps);
  }

  Map<String, Object> toJson() => {
    'at': started.millisecondsSinceEpoch ~/ 60000 * 60,
    'role': host ? 'host' : 'controller',
    'duration': seconds,
    'events': _events.map((event) => List<int>.of(event)).toList(),
  };

  Uint8List _readSource() {
    final path = _path;
    if (path == null ||
        FileSystemEntity.typeSync(path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const FormatException();
    }
    final reader = File(path).openSync();
    try {
      final size = reader.lengthSync();
      if (size > FeedbackTransfer.maxBytes) throw const FeedbackSizeExceeded();
      final bytes = reader.readSync(size);
      if (bytes.length != size || bytes.isEmpty) throw const FormatException();
      final source = utf8.decode(bytes);
      final newline = source.indexOf('\n');
      final first = jsonDecode(
        newline < 0 ? source : source.substring(0, newline),
      );
      if (first is! Map) throw const FormatException();
      if (path
          .split(Platform.pathSeparator)
          .last
          .startsWith('osmium-metrics-')) {
        if (first['owner'] != _owner || first['events'] is! List) {
          throw const FormatException();
        }
      } else if (first['event'] != 'session_started' ||
          (legacy
              ? first.containsKey('feedbackOwner')
              : first['feedbackOwner'] != _owner)) {
        throw const FormatException();
      }
      final cleaned = removePublicIpAddresses(source);
      if (source == cleaned) return bytes;
      final bom =
          bytes.length >= 3 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf;
      return utf8.encode(bom ? '\ufeff$cleaned' : cleaned);
    } finally {
      reader.closeSync();
    }
  }

  static Future<List<FeedbackRecord>> load(
    Directory directory,
    String userId, {
    Set<String> active = const {},
  }) {
    if (userId.isEmpty) return Future.value([]);
    final owner = feedbackOwner(userId);
    final path = directory.path;
    final excluded = Set<String>.of(active);
    return Isolate.run(() => _read(path, owner, excluded));
  }

  static List<FeedbackRecord> _read(
    String path,
    String owner,
    Set<String> excluded,
  ) {
    final directory = Directory(path);
    if (!directory.existsSync()) return [];
    final result = <FeedbackRecord>[];
    final files = <({File file, int stamp, bool debug})>[];
    final name = RegExp(r'^osmium-(session|metrics)-([0-9]{16,17})\.log$');
    final last = DateTime.now()
        .add(const Duration(days: 1))
        .microsecondsSinceEpoch;
    for (final file in directory.listSync(followLinks: false)) {
      if (file is! File) continue;
      final leaf = file.uri.pathSegments.last;
      final match = name.firstMatch(leaf);
      if (match == null ||
          match.end != leaf.length ||
          excluded.contains(leaf)) {
        continue;
      }
      final stamp = int.parse(match[2]!);
      if (stamp < 1577836800000000 || stamp > last) continue;
      files.add((file: file, stamp: stamp, debug: match[1] == 'session'));
    }
    files.sort((a, b) => b.stamp.compareTo(a.stamp));
    for (final entry in files.take(120)) {
      try {
        final started = DateTime.fromMicrosecondsSinceEpoch(entry.stamp);
        final record = entry.debug
            ? _debugLog(entry.file, started, owner)
            : _metricLog(entry.file, started, owner);
        if (record != null && record._events.isNotEmpty) result.add(record);
        if (result.length >= 60) break;
      } on FileSystemException {
        continue;
      } on FormatException {
        continue;
      }
    }
    return result;
  }

  static FeedbackRecord? _metricLog(File file, DateTime started, String owner) {
    if (file.lengthSync() > 8192) return null;
    final data = jsonDecode(file.readAsStringSync());
    if (data is! Map || data['owner'] != owner || data['events'] is! List) {
      return null;
    }
    final record = FeedbackRecord._(
      started,
      owner,
      host: data['role'] == 'host',
      path: file.path,
    );
    for (final event in data['events'] as List) {
      if (event case [int at, int code, int value]) {
        record._add(at, code, value);
      }
    }
    return record;
  }

  static FeedbackRecord? _debugLog(File file, DateTime started, String owner) {
    final reader = file.openSync();
    try {
      final size = reader.lengthSync();
      if (size < 2) return null;
      final start = utf8.decode(reader.readSync(8192), allowMalformed: true);
      final first = jsonDecode(start.split('\n').first);
      if (first is! Map || first['event'] != 'session_started') return null;
      final legacy = !first.containsKey('feedbackOwner');
      if (!legacy && first['feedbackOwner'] != owner) return null;
      final record = FeedbackRecord._(
        started,
        owner,
        legacy: legacy,
        path: file.path,
      ).._add(0, 1);
      const maxBytes = 384 * 1024;
      reader.setPositionSync((size - maxBytes).clamp(0, size));
      final text = utf8.decode(reader.readSync(maxBytes), allowMalformed: true);
      for (final line in const LineSplitter().convert(text).skip(1)) {
        if (line.length > 16384 || !line.startsWith('{')) continue;
        try {
          final row = jsonDecode(line);
          if (row is! Map || row['elapsedMs'] is! int) continue;
          final elapsed = (row['elapsedMs'] as int) ~/ 1000;
          if (elapsed < 0 || elapsed > 604800) continue;
          if (elapsed > record._duration) record._duration = elapsed;
          num? metric(String key) => row[key] is num ? row[key] as num : null;
          switch (row['event']) {
            case 'phase' when row['phase'] == 'streaming':
              record._add(elapsed, 5);
            case 'first_frame_rendered':
              record._add(elapsed, 19);
            case 'route_changed' when row['current'] is int:
              record._routeChanged(elapsed, row['current'] as int);
            case 'video_sample':
              record._sample(
                elapsed,
                route: row['transportRoute'] is int
                    ? row['transportRoute'] as int
                    : null,
                loss: metric('packetLossPercent'),
                rttMs: metric('rttMs'),
                fps: metric('fps'),
                bitrateKbps: metric('bitrateKbps'),
              );
            case 'video_relay_recovery_started':
              record._add(elapsed, 9);
            case 'remote_ended':
              record._add(
                elapsed,
                row['reason'] == 'Connection timed out' ? 7 : 8,
              );
            case 'connect_exception' || 'connection_failed':
              record._add(elapsed, 18);
            case 'session_closed':
              record._add(elapsed, 6);
          }
        } on FormatException {
          continue;
        }
      }
      return record;
    } finally {
      reader.closeSync();
    }
  }
}

class FeedbackJournal {
  FeedbackJournal(
    String userId,
    Future<Directory> Function() directory, {
    required bool host,
  }) : _data = FeedbackRecord._(
         DateTime.now(),
         feedbackOwner(userId),
         host: host,
       ) {
    _file = _prepare(directory);
    _data._add(0, 1);
    _persist();
  }

  final FeedbackRecord _data;
  late final Future<File?> _file;
  final _timer = Stopwatch()..start();
  Future<void> _pending = Future.value();
  bool _finished = false;
  int _nextWrite = 10;
  bool _saving = false;
  int get _seconds => _timer.elapsed.inSeconds.clamp(0, 604800);

  Future<File?> _prepare(Future<Directory> Function() directory) async {
    try {
      final root = await directory();
      await root.create(recursive: true);
      final name = RegExp(r'^osmium-metrics-[0-9]{16,17}\.log$');
      final files = await root
          .list(followLinks: false)
          .where(
            (file) => file is File && name.hasMatch(file.uri.pathSegments.last),
          )
          .toList();
      files.sort((a, b) => b.path.compareTo(a.path));
      for (final file in files.skip(59)) {
        try {
          await file.delete();
        } on FileSystemException {
          continue;
        }
      }
      return File(
        '${root.path}/osmium-metrics-${_data.started.microsecondsSinceEpoch}.log',
      );
    } catch (_) {
      return null;
    }
  }

  void mark(int code) {
    if (!_finished) _data._add(_seconds, code);
  }

  void sample(int route, {num? loss, num? rttMs, num? fps, num? bitrateKbps}) {
    if (_finished) return;
    final seconds = _seconds;
    _data._sample(
      seconds,
      route: route,
      loss: loss,
      rttMs: rttMs,
      fps: fps,
      bitrateKbps: bitrateKbps,
    );
    if (seconds >= _nextWrite && !_saving) {
      _nextWrite = seconds + 10;
      _persist();
    }
  }

  void _persist() {
    _saving = true;
    _pending = _pending.then((_) async {
      try {
        final file = await _file;
        if (file == null) return;
        final document = jsonEncode({'owner': _data._owner, ..._data.toJson()});
        final tmp = File('${file.path}.part');
        await tmp.writeAsString(document);
        await tmp.rename(file.path);
      } on FileSystemException {
        return;
      } finally {
        _saving = false;
      }
    });
  }

  void finish({bool interrupted = false}) {
    if (_finished) return;
    _data._add(_seconds, interrupted ? 8 : 6);
    _finished = true;
    _persist();
  }
}

final _addressPattern = RegExp(
  r'(?<![0-9a-z_])(?=[0-9a-f]|::)(?:[0-9a-f]{0,4}:){2,8}(?:(?:[0-9]{1,3}\.){3}[0-9]{1,3}|[0-9a-f]{0,4})(?![0-9a-f:]|\.[0-9])|(?<![0-9])(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?![0-9]|\.[0-9])',
  caseSensitive: false,
);
final _versionPrefix = RegExp(
  r'''(?:\b(?:[a-z0-9_]*version|ver|build|osmium|v)|版本号?)["' \t:=/-]{0,8}$''',
  caseSensitive: false,
);

String removePublicIpAddresses(String source) =>
    source.replaceAllMapped(_addressPattern, (match) {
      final value = match[0]!;
      final address = InternetAddress.tryParse(value);
      if (address == null || !_isPublicAddress(address)) return value;
      if (address.type == InternetAddressType.IPv4 &&
          _versionPrefix.hasMatch(
            source.substring(
              match.start < 48 ? 0 : match.start - 48,
              match.start,
            ),
          )) {
        return value;
      }
      return '[public IP removed]';
    });

bool _isPublicAddress(InternetAddress address) {
  var bytes = address.rawAddress;
  if (bytes.length == 16) {
    final mapped =
        bytes.take(10).every((b) => b == 0) &&
        ((bytes[10] == 255 && bytes[11] == 255) ||
            (bytes[10] == 0 && bytes[11] == 0));
    final translated =
        bytes[0] == 0 &&
        bytes[1] == 0x64 &&
        bytes[2] == 0xff &&
        bytes[3] == 0x9b &&
        bytes.sublist(4, 12).every((b) => b == 0);
    if (!mapped && !translated) {
      final first = bytes[0] << 8 | bytes[1];
      final second = bytes[2] << 8 | bytes[3];
      return first & 0xe000 == 0x2000 &&
          !(first == 0x2001 && (second == 0xdb8 || second & 0xfff0 == 0x10)) &&
          !(first == 0x3fff && second < 0x1000);
    }
    bytes = bytes.sublist(12);
  }
  final a = bytes[0], b = bytes[1], c = bytes[2], d = bytes[3];
  return a != 0 &&
      a != 10 &&
      a != 127 &&
      a < 224 &&
      !(a == 100 && b >= 64 && b <= 127) &&
      !(a == 169 && b == 254) &&
      !(a == 172 && b >= 16 && b <= 31) &&
      !(a == 192 && b == 168) &&
      !(a == 192 && b == 0 && (c == 2 || (c == 0 && d != 9 && d != 10))) &&
      !(a == 192 && b == 88 && c == 99) &&
      !(a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) &&
      !(a == 203 && b == 0 && c == 113);
}

class FeedbackSizeExceeded implements Exception {
  const FeedbackSizeExceeded();
}

class FeedbackTransfer {
  FeedbackTransfer._(this.bytes, this.manifest);

  static const maxBytes = 10000000;
  final Uint8List bytes;
  final Map<String, Object> manifest;

  static Future<FeedbackTransfer> prepare(List<FeedbackRecord> logs) =>
      Isolate.run(() {
        final plain = BytesBuilder(copy: false);
        final lengths = <int>[];
        for (final record in logs) {
          final bytes = record._readSource();
          if (plain.length + bytes.length > maxBytes) {
            throw const FeedbackSizeExceeded();
          }
          lengths.add(bytes.length);
          plain.add(bytes);
        }
        final raw = plain.takeBytes();
        final compressed = raw.isEmpty ? raw : gzip.encode(raw);
        final useGzip = compressed.length < raw.length;
        final payload = useGzip ? Uint8List.fromList(compressed) : raw;
        return FeedbackTransfer._(payload, {
          'lengths': lengths,
          'sha256': sha256.convert(payload).toString(),
          'gzip': useGzip,
        });
      });
}

enum FeedbackTarget { report, mine, suggest }

class FeedbackEntry {
  FeedbackEntry(this.target, {this.ticket, this.payload});

  final FeedbackTarget target;
  final String? ticket;
  final Uint8List? payload;
}

abstract interface class FeedbackAccount {
  String? get feedbackUserId;
  Stream<Object?> get sessionStream;

  Future<String?> issueFeedbackTicket(
    String userId,
    List<FeedbackRecord> logs,
    Map<String, Object> manifest,
  );
}

class FeedbackPortal {
  FeedbackPortal(this.account, this.open) : userId = account.feedbackUserId;

  final FeedbackAccount account;
  final String? userId;
  final Future<bool> Function(FeedbackEntry entry, Stream<void> changed) open;

  Future<bool> _show(FeedbackEntry entry) async {
    if (account.feedbackUserId != userId) return false;
    final changed = account.sessionStream
        .where((_) => account.feedbackUserId != userId)
        .map<void>((_) {});
    return open(entry, changed);
  }

  Future<bool> launch({
    required FeedbackTarget target,
    List<FeedbackRecord> logs = const [],
    bool manual = false,
  }) async {
    final id = userId;
    if (target == FeedbackTarget.suggest && logs.isNotEmpty) return false;
    try {
      if (manual || id == null) {
        return logs.isEmpty && await _show(FeedbackEntry(target));
      }
      if (logs.length > 6 || logs.any((item) => !item.belongsTo(id))) {
        return false;
      }
      final transfer = await FeedbackTransfer.prepare(logs);
      if (account.feedbackUserId != id) return false;
      final ticket = await account.issueFeedbackTicket(
        id,
        logs,
        transfer.manifest,
      );
      if (ticket == null ||
          ticket.length != 90 ||
          !RegExp(r'^fb_[a-zA-Z0-9_-]{43}\.[a-zA-Z0-9_-]{43}$')
              .hasMatch(ticket)) {
        return false;
      }
      return await _show(
        FeedbackEntry(target, ticket: ticket, payload: transfer.bytes),
      );
    } on FeedbackSizeExceeded {
      rethrow;
    } catch (_) {
      return false;
    }
  }
}

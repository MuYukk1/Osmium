import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import '../client_version.dart';

final class CrashEvent {
  static final _random = Random.secure();
  static final _invalid = RegExp(r'[^a-zA-Z0-9_.$+<>-]');
  static final _invalidType = RegExp(r'[^a-zA-Z0-9_.$+]');
  static final _first = RegExp(r'^[a-zA-Z_$]');
  static final _privateSymbol = RegExp(
    r'[0-9a-f]{24,}|[0-9]{9,}|(?:[0-9]+\.){3}[0-9]+|(?:gh[pousr]|github_pat|sk_live|sk_test)_',
    caseSensitive: false,
  );
  static final _sensitive = RegExp(
    r'''-----BEGIN [^\r\n]{0,60}PRIVATE KEY-----[\s\S]*|(?:authorization|set-cookie|cookie|x-ltoken|x-stoken|x-feedback-ticket|password|passwd|pwd|[ls]?token|(?:access|refresh|id)[_-]?token|api[_-]?key|client[_-]?secret|secret|otp|验证码|密码)["'\s]*[:=][^\r\n]*|\b(?:bearer|basic)\s+\S+|(?:gh[pousr]|github_pat|sk_live|sk_test)_[\w-]+|[a-zA-Z0-9_+/=-]{32,}|\b(?:https?|wss?|ftp|file)://[^\s<>"']*|[^\s@<>"']{1,256}@[^\s@<>"']+|(?:[a-z]:[\\/]|\\\\|/(?:home|Users|data|private|var|tmp|storage|mnt|root|etc|opt|Volumes)/)[^"'\r\n]*|(?:\d{1,3}\.){3}\d{1,3}|(?:[a-f0-9]{0,4}:){2,7}[a-f0-9]{0,4}|[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\u202a-\u202e\u2066-\u2069]''',
    caseSensitive: false,
  );
  static final _location = RegExp(r':(\d{1,7})(?::(\d{1,6}))?\)?$');
  static final _frame = RegExp(r'^(?:#\d+\s+|at\s+)([^\s(/\\:]+)');
  static final _cause = RegExp(r'^Caused by: ([a-zA-Z0-9_.$]+)');
  static final _os = RegExp(r'\d{1,6}(?:\.\d{1,6}){0,2}');

  static final _source = RegExp(
    r'\((?:(?:package|dart):[a-zA-Z0-9_./-]+/([a-zA-Z_][a-zA-Z0-9._-]{0,94}\.dart)|([a-zA-Z_][a-zA-Z0-9._-]{0,94}\.(?:kt|java|swift|cc|cpp))):\d{1,7}(?::\d{1,6})?\)$',
  );
  static final _runtime = RegExp(r'^\d{1,6}(?:\.\d{1,6}){1,3}');
  static final _commit = RegExp(r'^[a-fA-F0-9]{7,64}$');
  static String _build = const String.fromEnvironment('OSMIUM_GIT_HASH');
  static String? _androidRelease;

  static String buildId(String value) => _commit.hasMatch(value)
      ? value.substring(0, min(12, value.length)).toLowerCase()
      : '';

  static String get build => buildId(_build);

  static void setAndroidInfo(String release, String commit) {
    if (_commit.hasMatch(commit)) _build = commit;
    _androidRelease = _os.matchAsPrefix(release)?.group(0);
  }

  static String get systemVersion {
    final version = Platform.operatingSystemVersion;
    if (Platform.isAndroid) {
      return _androidRelease ??
          RegExp(r'\bAndroid\s+(\d{1,3}(?:\.\d{1,5}){0,2})\b')
              .firstMatch(version)
              ?.group(1) ??
          '';
    }
    return _os.firstMatch(version)?.group(0) ?? '';
  }

  static int _memory() {
    try {
      return (ProcessInfo.currentRss ~/ 1048576).clamp(0, 1048576);
    } catch (_) {
      return 0;
    }
  }

  static String _clean(String raw) {
    final text = raw
        .substring(0, min(4096, raw.length))
        .replaceAll(_sensitive, '[redacted]');
    final encoded = utf8.encode(text);
    if (encoded.length <= 4096) return text;
    var end = 4096;
    while (end > 0 && (encoded[end] & 0xc0) == 0x80) {
      end--;
    }
    return utf8.decode(encoded.sublist(0, end));
  }

  static String _symbol(String value, {bool frame = false}) {
    var result = value.substring(0, min(frame ? 150 : 110, value.length));
    result = result.replaceAll(frame ? _invalid : _invalidType, '_');
    if (!_first.hasMatch(result) || _privateSymbol.hasMatch(result))
      return 'Unknown';
    return result;
  }

  static String _arch() {
    final String abi;
    try {
      abi = Abi.current().toString().toLowerCase();
    } catch (_) {
      return 'unknown';
    }
    for (final name in ['arm64', 'x64', 'arm', 'riscv64', 'ia32', 'x86']) {
      if (abi.endsWith(name)) return name == 'ia32' ? 'x86' : name;
    }
    return 'unknown';
  }

  static String identifier() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static int get now => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static ({List<String> frames, List<String> files, List<String> causes})
  _parse(String trace) {
    final frames = <String>[];
    final files = <String>[];
    final causes = <String>[];
    final lines = const LineSplitter().convert(
      trace.substring(0, min(trace.length, 32768)),
    );
    for (final raw in lines.take(200)) {
      final line = raw.trim().replaceAll(
        '<anonymous closure>',
        '<anonymous-closure>',
      );
      final name = _frame.firstMatch(line)?.group(1);
      if (name != null && name != 'abs' && frames.length < 24) {
        final location = _location.firstMatch(line);
        final number = location?.group(1);
        final col = location?.group(2);
        final frame =
            _symbol(name, frame: true) +
            (number == null ? '' : ':' + number) +
            (col == null ? '' : ':' + col);
        if (!_privateSymbol.hasMatch(frame)) {
          frames.add(frame);
          final match = _source.firstMatch(line);
          final file = match?.group(1) ?? match?.group(2) ?? '';
          files.add(_privateSymbol.hasMatch(file) ? '' : file);
        }
      }
      final cause = _cause.firstMatch(line)?.group(1);
      if (cause != null && causes.length < 4) causes.add(_symbol(cause));
    }
    return (frames: frames, files: files, causes: causes);
  }

  static Map<String, Object> encode({
    required String stage,
    required String type,
    required String message,
    required String trace,
    String errorTrace = '',
    int? uptimeMs,
    List<Map<String, Object>> trail = const [],
    int? timestamp,
    String? release,
    String? originalBuild,
    String? id,
  }) {
    var parsed = _parse(trace);
    var stackSource = 'runtime';
    if (parsed.frames.isEmpty && errorTrace.isNotEmpty && errorTrace != trace) {
      parsed = _parse(errorTrace);
      stackSource = 'error';
    }
    if (parsed.frames.isEmpty) {
      stackSource = trace.trim().isEmpty && errorTrace.trim().isEmpty
          ? 'none'
          : 'unparsed';
    }
    final current = stage != 'jvm' && stage != 'native';
    return {
      'id': id ?? identifier(),
      'at': timestamp ?? now,
      'release': release ?? clientVersion,
      'stage': stage,
      'level': stage == 'flutter' ? 'error' : 'fatal',
      'type': _symbol(type),
      'message': _clean(message),
      'frames': parsed.frames,
      'causes': parsed.causes,
      'os': systemVersion,
      'arch': _arch(),
      if (current) 'memory': _memory(),
      'diagnostics': {
        'build': current ? build : buildId(originalBuild ?? ''),
        'stackSource': stackSource,
        'files': parsed.files,
        if (current)
          'runtime': _runtime.firstMatch(Platform.version)?.group(0) ?? '',
        if (uptimeMs != null) 'uptimeMs': uptimeMs.clamp(0, 315360000000),
        if (current && trail.isNotEmpty) 'trail': trail,
      },
    };
  }
}

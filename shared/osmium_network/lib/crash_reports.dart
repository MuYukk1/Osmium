import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart' show SecretBox, SecretKeyData;
import 'package:cryptography/dart.dart' show DartAesGcm;
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'client_version.dart';
import 'device_secrets.dart';
import 'src/crash_event.dart';
import 'src/native_crash_session.dart';

enum CrashActivity {
  appResumed,
  appBackground,
  pagePushed,
  pagePopped,
  pageReplaced,
  dialogOpened,
  dialogClosed,
  sessionOpening,
  sessionClosing,
  touchOverlayMounted,
  touchOverlayReconfigured,
  touchOverlayResized,
  touchOverlayDisposed,
  gestureCallback,
  widgetCallback,
  renderingCallback,
  schedulerCallback,
}

final class CrashNavigationObserver extends NavigatorObserver
    with WidgetsBindingObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    CrashReports.track(
      route is PopupRoute
          ? CrashActivity.dialogOpened
          : CrashActivity.pagePushed,
    );
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    CrashReports.track(
      route is PopupRoute
          ? CrashActivity.dialogClosed
          : CrashActivity.pagePopped,
    );
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    CrashReports.track(CrashActivity.pageReplaced);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      CrashReports.track(CrashActivity.appResumed);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      CrashReports.track(CrashActivity.appBackground);
    }
  }
}

abstract interface class CrashAccount {
  String? get feedbackUserId;
  Future<String?> issueCrashTicket(String owner, String digest);
}

final class CrashReports {
  static const _storage = DeviceSecrets(
    FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
      mOptions: MacOsOptions(useDataProtectionKeyChain: false),
    ),
  );
  static const _keyId = 'osmium_crash_queue_v1';
  static final _cipher = DartAesGcm();
  static final _jitter = Random();
  static final _ticket = RegExp(r'^cr1:[A-Za-z0-9._:-]{160,512}$');
  static final _binding = RegExp(
    r'^([a-f0-9]{64})\n(\d{1,4}(?:\.\d{1,5}){1,3})$',
  );
  static final _endpoint = Uri.https(
    'feedback.osmium.org.cn',
    '/feedback/crashes/ingest',
  );
  static final _pending = <({String owner, Map<String, Object> event})>[];
  static final _uptime = Stopwatch();
  static final _trail = <({CrashActivity activity, int at})>[];
  static Directory? _directory;
  static SecretKeyData? _key;
  static CrashAccount? _account;
  static String? _active;
  static Timer? _timer;
  static HttpClient? _client;
  static bool _disabled = false;
  static bool _opening = false;
  static bool _reporting = false;
  static bool _sending = false;
  static bool _single = false;
  static int _generation = 0;
  static int _failures = 0;
  static int _minute = 0;
  static int _count = 0;

  static File _file(String name) =>
      File(_directory!.path + Platform.pathSeparator + name);
  static bool get enabled => !_disabled;

  static String? _subject() {
    final uid = _account?.feedbackUserId;
    if (uid == null || uid.isEmpty) return null;
    return sha256.convert(utf8.encode(uid.toLowerCase())).toString();
  }

  static void initialize(Directory support) {
    _uptime.start();
    try {
      _directory = Directory(
        support.path + Platform.pathSeparator + 'osmium-diagnostics',
      );
      _disabled = _file('disabled').existsSync();
      if (Platform.isAndroid) unawaited(_readAndroidInfo());
      if (_disabled) {
        _purge();
        return;
      }
      final session = _file('session');
      if (session.existsSync() && session.lengthSync() < 100) {
        _active = _binding.firstMatch(session.readAsStringSync())?.group(1);
      }
      if (_account != null) {
        bind(_account!);
      } else if (_active != null) {
        unawaited(_openKey());
      }
    } catch (_) {}
  }

  static Future<void> _readAndroidInfo() async {
    try {
      final info = await NativeCrashSession.channel
          .invokeMapMethod<String, String>('runtimeInfo');
      if (info == null) return;
      CrashEvent.setAndroidInfo(info['release'] ?? '', info['commit'] ?? '');
    } catch (_) {}
  }

  static void track(CrashActivity activity) {
    if (!enabled || _active == null) return;
    final now = _uptime.elapsedMilliseconds;
    if (_trail.isNotEmpty &&
        _trail.last.activity == activity &&
        now - _trail.last.at < 500)
      return;
    if (_trail.length == 10) _trail.removeAt(0);
    _trail.add((activity: activity, at: now));
  }

  static Future<void> _openKey() async {
    if (_opening || _key != null || !enabled || _directory == null) return;
    _opening = true;
    try {
      var value = await _storage.read(key: _keyId);
      if (value == null) {
        final random = Random.secure();
        value = base64.encode(List.generate(32, (_) => random.nextInt(256)));
        await _storage.write(key: _keyId, value: value);
      }
      if (!enabled) return;
      final bytes = base64.decode(value);
      if (bytes.length != 32) return;
      _key = SecretKeyData(bytes);
      final events = _pending.toList();
      _pending.clear();
      for (final entry in events) {
        if (entry.owner == _active) _store(entry.owner, entry.event);
      }
      if (_account != null && _active != null) {
        _collectNative(_active!);
        _schedule(8);
      }
    } catch (_) {
      if (enabled && _account != null && _active != null) _schedule(120);
    } finally {
      _opening = false;
    }
  }

  static void _stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _client?.close(force: true);
    _client = null;
    _single = false;
    _failures = 0;
    _active = null;
    _pending.clear();
    _trail.clear();
  }

  static void _purge() {
    if (_directory?.existsSync() != true) return;
    for (final file
        in _directory!.listSync(followLinks: false).whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (name == 'session' ||
          name == 'native-session' ||
          name == 'jvm.pending' ||
          name.endsWith('.report') ||
          name.endsWith('.tmp')) {
        file.deleteSync();
      }
    }
  }

  static bool setEnabled(bool value) {
    if (_directory == null) return false;
    try {
      _directory!.createSync(recursive: true);
      final flag = _file('disabled');
      if (!value) {
        _disabled = true;
        _stop();
        flag.writeAsStringSync('1', flush: true);
        _purge();
        _key = null;
      } else {
        if (_disabled) _purge();
        if (flag.existsSync()) flag.deleteSync();
        _disabled = false;
        if (_account != null) bind(_account!);
      }
      return enabled == value;
    } catch (_) {
      return false;
    }
  }

  static void bind(CrashAccount account) {
    try {
      final changed = _account != account;
      _account = account;
      if (_directory == null || !enabled) return;
      final owner = _subject();
      if (!changed && owner == _active && owner != null) {
        if (_key == null) unawaited(_openKey());
        return;
      }
      if (owner == null || _active != owner) {
        _stop();
        _purge();
      }
      if (owner == null) return;
      _active = owner;
      _directory!.createSync(recursive: true);
      _file('session.tmp')
          .writeAsStringSync(owner + '\n' + clientVersion, flush: true);
      _file('session.tmp').renameSync(_file('session').path);
      if (_key == null) {
        unawaited(_openKey());
      } else {
        _collectNative(owner);
        _schedule(8);
      }
    } catch (_) {}
  }

  static void changed(CrashAccount account) {
    if (identical(_account, account)) bind(account);
  }

  static void detach(CrashAccount account) {
    if (!identical(_account, account)) return;
    _account = null;
    _stop();
  }

  static String _describe(Object? value) {
    try {
      return value?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }

  static void capture(
    Object error,
    StackTrace? stack, {
    required bool fatal,
    String? library,
  }) {
    if (!enabled || _reporting || _directory == null) return;
    _reporting = true;
    try {
      final owner = _active;
      if (owner == null ||
          (_account != null && owner != _subject()) ||
          _file('disabled').existsSync())
        return;
      final minute = CrashEvent.now ~/ 60;
      if (minute != _minute) {
        _minute = minute;
        _count = 0;
      }
      if (++_count > (fatal ? 10 : 5)) return;
      final context = switch (library) {
        'gesture library' ||
        'gestures library' => CrashActivity.gestureCallback,
        'widgets library' => CrashActivity.widgetCallback,
        'rendering library' => CrashActivity.renderingCallback,
        'scheduler library' => CrashActivity.schedulerCallback,
        _ => null,
      };
      if (context != null) track(context);
      final now = _uptime.elapsedMilliseconds;
      final trace = _describe(stack);
      String fallback = '';
      if (error is Error) {
        try {
          if (!identical(error.stackTrace, stack))
            fallback = _describe(error.stackTrace);
        } catch (_) {}
      }
      final event = CrashEvent.encode(
        stage: fatal ? 'platform' : 'flutter',
        type: error.runtimeType.toString(),
        message: _describe(error),
        trace: trace,
        errorTrace: fallback,
        uptimeMs: now,
        trail: [
          for (final item in _trail)
            {
              'name': item.activity.name,
              'ago': (now - item.at).clamp(0, 315360000000),
            },
        ],
      );
      if (_key == null) {
        if (_pending.length >= 8) _pending.removeAt(0);
        _pending.add((owner: owner, event: event));
        unawaited(_openKey());
      } else {
        _store(owner, event);
        _schedule(5);
      }
    } catch (_) {
    } finally {
      _reporting = false;
    }
  }

  static List<File> _files() {
    final list = _directory!
        .listSync(followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.report'))
        .toList();
    return list..sort((a, b) => a.path.compareTo(b.path));
  }

  static void _store(String owner, Map<String, Object> event) {
    final data = utf8.encode(jsonEncode(event));
    if (data.length > 30000) return;
    final box = _cipher.encryptSync(
      data,
      secretKeyData: _key!,
      aad: utf8.encode(owner),
    );
    final name =
        event['at'].toString() + '-' + event['id'].toString() + '.report';
    final temp = _file(name + '.tmp');
    temp.writeAsBytesSync(box.concatenation(), flush: true);
    temp.renameSync(_file(name).path);
    final old = _files().reversed.skip(24);
    for (final file in old) {
      file.deleteSync();
    }
  }

  static void _collectNative(String owner) {
    _importAndroid(owner);
    final generation = _generation;
    unawaited(
      NativeCrashSession.collect(
        owner: owner,
        file: _file('native-session'),
        active: () =>
            generation == _generation &&
            enabled &&
            !_file('disabled').existsSync() &&
            _subject() == owner &&
            _key != null,
        save: (event) {
          _store(owner, event);
          _schedule(6);
        },
      ),
    );
  }

  static void _importAndroid(String owner) {
    if (!Platform.isAndroid || !enabled || _key == null) return;
    final marker = _file('jvm.pending');
    if (!marker.existsSync()) return;
    try {
      if (marker.lengthSync() > 320) return;
      final parts = marker.readAsLinesSync();
      if ((parts.length != 4 && parts.length != 5) ||
          parts[0] != owner ||
          !_binding.hasMatch(owner + '\n' + parts[1]))
        return;
      final timestamp = int.tryParse(parts[2]);
      if (timestamp == null ||
          timestamp < CrashEvent.now - 604800 ||
          timestamp > CrashEvent.now + 300)
        return;
      final log = File(
        _directory!.parent.path + Platform.pathSeparator + 'jvm-crash.log',
      );
      if (!log.existsSync() || log.lengthSync() > 524288) return;
      final bytes = log.readAsBytesSync();
      if (sha256.convert(bytes).toString() != parts[3]) return;
      final lines = const LineSplitter().convert(utf8.decode(bytes));
      if (lines.length < 2) return;
      final name = lines[1].split(':').first;
      final trace = lines.skip(2).join('\n');
      final message = [
        lines[1].substring(name.length).replaceFirst(RegExp(r'^:\s?'), ''),
        ...lines
            .skip(2)
            .takeWhile((line) => !line.trimLeft().startsWith('at ')),
      ].join('\n');
      _store(
        owner,
        CrashEvent.encode(
          stage: 'jvm',
          type: name,
          message: message,
          trace: trace,
          timestamp: timestamp,
          release: parts[1],
          originalBuild: parts.length == 5 ? parts[4] : null,
          id: parts[3].substring(0, 32),
        ),
      );
    } catch (_) {
    } finally {
      if (marker.existsSync()) marker.deleteSync();
    }
  }

  static void _schedule(int seconds) {
    if (!enabled ||
        _account == null ||
        _active == null ||
        _timer != null ||
        _sending)
      return;
    _timer = Timer(
      Duration(seconds: seconds, milliseconds: _jitter.nextInt(4500)),
      () {
        _timer = null;
        if (_key == null) {
          unawaited(_openKey());
        } else {
          unawaited(_flush());
        }
      },
    );
  }

  static Future<int> _send(List<int> bytes, String ticket) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..maxConnectionsPerHost = 1;
    _client = client;
    try {
      final req = await client.postUrl(_endpoint);
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.headers.set('X-Feedback-Ticket', ticket);
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close();
      if (res.statusCode != 200) return res.statusCode;
      final data = <int>[];
      await for (final chunk in res) {
        if (data.length + chunk.length > 4096) return 502;
        data.addAll(chunk);
      }
      final receipt = jsonDecode(utf8.decode(data));
      return receipt is Map && receipt['ok'] == true ? 200 : 502;
    } finally {
      if (identical(_client, client)) _client = null;
      client.close(force: true);
    }
  }

  static Future<void> _flush() async {
    if (!enabled ||
        _sending ||
        _active == null ||
        _account == null ||
        _key == null)
      return;
    final account = _account!;
    final generation = _generation;
    final owner = _active!;
    bool active() =>
        enabled &&
        generation == _generation &&
        owner == _subject() &&
        !_file('disabled').existsSync();
    _sending = true;
    int? delay;
    try {
      if (!active()) return;
      final events = <File>[];
      final bytes = <int>[...utf8.encode('{"events":[')];
      for (final file in _files()) {
        if (events.length >= (_single ? 1 : 6)) break;
        try {
          if (file.lengthSync() > 32000 ||
              file.lastModifiedSync().isBefore(
                DateTime.now().subtract(const Duration(days: 7)),
              )) {
            file.deleteSync();
            continue;
          }
          final box = SecretBox.fromConcatenation(
            file.readAsBytesSync(),
            nonceLength: 12,
            macLength: 16,
          );
          final payload = _cipher.decryptSync(
            box,
            secretKeyData: _key!,
            aad: utf8.encode(owner),
          );
          if (bytes.length + payload.length + 3 > 32768) break;
          if (events.isNotEmpty) bytes.add(44);
          bytes.addAll(payload);
          events.add(file);
        } on FileSystemException {
          continue;
        } catch (_) {
          file.deleteSync();
        }
      }
      if (events.isEmpty) return;
      bytes.addAll([93, 125]);
      final digest = sha256.convert(bytes).toString();
      final ticket = await account
          .issueCrashTicket(owner, digest)
          .timeout(const Duration(seconds: 25));
      if (!active()) return;
      if (ticket == null || !_ticket.hasMatch(ticket)) {
        delay = _retry();
        return;
      }
      final response = await _send(
        bytes,
        ticket,
      ).timeout(const Duration(seconds: 15));
      if (!active()) return;
      if (response == 200 ||
          response == 400 ||
          response == 413 ||
          response == 422) {
        _single = response != 200 && events.length > 1;
        if (!_single) {
          for (final file in events) {
            if (file.existsSync()) file.deleteSync();
          }
        }
        _failures = 0;
        delay = 16;
      } else {
        delay = response == 429 ? 900 : _retry();
      }
    } catch (_) {
      _client?.close(force: true);
      _client = null;
      delay = _retry();
    } finally {
      _sending = false;
      if (generation != _generation) {
        _schedule(8);
      } else if (delay != null) {
        _schedule(delay);
      }
    }
  }

  static int _retry() => 15 << min(6, ++_failures);
}

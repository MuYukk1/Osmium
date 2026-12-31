import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart';

import '../client_version.dart';
import 'crash_event.dart';

final class NativeCrashSession {
  static const channel = MethodChannel('com.osmium/diagnostics');
  static final _version = RegExp(r'^\d{1,4}(?:\.\d{1,5}){1,3}$');
  static final _hex = RegExp(r'^0x[0-9a-fA-F]{1,8}$');

  static Future<void> collect({
    required String owner,
    required File file,
    required bool Function() active,
    required void Function(Map<String, Object>) save,
  }) async {
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS) return;
    try {
      if (!active()) return;
      final now = CrashEvent.now;
      Map<String, dynamic>? previous;
      if (file.existsSync() && file.lengthSync() < 4096) {
        try {
          previous =
              jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        } catch (_) {}
      }
      final same = previous?['owner'] == owner;
      final start = same && previous?['since'] is int
          ? previous!['since'] as int
          : now;
      final lastStart = same && previous?['start'] is int
          ? previous!['start'] as int
          : now;
      final priorVersion = same && previous?['release'] is String
          ? previous!['release'] as String
          : '';
      final priorBuild = same && previous?['build'] is String
          ? previous!['build'] as String
          : '';
      final oldPid = same && previous?['pid'] is int
          ? previous!['pid'] as int
          : 0;
      final seen = same && previous?['seen'] is List
          ? (previous!['seen'] as List).whereType<String>().take(32).toList()
          : <String>[];
      final since = max(
        now - 604800,
        min(now, Platform.isAndroid ? lastStart : start),
      );
      void remember() {
        final temp = File(file.path + '.tmp');
        temp.writeAsStringSync(
          jsonEncode({
            'owner': owner,
            'since': since,
            'start': now,
            'pid': pid,
            'release': clientVersion,
            'build': CrashEvent.build,
            'seen': seen.take(32).toList(),
          }),
          flush: true,
        );
        temp.renameSync(file.path);
      }

      remember();
      if (!same || oldPid <= 0 || !_version.hasMatch(priorVersion) || !active())
        return;
      final result = await channel
          .invokeListMethod<dynamic>('nativeFailures', {
            'pid': oldPid,
            'since': since,
          })
          .timeout(const Duration(seconds: 8));
      if (result == null || !active()) return;
      for (final item in result.take(6)) {
        if (item is! Map || !active()) continue;
        final stamp = item['at'];
        final type = item['type'];
        final code = item['code'];
        if (stamp is! int ||
            stamp < since ||
            stamp > now + 60 ||
            type is! String ||
            code is! String ||
            !_hex.hasMatch(code))
          continue;
        final rawVersion = item['release'];
        final version =
            rawVersion is String &&
                _version.hasMatch(rawVersion) &&
                !priorVersion.startsWith(rawVersion + '.')
            ? rawVersion
            : priorVersion;
        final trace = item['trace'] is String ? item['trace'] as String : '';
        final id = sha256
            .convert(
              utf8.encode(
                jsonEncode([owner, stamp, type, code, trace, item['index']]),
              ),
            )
            .toString()
            .substring(0, 32);
        if (seen.contains(id)) continue;
        final data = CrashEvent.encode(
          stage: 'native',
          type: type,
          message: item['message'] is String ? item['message'] as String : '',
          trace: trace,
          timestamp: stamp,
          release: version,
          originalBuild: stamp >= lastStart && version == priorVersion
              ? priorBuild
              : null,
          id: id,
        );
        data['code'] = code;
        if (item['memory'] case final int memory) {
          data['memory'] = memory.clamp(0, 1048576);
        }
        save(data);
        seen.insert(0, id);
      }
      if (active()) remember();
    } catch (_) {}
  }
}

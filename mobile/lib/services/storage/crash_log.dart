import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:osmium_network/crash_reports.dart';
import 'package:path_provider/path_provider.dart';

class CrashLog {
  static const _maxFileBytes = 256 * 1024;

  static Future<void> initialize() async {
    late final File log;
    try {
      final directory = await getApplicationSupportDirectory();
      CrashReports.initialize(directory);
      log = File('${directory.path}/flutter-crash.log');
    } catch (_) {
      return;
    }

    final previousFlutterHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      CrashReports.capture(
        details.exception,
        details.stack,
        fatal: false,
        library: details.library,
      );
      _write(
        log,
        'FlutterError',
        details.exception,
        details.stack,
        context: details.context,
      );
      previousFlutterHandler?.call(details);
    };

    final dispatcher = PlatformDispatcher.instance;
    final previousPlatformHandler = dispatcher.onError;
    dispatcher.onError = (error, stack) {
      CrashReports.capture(error, stack, fatal: true);
      _write(log, 'PlatformDispatcher', error, stack);
      return previousPlatformHandler?.call(error, stack) ?? false;
    };
  }

  static void _write(
    File log,
    String source,
    Object error,
    StackTrace? stack, {
    DiagnosticsNode? context,
  }) {
    try {
      if (log.existsSync() && log.lengthSync() >= _maxFileBytes) {
        log.renameSync('${log.path}.previous');
      }
      final description = context?.toDescription();
      log.writeAsStringSync(
        '[${DateTime.now().toIso8601String()}] $source\n'
        '${description == null ? '' : '$description\n'}$error\n${stack ?? ''}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Preserve the original exception handling if the log cannot be written.
    }
  }
}

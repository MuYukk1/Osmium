import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mobile/services/storage/settings_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory install;
  SettingsRepository repository() =>
      SettingsRepository(noBackupDirectory: () async => install);
  final validId = matches(RegExp(r'^[A-Za-z0-9_-]{24}$'));

  setUp(() {
    install = Directory.systemTemp.createTempSync('osmium-instance-');
  });
  tearDown(() => install.deleteSync(recursive: true));

  test(
    'concurrent reads and a new process reuse the installation ID',
    () async {
      final current = repository();
      final values = await Future.wait([
        current.loadSignalingInstanceId(),
        current.loadSignalingInstanceId(),
      ]);
      expect(values.first, validId);
      expect(values.last, values.first);
      expect(await repository().loadSignalingInstanceId(), values.first);
      expect(install.listSync(), hasLength(1));
    },
  );

  test('restoring device preferences does not copy the signaling ID', () async {
    const preferences = {
      'osmium_device_id': '123456789',
      'osmium_device_name': 'Test Phone',
      'osmium_device_secret': 'test-device-secret',
      'osmium_settings_v1': '{}',
    };
    SharedPreferences.setMockInitialValues(preferences);
    final oldId = await repository().loadSignalingInstanceId();
    final restored = SettingsRepository(
      noBackupDirectory: () => install.createTemp('restored-'),
    );
    final restoredId = await restored.loadSignalingInstanceId();
    expect(oldId, validId);
    expect(restoredId, validId);
    expect(restoredId, isNot(oldId));
    final prefs = await SharedPreferences.getInstance();
    expect({
      for (final key in prefs.getKeys()) key: prefs.get(key),
    }, preferences);
  });

  test(
    'an interrupted write or truncated seed can recover on restart',
    () async {
      final original = await repository().loadSignalingInstanceId();
      final file = install.listSync().single as File;
      await File('${file.path}.tmp').writeAsBytes([0, 1]);
      expect(await repository().loadSignalingInstanceId(), original);
      await file.writeAsBytes([2, 3]);
      final recovered = await repository().loadSignalingInstanceId();
      expect(recovered, validId);
      expect(recovered, isNot(original));
      expect(await repository().loadSignalingInstanceId(), recovered);
      expect(install.listSync(), hasLength(1));
    },
  );

  test(
    'absent or inaccessible private storage allows process fallback',
    () async {
      final unsupported = SettingsRepository(
        noBackupDirectory: () async => null,
      );
      final inaccessible = SettingsRepository(
        noBackupDirectory: () async => throw const FileSystemException(),
      );
      expect(await unsupported.loadSignalingInstanceId(), isNull);
      expect(await inaccessible.loadSignalingInstanceId(), isNull);
      expect(install.listSync(), isEmpty);
    },
  );

  testWidgets('a stalled native lookup cannot block startup', (tester) async {
    final lookup = Completer<Directory?>();
    final repo = SettingsRepository(noBackupDirectory: () => lookup.future);
    final pending = repo.loadSignalingInstanceId();
    await tester.pump(const Duration(milliseconds: 501));
    expect(await pending, isNull);
    lookup.complete(null);
    await tester.pump();
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';

void main() {
  test('network warnings default on and persist independently of the OSD', () {
    final settings = OsmiumSettings.fromJson({});
    expect(settings.connectionWarnings, isTrue);

    final muted = settings.copyWith(connectionWarnings: false);
    final saved = muted.copyWith(showNetworkOsd: true).toJson();
    final restored = OsmiumSettings.fromJson(saved);
    expect(restored.connectionWarnings, isFalse);
    expect(restored.showNetworkOsd, isTrue);
  });
}

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';
import 'package:osmium_mac/core/strings.dart';
import 'package:osmium_mac/ui/session/remote_session_page.dart';

void main() {
  test('warnings default on and a saved opt-out survives restart', () {
    final settings = OsmiumSettings.fromJson({});
    expect(settings.connectionWarnings, isTrue);
    final saved = settings.copyWith(connectionWarnings: false).toJson();
    expect(OsmiumSettings.fromJson(saved).connectionWarnings, isFalse);
  });

  for (final lang in ['zh', 'en']) {
    testWidgets(
      'warning body passes taps through, only the button dismisses ($lang)',
      (tester) async {
        int taps = 0, dismissals = 0;
        Widget page(double width, bool visible) => MacosApp(
          locale: Locale(lang),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Center(
            child: SizedBox(
              width: width,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (_) => taps++,
                    ),
                  ),
                  NetworkQualityWarning(
                    visible: visible,
                    onDismiss: () => dismissals++,
                  ),
                ],
              ),
            ),
          ),
        );
        for (final width in [720.0, 240.0]) {
          await tester.pumpWidget(page(width, true));
          await tester.pumpAndSettle();
          final l = tester.element(find.byType(NetworkQualityWarning)).l10n;
          await tester.tap(find.text(l.weakNetworkNotice), warnIfMissed: false);
          expect(taps, 1);
          expect(dismissals, 0);
          await tester.tap(find.text(l.dismissForSession));
          await tester.pumpAndSettle();
          expect(dismissals, 1);
          expect(find.byType(MacosIconButton), findsNothing);
          expect(taps, 1);
          await tester.pumpWidget(page(width, false));
          await tester.pumpAndSettle();
          expect(find.text(l.weakNetworkNotice), findsNothing);
          taps = dismissals = 0;
        }
      },
    );
  }
}

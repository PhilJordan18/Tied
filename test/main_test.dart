import 'dart:ui' show Locale, Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/retry.dart';
import 'package:tied/main.dart' as entry;

import 'app/support.dart';
import 'support/fonts.dart';

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('main() starts the Tied shell on the home page', (tester) async {
    SharedPreferences.setMockInitialValues({});
    setWindow(tester, const Size(390, 844));

    await tester.runAsync(entry.main);
    await tester.pumpAndSettle();

    expect(find.byType(TiedApp), findsOneWidget);
    expect(find.byType(AdaptiveShell), findsOneWidget);
    expect(location(tester), '/');
    expect(bar, findsOneWidget);
    // #76: Riverpod must not retry behind the screen's back.
    final scope = tester.widget<ProviderScope>(find.byType(ProviderScope));
    expect(scope.retry, same(noProviderRetry));
  });

  testWidgets('main() opens in the saved language from the first frame', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'tied.interface_language': 'fr'});
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    setWindow(tester, const Size(390, 844));

    await tester.runAsync(entry.main);
    // One frame only: no frame in the device language can come before it.
    await tester.pump();

    expect(find.text('ACCUEIL'), findsWidgets);
    expect(find.text('HOME'), findsNothing);
  });
}

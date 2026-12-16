import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/app/tied_app.dart';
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
  });
}

@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/theme/appearance_mode.dart';

import '../support/fonts.dart';
import 'support.dart';

/// The shell at the two layouts, to set next to
/// `docs/design/screens/components-12.png`.
///
/// Images are compared on macOS. Regenerate them there with
/// `flutter test --tags golden --update-goldens`.
void main() {
  setUpAll(loadTiedFonts);

  testWidgets('bottom bar at 390, French, Noir et blanc', (tester) async {
    await pumpApp(tester, language: AppLanguage.fr, location: '/rooms');
    await expectLater(
      find.byType(TiedApp),
      matchesGoldenFile('goldens/shell_bar_390_fr.png'),
    );
  });

  testWidgets('rail at 1280, English, Cacao, on the profile', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.en,
      location: '/me',
      size: const Size(1280, 800),
      stored: AppearanceMode.cacao,
    );
    await expectLater(
      find.byType(TiedApp),
      matchesGoldenFile('goldens/shell_rail_1280_en.png'),
    );
  });

  testWidgets('bottom bar at 320 with text at 200 %, French', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      size: const Size(320, 640),
      textScale: 2,
    );
    await expectLater(
      find.byType(TiedApp),
      matchesGoldenFile('goldens/shell_bar_320_x2_fr.png'),
    );
  });
}

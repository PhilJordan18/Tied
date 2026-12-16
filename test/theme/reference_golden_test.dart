@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/preview/reference_screen.dart';

import '../support/fonts.dart';
import 'reference_screen_test.dart' show pumpReference;

/// The same screen in the seven modes, to set next to
/// `docs/design/screens/modes-1.png` … `modes-7.png`.
///
/// Images are compared on macOS. Regenerate them there with
/// `flutter test --tags golden --update-goldens`.
void main() {
  setUpAll(loadTiedFonts);

  for (final mode in AppearanceMode.values) {
    testWidgets('reference screen in ${mode.id}', (tester) async {
      await pumpReference(tester, mode);
      await expectLater(
        find.byType(ReferenceScreen),
        matchesGoldenFile('goldens/reference_${mode.index + 1}_${mode.id}.png'),
      );
    });
  }
}

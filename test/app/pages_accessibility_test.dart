import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../support/fonts.dart';
import '../support/readable.dart';
import '../support/touch.dart';
import 'support.dart';

/// The rules of `docs/accessibility.md` on every page as it opens with sample
/// data. What a page shows later, such as a dialog or an error, is in the
/// test of its screen. A new page adds its address here.
void main() {
  setUpAll(loadTiedFonts);

  final room = AppPaths.room(Fx.lesCorbeaux);
  final pages = {
    AppPaths.signIn: null,
    AppPaths.signInPrivacy: null,
    '${AppPaths.invite}#abc': null,
    for (final path in [
      AppPaths.home,
      AppPaths.rooms,
      AppPaths.newRoom,
      room,
      AppPaths.members(Fx.lesCorbeaux),
      AppPaths.session(Fx.lesCorbeaux),
      AppPaths.history(Fx.lesCorbeaux),
      // Its gap is not there: the page says so (#24).
      AppPaths.catchUp(Fx.lesCorbeaux, 'c1'),
      AppPaths.discover,
      AppPaths.title(Fx.haikyu),
      AppPaths.title(Fx.haikyuFilm),
      AppPaths.watched(Fx.haikyu),
      AppPaths.watched(Fx.haikyuFilm),
      AppPaths.viewings(Fx.haikyu),
      AppPaths.myList,
      AppPaths.notifications,
      AppPaths.profile,
      AppPaths.rename,
      AppPaths.appearance,
      AppPaths.language,
      AppPaths.profilePrivacy,
      '/nowhere',
    ])
      path: Fx.phil,
  };

  for (final MapEntry(key: path, value: person) in pages.entries) {
    for (final language in AppLanguage.values) {
      testWidgets('$path, ${language.name}: named, 48 to touch, readable', (
        tester,
      ) async {
        for (final (width, scale) in [
          (390.0, 1.0),
          (320.0, 2.0),
          (1280.0, 1.0),
          (1280.0, 2.0),
        ]) {
          await tester.pumpWidget(const SizedBox());
          await pumpApp(
            tester,
            language: language,
            location: path,
            // Tall, so that nothing is off screen.
            size: Size(width, 3000),
            textScale: scale,
            session: MemorySessionGate(person),
            destinations: null,
            overrides: [playlistShownProvider.overrideWithValue(true)],
          );
          expect(tester.takeException(), isNull);
          expect(location(tester), path);
          expect(touchAreas(tester), isNotEmpty);
          expect(touchProblems(tester), isEmpty, reason: '$width × $scale');
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          expect(
            await readingProblems(tester),
            isEmpty,
            reason: '$width × $scale',
          );
          if (width < 1280) continue;
          // A short window on a computer: it scrolls, nothing overflows.
          tester.view.physicalSize = Size(width, 600);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '600 high × $scale');
        }
      });
    }
  }
}

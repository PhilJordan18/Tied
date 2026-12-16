import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tied/features/appearance/appearance_labels.dart';
import 'package:tied/features/appearance/appearance_screen.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/appearance_mode_provider.dart';
import 'package:tied/theme/appearance_store.dart';
import 'package:tied/theme/preview/reference_screen.dart';
import 'package:tied/theme/preview/theme_preview_app.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';

/// Starts the preview the way `lib/main_theme_preview.dart` does: the device
/// store is opened first, then the app is given its first frame.
Future<void> _launch(WidgetTester tester) async {
  final store = await openAppearanceStore();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(), // A new process: nothing is kept in memory.
      overrides: [appearanceStoreProvider.overrideWithValue(store)],
      child: const ThemePreviewApp(language: AppearanceLanguage.fr),
    ),
  );
}

Future<void> _quit(WidgetTester tester) => tester.pumpWidget(const SizedBox());

AppearanceMode _modeOnScreen(WidgetTester tester) {
  final context = tester.element(find.byType(Scaffold).first);
  final theme = Theme.of(context);
  final mode = theme.extension<TiedTheme>()!.mode;
  // What is drawn, not only what the state says.
  expect(
    tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor ??
        theme.scaffoldBackgroundColor,
    TiedPalette.of(mode).background,
  );
  return mode;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'relaunch with Cacao selected: the first frame is already Cacao',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // First launch: Noir et blanc.
      await _launch(tester);
      expect(_modeOnScreen(tester), AppearanceMode.noirEtBlanc);

      // Choose Cacao; the reference screen follows.
      await tester.tap(find.text('Cacao'));
      await tester.pump();
      expect(_modeOnScreen(tester), AppearanceMode.cacao);
      await tester.tap(find.text('Écran de référence'));
      await tester.pumpAndSettle();
      expect(find.byType(ReferenceScreen), findsOneWidget);
      expect(
        Theme.of(tester.element(find.byType(ReferenceScreen)))
            .extension<TiedTheme>()!
            .mode,
        AppearanceMode.cacao,
      );

      // Quit, then launch again. `_launch` pumps exactly one frame: no frame
      // in Noir et blanc can come before it.
      await _quit(tester);
      await _launch(tester);
      expect(_modeOnScreen(tester), AppearanceMode.cacao);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('appearance-row-cacao')),
          matching: find.text('Actif'),
        ),
        findsOneWidget,
      );

      // Back to Noir et blanc, and it survives a relaunch too.
      await tester.tap(find.text('Noir et blanc'));
      await tester.pump();
      await _quit(tester);
      await _launch(tester);
      expect(_modeOnScreen(tester), AppearanceMode.noirEtBlanc);
    },
  );

  testWidgets(
    'a launch with an unreadable stored value starts in Noir et blanc',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        DeviceAppearanceStore.key: 'sepia',
      });
      await _launch(tester);
      expect(_modeOnScreen(tester), AppearanceMode.noirEtBlanc);
      expect(find.byType(AppearanceScreen), findsOneWidget);
    },
  );

  testWidgets('the preview switches between French and English', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _launch(tester);
    expect(find.text('APPARENCE'), findsOneWidget);
    await tester.tap(find.text('English'));
    await tester.pump();
    expect(find.text('APPEARANCE'), findsOneWidget);
    expect(find.text('Black and white'), findsOneWidget);
  });
}

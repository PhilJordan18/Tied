import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_provider.dart';
import 'package:tied/features/language/interface_language_store.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/features/appearance/appearance_screen.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/appearance_mode_provider.dart';
import 'package:tied/theme/appearance_store.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';

/// Starts the app the way `lib/main.dart` does: the device store is opened
/// first, then the app is given its first frame, here on the appearance page.
Future<void> _launch(WidgetTester tester) async {
  final store = await openAppearanceStore();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(), // A new process: nothing is kept in memory.
      overrides: [
        appearanceStoreProvider.overrideWithValue(store),
        interfaceLanguageStoreProvider.overrideWithValue(
          MemoryInterfaceLanguageStore(AppLanguage.fr),
        ),
      ],
      child: const TiedApp(initialLocation: '/me/appearance'),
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

      // Choose Cacao.
      await tester.tap(find.text('Cacao'));
      await tester.pump();
      expect(_modeOnScreen(tester), AppearanceMode.cacao);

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
}

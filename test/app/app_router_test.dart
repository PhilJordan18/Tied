import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/app/app_router.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/app/screens/not_found_screen.dart';
import 'package:tied/app/shell_strings.dart';
import 'package:tied/features/appearance/appearance_screen.dart';

import '../support/fonts.dart';
import '../support/l10n.dart';
import 'support.dart';

void main() {
  setUpAll(loadTiedFonts);

  test('the four destinations are in the validated order, at their paths', () {
    expect(AppDestination.values.map((d) => d.path), [
      '/',
      '/rooms',
      '/discover',
      '/my-list',
    ]);
    expect(AppPaths.profile, '/me');
    expect(AppPaths.appearance, '/me/appearance');
    expect(AppPaths.language, '/me/language');
    expect(profileBranchIndex, AppDestination.values.length);
  });

  test('every page has a name for the browser tab, in both languages', () {
    final fr = l10nOf(AppLanguage.fr);
    final en = l10nOf(AppLanguage.en);
    expect(pageName(fr, '/'), 'Accueil');
    expect(pageName(fr, '/rooms'), 'Salons');
    expect(pageName(fr, '/discover'), 'Découvrir');
    // The chosen search result is a Discover page, not an unknown one.
    expect(pageName(fr, '/discover/result'), 'Découvrir');
    expect(pageName(fr, '/my-list'), 'Ma liste');
    expect(pageName(fr, '/me'), 'Profil');
    expect(pageName(fr, '/me/appearance'), 'Apparence');
    expect(pageName(fr, '/me/language'), 'Langue');
    expect(pageName(en, '/me/language'), 'Language');
    expect(pageName(en, '/'), 'Home');
    expect(pageName(en, '/my-list'), 'My list');
    expect(pageName(en, '/nowhere'), 'Page not found');
    expect(fr.pageTitle('Salons'), 'Salons · Tied');
  });

  for (final (path, fr, en) in [
    ('/', 'Accueil', 'Home'),
    ('/rooms', 'Salons', 'Rooms'),
    // The Discover tab opens on title search (#33).
    ('/discover', 'Chercher un titre', 'Search for a title'),
    ('/my-list', 'Ma liste', 'My list'),
    ('/me', 'Phil', 'Phil'), // The display name of the sample viewer (#15).
  ]) {
    testWidgets('$path opens its page directly, as a reload would', (
      tester,
    ) async {
      await pumpApp(tester, language: AppLanguage.fr, location: path);
      expect(location(tester), path);
      expect(heading(tester), fr);

      await pumpApp(tester, language: AppLanguage.en, location: path);
      expect(heading(tester), en);
    });
  }

  testWidgets('the way back from Apparence is spoken in correct French', (
    tester,
  ) async {
    await pumpApp(tester, language: AppLanguage.fr, location: '/me/appearance');
    expect(find.bySemanticsLabel('Retour au profil'), findsOneWidget);
  });

  testWidgets('/me/appearance opens the appearance selector of #5', (
    tester,
  ) async {
    await pumpApp(
      tester,
      language: AppLanguage.en,
      location: '/me/appearance',
      size: const Size(390, 1600),
    );
    expect(location(tester), '/me/appearance');
    expect(find.byType(AppearanceScreen), findsOneWidget);
    expect(find.text('‹ Profile'), findsOneWidget);

    await tester.tap(find.text('‹ Profile'));
    await tester.pumpAndSettle();
    expect(location(tester), '/me');
  });

  testWidgets('an unknown address shows a clear page with a way home', (
    tester,
  ) async {
    await pumpApp(tester, language: AppLanguage.fr, location: '/nowhere');
    expect(find.byType(NotFoundScreen), findsOneWidget);
    expect(heading(tester), 'Page introuvable');

    await tester.tap(find.text('Aller à l’accueil'));
    await tester.pumpAndSettle();
    expect(location(tester), '/');
    expect(heading(tester), 'Accueil');
  });
}

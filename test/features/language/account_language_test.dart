import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/features/language/app_language.dart';

import '../../app/support.dart';

/// When the account is told the language of the interface (#129). What is then
/// sent is in supabase_auth_client_test.dart.
void main() {
  Finder row(String id) => find.byKey(ValueKey('language-row-$id'));

  testWidgets('at the opening, then at each change', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('es', 'MX')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final client = FixtureAuthClient(signedInAs: Fx.phil);
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      auth: client,
      location: '/me/language',
    );
    expect(client.keptLanguages, ['fr']);

    await tester.tap(row('en'));
    await tester.pumpAndSettle();
    expect(client.keptLanguages, ['fr', 'en']);

    await tester.tap(row('fr'));
    await tester.pumpAndSettle();
    await tester.tap(row('device'));
    await tester.pumpAndSettle();
    expect(client.keptLanguages, [
      'fr',
      'en',
      'fr',
      'en',
    ], reason: 'following the device keeps the language shown');
    expect(location(tester), '/me/language');
  });

  testWidgets('signed out: nothing; then once someone signs in', (
    tester,
  ) async {
    final client = FixtureAuthClient();
    await pumpApp(tester, language: AppLanguage.en, auth: client);
    expect(client.keptLanguages, isEmpty);
    await signInOnScreen(tester, email: 'noah@example.com');
    expect(client.keptLanguages, ['en']);
  });
}

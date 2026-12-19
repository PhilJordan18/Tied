import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_provider.dart';
import 'package:tied/features/language/interface_language_store.dart';
import 'package:tied/session/auth_session_gate.dart';
import 'package:tied/session/session_boundary.dart';
import 'package:tied/theme/appearance_mode_provider.dart';
import 'package:tied/theme/appearance_store.dart';

import '../app/support.dart';
import '../support/fonts.dart';

const _room = '/rooms/${Fx.nousDeux}';
const _phil = 'phil@example.com';
const _noah = 'noah@example.com';

/// The root of `main()`: the session above, then the boundary, then the
/// `ProviderScope` and the app.
Future<FixtureAuthClient> _pump(
  WidgetTester tester, {
  String location = '/',
  String? signedInAs,
}) async {
  setWindow(tester, const Size(390, 844));
  final client = FixtureAuthClient(
    signedInAs: signedInAs,
    // Phil is a member of « Nous deux »; Noah is not.
    memberIdOf: (email) => email == _phil ? Fx.phil : Fx.noah,
  );
  final session = AuthSessionGate(client);
  addTearDown(session.dispose);
  await tester.pumpWidget(
    SessionBoundary(
      session: session,
      child: ProviderScope(
        overrides: [
          appearanceStoreProvider.overrideWithValue(MemoryAppearanceStore()),
          interfaceLanguageStoreProvider.overrideWithValue(
            MemoryInterfaceLanguageStore(AppLanguage.en),
          ),
          authClientProvider.overrideWithValue(client),
          sessionGateProvider.overrideWithValue(session),
        ],
        child: TiedApp(initialLocation: location),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return client;
}

State _app(WidgetTester tester) => tester.state(find.byType(TiedApp));

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(TiedApp)));

final _signInPage = find.byKey(const ValueKey('auth-email'));

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('nobody → A keeps the router: a protected path opened signed '
      'out is reached after sign-in', (tester) async {
    await _pump(tester, location: _room);
    expect(_signInPage, findsOneWidget);
    expect(location(tester), '/sign-in?from=%2Frooms%2F${Fx.nousDeux}');
    final app = _app(tester);
    final container = _container(tester);

    await signInOnScreen(tester, email: _phil);
    expect(location(tester), _room);
    expect(heading(tester), 'Nous deux');
    expect(_app(tester), same(app), reason: 'the router was not rebuilt');
    expect(_container(tester), same(container));
  });

  testWidgets('A → nobody (expired or revoked session): sign-in, and nothing '
      'of the previous member remains', (tester) async {
    final client = await _pump(tester, location: _room, signedInAs: Fx.phil);
    expect(heading(tester), 'Nous deux');
    // Leave the room open in its tab and look at another one.
    await tester.tap(nav('discover'));
    await tester.pumpAndSettle();
    final app = _app(tester);
    final container = _container(tester);

    client.expire();
    await tester.pumpAndSettle();

    expect(_signInPage, findsOneWidget);
    expect(find.textContaining('Nous deux'), findsNothing);
    expect(find.textContaining('NOUS DEUX'), findsNothing);
    expect(_app(tester), isNot(same(app)), reason: 'pages and stacks are new');
    expect(
      _container(tester),
      isNot(same(container)),
      reason: 'every provider is new',
    );

    // Someone else signs in on the same device.
    // Someone else signs in on the same device. The rebuilt app starts
    // again from the address it was launched with, and that page gives
    // Noah, who is not a member, the same answer as for a missing room.
    await signInOnScreen(tester, email: _noah);
    expect(location(tester), _room);
    expect(heading(tester), 'You can’t open this room');
    expect(find.textContaining('Nous deux'), findsNothing);
    expect(find.textContaining('NOUS DEUX'), findsNothing);
  });

  testWidgets('sign-out from the profile: sign-in page, everything rebuilt', (
    tester,
  ) async {
    final client = await _pump(tester, location: _room, signedInAs: Fx.phil);
    final app = _app(tester);
    await tester.tap(find.bySemanticsLabel('Profile and settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('auth-sign-out')));
    await tester.pumpAndSettle();

    expect(client.currentMemberId, isNull);
    expect(_signInPage, findsOneWidget);
    expect(_app(tester), isNot(same(app)));
    expect(find.textContaining('Nous deux'), findsNothing);
  });

  testWidgets('A → B without a sign-out in between discards everything too', (
    tester,
  ) async {
    final client = await _pump(tester, location: _room, signedInAs: Fx.phil);
    final app = _app(tester);
    final container = _container(tester);

    await client.verifyCode(_noah, FixtureAuthClient.acceptedCode);
    await tester.pumpAndSettle();

    expect(_app(tester), isNot(same(app)));
    expect(_container(tester), isNot(same(container)));
    expect(find.textContaining('Nous deux'), findsNothing);
    expect(find.textContaining('NOUS DEUX'), findsNothing);
  });

  testWidgets('with a session at start-up the app opens on the page asked '
      'for, with no sign-in page in between', (tester) async {
    setWindow(tester, const Size(390, 844));
    final client = FixtureAuthClient(signedInAs: Fx.phil);
    final session = AuthSessionGate(client);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionBoundary(
        session: session,
        child: ProviderScope(
          overrides: [
            authClientProvider.overrideWithValue(client),
            sessionGateProvider.overrideWithValue(session),
          ],
          child: const TiedApp(initialLocation: _room),
        ),
      ),
    );
    // The very first frame, before anything settles.
    expect(_signInPage, findsNothing);
    await tester.pumpAndSettle();
    expect(location(tester), _room);
  });

  for (final address in [
    '/#access_token=forged&refresh_token=forged&expires_in=3600&token_type=bearer',
    '/rooms/${Fx.nousDeux}?access_token=forged&refresh_token=forged',
    'tied:///rooms/${Fx.nousDeux}?access_token=forged&refresh_token=forged',
    '/sign-in?code=forged',
  ]) {
    testWidgets('a token in the address signs nobody in: $address', (
      tester,
    ) async {
      final client = await _pump(tester, location: address);
      expect(client.currentMemberId, isNull);
      expect(_signInPage, findsOneWidget);
      expect(find.textContaining('Nous deux'), findsNothing);
    });
  }
}

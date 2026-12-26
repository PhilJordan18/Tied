import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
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
  PendingSessionStore? pending,
  Future<void>? wait,
}) async {
  setWindow(tester, const Size(390, 844));
  final client = FixtureAuthClient(
    signedInAs: signedInAs,
    // Phil is a member of « Nous deux »; Noah is not.
    memberIdOf: (email) => email == _phil ? Fx.phil : Fx.noah,
  );
  client.wait = wait;
  final session = AuthSessionGate(client);
  addTearDown(session.dispose);
  await tester.pumpWidget(
    SessionBoundary(
      session: session,
      builder: ({required restarted}) => ProviderScope(
        overrides: [
          appearanceStoreProvider.overrideWithValue(MemoryAppearanceStore()),
          interfaceLanguageStoreProvider.overrideWithValue(
            MemoryInterfaceLanguageStore(AppLanguage.en),
          ),
          authClientProvider.overrideWithValue(client),
          sessionGateProvider.overrideWithValue(session),
          if (pending != null)
            pendingSessionStoreProvider.overrideWithValue(pending),
        ],
        child: TiedApp(initialLocation: location, restarted: restarted),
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

  testWidgets('the episode asked for is still there after sign-in (#49)', (
    tester,
  ) async {
    const asked = '/titles/x/watched?season=2&episode=3';
    await _pump(tester, location: asked);
    expect(_signInPage, findsOneWidget);
    await signInOnScreen(tester, email: _phil);
    expect(location(tester), asked);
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
    // Someone else signs in on the same device: they start from the home,
    // not from the address the previous member came by.
    expect(location(tester), '/sign-in?from=%2F');
    await signInOnScreen(tester, email: _noah);
    expect(location(tester), '/rooms');
    expect(find.textContaining('Nous deux'), findsNothing);
    expect(find.textContaining('NOUS DEUX'), findsNothing);
  });

  testWidgets('the account updated while someone types: same page, same '
      'words, same focus (#129)', (tester) async {
    final answer = Completer<void>();
    final client = await _pump(
      tester,
      location: '/me/name',
      signedInAs: Fx.phil,
      wait: answer.future,
    );
    expect(client.keptLanguages, ['en']);
    final app = _app(tester);
    final field = find.byKey(const ValueKey('name-field'));
    await tester.enterText(field, 'Philou');
    await tester.pump();

    final told = <String?>[];
    client.memberChanges.listen(told.add);
    answer.complete();
    await tester.pumpAndSettle();
    expect(told, [Fx.phil], reason: 'the update was announced');
    expect(_app(tester), same(app));
    expect(location(tester), '/me/name');
    final text = tester.widget<TextField>(field);
    expect(text.controller!.text, 'Philou');
    expect(text.focusNode!.hasFocus, isTrue);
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

  testWidgets('an evening waiting to be sent: the sign-out asks first, and '
      'keeps it unless the person goes on (#50)', (tester) async {
    final store = MemoryPendingSessionStore();
    await store.write(
      Fx.phil,
      PendingSession(
        roomId: Fx.nousDeux,
        roomName: 'Nous deux',
        workId: 'w1',
        cycleId: null,
        resumeOrdinal: 1,
        episodeIds: const {'e1'},
        episodeNumbers: const [1],
        film: false,
        attendeeMembershipIds: const {'m1'},
        key: 'k1',
        createdAt: DateTime.utc(2026, 12, 25),
      ),
    );
    final client = await _pump(
      tester,
      location: _room,
      signedInAs: Fx.phil,
      pending: store,
    );
    await tester.tap(find.bySemanticsLabel('Profile and settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('auth-sign-out')));
    await tester.pumpAndSettle();
    expect(find.text('SIGN OUT?'), findsOneWidget);
    expect(
      find.text('1 session not saved yet. Tied won’t be able to send it.'),
      findsOneWidget,
    );
    expect(
      Focus.of(tester.element(find.text('Keep my session'))).hasFocus,
      isTrue,
    );

    await tester.tap(find.text('Keep my session'));
    await tester.pumpAndSettle();
    expect(client.currentMemberId, Fx.phil);
    expect(store.read(Fx.phil), hasLength(1));

    await tester.tap(find.byKey(const ValueKey('auth-sign-out')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sheet-confirm')));
    await tester.pumpAndSettle();
    expect(client.currentMemberId, isNull);
    expect(_signInPage, findsOneWidget);
    expect(store.read(Fx.phil), isEmpty);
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

  for (final launch in [_room, '/invite#k1']) {
    testWidgets('after a member ends, the address the app was launched with '
        'is forgotten: $launch', (tester) async {
      // The address the platform launched the app with, as from a link.
      tester.platformDispatcher.defaultRouteNameTestValue = launch;
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final client = await _pump(tester, signedInAs: Fx.phil);
      expect(location(tester), launch);

      client.expire();
      await tester.pumpAndSettle();
      expect(location(tester), '/sign-in?from=%2F');
    });
  }

  testWidgets('with a session at start-up the app opens on the page asked '
      'for, with no sign-in page in between', (tester) async {
    setWindow(tester, const Size(390, 844));
    final client = FixtureAuthClient(signedInAs: Fx.phil);
    final session = AuthSessionGate(client);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionBoundary(
        session: session,
        builder: ({required restarted}) => ProviderScope(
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
    // On the sample client: this is about the router. That the SDK takes
    // no session from an address is proved in supabase_start_test.dart.
    testWidgets('the router gives a token in the address no meaning: '
        '$address', (tester) async {
      final client = await _pump(tester, location: address);
      expect(client.currentMemberId, isNull);
      expect(_signInPage, findsOneWidget);
      expect(find.textContaining('Nous deux'), findsNothing);
    });
  }
}

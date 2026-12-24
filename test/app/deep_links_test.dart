import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/screens/link_pages.dart';
import 'package:tied/app/screens/not_found_screen.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_screen.dart';
import 'package:tied/session/session_gate.dart';

import '../support/fonts.dart';
import 'support.dart';

const _room = '/rooms/${Fx.nousDeux}';
const _roomFrom = '/sign-in?from=%2Frooms%2F${Fx.nousDeux}';

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('signed out, a room link leads to sign-in, then to the room', (
    tester,
  ) async {
    // The real sign-in page of #14, on the in-memory client.
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: _room,
      auth: FixtureAuthClient(memberIdOf: (_) => Fx.phil),
    );
    expect(location(tester), _roomFrom);
    expect(find.text('CONNEXION'), findsOneWidget);
    expect(find.text('Nous deux'.toUpperCase()), findsNothing);

    await signInOnScreen(tester);
    expect(location(tester), _room);
    expect(heading(tester), 'Nous deux');
    expect(isSelected(tester, 'rooms'), isTrue);
  });

  testWidgets('the status bar icons are dark on the sign-in page only', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 59);
    addTearDown(tester.view.resetPadding);
    await pumpApp(
      tester,
      size: const Size(390, 844),
      language: AppLanguage.fr,
      auth: FixtureAuthClient(memberIdOf: (_) => Fx.phil),
    );
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.dark);
    await signInOnScreen(tester);
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.light);
  });

  testWidgets('signed in, the link opens at once; signing out on it leads to '
      'sign-in and keeps the way back', (tester) async {
    final session = MemorySessionGate(Fx.phil);
    await pumpApp(
      tester,
      language: AppLanguage.en,
      location: _room,
      session: session,
    );
    expect(location(tester), _room);
    expect(heading(tester), 'Nous deux');
    expect(find.text('Invite someone'), findsOneWidget);

    session.signOut();
    await tester.pumpAndSettle();
    expect(location(tester), _roomFrom);
    expect(find.text('SIGN IN'), findsOneWidget);

    session.signIn(Fx.phil);
    await tester.pumpAndSettle();
    expect(location(tester), _room);
  });

  testWidgets('an invitation is public, and its token is never drawn whole', (
    tester,
  ) async {
    const token = 'Zx9-secret_token-42';
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/invite#$token',
      session: MemorySessionGate(),
    );
    expect(location(tester), '/invite#$token');
    expect(heading(tester), 'Une place t’attend');
    expect(find.textContaining('Zx9-'), findsNothing, reason: 'never drawn');
    await tester.tap(find.text('Se connecter'));
    await tester.pumpAndSettle();
    expect(location(tester), '/sign-in?from=%2Finvite#$token');
    expect(find.textContaining('Zx9-'), findsNothing);
  });

  testWidgets('a second invitation replaces the first, and home drops the '
      'token', (tester) async {
    await pumpApp(tester, language: AppLanguage.fr, location: '/invite#first');
    expect(heading(tester), 'Ce lien ne marche pas');
    GoRouter.of(tester.element(find.byType(InvitationPage)))
        .go('/invite#${FixtureStore.linasToken}');
    await tester.pumpAndSettle();
    expect(location(tester), '/invite#fx-lina');
    expect(
      heading(tester),
      'Lina t’invite dans «\u00a0Ciné du dimanche\u00a0»',
    );
    await tester.tap(find.text('Ce n’est pas pour moi'));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
  });

  testWidgets('the way back also works for an invitation', (tester) async {
    final session = MemorySessionGate();
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/sign-in?from=%2Finvite#k1',
      session: session,
    );
    session.signIn(Fx.noah);
    await tester.pumpAndSettle();
    expect(location(tester), '/invite#k1');
  });

  testWidgets('a hostile way back leads home', (tester) async {
    final session = MemorySessionGate();
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/sign-in?from=https%3A%2F%2Fevil.example%2Frooms',
      session: session,
    );
    session.signIn(Fx.phil);
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
    expect(heading(tester), 'Salons');
  });

  testWidgets('a room of other people and a room that does not exist give '
      'the same clear page', (tester) async {
    Future<List<String>> textsAt(String path) async {
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: path,
        // Noah is not a member of « Nous deux ».
        session: MemorySessionGate(Fx.noah),
      );
      expect(location(tester), path);
      final texts = [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(RoomScreen),
            matching: find.byType(Text),
          ),
        ))
          text.data!,
      ];
      await tester.pumpWidget(const SizedBox());
      return texts;
    }

    final foreign = await textsAt(_room);
    final missing = await textsAt('/rooms/no-such-room');
    expect(foreign, [
      'TU NE PEUX PAS OUVRIR CE SALON',
      'Il n’existe pas, ou tu n’en fais pas partie.',
      'Aller aux salons',
    ]);
    expect(missing, foreign);
  });

  testWidgets('the clear page leads back to Rooms', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.en,
      location: '/rooms/no-such-room',
      session: MemorySessionGate(Fx.phil),
    );
    expect(heading(tester), 'You can’t open this room');
    await tester.tap(find.text('Go to Rooms'));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
  });

  testWidgets('a title link opens in the Discover tab, with a way back', (
    tester,
  ) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/titles/${Fx.eightySix}',
    );
    expect(heading(tester), '86 EIGHTY-SIX');
    expect(isSelected(tester, 'discover'), isTrue);
    expect(find.textContaining(Fx.eightySix), findsNothing);
    await tester.tap(find.bySemanticsLabel('Retour à la recherche'));
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
  });

  testWidgets('an unknown address or a malformed identifier shows the '
      'not-found page, signed in or not', (tester) async {
    for (final session in [MemorySessionGate(Fx.phil), MemorySessionGate()]) {
      for (final path in ['/nowhere', '/rooms/a.b']) {
        await pumpApp(
          tester,
          language: AppLanguage.fr,
          location: path,
          session: session,
        );
        expect(find.byType(NotFoundScreen), findsOneWidget, reason: path);
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('a link from the platform opens its page', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: 'tied://rooms/${Fx.nousDeux}',
    );
    expect(location(tester), _room);
    expect(heading(tester), 'Nous deux');
  });

  group('with TIED_DATA_SOURCE=supabase, before #72', () {
    testWidgets('the app starts, nobody is signed in, and the sign-in page '
        'is the real one', (tester) async {
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: _room,
        dataSource: DataSource.supabase,
        auth: FixtureAuthClient(),
      );
      expect(tester.takeException(), isNull);
      expect(location(tester), _roomFrom);
      expect(find.byKey(const ValueKey('auth-email')), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
    });

    testWidgets('a room that cannot be read shows a translated error, never '
        'the text of the error', (tester) async {
      await pumpApp(
        tester,
        language: AppLanguage.en,
        location: _room,
        dataSource: DataSource.supabase,
        session: MemorySessionGate('someone'),
      );
      expect(heading(tester), 'This page could not be loaded');
      expect(find.text('Try again'), findsOneWidget);
      expect(find.textContaining('Error'), findsNothing);
      expect(find.textContaining('TIED_DATA_SOURCE'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(heading(tester), 'This page could not be loaded');
    });
  });

  testWidgets('by default the sample viewer is signed in', (tester) async {
    await pumpApp(tester, language: AppLanguage.fr, location: _room);
    expect(location(tester), _room);
    expect(heading(tester), 'Nous deux');
  });

  for (final language in AppLanguage.values) {
    testWidgets('no overflow at 320 wide with text twice as large '
        '(${language.name})', (tester) async {
      for (final path in [_room, '/rooms/none', '/invite#k1', '/titles/t1']) {
        await pumpApp(
          tester,
          language: language,
          location: path,
          size: const Size(320, 640),
          textScale: 2,
        );
        expect(tester.takeException(), isNull, reason: path);
        await tester.pumpWidget(const SizedBox());
      }
      await pumpApp(
        tester,
        language: language,
        location: _room,
        size: const Size(320, 640),
        textScale: 2,
        session: MemorySessionGate(),
      );
      expect(tester.takeException(), isNull);
    });
  }
}

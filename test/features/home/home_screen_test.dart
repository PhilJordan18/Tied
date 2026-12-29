import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/components/member_avatars.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/components/waiting_card.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/join_requests_repository.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/home/home_screen.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/rooms_list_screen.dart';
import 'package:tied/theme/appearance_mode.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/readable.dart';
import '../../support/touch.dart';
import 'home_support.dart';

const _offline = DataFailure(FailureKind.offline);
Finder _key(String name) => find.byKey(ValueKey(name));
final _main = _key('home-main');

void main() {
  setUpAll(loadTiedFonts);

  late FakeHome server;
  setUp(() {
    server = FakeHome()
      ..names = {
        'frieren': named('Frieren'),
        'haikyu': named('Haikyu'),
        'film': named('Your Name', film: true),
        for (var i = 0; i < 60; i++) 'w$i': named('Show $i'),
      };
  });

  Future<void> open(
    WidgetTester tester, {
    AppLanguage language = AppLanguage.fr,
    Size size = const Size(390, 844),
    double textScale = 1,
    bool playlist = true,
    bool settle = true,
    String location = '/',
    AppearanceMode? stored,
  }) => pumpApp(
    tester,
    language: language,
    location: location,
    size: size,
    textScale: textScale,
    settle: settle,
    stored: stored,
    destinations: null,
    overrides: [
      playlistShownProvider.overrideWithValue(playlist),
      resumesRepositoryProvider.overrideWithValue(HomeResumes(server)),
      historyRepositoryProvider.overrideWithValue(HomeHistory(server)),
      roomsRepositoryProvider.overrideWithValue(HomeRooms(server)),
      joinRequestsRepositoryProvider.overrideWithValue(HomeRequests(server)),
      playlistRepositoryProvider.overrideWithValue(HomePlaylist(server)),
    ],
  );

  Finder says(Finder what, String words) =>
      find.descendant(of: what, matching: find.text(words));

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  List<String> announced(WidgetTester tester) => [
    for (final said in tester.takeAnnouncements()) said.message,
  ];

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  String? onRibbon(WidgetTester tester) =>
      tester.widget<TiedKnot>(find.byType(TiedKnot)).pose.value.word;

  group('the first card', () {
    testWidgets('a room in progress: where it resumes, and recording', (
      tester,
    ) async {
      server.cards = [inRoom('Corbeaux', work: 'haikyu', resume: 6)];
      await open(tester);
      expect(location(tester), '/');
      expect(find.text('CORBEAUX'), findsOneWidget);
      expect(
        tester
            .widget<MemberAvatarStack>(find.byType(MemberAvatarStack))
            .members
            .map((m) => m.kind),
        [AvatarKind.viewer, AvatarKind.member, AvatarKind.member],
        reason: 'their own stands out',
      );
      expect(find.text('HAIKYU'), findsOneWidget);
      expect(find.text('REPRISE · ÉPISODE 6'), findsOneWidget);
      expect(onRibbon(tester), '6');
      expect(says(_main, 'Confirmer la séance'), findsOneWidget);
      expect(server.calls, ['resumes', 'works', 'members']);
      await tap(tester, _main);
      expect(location(tester), AppPaths.session('room-Corbeaux'));
    });

    testWidgets('a title watched alone opens its own recording page', (
      tester,
    ) async {
      server.cards = [alone('frieren', resume: 9)];
      await open(tester);
      expect(find.text('SOLO'), findsOneWidget);
      expect(find.text('REPRISE · ÉPISODE 9'), findsOneWidget);
      expect(server.count('members'), 0);
      expect(says(_main, 'J’ai regardé'), findsOneWidget);
      await tap(tester, _main);
      expect(location(tester), AppPaths.watched('frieren'));
    });

    testWidgets('the room of the card opens from its name', (tester) async {
      server.cards = [inRoom('Corbeaux', work: 'haikyu', resume: 6)];
      await open(tester);
      await tap(tester, _key('home-open'));
      expect(location(tester), AppPaths.room('room-Corbeaux'));
    });

    testWidgets('the title of a card alone opens its page', (tester) async {
      server.cards = [alone('frieren', resume: 9)];
      await open(tester);
      await tap(tester, _key('home-open'));
      expect(location(tester), AppPaths.title('frieren'));
    });

    testWidgets('nothing watched yet says episode 1', (tester) async {
      server.cards = [inRoom('Corbeaux', work: 'haikyu')];
      await open(tester);
      expect(find.text('ÉPISODE 1'), findsOneWidget);
    });

    testWidgets('a film has no episode', (tester) async {
      server.cards = [inRoom('Corbeaux', work: 'film')];
      await open(tester);
      expect(find.text('YOUR NAME'), findsOneWidget);
      expect(find.textContaining('ÉPISODE'), findsNothing);
      expect(onRibbon(tester), isNull);
      expect(says(_main, 'Confirmer la séance'), findsOneWidget);
    });

    for (final (missed, words) in [
      ([6, 7, 8, 9], 'Pour toi · 6 à 9 à rattraper'),
      ([4, 7], 'Pour toi · 4 et 7 à rattraper'),
      ([2, 4, 6, 7], 'Pour toi · 4 épisodes à rattraper'),
    ]) {
      testWidgets('missed $missed: $words', (tester) async {
        server.cards = [
          inRoom('Corbeaux', work: 'haikyu', resume: 10, missed: missed),
        ];
        await open(tester);
        expect(find.text(words), findsOneWidget);
        // The gaps of the person never move the room.
        expect(find.text('REPRISE · ÉPISODE 10'), findsOneWidget);
      });
    }

    for (final (name, card, headline, pill, button) in [
      (
        'finished, with a next one',
        inRoom(
          'C',
          work: 'haikyu',
          state: TitleState.finished,
          next: (entryId: 'e', workId: 'frieren'),
        ),
        'HAIKYU, TERMINÉ',
        null,
        'Commencer Frieren',
      ),
      (
        'up to date, with a next one',
        inRoom(
          'C',
          work: 'haikyu',
          state: TitleState.upToDate,
          next: (entryId: 'e', workId: 'frieren'),
        ),
        'HAIKYU',
        'À JOUR',
        'Commencer Frieren',
      ),
      (
        'up to date, with nothing next',
        inRoom('C', work: 'haikyu', state: TitleState.upToDate),
        'HAIKYU',
        'À JOUR',
        'Ouvrir le salon',
      ),
      (
        'no title, with a next one',
        inRoom('C', next: (entryId: 'e', workId: 'frieren')),
        'ON COMMENCE\u202f?',
        null,
        'Commencer Frieren',
      ),
      (
        'no title and nothing next',
        inRoom('C'),
        'ON COMMENCE\u202f?',
        null,
        'Ouvrir le salon',
      ),
      (
        'a state the app does not know',
        inRoom(
          'C',
          work: 'haikyu',
          state: TitleState.unknown,
          next: (entryId: 'e', workId: 'frieren'),
        ),
        'HAIKYU',
        null,
        'Ouvrir le salon',
      ),
    ]) {
      testWidgets(name, (tester) async {
        server.cards = [card];
        await open(tester);
        expect(find.text(headline), findsOneWidget);
        expect(says(_main, button), findsOneWidget);
        expect(
          find.text('À JOUR'),
          pill == null ? findsNothing : findsOneWidget,
        );
        expect(find.textContaining('REPRISE'), findsNothing);
        if (button == 'Ouvrir le salon') {
          await tap(tester, _main);
          expect(location(tester), AppPaths.room('room-C'));
          expect(server.count('start'), 0);
        }
      });
    }
  });

  group('starting the next title', () {
    const next = (entryId: 'e1', workId: 'frieren');
    setUp(() => server.cards = [inRoom('C', next: next)]);

    void starts(String room, String entry) {
      expect((room, entry), ('room-C', 'e1'));
      server.cards = [inRoom('C', work: 'frieren')];
    }

    testWidgets('a double tap starts once, and the card follows', (
      tester,
    ) async {
      server.onStart = starts;
      server.holds['start'] = Completer();
      await open(tester);
      // The second one comes before the page is drawn again.
      await tester.tap(_main);
      await tester.tap(_main);
      await tester.pump();
      expect(find.text('On commence…'), findsOneWidget);
      await tester.tap(_main);
      await tester.pump();
      expect(server.count('start'), 1);
      server.holds.remove('start')!.complete();
      await tester.pumpAndSettle();
      expect(find.text('FRIEREN'), findsOneWidget);
      expect(says(_main, 'Confirmer la séance'), findsOneWidget);
    });

    testWidgets('no longer possible: read again, said, nothing else started', (
      tester,
    ) async {
      server.failures['start'] = PlaylistRefused(PlaylistRefusal.values.first);
      await open(tester);
      final reads = server.count('resumes');
      server.cards = [inRoom('C', next: (entryId: 'e2', workId: 'haikyu'))];
      await tap(tester, _main);
      expect(find.text('Ce n’est plus possible'), findsOneWidget);
      expect(server.count('resumes'), greaterThan(reads));
      expect(says(_main, 'Commencer Haikyu'), findsOneWidget);
      expect(server.count('start'), 1);
    });

    testWidgets('offline: said, and tried again on the same title', (
      tester,
    ) async {
      server.failures['start'] = _offline;
      await open(tester);
      await tap(tester, _main);
      expect(find.text('Pas encore commencé'), findsOneWidget);
      expect(announced(tester), ['Pas encore commencé']);
      server.failures.clear();
      server.onStart = starts;
      await tap(tester, _key('home-note-action'));
      expect(find.text('Pas encore commencé'), findsNothing);
      expect(find.text('FRIEREN'), findsOneWidget);
      expect(focused(), 'home-main', reason: 'the button pressed is gone');
    });

    testWidgets('a lost answer to a start that worked says no failure', (
      tester,
    ) async {
      server.failures['start'] = _offline;
      server.onStart = starts;
      await open(tester);
      await tap(tester, _main);
      expect(find.text('FRIEREN'), findsOneWidget);
      expect(find.text('Pas encore commencé'), findsNothing);
    });
  });

  group('also in progress', () {
    testWidgets(
      'three rows, then all of them, without a signal in the order of the server',
      (tester) async {
        server.cards = [
          for (var i = 0; i < 50; i++)
            inRoom('R$i', work: 'w$i', resume: i + 2),
        ];
        await open(tester);
        final rows = find.byWidgetPredicate(
          (w) => switch (w.key) {
            ValueKey(value: final String v) => v.startsWith('home-row-'),
            _ => false,
          },
        );
        List<String> order() => [
          for (final e in rows.evaluate()) (e.widget.key! as ValueKey).value,
        ];
        expect(order(), [for (var i = 1; i <= 3; i++) 'home-row-room-R$i/w$i']);
        expect(server.count('works'), 1, reason: 'one read for all titles');
        final handle = tester.ensureSemantics();
        await tap(tester, _key('home-all'));
        expect(order(), [for (var i = 1; i < 50; i++) 'home-row-room-R$i/w$i']);
        expect(_key('home-all'), findsNothing);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'home-first-new',
        );
        expect(
          tester.getSemantics(
            find.bySemanticsLabel('Show 4, Épisode 6, salon R4'),
          ),
          isSemantics(isFocused: true, isButton: true, hasTapAction: true),
          reason: 'the screen reader knows where the focus is',
        );
        handle.dispose();
      },
    );

    testWidgets('four cards fit without the button; a single one has no list', (
      tester,
    ) async {
      server.cards = [for (var i = 0; i < 4; i++) inRoom('R$i', work: 'w$i')];
      await open(tester);
      expect(find.text('Show 3'), findsOneWidget);
      expect(_key('home-all'), findsNothing);
      server.cards = [inRoom('R0', work: 'w0')];
      await open(tester);
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      expect(find.text('AUSSI EN COURS'), findsNothing);
    });

    testWidgets('a row says and opens its room, or the page of its title', (
      tester,
    ) async {
      server.cards = [
        inRoom('A', work: 'w0'),
        inRoom('B', work: 'haikyu', resume: 6),
        alone('frieren', resume: 9),
        alone('film'),
      ];
      await open(tester);
      expect(find.text('ÉP. 6'), findsOneWidget);
      expect(find.text('FILM'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Haikyu, Épisode 6, salon B'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Your Name, Film, Solo'), findsOneWidget);
      await tap(tester, find.text('Haikyu'));
      expect(location(tester), AppPaths.room('room-B'));
      await tap(tester, nav('home'));
      await tap(tester, find.text('Frieren'));
      expect(location(tester), AppPaths.title('frieren'));
    });
  });

  group('nothing to resume', () {
    testWidgets('a new account: search, create, paste; no focus taken', (
      tester,
    ) async {
      server.ever = false;
      await open(tester);
      expect(find.text('QU’EST-CE QU’ON REGARDE\u202f?'), findsOneWidget);
      final field = tester.widget<TextField>(_key('home-query'));
      expect(field.focusNode!.hasFocus, isFalse);
      final icon = tester.element(find.byIcon(Icons.search));
      expect(
        IconTheme.of(icon).color,
        Theme.of(icon).colorScheme.onPrimary,
        reason: 'seen on the accent',
      );
      expect(_main, findsNothing);
      await tap(tester, _key('home-create'));
      expect(location(tester), AppPaths.newRoom);
    });

    testWidgets('the words written here are searched on Discover', (
      tester,
    ) async {
      server.ever = false;
      // Discover is already there, with another search.
      await open(tester, location: '/discover');
      await tester.enterText(find.byType(TextField), 'bleach');
      await tester.pumpAndSettle();
      await tap(tester, nav('home'));
      await tester.enterText(_key('home-query'), 'haikyu');
      await tester.pumpAndSettle();
      await tap(tester, _key('home-search'));
      expect(location(tester), AppPaths.discover);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'haikyu',
      );
    });

    testWidgets('someone who has already watched is not a newcomer', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('RIEN EN COURS'), findsOneWidget);
      expect(_key('home-query'), findsNothing);
      await tap(tester, _main);
      expect(location(tester), AppPaths.discover);
    });

    testWidgets('not known whether they have: the welcome is not used', (
      tester,
    ) async {
      server
        ..ever = false
        ..failures['ever'] = _offline;
      await open(tester);
      expect(find.text('RIEN EN COURS'), findsOneWidget);
    });

    testWidgets('a request that waits comes first and opens', (tester) async {
      server
        ..ever = false
        ..requests = const [MyJoinRequest(id: 'q1', roomName: 'Corbeaux')];
      await open(tester);
      final card = find.byType(WaitingCard);
      expect(says(card, 'Demande envoyée, en attente'), findsOneWidget);
      expect(
        tester.getTopLeft(card).dy,
        lessThan(tester.getTopLeft(find.textContaining('QU’EST-CE')).dy),
      );
      await tap(tester, card);
      expect(location(tester), AppPaths.request('q1'));
    });

    testWidgets('requests that cannot be read are said', (tester) async {
      server
        ..ever = false
        ..failures['mine'] = _offline;
      await open(tester);
      expect(find.text('La demande n’a pas pu être vérifiée'), findsOneWidget);
      server.failures.clear();
      await tap(tester, find.text('Réessayer'));
      expect(find.text('La demande n’a pas pu être vérifiée'), findsNothing);
    });

    testWidgets('with a card, the requests are not read', (tester) async {
      server.cards = [alone('frieren')];
      await open(tester);
      expect(server.count('mine'), 0);
    });

    testWidgets('paste: no link copied is said; a link opens the invitation', (
      tester,
    ) async {
      server.ever = false;
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': copied} : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(tester);
      await tap(tester, _key('rooms-paste'));
      expect(find.text('Aucun lien d’invitation copié'), findsOneWidget);
      copied = 'https://tied.example/invite#abcdefghijklmnopqrstuvwxyz012345';
      await tap(tester, _key('rooms-paste'));
      expect(location(tester), startsWith('/invite'));
    });
  });

  group('reading', () {
    testWidgets('a first read that fails: retry, and the tabs stay', (
      tester,
    ) async {
      server
        ..ever = false
        ..failures['resumes'] = _offline;
      await open(tester);
      expect(find.text('ACCUEIL INDISPONIBLE'), findsOneWidget);
      expect(announced(tester), ['Accueil indisponible']);
      expect(find.textContaining('QU’EST-CE'), findsNothing);
      await tap(tester, nav('rooms'));
      expect(location(tester), AppPaths.rooms);
      await tap(tester, nav('home'));
      expect(find.text('ACCUEIL INDISPONIBLE'), findsOneWidget);
      server.failures.clear();
      server.cards = [alone('frieren', resume: 3)];
      await tap(tester, _main);
      expect(find.text('FRIEREN'), findsOneWidget);
    });

    testWidgets('a session that ended, or a blocked person (#183): asked once, '
        'and sent to sign in', (tester) async {
      server.failures['resumes'] = const DataFailure(FailureKind.authExpired);
      await open(tester);
      await tester.pump(const Duration(minutes: 1));
      expect(server.calls, ['resumes']);
      expect(find.text('ACCUEIL INDISPONIBLE'), findsOneWidget);
      expect(says(_main, 'Se reconnecter'), findsOneWidget);
      await tap(tester, _main);
      expect(location(tester), startsWith(AppPaths.signIn));
      expect(server.calls, ['resumes']);
    });

    testWidgets('a retry that finds a new account keeps the focus on the '
        'page, without opening the keyboard', (tester) async {
      server
        ..ever = false
        ..failures['resumes'] = _offline;
      await open(tester);
      server.failures.clear();
      server.holds['mine'] = Completer();
      await tester.tap(_main);
      await tester.pump(const Duration(milliseconds: 500));
      expect(_main, findsNothing);
      server.holds['mine']!.complete();
      await tester.pumpAndSettle();
      expect(focused(), 'home-head');
    });

    testWidgets('the last card gone is said', (tester) async {
      server.cards = [alone('frieren')];
      await open(tester);
      await tap(tester, nav('rooms'));
      announced(tester);
      server.cards = [];
      await tap(tester, nav('home'));
      expect(announced(tester), ['Rien en cours']);
    });

    testWidgets('loading says so, and never the welcome', (tester) async {
      server
        ..ever = false
        ..holds['resumes'] = Completer();
      await open(tester, settle: false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Chargement'), findsOneWidget);
      expect(find.textContaining('QU’EST-CE'), findsNothing);
      server.holds['resumes']!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('QU’EST-CE'), findsOneWidget);
    });

    testWidgets('titles or members that fail leave the card', (tester) async {
      server
        ..cards = [inRoom('C', work: 'haikyu', resume: 6)]
        ..failures['works'] = _offline
        ..failures['members'] = _offline;
      await open(tester);
      expect(find.text('TITRE INCONNU'), findsOneWidget);
      expect(find.text('REPRISE · ÉPISODE 6'), findsOneWidget);
      expect(find.byType(MemberAvatarStack), findsNothing);
      expect(says(_main, 'Confirmer la séance'), findsOneWidget);
    });

    testWidgets('a later read that fails keeps the cards and says it', (
      tester,
    ) async {
      server.cards = [inRoom('C', work: 'haikyu', resume: 6)];
      await open(tester);
      server.failures['resumes'] = _offline;
      await tap(tester, nav('rooms'));
      await tap(tester, nav('home'));
      expect(find.text('HAIKYU'), findsOneWidget);
      expect(find.text('Non actualisé'), findsOneWidget);
      expect(announced(tester), ['Non actualisé']);
      server.failures.clear();
      server.holds['resumes'] = Completer();
      await tester.tap(_key('home-note-action'));
      await tester.pump();
      await tester.pump();
      expect(focused(), 'home-main', reason: 'already while it reads');
      server.holds['resumes']!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Non actualisé'), findsNothing);
      expect(focused(), 'home-main', reason: 'the button pressed is gone');
    });

    testWidgets('back on Home, another first card is said once; a removed '
        'room is gone', (tester) async {
      server.cards = [
        inRoom('A', work: 'haikyu', resume: 6),
        inRoom('B', work: 'frieren', resume: 2),
      ];
      await open(tester);
      await tap(tester, nav('rooms'));
      announced(tester);
      server.cards = [inRoom('B', work: 'frieren', resume: 3)];
      await tap(tester, nav('home'));
      expect(announced(tester), ['Frieren, Épisode 3, salon B']);
      expect(find.text('REPRISE · ÉPISODE 3'), findsOneWidget);
      expect(find.textContaining('Haikyu'), findsNothing);
      await tap(tester, nav('rooms'));
      await tap(tester, nav('home'));
      expect(announced(tester), isEmpty);
    });

    testWidgets('a pull reads again', (tester) async {
      server.cards = [alone('frieren')];
      await open(tester);
      await tester.fling(find.text('FRIEREN'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(server.count('resumes'), 2);
    });
  });

  group('navigation', () {
    testWidgets('off: opens on Rooms and Home reads nothing', (tester) async {
      await open(tester, playlist: false);
      expect(find.byType(RoomsListScreen), findsOneWidget);
      expect(nav('home'), findsNothing);
      expect(find.byType(HomeScreen), findsNothing);
      expect(server.count('resumes'), 0);
    });

    testWidgets('on: Home, Rooms, Discover, My list', (tester) async {
      await open(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
      for (final id in ['home', 'rooms', 'discover', 'myList']) {
        expect(nav(id), findsOneWidget);
      }
    });
  });

  group('fits', () {
    for (final language in AppLanguage.values) {
      for (final (size, scale) in const [
        (Size(320, 640), 1.0),
        (Size(320, 640), 2.0),
        (Size(390, 844), 1.0),
        (Size(1280, 800), 1.0),
        (Size(1280, 800), 2.0),
      ]) {
        testWidgets('${language.name} $size ×$scale: no overflow, targets of '
            '48, everything has a name', (tester) async {
          final handle = tester.ensureSemantics();
          Future<void> check() async {
            await open(
              tester,
              language: language,
              size: size,
              textScale: scale,
            );
            expect(tester.takeException(), isNull);
            expect(touchProblems(tester), isEmpty);
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            await tester.pumpWidget(const SizedBox());
          }

          server.names['long'] = named(
            'Demon Slayer: Kimetsu no Yaiba – To the Swordsmith Village',
          );
          server.cards = [
            inRoom(
              'Les Corbeaux du dimanche soir',
              work: 'long',
              resume: 128,
              missed: [6, 7, 8, 9],
              people: 12,
            ),
            inRoom('Nous deux', work: 'long', resume: 104, people: 2),
            alone('film'),
            for (var i = 0; i < 3; i++) alone('w$i', resume: 3),
          ];
          await check();
          server.cards = [alone('long', resume: 128)];
          await check();
          server
            ..cards = []
            ..ever = false
            ..requests = const [MyJoinRequest(id: 'q', roomName: 'Corbeaux')];
          await check();
          server.failures['resumes'] = _offline;
          await check();
          handle.dispose();
        });
      }
    }

    testWidgets('every appearance keeps the contrast', (tester) async {
      final handle = tester.ensureSemantics();
      server.cards = [
        inRoom('C', work: 'haikyu', resume: 6, missed: [4, 7]),
        alone('frieren', resume: 9),
      ];
      for (final mode in AppearanceMode.values) {
        await open(tester, stored: mode);
        expect(await readingProblems(tester), isEmpty, reason: mode.name);
        await tester.pumpWidget(const SizedBox());
      }
      handle.dispose();
    });
  });
}

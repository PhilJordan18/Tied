import 'package:flutter/services.dart';

import '../../support/confirm_numbers.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/state_views.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_controls.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/features/rooms/rooms_list_provider.dart';
import 'package:tied/features/rooms/rooms_list_screen.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
import 'package:tied/l10n/failure_text.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';

/// Fixture controls whose failure a test can lift.
class _Controls implements FixtureControls {
  _Controls(this.failure);

  @override
  Object? failure;

  @override
  Duration get delay => Duration.zero;
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(RoomsListScreen)));

Finder _card(String roomId) => find.byKey(ValueKey('room-card-$roomId'));

final fr = l10nOf(AppLanguage.fr);

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('rooms list shows loading', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      controls: const FixtureControls(delay: Duration(seconds: 1)),
      settle: false,
    );
    await tester.pump();
    expect(find.byType(LoadingSkeleton), findsOneWidget);
    expect(heading(tester), 'Salons', reason: 'the page keeps its title');
    // The answers come one after the other, a second each.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(LoadingSkeleton), findsNothing);
    expect(find.text('Les Corbeaux'), findsOneWidget);
  });

  testWidgets('read again, the cards stay, and the focus on them (#26)', (
    tester,
  ) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      controls: const FixtureControls(delay: Duration(seconds: 1)),
    );
    // The answers come one after the other, a second each.
    Future<void> answers() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await answers();
    Focus.of(tester.element(find.text('Les Corbeaux'))).requestFocus();
    await tester.pump();
    final at = FocusManager.instance.primaryFocus;
    _container(tester).read(readRoomsAgainProvider)();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_container(tester).read(roomsListProvider).isLoading, isTrue);
    expect(find.byType(LoadingSkeleton), findsNothing);
    expect(find.text('Les Corbeaux'), findsOneWidget);
    await answers();
    expect(_container(tester).read(roomsListProvider).isLoading, isFalse);
    expect(at, isNot(isA<FocusScopeNode>()));
    expect(FocusManager.instance.primaryFocus, same(at));
  });

  testWidgets('another person signs in: no room of the one before while theirs '
      'are read (#26)', (tester) async {
    var person = Fx.phil;
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      controls: const FixtureControls(delay: Duration(seconds: 1)),
      overrides: [
        sessionGateProvider.overrideWith((ref) => MemorySessionGate(person)),
      ],
    );
    // The answers come one after the other, a second each.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Les Corbeaux'), findsOneWidget);
    person = 'member-without-room';
    final container = _container(tester)..invalidate(sessionGateProvider);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final read = container.read(roomsListProvider);
    expect(read.isLoading, isTrue);
    expect(read.value, isNotEmpty, reason: 'the provider still holds them');
    expect(find.text('Les Corbeaux'), findsNothing);
    expect(find.byType(LoadingSkeleton), findsOneWidget);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Aucun salon pour l’instant'), findsOneWidget);
  });

  testWidgets('rooms list shows empty', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      session: MemorySessionGate('member-without-room'),
    );
    expect(find.text('Aucun salon pour l’instant'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, fr.roomCreate), findsOneWidget);
  });

  testWidgets('rooms list shows the error then the list after retry', (
    tester,
  ) async {
    final controls = _Controls(StateError('internal detail'));
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      controls: controls,
    );
    expect(find.text('Les salons n’ont pas pu être chargés'), findsOneWidget);
    expect(find.textContaining('internal detail'), findsNothing);
    expect(find.text('Les Corbeaux'), findsNothing);

    controls.failure = null;
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(find.text('Les Corbeaux'), findsOneWidget);
    expect(find.byType(StateCard), findsNothing);
  });

  for (final (kind, action) in [
    (FailureKind.offline, 'Réessayer'),
    (FailureKind.timeout, 'Réessayer'),
    (FailureKind.server, 'Réessayer'),
    (FailureKind.tooManyRequests, 'Réessayer'),
    (FailureKind.unexpected, 'Réessayer'),
    (FailureKind.authExpired, 'Se reconnecter'),
    (FailureKind.notFound, 'Réessayer'),
    (FailureKind.refused, 'Réessayer'),
  ]) {
    testWidgets('${kind.name}: its own words and the action that helps', (
      tester,
    ) async {
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: '/rooms',
        controls: FixtureControls(failure: DataFailure(kind, 'HTTP detail')),
      );
      expect(find.text(fr.roomsLoadError), findsOneWidget);
      expect(find.text(failureText(fr, DataFailure(kind))), findsOneWidget);
      expect(find.textContaining('HTTP detail'), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.widgetWithText(FilledButton, action), findsOneWidget);
    });
  }

  testWidgets('an expired session leads to sign-in; a page that cannot open '
      'offers to try again', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      controls: const FixtureControls(
        failure: DataFailure(FailureKind.authExpired),
      ),
    );
    await tester.tap(find.text('Se reconnecter'));
    await tester.pumpAndSettle();
    expect(location(tester), startsWith('/sign-in'));

    await tester.pumpWidget(const SizedBox());
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      controls: const FixtureControls(
        failure: DataFailure(FailureKind.refused),
      ),
    );
    // There is no Home to go to during the trial (#175).
    expect(find.text('Aller à l’accueil'), findsNothing);
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
  });

  for (final (kind, action) in [
    (FailureKind.server, 'Réessayer'),
    (FailureKind.authExpired, 'Se reconnecter'),
    (FailureKind.refused, 'Aller aux salons'),
  ]) {
    testWidgets('the room page offers the same for ${kind.name}', (
      tester,
    ) async {
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: '/rooms/${Fx.nousDeux}',
        controls: FixtureControls(failure: DataFailure(kind)),
      );
      expect(find.text(failureText(fr, DataFailure(kind))), findsOneWidget);
      expect(find.widgetWithText(FilledButton, action), findsOneWidget);
      if (kind == FailureKind.authExpired) {
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        expect(location(tester), startsWith('/sign-in'));
      }
    });
  }

  testWidgets('under supabase the translated error shows, never the text of '
      'the data error', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.en,
      location: '/rooms',
      dataSource: DataSource.supabase,
      session: MemorySessionGate('someone'),
    );
    expect(find.text('The rooms could not be loaded'), findsOneWidget);
    expect(find.textContaining('Error'), findsNothing);
    expect(find.textContaining('TIED_DATA_SOURCE'), findsNothing);
  });

  testWidgets('each room shows its members, its title and where it resumes', (
    tester,
  ) async {
    await pumpApp(tester, language: AppLanguage.fr, location: '/rooms');
    expect(
      find.descendant(
        of: _card(Fx.lesCorbeaux),
        matching: find.text('Haikyu!!'),
      ),
      findsOneWidget,
    );
    expect(find.text('Reprise · épisode 6'), findsOneWidget);
    // « Nous deux » has watched nothing of 86 yet: no resume point.
    expect(
      find.descendant(of: _card(Fx.nousDeux), matching: find.text('86')),
      findsOneWidget,
    );
    expect(find.textContaining('Reprise'), findsOneWidget);
    expect(find.textContaining('à rattraper'), findsNothing);
    // One stop per room for a screen reader, with everything in it.
    final spoken = tester
        .getSemantics(_card(Fx.lesCorbeaux))
        .getSemanticsData()
        .label;
    expect(
      spoken,
      stringContainsInOrder([
        'Les Corbeaux',
        'Phil (toi)',
        'Haikyu!!',
        'Reprise · épisode 6',
      ]),
    );
  });

  testWidgets('what the viewer missed is shown as a range, then what is '
      'left of it', (tester) async {
    await pumpApp(tester, language: AppLanguage.en, location: '/rooms');
    final container = _container(tester);
    await container
        .read(sessionsRepositoryProvider)
        .confirmNumbers(
          roomId: Fx.lesCorbeaux,
          titleId: Fx.haikyu,
          episodes: {6, 7, 8, 9},
          attendeeIds: {Fx.lina, Fx.noah},
          idempotencyKey: 'without-phil',
        );
    container.invalidate(roomsListProvider);
    await tester.pumpAndSettle();
    expect(find.text('For you · 6–9 to catch up'), findsOneWidget);
    expect(find.text('Resume · episode 10'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('For you · 6 to 9 to catch up')),
      findsOneWidget,
    );
  });

  testWidgets('after 8 seconds of loading the error and Retry show', (
    tester,
  ) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      controls: const FixtureControls(delay: Duration(seconds: 60)),
      settle: false,
    );
    await tester.pump(const Duration(seconds: 7));
    expect(find.byType(LoadingSkeleton), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Réessayer'), findsOneWidget);
    expect(find.text(fr.errorTimeout), findsOneWidget);
    // Lets the abandoned answers end.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(minutes: 1));
    }
  });

  testWidgets('the keyboard reaches the last room on a short window and '
      'brings it into view', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      size: const Size(320, 480),
      textScale: 2,
    );
    final last = _card(Fx.nousDeux);
    final viewport = tester.getRect(find.byType(RoomsListScreen));
    expect(tester.getRect(last).bottom, greaterThan(viewport.bottom));

    bool reached() =>
        Focus.of(tester.element(find.text('Nous deux'))).hasPrimaryFocus;
    for (var i = 0; i < 6 && !reached(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(reached(), isTrue);
    expect(tester.getRect(last).bottom, lessThanOrEqualTo(viewport.bottom + 1));
  });

  for (final language in AppLanguage.values) {
    testWidgets('no overflow at 320 wide with text twice as large '
        '(${language.name})', (tester) async {
      await pumpApp(
        tester,
        language: language,
        location: '/rooms',
        size: const Size(320, 640),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
    });
  }

  group('evenings waiting to be sent (#50)', () {
    PendingSession evening(String roomId, String name) => PendingSession(
      roomId: roomId,
      roomName: name,
      workId: 'w1',
      cycleId: null,
      resumeOrdinal: 1,
      episodeIds: const {'e1'},
      episodeNumbers: const [1],
      film: false,
      attendeeMembershipIds: const {'m1'},
      key: 'k-$roomId',
    );

    testWidgets('a dashed tag on the card of its room; a room no longer '
        'open stays in the list with "Envoi non confirmé"', (tester) async {
      final store = MemoryPendingSessionStore();
      await store.write(Fx.phil, evening(Fx.lesCorbeaux, 'Les Corbeaux'));
      await store.write(Fx.phil, evening('fx-room-gone', 'Le Club'));
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: '/rooms',
        session: MemorySessionGate(Fx.phil),
        overrides: [pendingSessionStoreProvider.overrideWithValue(store)],
      );
      expect(
        find.descendant(
          of: _card(Fx.lesCorbeaux),
          matching: find.text(fr.pendingTag),
        ),
        findsOneWidget,
      );
      expect(find.text(fr.pendingTag), findsOneWidget);
      expect(find.text('Le Club'), findsOneWidget);
      expect(find.text(fr.pendingUnconfirmed), findsOneWidget);

      await tester.tap(find.text('Le Club'));
      await tester.pumpAndSettle();
      expect(find.text(fr.roomClosedTitle.toUpperCase()), findsOneWidget);
      expect(find.text(fr.pendingUnconfirmed), findsOneWidget);
    });
  });
}

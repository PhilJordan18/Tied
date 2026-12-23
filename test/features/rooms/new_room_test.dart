import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/l10n/failure_text.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final _field = find.byKey(const ValueKey('room-name-field'));
final _create = find.byKey(const ValueKey('room-create'));

String _typed(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

Future<MemorySessionGate> _open(
  WidgetTester tester,
  FakeServer server, {
  String location = '/rooms/new',
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
  FakeProfiles? profiles,
}) async {
  final session = MemorySessionGate(server.viewer);
  await pumpApp(
    tester,
    language: language,
    location: location,
    session: session,
    size: size,
    textScale: textScale,
    profiles: profiles ?? FakeProfiles('Phil'),
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      roomTitlesAvailableProvider.overrideWithValue(false),
    ],
  );
  return session;
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('from the empty list: name, room page, and the list has it', (
    tester,
  ) async {
    final server = FakeServer();
    await _open(tester, server, location: '/rooms');
    await tester.tap(find.text(fr.roomCreate));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms/new');
    expect(nav('rooms'), findsNothing, reason: 'the page has the window');

    await tester.enterText(_field, '  Les   Corbeaux ');
    await tester.tap(_create);
    await tester.pumpAndSettle();
    expect(server.created.single.name, 'Les Corbeaux');
    expect(location(tester), '/rooms/room1');
    expect(heading(tester), 'Les Corbeaux');

    await tester.tap(find.bySemanticsLabel(fr.shellBackToRooms));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
    expect(find.text('Les Corbeaux'), findsOneWidget);
    expect(
      find.text(fr.roomNothingPlaying),
      findsNothing,
      reason: 'what cannot be read is never said to be empty',
    );
  });

  testWidgets('pressing twice, and Enter, create one room', (tester) async {
    final server = FakeServer();
    final hold = server.holds['createRoom'] = Completer();
    await _open(tester, server);
    await tester.enterText(_field, 'Ciné');
    await tester.tap(_create);
    await tester.tap(_create, warnIfMissed: false);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text(fr.roomCreating), findsOneWidget);
    expect(server.created, hasLength(1));
    hold.complete();
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms/room1');
  });

  testWidgets('the field takes the focus back once its error is drawn', (
    tester,
  ) async {
    await _open(tester, FakeServer());
    final focus = tester.widget<TextField>(_field).focusNode!..unfocus();
    await tester.pump();
    bool? drawn;
    focus.addListener(() {
      if (focus.hasFocus) {
        drawn ??= find.text(fr.roomNameEmpty).evaluate().isNotEmpty;
      }
    });
    await tester.tap(_create);
    await tester.pumpAndSettle();
    // Earlier, the web engine takes the focus away again.
    expect(drawn, isTrue);
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('no name, or too long a one, is said under the field and not '
      'sent', (tester) async {
    final server = FakeServer();
    await _open(tester, server);
    await tester.enterText(_field, '  \u200B ');
    await tester.tap(_create);
    await tester.pumpAndSettle();
    expect(find.text(fr.roomNameEmpty), findsOneWidget);
    await tester.enterText(_field, '🎬' * 121);
    await tester.tap(_create);
    await tester.pumpAndSettle();
    expect(find.text(fr.nameErrorTooLong(120)), findsOneWidget);
    expect(server.created, isEmpty);
    await tester.enterText(_field, '🎬' * 120);
    await tester.tap(_create);
    await tester.pumpAndSettle();
    expect(server.created, hasLength(1));
  });

  for (final kind in FailureKind.values) {
    testWidgets('${kind.name}: the cause, the name kept, and the same key '
        'again', (tester) async {
      final server = FakeServer()..failures['createRoom'] = DataFailure(kind);
      await _open(tester, server);
      await tester.enterText(_field, 'Ciné');
      await tester.tap(_create);
      await tester.pumpAndSettle();
      expect(find.text(fr.errorNotSavedTitle), findsOneWidget);
      expect(find.text(failureText(fr, DataFailure(kind))), findsOneWidget);
      expect(_typed(tester), 'Ciné');
      expect(tester.widget<FilledButton>(_create).focusNode!.hasFocus, isTrue);
      expect(
        find.text(fr.errorSignInAgain),
        kind == FailureKind.authExpired ? findsOneWidget : findsNothing,
      );
      server.failures.clear();
      await tester.ensureVisible(_create);
      await tester.tap(_create);
      await tester.pumpAndSettle();
      expect(server.created.map((sent) => sent.key).toSet(), hasLength(1));
      expect(location(tester), '/rooms/room1');
    });
  }

  testWidgets('an answer that was lost, then another name: one room, and the '
      'way to it', (tester) async {
    final server = FakeServer()
      ..failures['createRoom'] = const DataFailure(FailureKind.timeout);
    await _open(tester, server);
    await tester.enterText(_field, 'Ciné');
    await tester.tap(_create);
    await tester.pumpAndSettle();
    // It had reached the server.
    server
      ..commit('Ciné', server.created.single.key)
      ..failures.clear();
    await tester.enterText(_field, 'Ciné du dimanche');
    await tester.ensureVisible(_create);
    await tester.tap(_create);
    await tester.pumpAndSettle();
    expect(find.text(fr.roomExistsTitle), findsOneWidget);
    expect(_create, findsNothing);
    await tester.tap(find.text(fr.noAccessAction));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
    expect(find.text('Ciné'), findsOneWidget);
    expect(server.all, hasLength(1));
  });

  testWidgets('leaving after a lost answer reads the list again and forgets '
      'the form', (tester) async {
    final server = FakeServer()
      ..failures['createRoom'] = const DataFailure(FailureKind.timeout);
    await _open(tester, server, location: '/rooms');
    await tester.tap(find.text(fr.roomCreate));
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'Ciné');
    await tester.tap(_create);
    await tester.pumpAndSettle();
    server.commit('Ciné', server.created.single.key);
    await tester.tap(find.bySemanticsLabel(fr.shellBackToRooms));
    await tester.pumpAndSettle();
    expect(find.text('Ciné'), findsOneWidget);

    await tester.tap(find.text(fr.roomCreate));
    await tester.pumpAndSettle();
    expect(_typed(tester), isEmpty);
    server.failures.clear();
    await tester.enterText(_field, 'Autre');
    await tester.tap(_create);
    await tester.pumpAndSettle();
    expect(server.created.last.key, isNot(server.created.first.key));
  });

  testWidgets('a room created after the page was left joins the list', (
    tester,
  ) async {
    final server = FakeServer();
    await _open(tester, server, location: '/rooms');
    await tester.tap(find.text(fr.roomCreate));
    await tester.pumpAndSettle();
    final hold = server.holds['createRoom'] = Completer();
    await tester.enterText(_field, 'Ciné');
    await tester.tap(_create);
    await tester.pump();
    final late = server.all.remove('room1')!;
    await tester.tap(find.bySemanticsLabel(fr.shellBackToRooms));
    await tester.pumpAndSettle();
    expect(find.text('Ciné'), findsNothing);
    server.all['room1'] = late;
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('Ciné'), findsOneWidget);
  });

  testWidgets('without a display name: the name page, then back with the '
      'room name, and one room', (tester) async {
    final server = FakeServer()
      ..failures['createRoom'] = const RoomRefused(
        RoomRefusal.displayNameRequired,
      );
    // The app could not read the name when it started.
    final profiles = FakeProfiles()
      ..failure = const DataFailure(FailureKind.offline);
    await _open(tester, server, profiles: profiles);
    expect(location(tester), '/rooms/new');
    profiles.failure = null;
    await tester.enterText(_field, 'Ciné');
    await tester.tap(_create);
    await tester.pumpAndSettle();
    expect(location(tester), '/name?from=%2Frooms%2Fnew');

    server.failures.clear();
    await tester.enterText(find.byKey(const ValueKey('name-field')), 'Phil');
    await tester.tap(find.byKey(const ValueKey('name-save')));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms/new');
    expect(_typed(tester), 'Ciné');
    expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isFalse);
    await tester.tap(_create);
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms/room1');
    expect(server.all, hasLength(1));
    expect(server.created.map((sent) => sent.key).toSet(), hasLength(1));
  });

  testWidgets('the name is on the ribbon, which a screen reader does not '
      'hear; less motion shows its end at once', (tester) async {
    final server = FakeServer();
    await _open(tester, server);
    KnotPose pose() =>
        tester.widget<TiedKnot>(find.byType(TiedKnot)).pose.value;
    await tester.enterText(_field, 'Ciné');
    await tester.pump();
    expect(pose().word, 'CINÉ');
    expect(pose().written, lessThan(4));
    await tester.pumpAndSettle();
    expect(pose().written, 4);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    await tester.enterText(_field, 'Cinéma');
    await tester.pump();
    expect(pose().written, 6);
    expect(find.bySemanticsLabel(RegExp('CINÉMA')), findsNothing);
  });

  for (final language in AppLanguage.values) {
    testWidgets('no overflow at 320 wide with text twice as large, error '
        'included (${language.name})', (tester) async {
      final server = FakeServer()
        ..failures['createRoom'] = const DataFailure(FailureKind.offline);
      await _open(
        tester,
        server,
        language: language,
        size: const Size(320, 640),
        textScale: 2,
      );
      await tester.enterText(_field, 'M' * 120);
      await tester.ensureVisible(_create);
      await tester.tap(_create);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

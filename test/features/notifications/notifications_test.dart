import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/notifications_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/notifications/notifications_screen.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/tied_focus_ring.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../../support/readable.dart';
import '../../support/touch.dart';

final _fr = l10nOf(AppLanguage.fr);
final _en = l10nOf(AppLanguage.en);

/// The notifications on a server the test controls.
class FakeNotices implements NotificationsRepository {
  List<RoomNotification> rows = [];
  DataFailure? listFails;
  DataFailure? markFails;

  /// Hold the next answer, which is what the server knew when it was asked.
  Completer<void>? holdList;
  Completer<void>? holdMark;
  int reads = 0;
  final marked = <Set<String>>[];

  void add(
    String id, {
    NotificationKind kind = NotificationKind.removedFromRoom,
    String name = 'Les Corbeaux',
    String? roomId,
    int daysAgo = 0,
    bool read = false,
  }) => rows.add((
    id: id,
    kind: kind,
    roomName: name,
    roomId: roomId,
    at: DateTime.now().subtract(Duration(days: daysAgo)),
    read: read,
  ));

  @override
  Future<List<RoomNotification>> list() async {
    reads++;
    final answer = [...rows];
    final failure = listFails;
    final hold = holdList;
    holdList = null;
    await hold?.future;
    if (failure != null) throw failure;
    return answer;
  }

  @override
  Future<void> markRead(Set<String> ids) async {
    marked.add(ids);
    final hold = holdMark;
    holdMark = null;
    await hold?.future;
    if (markFails case final failure?) throw failure;
    rows = [
      for (final row in rows)
        (
          id: row.id,
          kind: row.kind,
          roomName: row.roomName,
          roomId: row.roomId,
          at: row.at,
          read: row.read || ids.contains(row.id),
        ),
    ];
  }
}

/// Runs one room, out of another, and an old one already read.
FakeNotices _three() => FakeNotices()
  ..add(
    'lead',
    kind: NotificationKind.becameCreator,
    name: 'Nous deux',
    roomId: Fx.nousDeux,
  )
  ..add('out', daysAgo: 1)
  ..add('old', name: 'Ciné du dimanche', daysAgo: 16, read: true);

final _bell = nav('notifications');
final _new = find.text(_fr.notificationsNew);
Finder _said(String id) =>
    find.descendant(of: _row(id), matching: find.byType(MergeSemantics)).first;
Finder _row(String id) => find.byKey(ValueKey('notification-$id'));

Future<MemorySessionGate> _open(
  WidgetTester tester,
  FakeNotices server, {
  String at = AppPaths.rooms,
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  final session = MemorySessionGate(Fx.phil);
  await pumpApp(
    tester,
    language: language,
    location: at,
    session: session,
    size: size,
    textScale: textScale,
    overrides: [notificationsRepositoryProvider.overrideWithValue(server)],
  );
  return session;
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await tester.pumpAndSettle();
}

String _name(WidgetTester tester) => semanticsOf(tester, 'notifications').label;

Future<void> _lifecycle(
  WidgetTester tester,
  List<AppLifecycleState> states,
) async {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
}

const _away = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _back = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('the bell counts, the page marks, "New" stays for the visit', (
    tester,
  ) async {
    final server = _three();
    await _open(tester, server);
    expect(_name(tester), 'Notifications, 2 nouvelles');
    expect(find.text('2'), findsOneWidget);
    // Read for the bell: nobody has seen them.
    expect(server.marked, isEmpty);

    await _tap(tester, _bell);
    expect(location(tester), AppPaths.notifications);
    expect(server.marked, [
      {'lead', 'out'},
    ]);
    expect(_name(tester), 'Notifications');
    expect(isSelected(tester, 'notifications'), isTrue);
    expect(find.text('2'), findsNothing);
    // The server says "read" since; the page still says "New".
    expect(server.rows.every((row) => row.read), isTrue);
    expect(_new, findsNWidgets(2));
    await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(_new, findsNWidgets(2));

    await _tap(tester, nav('rooms'));
    expect(_name(tester), 'Notifications');
    await _tap(tester, _bell);
    expect(_new, findsNothing);
    expect(server.marked, hasLength(1));
  });

  testWidgets('each row is one sentence; only one opens a room', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, _three(), at: AppPaths.notifications);
    String said(String id) => tester.getSemantics(_said(id)).label;
    expect(
      said('lead'),
      'Nouveau, Nous deux, Aujourd’hui, Tu gères maintenant ce salon',
    );
    expect(
      said('out'),
      'Nouveau, Les Corbeaux, Hier, Tu n’es plus dans ce salon',
    );
    expect(
      said('old'),
      allOf(
        startsWith('Ciné du dimanche, '),
        endsWith(', Tu n’es plus dans ce salon'),
      ),
    );
    final out = tester.getSemantics(_said('out')).getSemanticsData();
    expect(out.flagsCollection.isButton, isFalse);
    expect(out.hasAction(SemanticsAction.tap), isFalse);
    await _tap(tester, _row('out'));
    expect(location(tester), AppPaths.notifications);

    expect(tester.getSemantics(_said('lead')).flagsCollection.isButton, isTrue);
    await _tap(tester, _row('lead'));
    expect(location(tester), AppPaths.room(Fx.nousDeux));
    semantics.dispose();
  });

  testWidgets('one with a room to open says so, or opens nothing', (
    tester,
  ) async {
    final server = FakeNotices()
      ..add('gone', kind: NotificationKind.becameCreator)
      // Never sent so: the kind decides, not the room.
      ..add('out', roomId: Fx.nousDeux);
    await _open(tester, server, at: AppPaths.notifications);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    await _tap(tester, _row('gone'));
    await _tap(tester, _row('out'));
    expect(location(tester), AppPaths.notifications);
  });

  testWidgets('in English', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, _three(), language: AppLanguage.en);
    expect(_name(tester), 'Notifications, 2 new');
    await _tap(tester, _bell);
    expect(
      tester.getSemantics(_said('lead')).label,
      'New, Nous deux, Today, You now run this room',
    );
    expect(
      tester.getSemantics(_said('out')).label,
      'New, Les Corbeaux, Yesterday, You’re no longer in this room',
    );
    semantics.dispose();
  });

  testWidgets('one is said in the singular, twelve are counted to the ear', (
    tester,
  ) async {
    final server = FakeNotices()..add('1');
    await _open(tester, server);
    expect(_name(tester), 'Notifications, 1 nouvelle');
    for (var i = 2; i <= 12; i++) {
      server.add('$i');
    }
    await _lifecycle(tester, [..._away, ..._back]);
    await tester.pumpAndSettle();
    expect(_name(tester), 'Notifications, 12 nouvelles');
    expect(find.text('9+'), findsOneWidget);
  });

  group('displayed also means seen:', () {
    testWidgets('nothing is marked by the page behind another one', (
      tester,
    ) async {
      final server = FakeNotices();
      await _open(tester, server, at: AppPaths.notifications);
      await _tap(tester, nav('rooms'));
      server.add('late');
      await _lifecycle(tester, [..._away, ..._back]);
      await tester.pumpAndSettle();
      expect(_name(tester), 'Notifications, 1 nouvelle');
      expect(server.marked, isEmpty);
    });

    testWidgets('nor by an answer that comes once the page is left', (
      tester,
    ) async {
      final server = FakeNotices();
      await _open(tester, server);
      server.add('late');
      final hold = server.holdList = Completer();
      await _tap(tester, _bell);
      await _tap(tester, nav('rooms'));
      hold.complete();
      await tester.pumpAndSettle();
      expect(server.marked, isEmpty);
      expect(_name(tester), 'Notifications, 1 nouvelle');
    });

    testWidgets('nor while the app is behind; then on the way back', (
      tester,
    ) async {
      final server = FakeNotices();
      await _open(tester, server);
      server.add('late');
      final hold = server.holdList = Completer();
      await _tap(tester, _bell);
      await _lifecycle(tester, _away);
      hold.complete();
      await tester.pump(const Duration(seconds: 1));
      expect(server.marked, isEmpty);
      // Still drawn, but behind something else.
      await _lifecycle(tester, _back.take(2).toList());
      await tester.pump(const Duration(seconds: 1));
      expect(server.marked, isEmpty);
      await _lifecycle(tester, [_back.last]);
      await tester.pumpAndSettle();
      expect(server.marked, [
        {'late'},
      ]);
      expect(_new, findsOneWidget);
    });

    testWidgets('one that comes later is marked once it is there', (
      tester,
    ) async {
      final server = FakeNotices()..add('first');
      await _open(tester, server, at: AppPaths.notifications);
      server.add('second');
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(server.marked, [
        {'first'},
        {'second'},
      ]);
      expect(_new, findsNWidgets(2));
    });
  });

  testWidgets('a marking that fails is silent, and made at the next visit', (
    tester,
  ) async {
    final server = _three()..markFails = const DataFailure(FailureKind.server);
    await _open(tester, server);
    await _tap(tester, _bell);
    expect(find.text(_fr.notificationsUnavailable.toUpperCase()), findsNothing);
    expect(_name(tester), 'Notifications', reason: 'no number on its page');
    // Not again and again.
    expect(server.marked.length, lessThanOrEqualTo(2));
    await _tap(tester, nav('rooms'));
    expect(_name(tester), 'Notifications, 2 nouvelles');
    server
      ..markFails = null
      ..marked.clear();
    await _tap(tester, _bell);
    expect(_new, findsNWidgets(2));
    expect(server.marked, [
      {'lead', 'out'},
    ]);
    await _tap(tester, nav('rooms'));
    expect(_name(tester), 'Notifications');
  });

  testWidgets('a list asked for before the marking does not undo it', (
    tester,
  ) async {
    final server = _three();
    await _open(tester, server);
    final hold = server.holdList = Completer();
    await _tap(tester, _bell);
    expect(server.marked, hasLength(1));
    await _tap(tester, nav('rooms'));
    expect(_name(tester), 'Notifications');
    hold.complete();
    await tester.pumpAndSettle();
    expect(_name(tester), 'Notifications');
  });

  testWidgets('an answer older than the last one is ignored', (tester) async {
    final server = FakeNotices();
    await _open(tester, server);
    final hold = server.holdList = Completer();
    await _lifecycle(tester, [..._away, ..._back]);
    server.add('new');
    await _lifecycle(tester, [..._away, ..._back]);
    await tester.pumpAndSettle();
    expect(_name(tester), 'Notifications, 1 nouvelle');
    hold.complete();
    await tester.pumpAndSettle();
    expect(_name(tester), 'Notifications, 1 nouvelle');
  });

  group('without the server part, or without an answer:', () {
    testWidgets('no number, no message, one try at each return', (
      tester,
    ) async {
      final server = FakeNotices()
        ..listFails = const DataFailure(FailureKind.unexpected);
      final session = await _open(tester, server);
      expect(_name(tester), 'Notifications');
      expect(find.byType(NotificationsScreen), findsNothing);
      expect(heading(tester), _fr.shellRooms);
      expect(server.reads, 1);
      await tester.pump(const Duration(minutes: 5));
      expect(server.reads, 1);
      await _lifecycle(tester, [..._away, ..._back]);
      await tester.pumpAndSettle();
      expect(server.reads, 2);
      expect(session.currentMemberId, Fx.phil);
    });

    testWidgets('the last number and the last list stay', (tester) async {
      final server = _three();
      await _open(tester, server);
      server.listFails = const DataFailure(FailureKind.offline);
      await _lifecycle(tester, [..._away, ..._back]);
      await tester.pumpAndSettle();
      expect(_name(tester), 'Notifications, 2 nouvelles');
      await _tap(tester, _bell);
      expect(_row('lead'), findsOneWidget);
      expect(
        find.text(_fr.notificationsUnavailable.toUpperCase()),
        findsNothing,
      );
    });

    testWidgets('trying again keeps the focus, then gives it to the page', (
      tester,
    ) async {
      final server = _three()
        ..listFails = const DataFailure(FailureKind.offline);
      await _open(tester, server, at: AppPaths.notifications);
      expect(
        find.text(_fr.notificationsUnavailable.toUpperCase()),
        findsOneWidget,
      );
      expect(find.text(_fr.loadErrorRetry), findsOneWidget);
      while (!tester
          .widget<FilledButton>(find.byType(FilledButton))
          .hasFocusIn(tester)) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      final hold = server.holdList = Completer();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.text(_fr.loadingLabel), findsOneWidget);
      hold.complete();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byType(FilledButton))
            .hasFocusIn(tester),
        isTrue,
      );
      server.listFails = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_row('lead'), findsOneWidget);
      expect(focusedLabel(), 'notifications-head');
      expect(
        find.byWidgetPredicate((w) => w is TiedFocusRingBox && w.visible),
        findsOneWidget,
      );
      // Then its first row that leads somewhere.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(location(tester), AppPaths.room(Fx.nousDeux));
    });

    testWidgets('each failure is read out, the second one too', (tester) async {
      final semantics = tester.ensureSemantics();
      final server = _three()
        ..listFails = const DataFailure(FailureKind.offline);
      await _open(tester, server, at: AppPaths.notifications);
      // In the tree a screen reader gets.
      final said = find.semantics.byLabel(_fr.notificationsUnavailable);
      expect(said.evaluate().single.flagsCollection.isLiveRegion, isTrue);
      final hold = server.holdList = Completer();
      await tester.tap(find.text(_fr.loadErrorRetry));
      await tester.pump();
      expect(said, findsNothing);
      hold.complete();
      await tester.pumpAndSettle();
      expect(said.evaluate().single.flagsCollection.isLiveRegion, isTrue);
      semantics.dispose();
    });

    testWidgets('an expired session asks to sign in, even over a list', (
      tester,
    ) async {
      final server = _three();
      // The real way out: the page signs out, and the app follows.
      final auth = FixtureAuthClient(signedInAs: Fx.phil);
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: AppPaths.rooms,
        auth: auth,
        overrides: [notificationsRepositoryProvider.overrideWithValue(server)],
      );
      server.listFails = const DataFailure(FailureKind.authExpired);
      await _tap(tester, _bell);
      expect(auth.currentMemberId, Fx.phil);
      expect(find.text(_fr.loadErrorRetry), findsNothing);
      await _tap(tester, find.text(_fr.errorSignInAgain));
      expect(auth.currentMemberId, isNull);
      expect(location(tester), startsWith(AppPaths.signIn));
    });
  });

  testWidgets('nothing yet', (tester) async {
    await _open(tester, FakeNotices(), at: AppPaths.notifications);
    expect(find.text(_fr.notificationsNone.toUpperCase()), findsOneWidget);
  });

  testWidgets('marking holds nothing: a room, another page, signing out', (
    tester,
  ) async {
    final server = _three();
    final hold = server.holdMark = Completer();
    final session = await _open(tester, server, at: AppPaths.notifications);
    await _tap(tester, _row('lead'));
    expect(location(tester), AppPaths.room(Fx.nousDeux));
    await _tap(tester, nav('discover'));
    expect(location(tester), AppPaths.discover);
    session.signOut();
    await tester.pumpAndSettle();
    expect(location(tester), startsWith(AppPaths.signIn));
    hold.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('nothing goes from one person to the next:', () {
    testWidgets('neither the list nor an answer on its way', (tester) async {
      final server = _three();
      final session = await _open(tester, server);
      expect(_name(tester), 'Notifications, 2 nouvelles');
      final late = server.holdList = Completer();
      await _lifecycle(tester, [..._away, ..._back]);
      session.signOut();
      await tester.pumpAndSettle();
      server.rows = [];
      session.signIn(Fx.lina);
      await tester.pumpAndSettle();
      expect(_name(tester), 'Notifications');
      late.complete();
      await tester.pumpAndSettle();
      expect(_name(tester), 'Notifications');
    });

    testWidgets('nor when the person changes at once', (tester) async {
      final server = _three();
      final marking = server.holdMark = Completer();
      final session = await _open(tester, server, at: AppPaths.notifications);
      server.rows = [];
      session.signIn(Fx.lina);
      await tester.pumpAndSettle();
      expect(_row('lead'), findsNothing);
      marking.complete();
      await tester.pumpAndSettle();
      expect(find.text(_fr.notificationsNone.toUpperCase()), findsOneWidget);
    });
  });

  group('the way back from a room', () {
    final toNotifications = find.text(
      _fr.shellBackLink(_fr.notificationsTitle),
    );
    final toRooms = find.text(_fr.shellBackLink(_fr.shellRooms));

    testWidgets('opened here leads here, also from its members', (
      tester,
    ) async {
      await _open(tester, _three(), at: AppPaths.notifications);
      await _tap(tester, _row('lead'));
      expect(toNotifications, findsOneWidget);
      expect(
        find.bySemanticsLabel(_fr.shellBackToNotifications),
        findsOneWidget,
      );
      await tester.binding.handlePushRoute(AppPaths.members(Fx.nousDeux));
      await tester.pumpAndSettle();
      await tester.binding.handlePushRoute(AppPaths.room(Fx.nousDeux));
      await tester.pumpAndSettle();
      await _tap(tester, toNotifications);
      expect(location(tester), AppPaths.notifications);
      // Another visit.
      expect(_new, findsNothing);
    });

    testWidgets('is forgotten by another tab, and by another room', (
      tester,
    ) async {
      await _open(tester, _three(), at: AppPaths.notifications);
      await _tap(tester, _row('lead'));
      await _tap(tester, nav('discover'));
      await _tap(tester, nav('rooms'));
      expect(location(tester), AppPaths.room(Fx.nousDeux));
      expect(toRooms, findsOneWidget);
      expect(toNotifications, findsNothing);

      await _tap(tester, _bell);
      await _tap(tester, _row('lead'));
      expect(toNotifications, findsOneWidget);
      await tester.binding.handlePushRoute(AppPaths.room(Fx.lesCorbeaux));
      await tester.pumpAndSettle();
      expect(toRooms, findsOneWidget);
      expect(toNotifications, findsNothing);
    });

    testWidgets('is not the one of the next person', (tester) async {
      final session = await _open(tester, _three(), at: AppPaths.notifications);
      await _tap(tester, _row('lead'));
      expect(toNotifications, findsOneWidget);
      session.signIn(Fx.lina);
      await tester.pumpAndSettle();
      expect(location(tester), AppPaths.room(Fx.nousDeux));
      expect(toNotifications, findsNothing);
      expect(toRooms, findsOneWidget);
    });

    testWidgets('is the one of Android too', (tester) async {
      await _open(tester, _three(), at: AppPaths.notifications);
      await _tap(tester, _row('lead'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(location(tester), AppPaths.notifications);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  testWidgets('the bell is reached with the keyboard, just before the avatar', (
    tester,
  ) async {
    await _open(tester, _three());
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focusedLabel(), 'nav-notifications');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(location(tester), AppPaths.notifications);
    expect(focusedLabel(), 'nav-notifications');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focusedLabel(), 'nav-profile');
  });

  testWidgets('a long list without a room to open scrolls with the keyboard', (
    tester,
  ) async {
    final server = FakeNotices();
    for (var i = 0; i < 15; i++) {
      server.add('$i');
    }
    await _open(tester, server, size: const Size(1280, 800));
    await _tap(tester, _bell);
    for (var i = 0; focusedLabel() != 'notifications-head'; i++) {
      expect(i, lessThan(20));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    final before = tester.getTopLeft(_row('3')).dy;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_row('3')).dy, lessThan(before));
  });

  for (final scale in [1.0, 1.1, 1.25, 1.5, 2.0]) {
    testWidgets('beside the count, the rail keeps its word whole x$scale', (
      tester,
    ) async {
      final server = FakeNotices();
      for (var i = 0; i < 12; i++) {
        server.add('$i');
      }
      await _open(
        tester,
        server,
        size: const Size(1800, 1000),
        textScale: scale,
      );
      final word = tester.renderObject<RenderParagraph>(
        find.descendant(of: _bell, matching: find.text(_fr.notificationsTitle)),
      );
      expect(
        word.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 13),
        ),
        hasLength(1),
      );
    });
  }

  for (final (size, scale) in [
    (const Size(320, 640), 2.0),
    (const Size(390, 844), 1.0),
    (const Size(1000, 800), 1.0),
    (const Size(1280, 800), 1.0),
  ]) {
    testWidgets('fits and can be touched and read at ${size.width} x$scale', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final server = _three()
        ..rows[0] = (
          id: 'lead',
          kind: NotificationKind.becameCreator,
          roomName: 'Les amis de la fac et du vendredi soir',
          roomId: Fx.nousDeux,
          at: DateTime.now(),
          read: false,
        );
      for (var i = 0; i < 9; i++) {
        server.add('more-$i');
      }
      await _open(tester, server, size: size, textScale: scale);
      expect(find.text('9+'), findsOneWidget);
      expect(tester.widget<Material>(_bell).clipBehavior, Clip.none);
      expect(tester.takeException(), isNull);
      expect(touchProblems(tester), isEmpty);
      await _tap(tester, _bell);
      expect(tester.takeException(), isNull);
      expect(touchProblems(tester), isEmpty);
      expect(await readingProblems(tester), isEmpty);
      expect(heading(tester), _fr.notificationsTitle);
      // On one line, whatever the size of the text.
      final title = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text(_fr.notificationsTitle.toUpperCase()),
          matching: find.byType(RichText),
        ),
      );
      expect(
        title.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 13),
        ),
        hasLength(1),
      );
      final page = tester.getRect(find.byType(NotificationsScreen));
      expect(
        tester.getRect(find.text(_fr.notificationsTitle.toUpperCase())).right,
        lessThanOrEqualTo(page.right),
      );
      expect(_en.notificationsTitle, isNotEmpty);
      semantics.dispose();
    });
  }
}

extension on FilledButton {
  /// Whether the button on screen has the focus.
  bool hasFocusIn(WidgetTester tester) => Focus.of(
    tester.element(
      find.descendant(
        of: find.byType(FilledButton),
        matching: find.byType(InkWell),
      ),
    ),
  ).hasFocus;
}

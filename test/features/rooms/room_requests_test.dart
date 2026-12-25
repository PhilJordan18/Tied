import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/join_requests_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final _keep = find.byKey(const ValueKey('sheet-keep'));
final _confirm = find.byKey(const ValueKey('sheet-confirm'));
final _create = find.byKey(const ValueKey('link-create'));
final _endLink = find.byKey(const ValueKey('requests-end-link'));
final _retry = find.widgetWithText(FilledButton, fr.loadErrorRetry);
Finder _accept(String name) => find.byKey(ValueKey('request-accept-ask-$name'));
Finder _refuse(String name) => find.byKey(ValueKey('request-refuse-ask-$name'));

FakeServer _server({
  List<String> asks = const ['Noah', 'Sami'],
  bool live = true,
  MemberRole role = MemberRole.creator,
}) {
  final server = FakeServer()
    ..addRoom('r1', 'Les Corbeaux', role: role, others: 1);
  if (live) server.createLink('r1');
  return server..asked('r1', asks);
}

Future<void> _open(
  WidgetTester tester,
  FakeServer server, {
  String location = '/rooms/r1',
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
}) => pumpApp(
  tester,
  language: language,
  location: location,
  session: MemorySessionGate(server.viewer),
  size: size,
  textScale: textScale,
  overrides: [
    roomsRepositoryProvider.overrideWithValue(server),
    invitationsRepositoryProvider.overrideWithValue(server),
    joinRequestsRepositoryProvider.overrideWithValue(server),
    roomTitlesAvailableProvider.overrideWithValue(false),
  ],
);

Future<void> _press(WidgetTester tester, Finder finder) async {
  // A tap right after the names moved is not taken.
  await tester.pump(const Duration(milliseconds: 500));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

KnotPose _pose(WidgetTester tester) =>
    tester.widget<TiedKnot>(find.byType(TiedKnot)).pose.value;

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('accepting ties the person in, with no question', (tester) async {
    final server = _server();
    await _open(tester, server);
    expect(find.text('2 demandes'), findsOneWidget);
    expect(_pose(tester).asking, closeTo(0.3, 0.001));
    expect(_pose(tester).asker, 'N');
    expect(_pose(tester).people, 1);
    await _press(tester, _accept('Noah'));
    expect(server.answers, [(id: 'ask-Noah', accept: true, name: 'Noah')]);
    expect(find.text('1 demande'), findsOneWidget);
    expect(_accept('Noah'), findsNothing);
    expect(_pose(tester).people, 2);
    expect(_pose(tester).asker, 'S');
    await _press(tester, _accept('Sami'));
    expect(find.text('1 demande'), findsNothing);
    expect(_pose(tester).people, 3);
    expect(_pose(tester).asking, 0);
    expect(find.text('Lien ouvert jusqu’au 29 déc.'), findsOneWidget);
    expect(
      tester.widget<ButtonStyleButton>(_create).focusNode!.hasFocus,
      isTrue,
    );
  });

  testWidgets('refusing asks first: keeping or closing sends nothing', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    await _press(tester, _refuse('Noah'));
    expect(find.text('REFUSER NOAH\u202f?'), findsOneWidget);
    expect(find.text(fr.requestRefuseBody('Noah')), findsOneWidget);
    expect(tester.widget<FilledButton>(_keep).autofocus, isTrue);
    await _press(tester, _keep);
    expect(server.answers, isEmpty);
    await _press(tester, _refuse('Noah'));
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(_keep, findsNothing);
    expect(server.answers, isEmpty);
    expect(find.text('2 demandes'), findsOneWidget);
    await _press(tester, _refuse('Noah'));
    await _press(tester, _confirm);
    expect(server.answers, [(id: 'ask-Noah', accept: false, name: 'Noah')]);
    expect(_refuse('Noah'), findsNothing);
    expect(_refuse('Sami'), findsOneWidget);
    expect(server.all['r1']!.members, hasLength(2));
  });

  testWidgets('one answer at a time, and two taps send one', (tester) async {
    final server = _server()..holds['answer'] = Completer();
    await _open(tester, server);
    await tester.ensureVisible(_accept('Noah'));
    await tester.tap(_accept('Noah'));
    await tester.tap(_accept('Noah'));
    await tester.pump();
    expect(find.text(fr.requestAnswering), findsOneWidget);
    for (final other in [_accept('Sami'), _refuse('Sami'), _refuse('Noah')]) {
      expect(tester.widget<OutlinedButton>(other).onPressed, isNull);
    }
    server.holds.remove('answer')!.complete();
    await tester.pumpAndSettle();
    expect(server.answers, hasLength(1));
  });

  testWidgets('a failure keeps the request, and the button sends the same '
      'answer', (tester) async {
    final server = _server();
    server.failures['answer'] = const DataFailure(FailureKind.offline);
    await _open(tester, server);
    await _press(tester, _accept('Noah'));
    expect(find.text(fr.requestNotAcceptedTitle('Noah')), findsOneWidget);
    expect(find.text(fr.errorOffline), findsOneWidget);
    expect(_accept('Noah'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'request-problem');
    server.failures.clear();
    await _press(tester, _retry);
    expect(server.answers, hasLength(2));
    expect(server.answers.toSet(), hasLength(1));
    expect(find.text(fr.requestNotAcceptedTitle('Noah')), findsNothing);
    expect(_accept('Noah'), findsNothing);
  });

  group('with no network at all, the room stays on screen', () {
    void cut(FakeServer server, [FailureKind kind = FailureKind.offline]) {
      for (final call in [
        'answer',
        'waiting',
        'room',
        'members',
        'rooms',
        'newest',
      ]) {
        server.failures[call] = DataFailure(kind);
      }
    }

    testWidgets('after an answer, with its reason', (tester) async {
      final server = _server();
      await _open(tester, server);
      cut(server);
      await _press(tester, _accept('Noah'));
      expect(_create, findsOneWidget);
      expect(find.text(fr.requestNotAcceptedTitle('Noah')), findsOneWidget);
      server.failures.clear();
      await _press(tester, _retry);
      expect(find.text(fr.requestNotAcceptedTitle('Noah')), findsNothing);
      expect(_pose(tester).people, 2);
    });

    testWidgets('after pulling the page down', (tester) async {
      final server = _server();
      await _open(tester, server);
      cut(server);
      await tester.fling(find.byType(TiedKnot), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(_create, findsOneWidget);
      expect(find.text(fr.requestsLoadError), findsOneWidget);
    });

    for (final kind in [FailureKind.authExpired, FailureKind.notFound]) {
      testWidgets('but not after ${kind.name}', (tester) async {
        final server = _server();
        await _open(tester, server);
        cut(server, kind);
        await tester.fling(find.byType(TiedKnot), const Offset(0, 400), 1000);
        await tester.pumpAndSettle();
        expect(_create, findsNothing);
      });
    }
  });

  testWidgets('an answer taken although its reply was lost: no failure is '
      'left', (tester) async {
    final server = _server();
    server.failures['answer'] = const DataFailure(FailureKind.timeout);
    await _open(tester, server);
    server.take(server.asks['r1']!.first, accept: true);
    await _press(tester, _accept('Noah'));
    expect(find.text(fr.requestNotAcceptedTitle('Noah')), findsNothing);
    expect(find.text('1 demande'), findsOneWidget);
    expect(_pose(tester).people, 2);
  });

  testWidgets('a name that changed accepts nobody and shows the new one', (
    tester,
  ) async {
    final server = _server(asks: ['Noah']);
    await _open(tester, server);
    server.asks['r1'] = [
      const JoinRequest(id: 'ask-Noah', displayName: 'Nathan'),
    ];
    await _press(tester, _accept('Noah'));
    expect(find.text(fr.requestNameChangedTitle('Noah')), findsOneWidget);
    expect(find.text('Nathan'), findsOneWidget);
    expect(server.all['r1']!.members, hasLength(2));
    await _press(tester, _accept('Noah'));
    expect(server.answers.last.name, 'Nathan');
    expect(find.text(fr.requestNameChangedTitle('Noah')), findsNothing);
    expect(server.all['r1']!.members, hasLength(3));
  });

  testWidgets('a request closed meanwhile says so', (tester) async {
    final server = _server(asks: ['Noah']);
    await _open(tester, server);
    server.asks.clear();
    await _press(tester, _accept('Noah'));
    expect(find.text(fr.requestClosedTitle('Noah')), findsOneWidget);
    expect(_accept('Noah'), findsNothing);
  });

  testWidgets('a list that cannot be read says so; the rest of the room '
      'works', (tester) async {
    final server = _server();
    server.failures['waiting'] = const DataFailure(FailureKind.server);
    await _open(tester, server);
    expect(find.text(fr.requestsLoadError), findsOneWidget);
    await _press(tester, _create);
    expect(find.textContaining(fr.requestsCloseUnknown), findsOneWidget);
    await _press(tester, _keep);
    server.failures.clear();
    server.holds['waiting'] = Completer();
    await tester.ensureVisible(_retry);
    await tester.tap(_retry);
    await tester.pump();
    expect(find.text(fr.loadingLabel), findsOneWidget);
    server.holds.remove('waiting')!.complete();
    await tester.pumpAndSettle();
    expect(find.text('2 demandes'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'requests');
  });

  testWidgets('a member sees no request and asks for none', (tester) async {
    final server = _server(role: MemberRole.member);
    await _open(tester, server);
    expect(find.text('2 demandes'), findsNothing);
    expect(server.calls, isNot(contains('waiting')));
  });

  for (final (count, line) in [
    (0, null),
    (1, '1\u00a0demande en attente se fermera aussi.'),
    (2, '2\u00a0demandes en attente se fermeront aussi.'),
  ]) {
    testWidgets('ending or replacing a link with $count waiting', (
      tester,
    ) async {
      final asks = ['Noah', 'Sami'].take(count).toList();
      final server = _server(asks: asks);
      await _open(tester, server, location: '/rooms/r1/members');
      await _press(tester, find.widgetWithText(OutlinedButton, fr.linkEnd));
      expect(find.text([fr.linkEndBody, ?line].join(' ')), findsOneWidget);
      await _press(tester, _keep);
      await _press(tester, _create);
      expect(find.text([fr.linkReplaceBody, ?line].join(' ')), findsOneWidget);
      await _press(tester, _keep);
      expect(server.asks['r1'], hasLength(count));
    });
  }

  testWidgets('ending the link from the requests closes them', (tester) async {
    final server = _server();
    await _open(tester, server);
    await _press(tester, _endLink);
    await _press(tester, _confirm);
    expect(server.links['r1']!.single.live, isFalse);
    expect(find.text('2 demandes'), findsNothing);
    expect(_pose(tester).asking, 0);
  });

  testWidgets('with no link left, a new one still asks before it closes '
      'requests', (tester) async {
    final server = _server(live: false);
    await _open(tester, server);
    expect(_endLink, findsNothing);
    await _press(tester, _create);
    expect(find.text('CRÉER UN NOUVEAU LIEN\u202f?'), findsOneWidget);
    expect(
      find.text(
        'Les membres restent. 2\u00a0demandes en attente se fermeront.',
      ),
      findsOneWidget,
    );
    expect(find.text('Garder les demandes'), findsOneWidget);
    await _press(tester, _keep);
    expect(server.links['r1'], isNull);
    await _press(tester, _create);
    await _press(tester, _confirm);
    expect(server.links['r1']!.single.live, isTrue);
    expect(heading(tester), fr.linkReadyTitle);
  });

  testWidgets('the Rooms tab counts them, and reads again when the app comes '
      'back', (tester) async {
    final server = _server();
    await _open(tester, server, location: '/rooms');
    expect(find.text('2 demandes'), findsOneWidget);
    server.asked('r1', ['Noah']);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('1 demande'), findsOneWidget);
    server.asked('r1', ['Noah', 'Sami', 'Inès']);
    await tester.fling(find.text('Les Corbeaux'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.text('3 demandes'), findsOneWidget);
    server.asked('r1', ['Noah']);
    await _press(tester, find.text('Les Corbeaux'));
    expect(find.text('1 demande'), findsOneWidget, reason: 'read again');
  });

  testWidgets('pulling the page of the room reads who asks', (tester) async {
    final server = _server(asks: []);
    await _open(tester, server);
    server.asked('r1', ['Noah']);
    await tester.fling(find.byType(TiedKnot), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.text('1 demande'), findsOneWidget);
  });

  for (final (name, height) in [('short', 1400.0), ('long', 480.0)]) {
    testWidgets(
      'a $name page pulled down reads the room again and comes back',
      (tester) async {
        final server = _server();
        await _open(tester, server, size: Size(390, height));
        final page = Scrollable.of(
          tester.element(find.byKey(const ValueKey('room-members'))),
        ).position;
        expect(page.maxScrollExtent, height == 480 ? isPositive : 0);
        server.calls.clear();
        await tester.fling(find.byType(TiedKnot), const Offset(0, 400), 1000);
        await tester.pumpAndSettle();
        expect(server.calls, contains('room'));
        expect(page.pixels, 0);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets('by keyboard: the focus stays with the requests', (tester) async {
    final server = _server();
    await _open(tester, server);
    for (var i = 0; i < 20; i++) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused != null &&
          find
              .descendant(
                of: _accept('Noah'),
                matching: find.byElementPredicate((e) => e == focused),
                matchRoot: true,
              )
              .evaluate()
              .isNotEmpty) {
        break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(server.answers.single.accept, isTrue);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'requests');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(server.answers, hasLength(1), reason: 'Enter again answers nobody');
  });

  testWidgets('a second tap does not accept the next person', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final server = _server();
    await _open(tester, server);
    final at = tester.getCenter(_accept('Noah'));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    await tester.tap(_accept('Sami'));
    await tester.pumpAndSettle();
    expect(server.answers.map((answer) => answer.name), ['Noah']);
    await _press(tester, _accept('Sami'));
    expect(server.answers, hasLength(2));
  });

  testWidgets('someone asks while the question is open: it is asked again', (
    tester,
  ) async {
    final server = _server(asks: []);
    await _open(tester, server, location: '/rooms/r1/members');
    await _press(tester, find.widgetWithText(OutlinedButton, fr.linkEnd));
    expect(find.text(fr.linkEndBody), findsOneWidget);
    server.asked('r1', ['Noah']);
    await _press(tester, _confirm);
    expect(find.textContaining(fr.requestsCloseToo(1)), findsOneWidget);
    expect(server.calls, isNot(contains('revoke')));
    await _press(tester, _confirm);
    expect(server.calls, contains('revoke'));
  });

  testWidgets('changing one’s mind while the sheet slides sends nothing and '
      'leaves the page there', (tester) async {
    final server = _server();
    await _open(tester, server);
    await _press(tester, _refuse('Noah'));
    await tester.tap(_confirm);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(_keep);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(server.answers, isEmpty);
    expect(find.text('2 demandes'), findsOneWidget);
  });

  testWidgets('the end of an answer leaves the focus in a sheet opened '
      'meanwhile', (tester) async {
    final server = _server()..holds['answer'] = Completer();
    await _open(tester, server);
    await tester.tap(_accept('Noah'));
    await tester.pump();
    await tester.ensureVisible(_create);
    await tester.tap(_create);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    server.holds.remove('answer')!.complete();
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text(fr.linkKeep))).hasFocus, isTrue);
  });

  testWidgets('leaving before the answer: the Rooms tab is right all the '
      'same', (tester) async {
    final server = _server()..holds['answer'] = Completer();
    await _open(tester, server);
    await tester.tap(_accept('Noah'));
    await tester.pump();
    await tester.tap(find.text('‹ Salons'));
    await tester.pumpAndSettle();
    server.holds.remove('answer')!.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 demande'), findsOneWidget);
  });

  for (final language in AppLanguage.values) {
    testWidgets('$language, 320 px at 200 %, long names', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(asks: ['Marie-Antoinette de la Tour', 'Noah']);
      final labels = l10nOf(language);
      await _open(
        tester,
        server,
        language: language,
        size: const Size(320, 700),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      expect(
        find.bySemanticsLabel(labels.requestAcceptSpoken('Noah')),
        findsOneWidget,
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await _press(tester, _refuse('Noah'));
      expect(tester.takeException(), isNull);
      await _press(tester, _keep);
      handle.dispose();
    });
  }
}

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/screens/placeholder_screen.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_link.dart';
import 'package:tied/l10n/failure_text.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final _create = find.byKey(const ValueKey('link-create'));
final _copy = find.byKey(const ValueKey('link-copy'));
final _share = find.byKey(const ValueKey('link-share'));
final _end = find.widgetWithText(OutlinedButton, fr.linkEnd);
final _keep = find.byKey(const ValueKey('sheet-keep'));
final _confirm = find.byKey(const ValueKey('sheet-confirm'));

/// What was put in the clipboard.
List<String> _clipboard(WidgetTester tester, {bool refuse = false}) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        if (refuse) throw PlatformException(code: 'no');
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

Future<void> _open(
  WidgetTester tester,
  FakeServer server, {
  String location = '/rooms/r1',
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
  String publicAddress = 'https://tied.example',
  Future<void> Function(String, Rect?)? share,
}) => pumpApp(
  tester,
  language: language,
  location: location,
  session: MemorySessionGate(server.viewer),
  size: size,
  textScale: textScale,
  publicAddress: publicAddress,
  overrides: [
    roomsRepositoryProvider.overrideWithValue(server),
    invitationsRepositoryProvider.overrideWithValue(server),
    joinRequestsRepositoryProvider.overrideWithValue(server),
    shareLinkProvider.overrideWithValue(share),
  ],
);

FakeServer _server({MemberRole role = MemberRole.creator, int others = 0}) =>
    FakeServer()..addRoom('r1', 'Les Corbeaux', role: role, others: others);

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Every text on screen, and every label a screen reader hears.
String _everything(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(find.byType(Text)))
    '${text.data} ${text.semanticsLabel}',
  tester.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode
      ?.toStringDeep(),
].join('\n');

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('create, copy, go back: the room says the link is open', (
    tester,
  ) async {
    final copied = _clipboard(tester);
    final server = _server();
    await _open(tester, server);
    expect(find.text(fr.roomAlone), findsOneWidget);
    await _press(tester, _create);
    expect(heading(tester), fr.linkReadyTitle);
    expect(
      find.text('Un seul lien pour tous, jusqu’au 29 déc.'),
      findsOneWidget,
    );
    expect(_share, findsNothing, reason: 'no share sheet here');

    await _press(tester, _copy);
    expect(copied, ['https://tied.example/invite#secret-token-of-link1']);
    expect(find.text(fr.linkCopied), findsOneWidget);
    expect(_everything(tester), contains(fr.linkCopied));
    expect(
      tester.getSemantics(_copy),
      isSemantics(label: fr.linkCopied, isButton: true),
    );
    expect(find.bySemanticsLabel(RegExp('secret-token')), findsNothing);
    expect(_everything(tester), isNot(contains('secret-token')));
    expect(location(tester), '/rooms/r1', reason: 'never in an address');

    await _press(tester, find.bySemanticsLabel(fr.roomBack('Les Corbeaux')));
    expect(heading(tester), 'Les Corbeaux');
    expect(find.text('Lien ouvert jusqu’au 29 déc.'), findsOneWidget);
  });

  testWidgets('sharing gives the same link to the share sheet', (tester) async {
    final shared = <String>[];
    await _open(
      tester,
      _server(),
      share: (link, from) async {
        expect(from, isNotNull, reason: 'an iPad needs where it comes from');
        shared.add(link);
      },
    );
    await _press(tester, _create);
    await _press(tester, _share);
    expect(shared, ['https://tied.example/invite#secret-token-of-link1']);
  });

  testWidgets('a refused copy says so and never claims "copied"', (
    tester,
  ) async {
    _clipboard(tester, refuse: true);
    await _open(tester, _server());
    await _press(tester, _create);
    await _press(tester, _copy);
    expect(find.text(fr.linkNotCopiedTitle), findsOneWidget);
    expect(find.text(fr.linkCopied), findsNothing);
  });

  testWidgets('two quick presses send one call', (tester) async {
    final server = _server();
    final hold = server.holds['create'] = Completer();
    await _open(tester, server);
    await tester.tap(_create);
    await tester.tap(_create);
    await tester.pump();
    await tester.pump();
    expect(find.text(fr.linkCreating), findsOneWidget);
    await tester.tap(_create, warnIfMissed: false);
    hold.complete();
    await tester.pumpAndSettle();
    expect(server.calls.where((call) => call == 'create'), hasLength(1));
  });

  for (final path in ['/rooms/r1', '/rooms/r1/members']) {
    testWidgets('a live link is replaced only after a yes ($path)', (
      tester,
    ) async {
      final server = _server(others: 1)..createLink('r1');
      await _open(tester, server, location: path);
      await _press(tester, _create);
      expect(find.text(fr.linkReplaceBody), findsOneWidget);
      await _press(tester, _keep);
      expect(server.calls, isNot(contains('create')));
      await _press(tester, _create);
      await _press(tester, _confirm);
      expect(heading(tester), fr.linkReadyTitle);
      expect(server.links['r1']!.map((link) => link.live), [true, false]);
    });
  }

  testWidgets('a link created on another device is seen before it is '
      'ended', (tester) async {
    final server = _server();
    await _open(tester, server);
    server.createLink('r1');
    await _press(tester, _create);
    expect(find.text(fr.linkReplaceBody), findsOneWidget);
  });

  testWidgets('the link is ended after a yes, and nobody leaves', (
    tester,
  ) async {
    final server = _server(others: 2)..createLink('r1');
    await _open(tester, server, location: '/rooms/r1/members');
    expect(find.text(fr.linkActive), findsOneWidget);
    await _press(tester, _end);
    expect(find.text(fr.linkEndBody), findsOneWidget);
    await _press(tester, _keep);
    expect(server.calls, isNot(contains('revoke')));

    await _press(tester, _end);
    await _press(tester, _confirm);
    expect(find.text(fr.linkNone), findsOneWidget);
    expect(_end, findsNothing);
    expect(find.text('Ami 0'), findsOneWidget);
    expect(find.text('Ami 1'), findsOneWidget);
  });

  testWidgets('a link that could not be ended still shows as active', (
    tester,
  ) async {
    final server = _server()..createLink('r1');
    await _open(tester, server, location: '/rooms/r1/members');
    server.failures['revoke'] = const DataFailure(FailureKind.offline);
    await _press(tester, _end);
    await _press(tester, _confirm);
    expect(find.text(fr.linkNotEndedTitle), findsOneWidget);
    expect(find.textContaining(fr.linkNotEndedBody), findsOneWidget);
    expect(find.text(fr.errorNotSavedTitle), findsNothing);
    expect(Focus.of(tester.element(find.text(fr.linkEnd))).hasFocus, isTrue);
    expect(find.text(fr.linkActive), findsOneWidget);
    expect(find.text(fr.loadErrorRetry), findsNothing);
  });

  for (final kind in FailureKind.values) {
    testWidgets('creating fails as ${kind.name}', (tester) async {
      final server = _server()..failures['create'] = DataFailure(kind);
      await _open(tester, server);
      await _press(tester, _create);
      expect(find.text(fr.linkNotCreatedTitle), findsOneWidget);
      expect(find.text(failureText(fr, DataFailure(kind))), findsOneWidget);
      expect(
        find.text(fr.errorSignInAgain),
        kind == FailureKind.authExpired ? findsOneWidget : findsNothing,
      );
      expect(server.calls.where((call) => call == 'create'), hasLength(1));
      server.failures.clear();
      await _press(tester, _create);
      expect(heading(tester), fr.linkReadyTitle);
    });
  }

  testWidgets('an answer that was lost: the page says that the link exists', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    final hold = server.holds['create'] = Completer();
    await tester.tap(_create);
    await tester.pump();
    await tester.pump();
    hold.completeError(const DataFailure(FailureKind.timeout));
    await tester.pumpAndSettle();
    expect(find.text(fr.linkLostTitle), findsOneWidget);
    expect(find.text(fr.linkNotCreatedTitle), findsNothing);
    expect(find.text(fr.loadErrorRetry), findsNothing);
    expect(find.widgetWithText(FilledButton, fr.roomInvite), findsOneWidget);
  });

  testWidgets('another room never shows the link of this one', (tester) async {
    final server = _server()..addRoom('r2', 'Ciné');
    await _open(tester, server);
    await _press(tester, _create);
    GoRouter.of(tester.element(_copy)).go('/rooms/r2');
    await tester.pumpAndSettle();
    expect(heading(tester), 'Ciné');
    expect(_copy, findsNothing);
  });

  testWidgets('a link replaced from the members page is not offered by the '
      'room page under it', (tester) async {
    final server = _server();
    final hold = server.holds['create'] = Completer();
    await _open(tester, server);
    await tester.tap(_create);
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('room-members')));
    await tester.pump(const Duration(seconds: 1));
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text(fr.linkActive), findsOneWidget);
    await _press(tester, _create);
    await _press(tester, _confirm);
    await _press(tester, find.bySemanticsLabel(fr.membersBack));
    await _press(tester, find.bySemanticsLabel(fr.roomBack('Les Corbeaux')));
    expect(heading(tester), fr.linkEndedTitle);
    expect(_copy, findsNothing);
  });

  /// What the page says when the link could not be read.
  void unknown() {
    expect(find.text(fr.linkUnknownTitle), findsOneWidget);
    expect(find.text(fr.linkNone), findsNothing);
    expect(find.text(fr.linkActive), findsNothing);
  }

  testWidgets('a link replaced elsewhere is the one that is ended', (
    tester,
  ) async {
    final server = _server()..createLink('r1');
    await _open(tester, server, location: '/rooms/r1/members');
    server.createLink('r1');
    await _press(tester, _end);
    await _press(tester, _confirm);
    expect(server.links['r1']!.any((link) => link.live), isFalse);
    expect(find.text(fr.linkNone), findsOneWidget);
  });

  testWidgets('a link replaced while the question is open: the page says that '
      'another one is active', (tester) async {
    final server = _server()..createLink('r1');
    await _open(tester, server, location: '/rooms/r1/members');
    await _press(tester, _end);
    server.createLink('r1');
    await _press(tester, _confirm);
    expect(find.text(fr.linkOtherTitle), findsOneWidget);
    expect(find.text(fr.linkActive), findsOneWidget);
    await _press(tester, _end);
    await _press(tester, _confirm);
    expect(find.text(fr.linkOtherTitle), findsNothing);
    expect(find.text(fr.linkNone), findsOneWidget);
  });

  testWidgets('created, then the network drops: the members page does not say '
      'that there is no link', (tester) async {
    final server = _server();
    await _open(tester, server, location: '/rooms/r1/members');
    final hold = server.holds['create'] = Completer();
    await tester.tap(_create);
    await tester.pump();
    await tester.pump();
    server.failures['newest'] = const DataFailure(FailureKind.offline);
    hold.complete();
    await tester.pumpAndSettle();
    expect(heading(tester), fr.linkReadyTitle);
    await _press(tester, find.bySemanticsLabel(fr.membersBack));
    unknown();

    server.failures.clear();
    await _press(tester, find.text(fr.loadErrorRetry));
    expect(find.text(fr.linkActive), findsOneWidget);
  });

  testWidgets('nothing to end any more: no question, and the page says so', (
    tester,
  ) async {
    final server = _server()..createLink('r1');
    await _open(tester, server, location: '/rooms/r1/members');
    await server.revoke('link1');
    await _press(tester, _end);
    expect(_confirm, findsNothing);
    expect(find.text(fr.linkNone), findsOneWidget);
  });

  testWidgets('an ending whose answer was lost: the page says that it is '
      'done', (tester) async {
    final server = _server()..createLink('r1');
    await _open(tester, server, location: '/rooms/r1/members');
    final hold = server.holds['revoke'] = Completer();
    await _press(tester, _end);
    await tester.tap(_confirm);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    hold.completeError(const DataFailure(FailureKind.timeout));
    await tester.pumpAndSettle();
    expect(find.text(fr.linkNone), findsOneWidget);
    expect(find.text(fr.linkNotEndedTitle), findsNothing);
  });

  testWidgets('ended, then the network drops: the page does not claim to know, '
      'on either page', (tester) async {
    final server = _server()..createLink('r1');
    await _open(tester, server, location: '/rooms/r1/members');
    await _press(tester, _end);
    server
      ..createLink('r1')
      ..failures['newest'] = const DataFailure(FailureKind.offline);
    await _press(tester, _confirm);
    unknown();
    await _press(tester, find.bySemanticsLabel(fr.roomBack('Les Corbeaux')));
    expect(find.textContaining('Lien ouvert'), findsNothing);
    expect(find.text(fr.linkUnknownTitle), findsOneWidget);
  });

  testWidgets('keeping the link leaves the focus on the button', (
    tester,
  ) async {
    final server = _server()..createLink('r1');
    await _open(tester, server, size: const Size(1280, 800));
    await _press(tester, _create);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_keep, findsNothing);
    expect(
      Focus.of(tester.element(find.text(fr.roomInvite))).hasPrimaryFocus,
      isTrue,
    );
  });

  testWidgets('a member is one stop with a name', (tester) async {
    await _open(tester, _server(), location: '/rooms/r1/members');
    expect(
      tester.getSemantics(find.text('Phil (toi)')),
      isSemantics(label: 'Phil (toi)\nA créé le salon', isFocusable: true),
    );
  });

  testWidgets('a long room name stays on one line over the knot', (
    tester,
  ) async {
    final server = FakeServer()..addRoom('r1', 'Les Corbeaux du dimanche ' * 4);
    await _open(tester, server, size: const Size(320, 640), textScale: 2);
    await _press(tester, _create);
    final link = find.descendant(
      of: find.byType(BackLink),
      matching: find.byType(Text),
    );
    expect(tester.getSize(link).height, lessThan(60));
  });

  group('a first call that lands late ends the link on screen', () {
    /// The first call is given up, the second one shows its link.
    Future<FakeServer> secondLink(WidgetTester tester) async {
      final server = _server()
        ..failures['create'] = const DataFailure(FailureKind.timeout);
      await _open(tester, server);
      await _press(tester, _create);
      server.failures.clear();
      await _press(tester, _create);
      expect(heading(tester), fr.linkReadyTitle);
      return server;
    }

    void noLongerOffered(WidgetTester tester) {
      expect(heading(tester), fr.linkEndedTitle);
      expect(_copy, findsNothing);
      expect(_share, findsNothing);
    }

    testWidgets('seen when the app comes back to the front, and a new link '
        'can be made', (tester) async {
      final server = await secondLink(tester);
      server.createLink('r1');
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      noLongerOffered(tester);

      await _press(tester, _create);
      await _press(tester, _confirm);
      expect(heading(tester), fr.linkReadyTitle);
    });

    testWidgets('seen right after the link is copied', (tester) async {
      _clipboard(tester);
      final server = await secondLink(tester);
      server.createLink('r1');
      await _press(tester, _copy);
      noLongerOffered(tester);
    });

    testWidgets('a check that fails changes nothing', (tester) async {
      _clipboard(tester);
      final server = await secondLink(tester);
      server.failures['newest'] = const DataFailure(FailureKind.offline);
      await _press(tester, _copy);
      expect(heading(tester), fr.linkReadyTitle);
    });
  });

  testWidgets('without a public address nothing is sent', (tester) async {
    final server = _server()..createLink('r1');
    await _open(tester, server, publicAddress: '');
    await _press(tester, _create);
    expect(find.text(fr.linkNotCreatedTitle), findsOneWidget);
    expect(find.textContaining('TIED_PUBLIC_ADDRESS'), findsNothing);
    expect(server.calls, isNot(contains('create')));
    expect(server.links['r1']!.single.live, isTrue);
  });

  for (final path in ['/rooms/r1', '/rooms/r1/members']) {
    testWidgets('a member who did not create the room sees nothing of the '
        'link, and nothing is asked ($path)', (tester) async {
      final server = _server(role: MemberRole.member, others: 1)
        ..createLink('r1');
      await _open(tester, server, location: path);
      expect(tester.takeException(), isNull);
      expect(_create, findsNothing);
      expect(_end, findsNothing);
      expect(find.text(fr.linkActive), findsNothing);
      expect(find.textContaining('Lien'), findsNothing);
      expect(server.calls, isNot(contains('newest')));
    });
  }

  testWidgets('members that cannot be read: no creator action', (tester) async {
    final server = _server()
      ..failures['members'] = const DataFailure(FailureKind.server);
    await _open(tester, server);
    expect(heading(tester), fr.loadErrorTitle);
    expect(_create, findsNothing);
  });

  testWidgets('the members, from the room and back', (tester) async {
    await _open(tester, _server(others: 1));
    expect(find.text(fr.membersTitle), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('room-members'))),
      isSemantics(isButton: true, hasTapAction: true),
    );
    await _press(tester, find.byKey(const ValueKey('room-members')));
    expect(location(tester), '/rooms/r1/members');
    expect(find.text('Phil (toi)'), findsOneWidget);
    expect(find.text('A créé le salon'), findsOneWidget);
    expect(find.text('Membre depuis décembre 2026'), findsOneWidget);
    await _press(tester, find.bySemanticsLabel(fr.roomBack('Les Corbeaux')));
    expect(location(tester), '/rooms/r1');
  });

  testWidgets('one strand per other member, and an open one for the link', (
    tester,
  ) async {
    KnotPose pose() =>
        tester.widget<TiedKnot>(find.byType(TiedKnot)).pose.value;
    final server = _server(others: 3);
    await _open(tester, server);
    expect((pose().people, pose().slots, pose().open), (3, 3, 0));
    await _press(tester, _create);
    expect((pose().people, pose().slots, pose().open), (3, 4, 1));

    await tester.pumpWidget(const SizedBox());
    await _open(tester, _server(others: 40));
    expect(pose().people, 9);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the keyboard alone creates, copies and goes back', (
    tester,
  ) async {
    final copied = _clipboard(tester);
    await _open(tester, _server(), size: const Size(1280, 800));
    for (var i = 0; i < 12; i++) {
      if (Focus.of(tester.element(find.text(fr.roomInvite))).hasPrimaryFocus) {
        break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(heading(tester), fr.linkReadyTitle);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(copied, hasLength(1), reason: 'the focus was on Copy');
  });

  for (final language in AppLanguage.values) {
    for (final size in const [Size(320, 640), Size(1280, 800)]) {
      testWidgets('no overflow with text twice as large, ${size.width} wide '
          '(${language.name})', (tester) async {
        final labels = l10nOf(language);
        final server = FakeServer()
          ..addRoom('r1', 'Incompréhensiblement' * 6, others: 9);
        for (final path in ['/rooms/r1', '/rooms/r1/members']) {
          await _open(
            tester,
            server,
            location: path,
            language: language,
            size: size,
            textScale: 2,
            share: (_, _) async {},
          );
          expect(tester.takeException(), isNull, reason: path);
          await _press(tester, _create);
          if (_confirm.evaluate().isNotEmpty) await _press(tester, _confirm);
          expect(heading(tester), labels.linkReadyTitle);
          expect(tester.takeException(), isNull, reason: '$path, link');
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  }
}

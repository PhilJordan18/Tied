import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/auth_client.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/my_list_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../../support/readable.dart';
import '../../support/touch.dart';
import 'my_list_support.dart';

final _fr = l10nOf(AppLanguage.fr);
final _title = AppPaths.title(Fx.haikyu);
final _button = find.byKey(const ValueKey('my-list-button'));
const _offline = DataFailure(FailureKind.offline);

Future<void> _open(
  WidgetTester tester,
  FakeList server, {
  String? at,
  bool shown = true,
  Size size = const Size(390, 844),
  double textScale = 1,
  AppLanguage language = AppLanguage.fr,
  MemorySessionGate? gate,
  AuthClient? auth,
}) => pumpApp(
  tester,
  language: language,
  location: at ?? _title,
  size: size,
  textScale: textScale,
  destinations: null,
  session: gate ?? MemorySessionGate(Fx.phil),
  auth: auth,
  overrides: [
    playlistShownProvider.overrideWithValue(shown),
    myListRepositoryProvider.overrideWithValue(server),
    historyRepositoryProvider.overrideWithValue(FakeNames(server)),
    rewatchRepositoryProvider.overrideWithValue(FakePins(FakeList())),
  ],
);

class _Auth extends FixtureAuthClient {
  var left = 0;

  @override
  Future<void> signOut() async => left++;
}

Finder _says(String text) =>
    find.descendant(of: _button, matching: find.text(text));

Future<void> _press(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('adds the title as planned, then carries its status', (
    tester,
  ) async {
    final server = FakeList();
    await _open(tester, server);
    expect(_says(_fr.shellMyList), findsOneWidget);
    // Not the name of the destination.
    expect(find.bySemanticsLabel(_fr.listAdd), findsOneWidget);
    await _press(tester, _button);
    expect(server.rows[Fx.haikyu]?.status, ListStatus.planned);
    expect(_says(_fr.listPlanned), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        '${_fr.shellMyList}${_fr.listSeparator}${_fr.listPlanned}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('two taps in a row add once', (tester) async {
    final server = FakeList()..holds['add'] = Completer();
    await _open(tester, server);
    await tester.tap(_button);
    await tester.pump();
    await tester.tap(_button);
    await tester.pump();
    expect(server.count('add'), 1);
    server.holds['add']!.complete();
    await tester.pumpAndSettle();
    expect(server.count('add'), 1);
    expect(_says(_fr.listPlanned), findsOneWidget);
  });

  testWidgets('there already, unknown to the page: its status is kept', (
    tester,
  ) async {
    final server = FakeList()
      ..put(Fx.haikyu, 'Haikyu!!', ListStatus.onHold)
      ..failures['entry'] = _offline;
    await _open(tester, server);
    expect(_says(_fr.shellMyList), findsOneWidget);
    server.failures.clear();
    await _press(tester, _button);
    expect(server.rows[Fx.haikyu]?.status, ListStatus.onHold);
    expect(_says(_fr.listOnHold), findsOneWidget);
  });

  testWidgets('not added: the page says so, and another tap adds it', (
    tester,
  ) async {
    final server = FakeList()..failures['add'] = _offline;
    await _open(tester, server);
    await _press(tester, _button);
    expect(find.text(_fr.listNotAdded), findsOneWidget);
    expect(_says(_fr.shellMyList), findsOneWidget);
    expect(server.count('add'), 1, reason: 'never sent again by itself');
    server.failures.clear();
    await _press(tester, _button);
    expect(find.text(_fr.listNotAdded), findsNothing);
    expect(_says(_fr.listPlanned), findsOneWidget);
  });

  testWidgets('only the answer was lost: added, and nothing went wrong', (
    tester,
  ) async {
    final server = FakeList()
      ..failures['add'] = _offline
      ..lost.add('add');
    await _open(tester, server);
    await _press(tester, _button);
    expect(find.text(_fr.listNotAdded), findsNothing);
    expect(_says(_fr.listPlanned), findsOneWidget);
    expect(server.count('add'), 1);
  });

  testWidgets('signed out meanwhile: the button leads to signing in', (
    tester,
  ) async {
    final server = FakeList()
      ..failures['add'] = const DataFailure(FailureKind.authExpired);
    final auth = _Auth();
    await _open(tester, server, auth: auth);
    await _press(tester, _button);
    expect(_says(_fr.errorSignInAgain), findsOneWidget);
    expect(auth.left, 0);
    await _press(tester, _button);
    expect(auth.left, 1, reason: 'the sign-in page follows');
  });

  testWidgets('added elsewhere after a failure: the page no longer says it is '
      'not there', (tester) async {
    final server = FakeList()
      ..failures['add'] = const DataFailure(FailureKind.authExpired);
    await _open(tester, server);
    await _press(tester, _button);
    expect(find.text(_fr.listNotAdded), findsOneWidget);
    server.put(Fx.haikyu, 'Haikyu!!', ListStatus.planned);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(_fr.listNotAdded), findsNothing);
    expect(_says(_fr.listPlanned), findsOneWidget);
  });

  testWidgets('the buttons keep the focus when the window changes', (
    tester,
  ) async {
    await _open(tester, FakeList());
    for (final key in ['watched-alone', 'my-list-button']) {
      final label = find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Text),
          )
          .first;
      Focus.of(tester.element(label)).requestFocus();
      for (final size in const [
        Size(1280, 800),
        Size(320, 640),
        Size(390, 844),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          Focus.of(tester.element(label)).hasPrimaryFocus,
          isTrue,
          reason: '$key at $size',
        );
      }
    }
  });

  testWidgets('changes the status, then takes it out', (tester) async {
    final server = FakeList()
      ..put(Fx.haikyu, 'Haikyu!!', ListStatus.watching, seen: 3);
    await _open(tester, server);
    await _press(tester, _button);
    await _press(tester, find.byKey(const ValueKey('status-onHold')));
    expect(server.rows[Fx.haikyu]?.status, ListStatus.onHold);
    expect(_says(_fr.listOnHold), findsOneWidget);
    await _press(tester, _button);
    await _press(tester, find.byKey(const ValueKey('status-remove')));
    expect(server.rows, isEmpty);
    expect(_says(_fr.shellMyList), findsOneWidget);
  });

  testWidgets('a change that fails is said once, in the sheet', (tester) async {
    final server = FakeList()
      ..put(Fx.haikyu, 'Haikyu!!', ListStatus.watching)
      ..failures['change'] = _offline;
    await _open(tester, server);
    await _press(tester, _button);
    await _press(tester, find.byKey(const ValueKey('status-dropped')));
    expect(find.text(_fr.listNotChanged), findsOneWidget);
    expect(server.count('change'), 1);
    expect(server.rows[Fx.haikyu]?.status, ListStatus.watching);
  });

  testWidgets('from the list to its title and back, both read again', (
    tester,
  ) async {
    final server = FakeList()..put(Fx.haikyu, 'Haikyu!!', ListStatus.planned);
    await _open(tester, server, at: AppPaths.myList);
    await _press(tester, find.text('Haikyu!!').first);
    expect(location(tester), _title);
    expect(find.text('‹ ${_fr.shellMyList}'), findsOneWidget);
    await _press(tester, _button);
    await _press(tester, find.byKey(const ValueKey('status-remove')));
    final reads = server.count('entries');
    await _press(tester, find.bySemanticsLabel(_fr.shellBackToMyList));
    expect(location(tester), AppPaths.myList);
    expect(server.count('entries'), greaterThan(reads));
    expect(find.text('Haikyu!!'), findsNothing);
  });

  testWidgets('changed in the list while the page waits behind its tab: read '
      'again on the way back', (tester) async {
    final server = FakeList()..put(Fx.haikyu, 'Haikyu!!', ListStatus.planned);
    await _open(tester, server);
    expect(_says(_fr.listPlanned), findsOneWidget);
    await _press(tester, nav('myList'));
    server.put(Fx.haikyu, 'Haikyu!!', ListStatus.completed);
    await _press(tester, nav('discover'));
    expect(location(tester), _title);
    expect(_says(_fr.listCompleted), findsOneWidget);
  });

  testWidgets('back on Android goes to the list too', (tester) async {
    final server = FakeList()..put(Fx.haikyu, 'Haikyu!!', ListStatus.planned);
    await _open(tester, server, at: AppPaths.myList);
    await _press(tester, find.text('Haikyu!!').first);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(location(tester), AppPaths.myList);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('another person never sees the status of the one before', (
    tester,
  ) async {
    final server = FakeList()..put(Fx.haikyu, 'Haikyu!!', ListStatus.dropped);
    final gate = MemorySessionGate(Fx.phil);
    await _open(tester, server, gate: gate);
    expect(_says(_fr.listDropped), findsOneWidget);
    gate.signOut();
    await tester.pumpAndSettle();
    server
      ..rows.clear()
      ..holds['entry'] = Completer();
    gate.signIn(Fx.lina);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(location(tester), _title);
    expect(_says(_fr.listDropped), findsNothing);
    server.holds['entry']!.complete();
    await tester.pumpAndSettle();
    expect(_says(_fr.shellMyList), findsOneWidget);
  });

  group('the playlist is off (#21, condition 5)', () {
    testWidgets('no destination, no button, nothing read', (tester) async {
      final server = FakeList()..put(Fx.haikyu, 'Haikyu!!', ListStatus.planned);
      await _open(tester, server, shown: false);
      expect(_button, findsNothing);
      expect(nav('myList'), findsNothing);
      expect(server.calls, isEmpty);
    });

    testWidgets('its address typed by hand leads to the rooms', (tester) async {
      final server = FakeList();
      await _open(tester, server, shown: false, at: AppPaths.myList);
      expect(location(tester), AppPaths.rooms);
      expect(server.calls, isEmpty);
    });
  });

  for (final language in AppLanguage.values) {
    for (final (width, scale) in [
      (320.0, 1.0),
      (320.0, 2.0),
      (390.0, 1.0),
      (390.0, 2.0),
      (1280.0, 1.0),
      (1280.0, 2.0),
    ]) {
      testWidgets('every state fits, ${language.name} $width × $scale', (
        tester,
      ) async {
        final l10n = l10nOf(language);
        final server = FakeList()..failures['add'] = _offline;
        await _open(
          tester,
          server,
          language: language,
          size: Size(width, 844),
          textScale: scale,
        );
        await _press(tester, _button);
        expect(find.text(l10n.listNotAdded).hitTestable(), findsOneWidget);
        expect(touchProblems(tester), isEmpty);
        // Tall: a season cut by the edge of the list cannot be measured.
        tester.view.physicalSize = Size(width, 3000);
        await tester.pumpAndSettle();
        expect(await readingProblems(tester), isEmpty);
        server.failures.clear();
        server.holds['add'] = Completer();
        await tester.ensureVisible(_button);
        await tester.tap(_button);
        await tester.pump();
        final saving = find.descendant(
          of: _button,
          matching: find.text(l10n.sessionSaving),
        );
        final words = tester.renderObject<RenderBox>(saving);
        expect(
          words.getMinIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(words.size.width + 0.01),
          reason: 'a word is cut',
        );
        server.holds.remove('add')!.complete();
        await tester.pumpAndSettle();
        for (final status in ListStatus.values) {
          server.put(Fx.haikyu, 'Haikyu!!', status);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(touchProblems(tester), isEmpty, reason: '$status');
          expect(await readingProblems(tester), isEmpty, reason: '$status');
        }
      });
    }
  }
}

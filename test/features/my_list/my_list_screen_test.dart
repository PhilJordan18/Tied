import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/my_list_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/retry.dart' show operationBudget;
import 'package:tied/features/my_list/my_list_screen.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';

import '../../app/support.dart' show setWindow;
import '../../support/fonts.dart';
import '../../support/readable.dart';
import '../../support/touch.dart';
import 'my_list_support.dart';

const _offline = DataFailure(FailureKind.offline);
Finder _key(String name) => find.byKey(ValueKey(name));

void main() {
  setUpAll(loadTiedFonts);

  late FakeList server;
  late FakeNames names;
  final opened = <String>[];
  setUp(() {
    opened.clear();
    server = FakeList()
      ..put('one', 'One Piece', ListStatus.watching, seen: 61, total: null)
      ..put('haikyu', 'Haikyu!!', ListStatus.watching, seen: 10, total: 85)
      ..put('gone', null, ListStatus.watching, seen: 4, total: 28)
      ..put('elite', 'Élite', ListStatus.watching)
      ..put('film', 'Your Name.', ListStatus.planned, total: 1, film: true)
      ..put('86', '86', ListStatus.completed, seen: 23, total: 23);
    names = FakeNames(server);
  });

  // [visible]: whether the tab of the page is the one on screen.
  Widget app({
    String language = 'fr',
    bool visible = true,
    bool still = false,
    Key? person,
  }) => ProviderScope(
    key: person,
    overrides: [
      myListRepositoryProvider.overrideWithValue(server),
      historyRepositoryProvider.overrideWithValue(names),
      rewatchRepositoryProvider.overrideWithValue(FakePins(FakeList())),
    ],
    child: MaterialApp(
      theme: tiedTheme(AppearanceMode.noirEtBlanc),
      locale: Locale(language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: TiedApp.localizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: child!,
      ),
      home: Scaffold(
        body: TickerMode(
          enabled: visible,
          child: MyListScreen(
            onTitle: opened.add,
            onSearch: () => opened.add('search'),
            onSignIn: () => opened.add('sign-in'),
          ),
        ),
      ),
    ),
  );

  Future<void> open(
    WidgetTester tester, {
    String language = 'fr',
    Size size = const Size(390, 844),
    double textScale = 1,
    bool settle = true,
    bool still = false,
  }) async {
    setWindow(tester, size, textScale: textScale);
    await tester.pumpWidget(app(language: language, still: still));
    settle ? await tester.pumpAndSettle() : await tester.pump();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester, String id) =>
      tap(tester, _key('list-edit-$id'));

  List<String> rows(WidgetTester tester) {
    final found = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) => value.startsWith('list-row-'),
        _ => false,
      },
    );
    final all = [
      for (final e in found.evaluate())
        (
          id: (e.widget.key! as ValueKey<String>).value.substring(9),
          y: tester.getTopLeft(find.byWidget(e.widget)).dy,
        ),
    ]..sort((a, b) => a.y.compareTo(b.y));
    return [for (final row in all) row.id];
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  group('the list', () {
    testWidgets('in order of name, the erased one last, and how far', (
      tester,
    ) async {
      await open(tester);
      expect(rows(tester), ['elite', 'haikyu', 'one', 'gone']);
      expect(find.text('10 sur 85'), findsOneWidget);
      expect(find.text('61 vus'), findsOneWidget);
      expect(find.text('12 épisodes'), findsOneWidget);
      expect(find.text('Titre indisponible'), findsOneWidget);
      expect(find.text('4 vus'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Haikyu!!, 10 sur 85'),
        findsOneWidget,
        reason: 'the ribbon says nothing to a screen reader',
      );
      expect(find.bySemanticsLabel('En cours, 4'), findsOneWidget);
      await tap(tester, _key('list-planned'));
      expect(rows(tester), ['film']);
      expect(find.text('Film'), findsOneWidget);
      await tap(tester, _key('list-dropped'));
      expect(find.text('RIEN D’ABANDONNÉ'), findsOneWidget);
      await tap(tester, _key('list-completed'));
      await tester.tap(find.text('23 sur 23'));
      expect(opened, ['86']);
    });

    testWidgets('it opens on the first status that has a title, and stays', (
      tester,
    ) async {
      server.rows.removeWhere((_, e) => e.status == ListStatus.watching);
      await open(tester);
      expect(rows(tester), ['film']);
      server.put('new', 'New', ListStatus.watching);
      await tester.pumpWidget(app(visible: false));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(server.count('entries'), 2, reason: 'read again on the way back');
      expect(find.bySemanticsLabel('En cours, 1'), findsOneWidget);
      expect(rows(tester), ['film']);
    });

    testWidgets('empty: the search', (tester) async {
      server.rows.clear();
      await open(tester);
      expect(find.text('TA LISTE EST VIDE'), findsOneWidget);
      expect(server.calls, ['entries']);
      await tap(tester, _key('list-main'));
      expect(opened, ['search']);
    });

    testWidgets('names that cannot be read: no half list', (tester) async {
      server.failures['works'] = _offline;
      await open(tester);
      expect(find.text('LISTE INDISPONIBLE'), findsOneWidget);
      expect(rows(tester), isEmpty);
      server.failures.clear();
      await tap(tester, _key('list-main'));
      expect(rows(tester), hasLength(4));
    });

    testWidgets('a read that never ends: an error, never an empty list', (
      tester,
    ) async {
      server.holds['entries'] = Completer();
      await open(tester, settle: false);
      await tester.pump(operationBudget);
      await tester.pumpAndSettle();
      expect(find.text('LISTE INDISPONIBLE'), findsOneWidget);
      expect(find.text('TA LISTE EST VIDE'), findsNothing);
    });

    testWidgets('read once, then cut off: it stays and says so', (
      tester,
    ) async {
      await open(tester);
      server.failures['entries'] = _offline;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(rows(tester), hasLength(4));
      expect(find.text('Non actualisé'), findsOneWidget);
      server.failures.clear();
      await tap(tester, _key('list-stale-action'));
      expect(find.text('Non actualisé'), findsNothing);
    });

    testWidgets('a session that ended: signing in again', (tester) async {
      server.failures['entries'] = const DataFailure(FailureKind.authExpired);
      await open(tester);
      await tap(tester, find.text('Se reconnecter'));
      expect(opened, ['sign-in']);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'a long list × $scale: only what is near the screen is built, '
        'and a title that moves far down is shown',
        (tester) async {
          for (var i = 0; i < 1200; i++) {
            server.put(
              'w$i',
              'Show ${i.toString().padLeft(4, '0')}',
              ListStatus.onHold,
            );
          }
          await open(tester, textScale: scale);
          expect(find.bySemanticsLabel('En pause, 1200'), findsOneWidget);
          await tap(tester, _key('list-planned'));
          await edit(tester, 'film');
          await tap(tester, _key('status-onHold'));
          expect(rows(tester).length, lessThan(30));
          expect(rows(tester), contains('film'), reason: 'the last by name');
          expect(focused(), 'list-row');
        },
      );
    }
  });

  group('changing a status', () {
    testWidgets('the page follows the title', (tester) async {
      await open(tester);
      await edit(tester, 'haikyu');
      expect(find.text('10 sur 85'), findsNWidgets(2));
      tester.takeAnnouncements();
      await tap(tester, _key('status-onHold'));
      expect(_key('status-onHold'), findsNothing);
      expect(server.rows['haikyu']!.status, ListStatus.onHold);
      expect(rows(tester), ['haikyu']);
      expect(focused(), 'list-row');
      expect(
        tester.takeAnnouncements().map((a) => a.message),
        contains('Haikyu!!, En pause'),
      );
    });

    testWidgets('the same status closes and sends nothing', (tester) async {
      await open(tester);
      await edit(tester, 'haikyu');
      await tap(tester, _key('status-watching'));
      expect(_key('status-watching'), findsNothing);
      expect(server.count('change'), 0);
    });

    testWidgets('failed, then tried again; a second tap sends nothing', (
      tester,
    ) async {
      await open(tester);
      server.failures['change'] = _offline;
      await edit(tester, 'haikyu');
      await tap(tester, _key('status-dropped'));
      expect(find.text('Pas encore changé'), findsOneWidget);
      expect(focused(), 'status-again');
      expect(server.rows['haikyu']!.status, ListStatus.watching);
      server.failures.clear();
      final hold = server.holds['change'] = Completer();
      await tester.ensureVisible(_key('status-again'));
      await tester.pump();
      await tester.tap(_key('status-again'));
      await tester.pump();
      await tester.tap(_key('status-again'));
      await tester.pump();
      hold.complete();
      await tester.pumpAndSettle();
      expect(server.count('change'), 2);
      expect(rows(tester), ['haikyu']);
    });

    testWidgets('only the answer was lost: it is not called a failure', (
      tester,
    ) async {
      await open(tester);
      server
        ..failures['change'] = _offline
        ..lost.add('change');
      await edit(tester, 'haikyu');
      await tap(tester, _key('status-dropped'));
      expect(find.text('Pas encore changé'), findsNothing);
      expect(rows(tester), ['haikyu']);
      expect(server.count('change'), 1);
    });

    testWidgets('a sheet closed meanwhile: the page says the failure', (
      tester,
    ) async {
      await open(tester);
      server.failures['change'] = _offline;
      final hold = server.holds['change'] = Completer();
      await edit(tester, 'haikyu');
      await tester.tap(_key('status-dropped'));
      await tester.pump();
      Navigator.of(tester.element(_key('status-dropped'))).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Pas encore changé'), findsOneWidget);
      server.failures.clear();
      await tap(tester, _key('list-message-action'));
      expect(server.rows['haikyu']!.status, ListStatus.dropped);
      expect(_key('list-message'), findsNothing);
    });

    testWidgets('a read that began before does not bring the old one back', (
      tester,
    ) async {
      await open(tester);
      await edit(tester, 'haikyu');
      final old = server.holds['works'] = Completer();
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      server.holds.remove('works');
      await tap(tester, _key('status-onHold'));
      old.complete();
      await tester.pumpAndSettle();
      expect(rows(tester), ['haikyu']);
      expect(find.bySemanticsLabel('En cours, 3'), findsOneWidget);
    });
  });

  group('taking out', () {
    testWidgets('and putting back, with the same status and place', (
      tester,
    ) async {
      await open(tester);
      await edit(tester, 'haikyu');
      await tap(tester, _key('status-remove'));
      expect(server.rows, isNot(contains('haikyu')));
      expect(rows(tester), ['elite', 'one', 'gone']);
      expect(find.text('Haikyu!! retiré'), findsOneWidget);
      expect(focused(), 'list-row');
      await tap(tester, _key('list-message-action'));
      expect(server.rows['haikyu']!.status, ListStatus.watching);
      expect(rows(tester), ['elite', 'haikyu', 'one', 'gone']);
      expect(_key('list-message'), findsNothing);
    });

    testWidgets('the last one: the status stays, empty, with the undo', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, _key('list-completed'));
      await edit(tester, '86');
      await tap(tester, _key('status-remove'));
      expect(find.text('RIEN DE TERMINÉ'), findsOneWidget);
      expect(focused(), 'list-head');
      expect(_key('list-message-action'), findsOneWidget);
    });

    testWidgets('an erased title: only taking it out is offered', (
      tester,
    ) async {
      await open(tester);
      expect(
        find.bySemanticsLabel('Retirer de ma liste, Titre indisponible, 4 vus'),
        findsOneWidget,
      );
      await edit(tester, 'gone');
      expect(_key('status-planned'), findsNothing);
      await tap(tester, _key('status-remove'));
      expect(find.text('Titre retiré'), findsOneWidget);
    });

    testWidgets('failed: it stays, and is never called removed', (
      tester,
    ) async {
      await open(tester);
      server.failures['remove'] = _offline;
      await edit(tester, 'haikyu');
      await tap(tester, _key('status-remove'));
      expect(find.text('Pas encore retiré'), findsOneWidget);
      expect(find.text('Haikyu!! retiré'), findsNothing);
      await tap(tester, find.text('Fermer'));
      expect(rows(tester), contains('haikyu'));
    });

    testWidgets('an undo that fails, then works', (tester) async {
      await open(tester);
      await edit(tester, 'haikyu');
      await tap(tester, _key('status-remove'));
      server.failures['add'] = _offline;
      await tap(tester, _key('list-message-action'));
      expect(find.text('Pas encore remis'), findsOneWidget);
      server.failures.clear();
      await tap(tester, _key('list-message-action'));
      expect(rows(tester), contains('haikyu'));
    });

    testWidgets('put back elsewhere meanwhile: the undo overwrites nothing', (
      tester,
    ) async {
      await open(tester);
      await edit(tester, 'haikyu');
      await tap(tester, _key('status-remove'));
      server.put('haikyu', 'Haikyu!!', ListStatus.completed, seen: 85);
      await tap(tester, _key('list-message-action'));
      expect(server.rows['haikyu']!.status, ListStatus.completed);
      expect(rows(tester), isNot(contains('haikyu')));
      expect(find.bySemanticsLabel('Terminé, 2'), findsOneWidget);
    });

    testWidgets('the undo goes with the page, and with the next action', (
      tester,
    ) async {
      await open(tester);
      await edit(tester, 'haikyu');
      await tap(tester, _key('status-remove'));
      await tap(tester, _key('list-planned'));
      expect(_key('list-message'), findsNothing);
      await edit(tester, 'film');
      await tap(tester, _key('status-remove'));
      expect(_key('list-message'), findsOneWidget);
      await tester.pumpWidget(app(visible: false));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(_key('list-message'), findsNothing);
    });
  });

  testWidgets('another person: a write that waits is never sent for them', (
    tester,
  ) async {
    await open(tester);
    final hold = server.holds['change'] = Completer();
    await edit(tester, 'haikyu');
    await tester.tap(_key('status-onHold'));
    await tester.pump();
    Navigator.of(tester.element(_key('status-onHold'))).pop();
    await tester.pumpAndSettle();
    await edit(tester, 'elite');
    await tester.tap(_key('status-remove'));
    await tester.pump();
    server.rows.clear();
    // What `SessionBoundary` does.
    await tester.pumpWidget(app(person: UniqueKey()));
    await tester.pump();
    hold.complete();
    await tester.pumpAndSettle();
    expect(server.count('remove'), 0);
    expect(find.text('Haikyu!!'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no motion when the person asks for less', (tester) async {
    await open(tester, still: true, settle: false);
    await tester.pump();
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  group('with the keyboard', () {
    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('the statuses are one stop, the arrows choose nothing', (
      tester,
    ) async {
      await open(tester);
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'choice-0');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focused(), 'choice-1');
      expect(rows(tester), hasLength(4));
      await press(tester, LogicalKeyboardKey.enter);
      expect(rows(tester), ['film']);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      expect(opened, ['film']);
    });

    testWidgets('the sheet takes the focus, then gives it back', (
      tester,
    ) async {
      await open(tester);
      for (var i = 0; i < 3; i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      final dots = FocusManager.instance.primaryFocus!;
      bool within(String key) {
        var found = false;
        FocusManager.instance.primaryFocus!.context!.visitAncestorElements((e) {
          found = e.widget.key == ValueKey(key);
          return !found;
        });
        return found;
      }

      expect(within('list-edit-elite'), isTrue);
      await press(tester, LogicalKeyboardKey.enter);
      expect(_key('status-remove'), findsOneWidget);
      expect(within('list-row-elite'), isFalse, reason: 'not behind the sheet');
      await press(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'choice-0');
      await press(tester, LogicalKeyboardKey.escape);
      expect(_key('status-remove'), findsNothing);
      expect(FocusManager.instance.primaryFocus, dots);
      expect(opened, isEmpty);
    });

    testWidgets('a retry that works leaves the focus on the first title', (
      tester,
    ) async {
      await open(tester);
      server.failures['entries'] = _offline;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.tab);
      server.failures.clear();
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('Non actualisé'), findsNothing);
      expect(focused(), 'list-row');
    });
  });

  group('an answer that comes late', () {
    Future<Completer<void>> closeEarly(WidgetTester tester) async {
      final hold = server.holds['change'] = Completer();
      await edit(tester, 'haikyu');
      await tester.tap(_key('status-dropped'));
      await tester.pump();
      Navigator.of(tester.element(_key('status-dropped'))).pop();
      await tester.pump(const Duration(milliseconds: 20));
      return hold;
    }

    testWidgets('while the sheet closes: the page stays', (tester) async {
      await open(tester);
      final hold = await closeEarly(tester);
      expect(_key('status-dropped'), findsOneWidget, reason: 'still closing');
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MyListScreen), findsOneWidget);
      expect(rows(tester), ['haikyu']);
    });

    testWidgets('with the sheet of another title open: said on the page', (
      tester,
    ) async {
      await open(tester);
      server.failures['change'] = _offline;
      final hold = await closeEarly(tester);
      await tester.pumpAndSettle();
      await edit(tester, 'elite');
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Pas encore changé'), findsOneWidget);
      await tap(tester, find.text('Fermer'));
      expect(find.text('Pas encore changé'), findsOneWidget);
    });

    testWidgets('with another sheet open: the focus stays in it', (
      tester,
    ) async {
      await open(tester);
      final hold = await closeEarly(tester);
      await tester.pumpAndSettle();
      await edit(tester, 'elite');
      hold.complete();
      await tester.pumpAndSettle();
      expect(_key('status-remove'), findsOneWidget);
      expect(focused(), isNot('list-row'));
    });
  });

  testWidgets('tried again from the page: work is shown, a second tap sends '
      'nothing, a second failure is a new text', (tester) async {
    await open(tester);
    await edit(tester, 'haikyu');
    await tap(tester, _key('status-remove'));
    server.failures['add'] = _offline;
    await tap(tester, _key('list-message-action'));
    final hold = server.holds['add'] = Completer();
    await tester.tap(_key('list-message-action'));
    await tester.pump();
    await tester.tap(_key('list-message-action'));
    await tester.pump();
    expect(find.text('Enregistrement…'), findsOneWidget);
    expect(find.text('Pas encore remis'), findsNothing);
    hold.complete();
    await tester.pumpAndSettle();
    expect(server.count('add'), 2);
    expect(find.text('Pas encore remis'), findsOneWidget);
    server.failures.clear();
    tester.takeAnnouncements();
    await tap(tester, _key('list-message-action'));
    expect(
      tester.takeAnnouncements().map((a) => a.message),
      contains('Haikyu!!, En cours'),
    );
  });

  for (final size in const [Size(320, 640), Size(667, 320)]) {
    testWidgets('$size, large text, a very long name: the undo is reached', (
      tester,
    ) async {
      server.put(
        'a',
        'A very long name that goes on and on, as some titles of light '
            'novels do, until nothing else fits',
        ListStatus.watching,
      );
      await open(tester, size: size, textScale: 2);
      await tester.scrollUntilVisible(
        _key('list-edit-a'),
        80,
        scrollable: find.byType(Scrollable).first,
      );
      await edit(tester, 'a');
      await tap(tester, _key('status-remove'));
      expect(tester.takeException(), isNull);
      await tap(tester, _key('list-message-action'));
      expect(server.rows, contains('a'));
    });
  }

  for (final language in ['fr', 'en']) {
    for (final (width, height, scale) in [
      (390.0, 844.0, 1.0),
      (320.0, 640.0, 2.0),
      (1280.0, 800.0, 1.0),
      (1280.0, 600.0, 2.0),
    ]) {
      testWidgets('$language, $width × $scale: named, 48 to touch, readable; '
          'the list, the sheet, the message', (tester) async {
        server.put(
          'long',
          'Kaguya-sama : Love Is War, Ultra Romantic',
          ListStatus.watching,
          seen: 9,
          total: 13,
        );
        await open(
          tester,
          language: language,
          size: Size(width, height),
          textScale: scale,
        );
        Future<void> check(String what) async {
          expect(tester.takeException(), isNull, reason: what);
          // What is around the sheet closes it too, whatever its size.
          final around = MaterialLocalizations.of(
            tester.element(find.byType(MyListScreen)),
          ).scrimLabel;
          expect(
            touchProblems(tester).where((p) => !p.contains(around)),
            isEmpty,
            reason: what,
          );
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          expect(await readingProblems(tester), isEmpty, reason: what);
        }

        await check('list');
        server.failures['remove'] = _offline;
        await edit(tester, 'elite');
        await check('sheet');
        await tap(tester, _key('status-remove'));
        await check('failed');
        server.failures.clear();
        await tap(tester, _key('status-again'));
        await check('removed');
        server.failures['add'] = _offline;
        await tap(tester, _key('list-message-action'));
        await check('not put back');
      });
    }
  }
}

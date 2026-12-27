import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/components/poster.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/catalog_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/title_import_repository.dart';
import 'package:tied/data/title_search_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_provider.dart';
import 'package:tied/features/search/title_search_screen.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';

/// A source whose answers the test releases one by one.
class _Source implements TitleSearchRepository {
  final calls =
      <
        ({
          String query,
          String language,
          Completer<List<TitleSearchResult>> answer,
        })
      >[];

  @override
  Future<List<TitleSearchResult>> search(
    String query, {
    required String languageCode,
    Future<void>? cancel,
  }) {
    final answer = Completer<List<TitleSearchResult>>();
    calls.add((query: query, language: languageCode, answer: answer));
    return answer.future;
  }

  void answer(int call, List<TitleSearchResult> results) =>
      calls[call].answer.complete(results);

  void fail(int call, FailureKind kind) =>
      calls[call].answer.completeError(DataFailure(kind));
}

/// An import whose answers the test releases one by one.
class _Imports implements TitleImportRepository {
  final calls = <({String key, Completer<String> answer})>[];

  @override
  Future<String> open(String key) {
    final answer = Completer<String>();
    calls.add((key: key, answer: answer));
    return answer.future;
  }

  @override
  Future<void> refresh(String workId) async {}
}

const _animated = TitleSearchResult(
  key: 'opaque-key-1',
  title: 'Je veux manger ton pancréas',
  originalTitle: 'Kimi no suizō o tabetai',
  kind: TitleKind.film,
  year: 2018,
  animation: true,
);
const _live = TitleSearchResult(
  key: 'opaque-key-2',
  title: 'Je veux manger ton pancréas',
  kind: TitleKind.film,
  year: 2017,
  animation: false,
);

final _posterUrl = Uri.parse('https://image.tmdb.org/t/p/w342/pancreas.jpg');

final fr = l10nOf(AppLanguage.fr);
final _field = find.byKey(const ValueKey('search-field'));
const _pause = Duration(milliseconds: 350);

void main() {
  setUpAll(loadTiedFonts);

  late _Source source;
  late _Imports imports;

  Future<void> open(WidgetTester tester, {SessionGate? session}) async {
    source = _Source();
    imports = _Imports();
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/discover',
      session: session,
      overrides: [
        titleSearchRepositoryProvider.overrideWithValue(source),
        titleImportRepositoryProvider.overrideWithValue(imports),
      ],
    );
  }

  Finder row(TitleSearchResult result) => find.byKey(ObjectKey(result));

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(TitleSearchScreen)));

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(_field, text);
    await tester.pump(_pause);
  }

  Future<void> answered(WidgetTester tester) async {
    await search(tester, 'pancreas');
    source.answer(0, [_live, _animated]);
    await tester.pumpAndSettle();
  }

  testWidgets('the Discover tab is the search page', (tester) async {
    await open(tester);
    expect(heading(tester), fr.searchTitle);
    expect(find.text(fr.searchHint), findsOneWidget);
    expect(find.byType(TmdbNotice), findsNothing);
  });

  testWidgets('a result shows its poster from image.tmdb.org, and one '
      'without a poster its tile (#204)', (tester) async {
    await open(tester);
    await search(tester, 'pancreas');
    source.answer(0, [
      TitleSearchResult(
        key: 'opaque-key-1',
        title: 'Je veux manger ton pancréas',
        originalTitle: 'Kimi no suizō o tabetai',
        kind: TitleKind.film,
        year: 2018,
        animation: true,
        posterUrl: _posterUrl,
      ),
      _live,
    ]);
    await tester.pumpAndSettle();
    final posters = tester.widgetList<Poster>(find.byType(Poster)).toList();
    expect([for (final p in posters) p.file], ['/pancreas.jpg', null]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('animated works first, the others under "Hors animation", '
      'with the TMDB notice', (tester) async {
    await open(tester);
    await search(tester, 'pancreas');
    source.answer(0, [_live, _animated]);
    await tester.pumpAndSettle();
    final animated = tester.getTopLeft(find.text('Kimi no suizō o tabetai'));
    final header = tester.getTopLeft(find.text(fr.searchNotAnimated));
    final live = tester.getTopLeft(find.text(fr.searchRowLine('Film', '2017')));
    expect(animated.dy, lessThan(header.dy));
    expect(header.dy, lessThan(live.dy));
    expect(find.byType(TmdbNotice), findsOneWidget);
    expect(find.text(fr.searchTmdbNotice), findsOneWidget);
    expect(find.textContaining('opaque-key'), findsNothing);
  });

  testWidgets('Enter on the answered results opens the first animated one, '
      'without its key in the address', (tester) async {
    await open(tester);
    await search(tester, 'pancreas');
    source.answer(0, [_live, _animated]);
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(imports.calls.single.key, _animated.key);
    imports.calls.single.answer.complete(Fx.eightySix);
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/${Fx.eightySix}');
    expect(find.textContaining('opaque-key'), findsNothing);
  });

  testWidgets('a result shows that it opens, and a second tap does nothing', (
    tester,
  ) async {
    await open(tester);
    await answered(tester);
    await tester.tap(row(_animated));
    await tester.pump();
    expect(find.text(fr.searchOpening), findsOneWidget);
    await tester.tap(row(_animated));
    await tester.tap(row(_live));
    await tester.pump();
    expect(imports.calls, hasLength(1));
    imports.calls.single.answer.complete(Fx.eightySix);
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/${Fx.eightySix}');
  });

  for (final (kind, line, retry) in [
    (FailureKind.notFound, fr.searchUnavailable, false),
    (FailureKind.refused, fr.searchRefused, false),
    (FailureKind.offline, fr.errorOffline, true),
    (FailureKind.tooManyRequests, fr.errorTooManyRequests, true),
  ]) {
    testWidgets('a ${kind.name} import stays on the search with one line', (
      tester,
    ) async {
      await open(tester);
      await answered(tester);
      await tester.tap(row(_animated));
      await tester.pump();
      imports.calls.single.answer.completeError(DataFailure(kind));
      await tester.pumpAndSettle();
      expect(location(tester), '/discover');
      expect(find.text(line), findsOneWidget);
      final again = find.widgetWithText(TextButton, fr.searchRetry);
      expect(again, retry ? findsOneWidget : findsNothing);
      if (retry) {
        await tester.tap(again);
        await tester.pump();
        expect(imports.calls, hasLength(2));
      }
    });
  }

  testWidgets('an import that ends after leaving the search opens nothing', (
    tester,
  ) async {
    await open(tester);
    await answered(tester);
    await tester.tap(row(_animated));
    await tester.pump();
    await tester.tap(nav('rooms'));
    await tester.pumpAndSettle();
    imports.calls.single.answer.complete(Fx.eightySix);
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
  });

  testWidgets('an import that ends after another person signed in opens '
      'nothing', (tester) async {
    final gate = MemorySessionGate(Fx.phil);
    await open(tester, session: gate);
    await answered(tester);
    await tester.tap(row(_animated));
    await tester.pump();
    gate.signIn(Fx.lina);
    await tester.pumpAndSettle();
    imports.calls.single.answer.complete(Fx.eightySix);
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
    // The page is not stuck: the new person can open a result.
    // The search was emptied with the session: the new person searches.
    await search(tester, 'pancréas');
    source.answer(1, [_animated]);
    await tester.pumpAndSettle();
    await tester.tap(row(_animated));
    await tester.pump();
    expect(imports.calls, hasLength(2));
  });

  testWidgets('a failure that arrives for the person before is neither '
      'shown nor sends anyone to sign in', (tester) async {
    final gate = MemorySessionGate(Fx.phil);
    await open(tester, session: gate);
    await answered(tester);
    await tester.tap(row(_animated));
    await tester.pump();
    gate.signIn(Fx.lina);
    await tester.pumpAndSettle();
    // The new person finds the same result, so a line would show under it.
    await search(tester, 'pancréas');
    source.answer(1, [_animated]);
    await tester.pumpAndSettle();
    imports.calls.single.answer.completeError(
      const DataFailure(FailureKind.authExpired),
    );
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
    expect(gate.currentMemberId, Fx.lina);
    expect(find.text(fr.searchRetry), findsNothing);
  });

  testWidgets('an offline failure for the person before shows no line', (
    tester,
  ) async {
    final gate = MemorySessionGate(Fx.phil);
    await open(tester, session: gate);
    await answered(tester);
    await tester.tap(row(_animated));
    await tester.pump();
    gate.signIn(Fx.lina);
    await tester.pumpAndSettle();
    await search(tester, 'pancréas');
    source.answer(1, [_animated]);
    await tester.pumpAndSettle();
    imports.calls.single.answer.completeError(
      const DataFailure(FailureKind.offline),
    );
    await tester.pumpAndSettle();
    expect(find.text(fr.searchRetry), findsNothing);
    expect(find.text(fr.errorOffline), findsNothing);
  });

  testWidgets('a screen reader can open a result', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await answered(tester);
    tester.semantics.tap(
      find.semantics.byLabel(
        'Je veux manger ton pancréas, Kimi no suizō o tabetai, film, 2018',
      ),
    );
    await tester.pump();
    expect(imports.calls.single.key, _animated.key);
    semantics.dispose();
  });

  bool focused(TitleSearchResult result) {
    final at = FocusManager.instance.primaryFocus?.context;
    return at != null &&
        find
            .descendant(
              of: row(result),
              matching: find.byElementPredicate((e) => e == at),
            )
            .evaluate()
            .isNotEmpty;
  }

  /// Opens [_live] with Enter.
  Future<void> enterLive(WidgetTester tester) async {
    for (var i = 0; !focused(_live); i++) {
      expect(i, lessThan(20));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    imports.calls.last.answer.complete(Fx.haikyu);
    await tester.pumpAndSettle();
    expect(location(tester), AppPaths.title(Fx.haikyu));
  }

  Future<void> browserBack(WidgetTester tester) async {
    await tester.binding.handlePushRoute(AppPaths.discover);
    await tester.pumpAndSettle();
  }

  testWidgets('back from a title opened with the keyboard: the focus is on '
      'its result, once', (tester) async {
    await open(tester);
    await answered(tester);
    await enterLive(tester);
    await browserBack(tester);
    expect(focused(_live), isTrue);
    // The same title found by a later search does not take it.
    await search(tester, 'pancreas 2');
    source.answer(1, [_live, _animated]);
    await tester.pumpAndSettle();
    expect(focused(_live), isFalse);
    // Nor on the way back from a title opened in another way.
    await tester.binding.handlePushRoute(AppPaths.title(Fx.haikyu));
    await tester.pumpAndSettle();
    await browserBack(tester);
    expect(focused(_live), isFalse);
  });

  testWidgets('back from a title opened with Enter in the field: its result '
      'does not take the focus', (tester) async {
    await open(tester);
    await answered(tester);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(imports.calls.single.key, _animated.key);
    imports.calls.single.answer.complete(Fx.haikyu);
    await tester.pumpAndSettle();
    await browserBack(tester);
    expect(focused(_animated), isFalse);
  });

  testWidgets('back from a title opened with a finger: nothing has the '
      'focus', (tester) async {
    await open(tester);
    await answered(tester);
    await tester.tap(row(_live));
    await tester.pump();
    imports.calls.single.answer.complete(Fx.haikyu);
    await tester.pumpAndSettle();
    await browserBack(tester);
    expect(focused(_live), isFalse);
  });

  testWidgets('opened with the keyboard, back with a mouse: no focus', (
    tester,
  ) async {
    await open(tester);
    await answered(tester);
    await enterLive(tester);
    await tester.tap(
      find.text(fr.shellBackLink(fr.titleBack)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(location(tester), AppPaths.discover);
    expect(focused(_live), isFalse);
  });

  testWidgets('Discover, chosen from a title with the keyboard, keeps the '
      'focus', (tester) async {
    await open(tester);
    await answered(tester);
    await enterLive(tester);
    bool onDiscover() =>
        FocusManager.instance.primaryFocus?.debugLabel == 'nav-discover';
    for (var i = 0; !onDiscover(); i++) {
      expect(i, lessThan(40));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(location(tester), AppPaths.discover);
    expect(onDiscover(), isTrue);
  });

  testWidgets('the place in the list is forgotten with the person', (
    tester,
  ) async {
    final gate = MemorySessionGate(Fx.phil);
    await open(tester, session: gate);
    final all = container(tester);
    all.read(searchPlaceProvider.notifier).keep((offset: 40, row: 'k'));
    gate.signIn(Fx.lina);
    await tester.pumpAndSettle();
    expect(all.read(searchPlaceProvider), (offset: 0.0, row: null));
  });

  testWidgets('back from a title finds the list where it was', (tester) async {
    await open(tester);
    final many = [
      for (var i = 0; i < 15; i++)
        TitleSearchResult(
          key: 'k$i',
          title: 'Title $i',
          kind: TitleKind.series,
          animation: true,
        ),
    ];
    await search(tester, 'title');
    source.answer(0, many);
    await tester.pumpAndSettle();
    await tester.drag(
      find
          .descendant(
            of: find.byType(TitleSearchScreen),
            matching: find.byType(Scrollable),
          )
          .first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    final chosen = row(many[8]);
    final before = tester.getTopLeft(chosen).dy;
    expect(before, lessThan(600), reason: 'scrolled, and on screen');
    await tester.tap(chosen);
    await tester.pump();
    imports.calls.single.answer.complete(Fx.eightySix);
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.shellBackLink(fr.titleBack)));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(chosen).dy, before);
  });

  testWidgets('back from a title finds the search as it was left', (
    tester,
  ) async {
    await open(tester);
    await answered(tester);
    await tester.tap(row(_animated));
    await tester.pump();
    imports.calls.single.answer.complete(Fx.eightySix);
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.shellBackLink(fr.titleBack)));
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
    expect(tester.widget<TextField>(_field).controller!.text, 'pancreas');
    expect(row(_animated), findsOneWidget);
    expect(source.calls, hasLength(1), reason: 'no new search');
  });

  testWidgets('a single letter is sent by Enter, and a cursor move keeps '
      'its results', (tester) async {
    await open(tester);
    await tester.enterText(_field, 'K');
    await tester.pump(_pause);
    expect(source.calls, isEmpty, reason: 'one letter waits for Enter');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    source.answer(0, [_animated]);
    await tester.pumpAndSettle();
    expect(find.text('Kimi no suizō o tabetai'), findsOneWidget);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'K',
        selection: TextSelection.collapsed(offset: 0),
      ),
    );
    await tester.pump(_pause);
    expect(find.text('Kimi no suizō o tabetai'), findsOneWidget);
    expect(source.calls, hasLength(1));
  });

  testWidgets('nothing is sent while an input method composes', (tester) async {
    await open(tester);
    await tester.tap(_field);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'はいきゅ',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4),
      ),
    );
    await tester.pump(_pause);
    expect(source.calls, isEmpty);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ハイキュー',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.pump(_pause);
    expect(source.calls, hasLength(1));
  });

  testWidgets('the field stops at 100 characters', (tester) async {
    await open(tester);
    await tester.enterText(_field, 'a' * 150);
    await tester.pump();
    expect(
      tester.widget<TextField>(_field).controller!.text,
      hasLength(searchMaxLength),
    );
  });

  testWidgets('no title found', (tester) async {
    await open(tester);
    await search(tester, 'zzyzx');
    source.answer(0, []);
    await tester.pumpAndSettle();
    expect(find.text(fr.searchNone), findsOneWidget);
    expect(find.text(fr.searchNoneBody), findsOneWidget);
  });

  for (final (kind, title, action) in [
    (FailureKind.server, fr.searchFailed, fr.searchRetry),
    (FailureKind.offline, fr.searchFailed, fr.searchRetry),
    (FailureKind.tooManyRequests, fr.searchPaused, fr.searchRetry),
    (FailureKind.authExpired, fr.searchExpired, fr.searchSignIn),
  ]) {
    testWidgets('a ${kind.name} failure says "$title"', (tester) async {
      await open(tester);
      await search(tester, 'haikyu');
      source.fail(0, kind);
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.widgetWithText(FilledButton, action), findsOneWidget);
      if (action == fr.searchRetry) {
        await tester.tap(find.widgetWithText(FilledButton, action));
        await tester.pump();
        expect(source.calls, hasLength(2), reason: 'Try again asks again');
      }
    });
  }

  testWidgets('changing the interface language searches again', (tester) async {
    await open(tester);
    await search(tester, 'pancreas');
    source.answer(0, [_animated]);
    await tester.pumpAndSettle();
    await container(tester)
        .read(interfaceLanguageProvider.notifier)
        .select(AppLanguage.en);
    await tester.pumpAndSettle();
    await tester.pump(_pause);
    expect(source.calls, hasLength(2));
    expect(source.calls[1].language, 'en');
    source.answer(1, [_animated]);
    await tester.pumpAndSettle();
  });

  testWidgets('leaving the tab during a search, then coming back', (
    tester,
  ) async {
    await open(tester);
    await search(tester, 'pancreas');
    expect(source.calls, hasLength(1));
    await tester.tap(nav('rooms'));
    await tester.pumpAndSettle();
    source.answer(0, [_animated]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(nav('discover'));
    await tester.pumpAndSettle();
    expect(find.text('Kimi no suizō o tabetai'), findsOneWidget);
  });

  testWidgets('the old result address leads to the search '
      '(after a reload)', (tester) async {
    source = _Source();
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/discover/result',
      overrides: [titleSearchRepositoryProvider.overrideWithValue(source)],
    );
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
    expect(heading(tester), fr.searchTitle);
  });

  testWidgets('a screen reader hears the count, each row with its original '
      'title, and the group heading', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await search(tester, 'pancreas');
    source.answer(0, [_live, _animated]);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(fr.searchResults(2)), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Je veux manger ton pancréas, Kimi no suizō o tabetai, film, 2018',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Je veux manger ton pancréas, film, 2017, hors animation',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .getSemantics(find.text(fr.searchNotAnimated))
          .flagsCollection
          .isHeader,
      isTrue,
    );
    semantics.dispose();
  });

  testWidgets('a result without a year is spoken without an empty part', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    await search(tester, 'haikyu');
    source.answer(0, [
      const TitleSearchResult(
        key: 'opaque-key-3',
        title: 'Haikyu!!',
        kind: TitleKind.series,
        animation: true,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Haikyu!!, série'), findsOneWidget);
    semantics.dispose();
  });
}

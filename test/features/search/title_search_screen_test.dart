import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/catalog_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/title_search_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_provider.dart';
import 'package:tied/features/search/title_search_screen.dart';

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

final fr = l10nOf(AppLanguage.fr);
final _field = find.byKey(const ValueKey('search-field'));
const _pause = Duration(milliseconds: 350);

void main() {
  setUpAll(loadTiedFonts);

  late _Source source;

  Future<void> open(WidgetTester tester) async {
    source = _Source();
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/discover',
      overrides: [titleSearchRepositoryProvider.overrideWithValue(source)],
    );
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(TitleSearchScreen)));

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(_field, text);
    await tester.pump(_pause);
  }

  testWidgets('the Discover tab is the search page', (tester) async {
    await open(tester);
    expect(heading(tester), fr.searchTitle);
    expect(find.text(fr.searchHint), findsOneWidget);
    expect(find.byType(TmdbNotice), findsNothing);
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
    await tester.pumpAndSettle();
    expect(heading(tester), _animated.title);
    expect(find.text(fr.searchOpenedSoon), findsOneWidget);
    expect(find.textContaining('opaque-key'), findsNothing);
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

  testWidgets('the result page goes back to Discover when nothing was chosen '
      '(after a reload)', (tester) async {
    source = _Source();
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/discover/result',
      overrides: [titleSearchRepositoryProvider.overrideWithValue(source)],
    );
    await tester.pumpAndSettle();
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

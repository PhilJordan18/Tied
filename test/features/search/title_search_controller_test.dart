import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/catalog_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/title_search_repository.dart';
import 'package:tied/features/search/title_search_controller.dart';
import 'package:tied/session/session_gate.dart';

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
  final cancelled = <String>[];

  @override
  Future<List<TitleSearchResult>> search(
    String query, {
    required String languageCode,
    Future<void>? cancel,
  }) {
    final answer = Completer<List<TitleSearchResult>>();
    calls.add((query: query, language: languageCode, answer: answer));
    cancel?.then((_) => cancelled.add(query));
    return answer.future;
  }

  void answer(int call, List<TitleSearchResult> results) =>
      calls[call].answer.complete(results);

  void fail(int call, FailureKind kind) =>
      calls[call].answer.completeError(DataFailure(kind));
}

TitleSearchResult _work(String key, {bool animation = true}) =>
    TitleSearchResult(
      key: key,
      title: key,
      kind: TitleKind.film,
      animation: animation,
    );

/// `testWidgets` for its simulated clock only: `tester.pump` moves the time.
void main() {
  late _Source source;
  late MemorySessionGate gate;
  late ProviderContainer container;
  late TitleSearchController search;

  TitleSearchState state() => container.read(titleSearchProvider);

  void start() {
    source = _Source();
    gate = MemorySessionGate('m1');
    container = ProviderContainer.test(
      overrides: [
        titleSearchRepositoryProvider.overrideWithValue(source),
        sessionGateProvider.overrideWithValue(gate),
      ],
    );
    search = container.read(titleSearchProvider.notifier);
  }

  /// Types [text] one character at a time, [gap] apart.
  Future<void> type(
    WidgetTester tester,
    String text, {
    Duration gap = const Duration(milliseconds: 80),
    String languageCode = 'fr',
  }) async {
    for (var i = 1; i <= text.length; i++) {
      search.edit(text.substring(0, i), languageCode: languageCode);
      await tester.pump(gap);
    }
  }

  testWidgets('typing a title in one burst makes one call, after the pause', (
    tester,
  ) async {
    start();
    await type(tester, 'pancreas');
    expect(source.calls, isEmpty, reason: 'still typing');
    await tester.pump(TitleSearchController.pause);
    expect(source.calls.map((c) => c.query), ['pancreas']);
    expect(source.calls.single.language, 'fr');
  });

  testWidgets('three bursts make at most three calls; only the last answer '
      'shows, and the replaced ones are cancelled', (tester) async {
    start();
    for (final text in ['pa', 'panc', 'pancreas']) {
      search.edit(text, languageCode: 'en');
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(source.calls.map((c) => c.query), ['pa', 'panc', 'pancreas']);
    expect(source.cancelled, ['pa', 'panc']);
    source.answer(2, [_work('new')]);
    source.answer(0, [_work('old')]);
    await tester.pump();
    expect(state().results!.single.key, 'new');
  });

  testWidgets('an old slow answer never replaces a newer one', (tester) async {
    start();
    search.edit('haikyu', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    search.edit('pancreas', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    source.answer(1, [_work('pancreas')]);
    await tester.pump();
    source.answer(0, [_work('haikyu')]);
    await tester.pump();
    expect(state().results!.single.key, 'pancreas');
  });

  testWidgets('fewer than two characters send nothing while typing, '
      'but Enter sends one (a title such as "K")', (tester) async {
    start();
    search.edit('K', languageCode: 'en');
    await tester.pump(const Duration(seconds: 1));
    expect(source.calls, isEmpty);
    expect(search.submit(languageCode: 'en'), isNull);
    expect(source.calls.map((c) => c.query), ['K']);
    search.edit(' ', languageCode: 'en');
    expect(search.submit(languageCode: 'en'), isNull);
    expect(source.calls, hasLength(1), reason: 'a blank field sends nothing');
  });

  testWidgets('Enter opens the first result only when the results answer '
      'the field; animated works come first', (tester) async {
    start();
    search.edit('pancreas', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    source.answer(0, [_work('live', animation: false), _work('anime')]);
    await tester.pump();
    expect(state().animated.single.key, 'anime');
    expect(state().notAnimated.single.key, 'live');
    expect(state().count, 2);
    expect(search.submit(languageCode: 'en'), 'anime');

    search.edit('pancreas film', languageCode: 'en');
    expect(
      search.submit(languageCode: 'en'),
      isNull,
      reason: 'the field changed: Enter searches instead of opening "anime"',
    );
    expect(source.calls.last.query, 'pancreas film');
  });

  testWidgets('nothing is sent and nothing opens while composing', (
    tester,
  ) async {
    start();
    search.edit('きみ', languageCode: 'fr', composing: true);
    await tester.pump(const Duration(seconds: 1));
    expect(search.submit(languageCode: 'fr', composing: true), isNull);
    expect(source.calls, isEmpty);
  });

  testWidgets('the cache is keyed by query and language', (tester) async {
    start();
    search.edit('pancreas', languageCode: 'fr');
    await tester.pump(const Duration(milliseconds: 400));
    source.answer(0, [_work('fr')]);
    await tester.pump();

    search.edit('Pancréas ', languageCode: 'fr');
    await tester.pump(const Duration(milliseconds: 400));
    expect(source.calls, hasLength(1), reason: 'same query, from the cache');
    expect(state().results!.single.key, 'fr');

    search.edit('pancreas', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    expect(source.calls, hasLength(2), reason: 'English is another query');
  });

  testWidgets('a failure is shown; Try again asks the source again', (
    tester,
  ) async {
    start();
    search.edit('pancreas', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    source.fail(0, FailureKind.tooManyRequests);
    await tester.pump();
    expect(state().failure!.kind, FailureKind.tooManyRequests);
    expect(source.calls, hasLength(1), reason: 'a 429 is never retried');
    search.retry(languageCode: 'en');
    expect(source.calls, hasLength(2));
    expect(state().searching, isTrue);
    expect(state().failure, isNull);
  });

  testWidgets('sign-out empties the cache and drops a late answer', (
    tester,
  ) async {
    start();
    search.edit('pancreas', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    source.answer(0, [_work('before')]);
    await tester.pump();

    search.edit('haikyu', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    gate.signOut();
    await tester.pump();
    expect(source.cancelled, ['haikyu']);
    source.answer(1, [_work('late')]);
    await tester.pump();

    final after = container.read(titleSearchProvider);
    expect(after.results, isNull, reason: 'the late answer is dropped');
    container
        .read(titleSearchProvider.notifier)
        .edit('pancreas', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    expect(source.calls, hasLength(3), reason: 'the cache was emptied');
  });

  testWidgets('leaving the page drops the pending answer', (tester) async {
    start();
    search.edit('pancreas', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    search.leave();
    source.answer(0, [_work('late')]);
    await tester.pump();
    expect(state().results, isNull);
    expect(source.cancelled, ['pancreas']);
  });

  // QA's verdict on 300767b: four cases.
  testWidgets('leaving during a search ends "searching"', (tester) async {
    start();
    search.edit('haikyu', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    expect(state().searching, isTrue);
    search.leave();
    await tester.pump(const Duration(seconds: 20));
    expect(state().searching, isFalse);
  });

  testWidgets('Enter four times while the same search runs: one call', (
    tester,
  ) async {
    start();
    search.edit('haikyu', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 4; i++) {
      expect(search.submit(languageCode: 'en'), isNull);
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(source.calls, hasLength(1));
  });

  testWidgets('a failure, then Try again five times 100 ms apart: two calls', (
    tester,
  ) async {
    start();
    search.edit('haikyu', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    source.fail(0, FailureKind.server);
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      search.retry(languageCode: 'en');
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(source.calls, hasLength(2));
  });

  testWidgets('a space added while the search runs: one call', (tester) async {
    start();
    search.edit('haikyu', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    search.edit('haikyu ', languageCode: 'en');
    await tester.pump(const Duration(milliseconds: 400));
    expect(source.calls, hasLength(1));
    expect(source.cancelled, isEmpty);
  });
}

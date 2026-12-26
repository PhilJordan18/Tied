import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/title_search_repository.dart';

/// What the search page shows (#33). [results] and [failure] belong to
/// [answered], which may differ from [text] while the person types.
@immutable
class TitleSearchState {
  const TitleSearchState({
    this.text = '',
    this.answered,
    this.results,
    this.failure,
    this.searching = false,
  });

  /// What is in the field.
  final String text;

  /// The query, with its language, that [results] or [failure] answer.
  final String? answered;
  final List<TitleSearchResult>? results;
  final DataFailure? failure;

  /// A search is under way; earlier results stay, dimmed by the screen.
  final bool searching;

  /// The validated order: animated works first, then the others under
  /// "Hors animation", each group in the source's order.
  List<TitleSearchResult> get animated => [
    for (final result in results ?? const <TitleSearchResult>[])
      if (result.animation) result,
  ];

  List<TitleSearchResult> get notAnimated => [
    for (final result in results ?? const <TitleSearchResult>[])
      if (!result.animation) result,
  ];

  /// Both groups, as announced.
  int get count => results?.length ?? 0;

  TitleSearchState copyWith({
    String? text,
    String? answered,
    List<TitleSearchResult>? results,
    DataFailure? failure,
    bool? searching,
  }) => TitleSearchState(
    text: text ?? this.text,
    answered: answered ?? this.answered,
    results: results ?? this.results,
    failure: failure ?? this.failure,
    searching: searching ?? this.searching,
  );
}

/// Debounce, minimum length, newest answer wins, memory cache (#33, slice 2).
///
/// - Typing searches after [pause], from [minLength] characters; Enter sends
///   even one, so a title such as "K" can be found (QA point 1).
/// - Enter opens the first result only if the results answer what is in the
///   field; otherwise it searches at once (QA point 2).
/// - A replaced search is cancelled: no late answer, no further retry (QA
///   point 3).
/// - The cache is keyed by query and language, held in memory only, and
///   emptied on sign-out with every pending answer (QA point 6).
class TitleSearchController extends Notifier<TitleSearchState> {
  static const pause = Duration(milliseconds: 300);
  static const minLength = 2;
  static const cacheSize = 30;

  // A map literal keeps insertion order: the oldest entry goes first.
  final _cache = <String, List<TitleSearchResult>>{};
  Timer? _timer;
  Completer<void>? _cancel;

  /// The key of the search under way: asking for it again sends nothing.
  String? _inFlight;
  String? _member;

  @override
  TitleSearchState build() {
    final gate = ref.watch(sessionGateProvider);
    _member = gate.currentMemberId;
    void onSession() {
      if (gate.currentMemberId != _member) ref.invalidateSelf();
    }

    gate.addListener(onSession);
    ref.onDispose(() {
      gate.removeListener(onSession);
      _stop();
      _cache.clear();
    });
    return const TitleSearchState();
  }

  /// The field changed. Nothing is sent while an input method is
  /// [composing] (a Japanese keyboard, for example).
  void edit(
    String text, {
    required String languageCode,
    bool composing = false,
  }) {
    _timer?.cancel();
    state = state.copyWith(text: text);
    if (composing) return;
    if (text.trim().runes.length < minLength) {
      _stop();
      state = TitleSearchState(text: text);
      return;
    }
    _timer = Timer(pause, () => _search(text, languageCode));
  }

  /// Enter, or the keyboard's search key. Returns the key of the result to
  /// open, or null when it searched instead (or did nothing).
  String? submit({required String languageCode, bool composing = false}) {
    if (composing || state.text.trim().isEmpty) return null;
    _timer?.cancel();
    final first = [...state.animated, ...state.notAnimated].firstOrNull;
    if (!state.searching &&
        state.answered == _key(state.text, languageCode) &&
        first != null) {
      return first.key;
    }
    _search(state.text, languageCode);
    return null;
  }

  /// Searches at once for words written on another page.
  void lookFor(String text, {required String languageCode}) {
    edit(text, languageCode: languageCode);
    submit(languageCode: languageCode);
  }

  /// Try again: asks the source even if an answer is cached.
  void retry({required String languageCode}) {
    _cache.remove(_key(state.text, languageCode));
    _search(state.text, languageCode);
  }

  /// The page closed: pending answers are dropped, the cache is kept, and
  /// the page finds no search under way when it comes back.
  void leave() {
    _stop();
    if (state.searching) {
      state = TitleSearchState(
        text: state.text,
        answered: state.answered,
        results: state.results,
        failure: state.failure,
      );
    }
  }

  void _stop() {
    _timer?.cancel();
    _cancel?.complete();
    _cancel = null;
    _inFlight = null;
  }

  static String _key(String text, String languageCode) =>
      '$languageCode\u0000${foldForSearch(text)}';

  Future<void> _search(String text, String languageCode) async {
    final key = _key(text, languageCode);
    // Enter, Try again or a trailing space while the same search runs.
    if (key == _inFlight) return;
    _cancel?.complete();
    _cancel = null;
    _inFlight = null;
    final cached = _cache[key];
    if (cached != null) {
      state = TitleSearchState(
        text: state.text,
        answered: key,
        results: cached,
      );
      return;
    }
    final cancel = _cancel = Completer<void>();
    _inFlight = key;
    state = TitleSearchState(
      text: state.text,
      answered: state.answered,
      results: state.results,
      searching: true,
    );
    try {
      final results = await ref
          .read(titleSearchRepositoryProvider)
          .search(
            text.trim(),
            languageCode: languageCode,
            cancel: cancel.future,
          );
      if (!ref.mounted || cancel.isCompleted) return;
      _cache.remove(key);
      _cache[key] = results;
      while (_cache.length > cacheSize) {
        _cache.remove(_cache.keys.first);
      }
      _cancel = null;
      _inFlight = null;
      state = TitleSearchState(
        text: state.text,
        answered: key,
        results: results,
      );
    } on DataFailure catch (failure) {
      if (!ref.mounted || cancel.isCompleted) return;
      _cancel = null;
      _inFlight = null;
      state = TitleSearchState(
        text: state.text,
        answered: key,
        failure: failure,
      );
    }
  }
}

final titleSearchProvider =
    NotifierProvider<TitleSearchController, TitleSearchState>(
      TitleSearchController.new,
    );

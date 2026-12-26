import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/poster.dart' show posterFileOf;
import '../../components/state_views.dart';
import '../../components/title_row.dart';
import '../../data/catalog_repository.dart' show TitleKind;
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/title_search_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import 'title_search_controller.dart';

/// The catalog function refuses a longer query (#32).
const int searchMaxLength = 100;

/// Where the list of results was when a title opened: the page is rebuilt
/// on the way back, and the person finds the row they left. With the keyboard,
/// the focus is on that row again (#226). In memory only.
final searchPlaceProvider = NotifierProvider<SearchPlace, SearchPlaceKept>(
  SearchPlace.new,
);

typedef SearchPlaceKept = ({double offset, String? row});

class SearchPlace extends Notifier<SearchPlaceKept> {
  @override
  SearchPlaceKept build() {
    // Forgotten with the person, like the search itself.
    final gate = ref.watch(sessionGateProvider);
    final member = gate.currentMemberId;
    void onSession() {
      if (gate.currentMemberId != member) ref.invalidateSelf();
    }

    gate.addListener(onSession);
    ref.onDispose(() => gate.removeListener(onSession));
    return (offset: 0, row: null);
  }

  void keep(SearchPlaceKept place) => state = place;

  void used() => state = (offset: state.offset, row: null);
}

/// The Discover tab: search for a title (#33). Animated works first, the
/// others under "Not animated", in the source's order within each group.
class TitleSearchScreen extends ConsumerStatefulWidget {
  const TitleSearchScreen({
    super.key,
    required this.onOpen,
    required this.onSignIn,
  });

  /// A result was added to Tied: its work id. The key of the result is
  /// never shown, stored or put in an address (#33).
  final ValueChanged<String> onOpen;
  final VoidCallback onSignIn;

  @override
  ConsumerState<TitleSearchScreen> createState() => _TitleSearchScreenState();
}

class _TitleSearchScreenState extends ConsumerState<TitleSearchScreen> {
  late final TextEditingController _field;
  late final ScrollController _scroll;
  final _focus = FocusNode();
  String _lastText = '';
  bool _lastComposing = false;
  String? _language;

  /// The key of the result the person left from with the keyboard.
  late final String? _left;

  TitleSearchController get _search => ref.read(titleSearchProvider.notifier);

  bool get _composing =>
      _field.value.composing.isValid && !_field.value.composing.isCollapsed;

  @override
  void initState() {
    super.initState();
    // The provider outlives the page: coming back shows the last search.
    _field = TextEditingController(text: ref.read(titleSearchProvider).text)
      ..addListener(_changed);
    _lastText = _field.text;
    _scroll = ScrollController(
      initialScrollOffset: ref.read(searchPlaceProvider).offset,
    );
    // Once: a later visit may find the same title.
    final place = ref.read(searchPlaceProvider.notifier);
    _left = ref.read(searchPlaceProvider).row;
    WidgetsBinding.instance.addPostFrameCallback((_) => place.used());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).languageCode;
    final changed = _language != null && _language != language;
    _language = language;
    // Results in the old language would stay until the next search.
    if (changed && _field.text.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search.edit(_field.text, languageCode: language);
      });
    }
  }

  @override
  void dispose() {
    _field
      ..removeListener(_changed)
      ..dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Words written on Home, while this page was already there.
  void _follow() {
    if (!mounted) return;
    final text = ref.read(titleSearchProvider).text;
    if (text == _field.text) return;
    _lastText = text;
    _field.text = text;
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Only a new text, or the end of a composition, is an edit: a cursor
  /// move would otherwise clear the results of a one-letter search.
  void _changed() {
    final composing = _composing;
    if (_field.text == _lastText && !(_lastComposing && !composing)) {
      _lastComposing = composing;
      return;
    }
    _lastText = _field.text;
    _lastComposing = composing;
    _search.edit(_field.text, languageCode: _language!, composing: composing);
  }

  /// Returns whether a result was opened.
  bool _submit() {
    final key = _search.submit(languageCode: _language!, composing: _composing);
    if (key == null) return false;
    final state = ref.read(titleSearchProvider);
    final chosen = [
      ...state.animated,
      ...state.notAnimated,
    ].where((result) => result.key == key).firstOrNull;
    if (chosen == null) return false;
    _open(chosen);
    return true;
  }

  /// The key of the result being added, and the last one that failed.
  String? _opening;
  ({String key, DataFailure failure})? _failed;

  /// Whether the page is still there for [member]. Otherwise the answer is
  /// dropped, and the next result can be opened.
  bool _stillFor(String? member) {
    if (!mounted) return false;
    if (ref.read(sessionGateProvider).currentMemberId == member) return true;
    setState(() => _opening = null);
    return false;
  }

  /// Adds the work to Tied, then opens it. Its answer opens nothing once the
  /// page is gone or someone else is signed in (QA condition 6).
  Future<void> _open(TitleSearchResult result) async {
    if (_opening != null) return;
    final row = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<_ResultRow>()
        ?.result
        .key;
    final member = ref.read(sessionGateProvider).currentMemberId;
    setState(() {
      _opening = result.key;
      _failed = null;
    });
    try {
      final id = await ref.read(titleImportRepositoryProvider).open(result.key);
      if (!mounted || !_stillFor(member)) return;
      _search.leave();
      ref.read(searchPlaceProvider.notifier).keep((
        offset: _scroll.offset,
        row: row == result.key ? row : null,
      ));
      setState(() => _opening = null);
      widget.onOpen(id);
    } on DataFailure catch (failure) {
      // The failure of the person before is neither shown nor said.
      if (!mounted || !_stillFor(member)) return;
      setState(() {
        _opening = null;
        _failed = (key: result.key, failure: failure);
      });
      // iOS has no live regions: the line under the row is said once.
      final line = _problem(AppLocalizations.of(context), failure).$1;
      if (line != null) {
        SemanticsService.sendAnnouncement(
          View.of(context),
          line,
          Directionality.of(context),
        );
      }
      if (failure.kind == FailureKind.authExpired) widget.onSignIn();
    }
  }

  void _clear() {
    _field.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final state = ref.watch(titleSearchProvider);
    if (state.text != _field.text) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(TiedSpacing.lg),
      children: [
        PageHeading(title: labels.searchTitle),
        const SizedBox(height: TiedSpacing.lg),
        TiedFocusRing(
          child: TextField(
            key: const ValueKey('search-field'),
            controller: _field,
            focusNode: _focus,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) {
              // The result page is on top: the field must not take focus.
              if (!_submit()) _focus.requestFocus();
            },
            inputFormatters: [
              LengthLimitingTextInputFormatter(searchMaxLength),
            ],
            decoration: InputDecoration(
              labelText: labels.searchTitle,
              helperText: state.text.trim().isEmpty ? labels.searchHint : null,
              prefixIcon: const Icon(Icons.search),
              suffixIcon: state.text.isEmpty
                  ? null
                  : TiedFocusRing(
                      child: IconButton(
                        key: const ValueKey('search-clear'),
                        tooltip: labels.searchClear,
                        onPressed: _clear,
                        icon: const Icon(Icons.close),
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.lg),
        _Status(state: state),
        _Body(
          state: state,
          opening: _opening,
          left: _left,
          failed: _failed,
          onOpen: _open,
          onRetry: () => _search.retry(languageCode: _language!),
          onSignIn: widget.onSignIn,
        ),
        if (state.results?.isNotEmpty ?? false) ...[
          const SizedBox(height: TiedSpacing.lg),
          const TmdbNotice(),
        ],
      ],
    );
  }
}

/// What a screen reader hears when the page changes, once.
class _Status extends StatelessWidget {
  const _Status({required this.state});

  final TitleSearchState state;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    // Before any result the loading shapes speak; failures and "no title"
    // are cards that speak for themselves.
    final results = state.results;
    final spoken = results == null || results.isEmpty
        ? ''
        : state.searching
        ? labels.searchSearching
        : labels.searchResults(state.count);
    // A node of zero size may be dropped, and nothing would be heard.
    return Semantics(
      liveRegion: true,
      label: spoken,
      child: const SizedBox(width: double.infinity, height: 1),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.state,
    required this.opening,
    required this.left,
    required this.failed,
    required this.onOpen,
    required this.onRetry,
    required this.onSignIn,
  });

  final TitleSearchState state;
  final String? opening;
  final String? left;
  final ({String key, DataFailure failure})? failed;
  final ValueChanged<TitleSearchResult> onOpen;
  final VoidCallback onRetry;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final failure = state.failure;
    final results = state.results;
    if (failure != null && !state.searching) {
      return switch (failure.kind) {
        FailureKind.authExpired => StateCard(
          title: labels.searchExpired,
          actionLabel: labels.searchSignIn,
          onAction: onSignIn,
        ),
        // No countdown: the SDK does not give the delay (#164).
        FailureKind.tooManyRequests => StateCard(
          title: labels.searchPaused,
          actionLabel: labels.searchRetry,
          onAction: onRetry,
        ),
        _ => StateCard(
          title: labels.searchFailed,
          actionLabel: labels.searchRetry,
          onAction: onRetry,
        ),
      };
    }
    if (results == null) {
      return state.searching
          ? const LoadingSkeleton.rows()
          : const SizedBox.shrink();
    }
    if (results.isEmpty && !state.searching) {
      return StateCard.empty(
        title: labels.searchNone,
        message: labels.searchNoneBody,
      );
    }
    final theme = Theme.of(context);
    // Earlier results stay, dimmed, while the next search runs.
    return Opacity(
      opacity: state.searching ? 0.45 : 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final result in state.animated)
            _ResultRow(
              result: result,
              opening: opening == result.key,
              autofocus: left == result.key,
              failure: failed?.key == result.key ? failed!.failure : null,
              onOpen: onOpen,
            ),
          if (state.notAnimated.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: TiedSpacing.md),
              child: Semantics(
                header: true,
                child: Text(
                  labels.searchNotAnimated,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ),
            for (final result in state.notAnimated)
              _ResultRow(
                result: result,
                opening: opening == result.key,
                autofocus: left == result.key,
                failure: failed?.key == result.key ? failed!.failure : null,
                onOpen: onOpen,
              ),
          ],
        ],
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.result,
    required this.opening,
    required this.autofocus,
    required this.failure,
    required this.onOpen,
  });

  final TitleSearchResult result;
  final bool opening;
  final bool autofocus;
  final DataFailure? failure;
  final ValueChanged<TitleSearchResult> onOpen;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final kind = switch (result.kind) {
      TitleKind.film => labels.searchFilm,
      // Search never returns a special: the season structure tells (#34).
      TitleKind.series || TitleKind.special => labels.searchSeries,
    };
    final year = result.year?.toString() ?? '';
    final line = year.isEmpty ? kind : labels.searchRowLine(kind, year);
    // The original title tells apart two works with the same name.
    final spoken = [
      result.title,
      ?result.originalTitle,
      kind.toLowerCase(),
      if (year.isNotEmpty) year,
      if (!result.animation) labels.searchNotAnimated.toLowerCase(),
      if (opening) labels.searchOpening,
    ].join(', ');
    final (problem, retry) = _problem(labels, failure);
    final row = TiedFocusRing(
      radius: TiedRadii.card,
      child: Semantics(
        container: true,
        button: true,
        label: spoken,
        // excludeSemantics drops the InkWell's own tap: give it back.
        onTap: () => onOpen(result),
        excludeSemantics: true,
        child: InkWell(
          key: ObjectKey(result),
          autofocus: autofocus,
          borderRadius: BorderRadius.circular(TiedRadii.card),
          onTap: () => onOpen(result),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: TiedSpacing.sm),
            child: TitleRow(
              title: result.title,
              posterFile: posterFileOf(result.posterUrl),
              detail: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (result.originalTitle case final original?) Text(original),
                  Text(line),
                  if (opening) Text(labels.searchOpening),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row,
          // Announced once by the page when it fails, not as a live region too.
          if (problem != null)
            Semantics(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: TiedSpacing.sm,
                children: [
                  Text(problem),
                  if (retry)
                    TiedFocusRing(
                      child: TextButton(
                        onPressed: () => onOpen(result),
                        child: Text(labels.searchRetry),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The line under a result whose import failed, and whether trying again
/// can help. An expired session goes to sign-in instead.
(String?, bool) _problem(AppLocalizations labels, DataFailure? failure) =>
    switch (failure?.kind) {
      null || FailureKind.authExpired => (null, false),
      FailureKind.notFound => (labels.searchUnavailable, false),
      FailureKind.refused => (labels.searchRefused, false),
      _ => (failureText(labels, failure!), true),
    };

/// TMDB's notice, in English in both languages (the wording its
/// attribution rules give), with its official logo, unmodified.
class TmdbNotice extends StatelessWidget {
  const TmdbNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sentence = AppLocalizations.of(context).searchTmdbNotice;
    return Row(
      children: [
        ExcludeSemantics(
          child: Image.asset('assets/images/tmdb_logo_short.png', height: 14),
        ),
        const SizedBox(width: TiedSpacing.md),
        Expanded(
          child: Semantics(
            attributedLabel: AttributedString(
              sentence,
              attributes: [
                LocaleStringAttribute(
                  range: TextRange(start: 0, end: sentence.length),
                  locale: const Locale('en'),
                ),
              ],
            ),
            excludeSemantics: true,
            child: Text(sentence, style: theme.textTheme.bodySmall),
          ),
        ),
      ],
    );
  }
}

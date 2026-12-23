import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/state_views.dart';
import '../../components/title_row.dart';
import '../../data/catalog_repository.dart' show TitleKind;
import '../../data/data_errors.dart';
import '../../data/title_search_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import 'title_search_controller.dart';

/// The catalog function refuses a longer query (#32).
const int searchMaxLength = 100;

/// The result a person chose, held in memory only: its key is never shown,
/// stored or put in an address (#33).
final openedSearchResultProvider =
    NotifierProvider<OpenedSearchResult, TitleSearchResult?>(
      OpenedSearchResult.new,
    );

class OpenedSearchResult extends Notifier<TitleSearchResult?> {
  @override
  TitleSearchResult? build() => null;

  void open(TitleSearchResult result) => state = result;
}

/// The Discover tab: search for a title (#33). Animated works first, the
/// others under "Not animated", in the source's order within each group.
class TitleSearchScreen extends ConsumerStatefulWidget {
  const TitleSearchScreen({
    super.key,
    required this.onOpen,
    required this.onSignIn,
  });

  /// A result was chosen; [openedSearchResultProvider] holds it.
  final VoidCallback onOpen;
  final VoidCallback onSignIn;

  @override
  ConsumerState<TitleSearchScreen> createState() => _TitleSearchScreenState();
}

class _TitleSearchScreenState extends ConsumerState<TitleSearchScreen> {
  late final TextEditingController _field;
  final _focus = FocusNode();
  String _lastText = '';
  bool _lastComposing = false;
  String? _language;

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
    super.dispose();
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

  void _open(TitleSearchResult result) {
    _search.leave();
    ref.read(openedSearchResultProvider.notifier).open(result);
    widget.onOpen();
  }

  void _clear() {
    _field.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final state = ref.watch(titleSearchProvider);
    return ListView(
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
    required this.onOpen,
    required this.onRetry,
    required this.onSignIn,
  });

  final TitleSearchState state;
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
            _ResultRow(result: result, onOpen: onOpen),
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
              _ResultRow(result: result, onOpen: onOpen),
          ],
        ],
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.result, required this.onOpen});

  final TitleSearchResult result;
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
    ].join(', ');
    return Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.sm),
      child: TiedFocusRing(
        radius: TiedRadii.card,
        child: Semantics(
          button: true,
          label: spoken,
          excludeSemantics: true,
          child: InkWell(
            key: ObjectKey(result),
            borderRadius: BorderRadius.circular(TiedRadii.card),
            onTap: () => onOpen(result),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: TiedSpacing.sm),
              child: TitleRow(
                title: result.title,
                detail: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (result.originalTitle case final original?)
                      Text(original),
                    Text(line),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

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
          child: SvgPicture.asset(
            'assets/images/tmdb_logo_short.svg',
            height: 14,
          ),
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

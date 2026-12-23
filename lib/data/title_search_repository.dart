import 'catalog_repository.dart' show TitleKind;

/// One work found by a search (#33). Only what the catalog function's
/// `search` gives (`docs/catalog/access-layer.md`): no episode count, no
/// length, no "special".
class TitleSearchResult {
  const TitleSearchResult({
    required this.key,
    required this.title,
    required this.kind,
    required this.animation,
    this.originalTitle,
    this.year,
    this.posterUrl,
  });

  /// Opaque and provisional: opens the title page, is never shown, never
  /// stored and never put in an address (#32, QA condition 5).
  final String key;

  final String title;

  /// Shown only when it differs from [title].
  final String? originalTitle;

  /// [TitleKind.film] or [TitleKind.series]: a search cannot tell a special.
  final TitleKind kind;
  final int? year;
  final Uri? posterUrl;

  /// The source lists it as animation. False does not prove live action.
  final bool animation;
}

abstract interface class TitleSearchRepository {
  /// The works matching [query], in the source's order, titles in
  /// [languageCode] (`fr` or `en`). Throws only a `DataFailure`.
  ///
  /// Once [cancel] completes, the search makes no further call and its answer
  /// is no longer wanted.
  Future<List<TitleSearchResult>> search(
    String query, {
    required String languageCode,
    Future<void>? cancel,
  });
}

/// Latin letters with an accent or a macron, and ligatures, written as
/// escapes: they are a table, not interface text.
const _folded = {
  '\u00e0': 'a',
  '\u00e1': 'a',
  '\u00e2': 'a',
  '\u00e4': 'a',
  '\u00e3': 'a',
  '\u00e5': 'a',
  '\u0101': 'a',
  '\u00e7': 'c',
  '\u00e9': 'e',
  '\u00e8': 'e',
  '\u00ea': 'e',
  '\u00eb': 'e',
  '\u0113': 'e',
  '\u00ed': 'i',
  '\u00ec': 'i',
  '\u00ee': 'i',
  '\u00ef': 'i',
  '\u012b': 'i',
  '\u00f1': 'n',
  '\u00f3': 'o',
  '\u00f2': 'o',
  '\u00f4': 'o',
  '\u00f6': 'o',
  '\u00f5': 'o',
  '\u014d': 'o',
  '\u00fa': 'u',
  '\u00f9': 'u',
  '\u00fb': 'u',
  '\u00fc': 'u',
  '\u016b': 'u',
  '\u00fd': 'y',
  '\u00ff': 'y',
  '\u0153': 'oe',
  '\u00e6': 'ae',
  '\u00df': 'ss',
};

/// [text] as compared by a search: lower case, Latin accents and macrons
/// removed (Suizo with a macron reads "suizo"), spaces trimmed and collapsed. Other scripts
/// are kept as they are.
String foldForSearch(String text) => text
    .toLowerCase()
    .split('')
    .map((c) => _folded[c] ?? c)
    .join()
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');

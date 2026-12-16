/// Provisional models: they follow `docs/product.md` and the design, not a
/// schema. The data contract is #72; identifiers and episode numbering are
/// #31.
enum TitleKind { film, series, special }

enum TitleRelationKind { special, sequel }

/// Says that a title is attached to another one, and how.
class TitleRelation {
  const TitleRelation({required this.kind, required this.toTitleId});

  final TitleRelationKind kind;
  final String toTitleId;
}

class Season {
  const Season({
    required this.number,
    required this.firstEpisode,
    required this.episodeCount,
  });

  final int number;

  /// Episodes are numbered across the whole title, from 1.
  final int firstEpisode;
  final int episodeCount;

  int get lastEpisode => firstEpisode + episodeCount - 1;
}

class CatalogTitle {
  const CatalogTitle({
    required this.id,
    required this.name,
    required this.kind,
    required this.episodeCount,
    this.seasons = const [],
    this.relation,
  });

  final String id;
  final String name;
  final TitleKind kind;

  /// 1 for a film.
  final int episodeCount;

  /// Empty for a film or a special.
  final List<Season> seasons;

  /// Null when the title stands alone.
  final TitleRelation? relation;
}

/// For a regional offer, not knowing and knowing there is none are two
/// different states (`docs/product.md`).
enum OfferAvailability { unknown, confirmedUnavailable, available }

abstract interface class CatalogRepository {
  Future<List<CatalogTitle>> titles();

  Future<CatalogTitle> title(String titleId);

  /// The specials and sequels attached to [titleId].
  Future<List<CatalogTitle>> relatedTitles(String titleId);

  Future<OfferAvailability> offerAvailability(
    String titleId, {
    required String countryCode,
  });
}

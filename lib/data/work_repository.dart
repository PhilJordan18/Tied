import 'catalog_repository.dart' show TitleKind;

/// A work as the title page shows it (#34), in the terms of
/// `docs/catalog/model.md` (#31): segments, episode numbers, relations.

/// The relation types of #31 §5. `prequel` is never stored: it is a `sequel`
/// read from the other end ([WorkRelation.fromThisWork] false).
enum RelationType { sequel, sideStory, recapFilm, alternativeVersion, spinOff }

/// The names a work goes by. Every field may be missing: a work whose TMDB
/// values were purged (#32) keeps no title at all.
class WorkTitles {
  const WorkTitles({
    this.title,
    this.titleFr,
    this.originalTitle,
    this.posterPath,
  });

  final String? title;
  final String? titleFr;
  final String? originalTitle;

  /// TMDB's file of the poster, read with the names for the room (#204);
  /// null when there is none or it was purged.
  final String? posterPath;

  /// The French title in French when there is one, else the main title. Null
  /// means unknown: the screen writes so, it never shows an empty name.
  String? shown(String languageCode) =>
      (languageCode == 'fr' ? titleFr : null) ?? title;

  /// The original title, only when it differs from the one [shown].
  String? original(String languageCode) {
    final original = originalTitle;
    return original != null && original != shown(languageCode)
        ? original
        : null;
  }
}

/// A season, a part of a season, or the specials (season 0).
class WorkSegment {
  const WorkSegment({
    required this.id,
    required this.seasonNumber,
    required this.episodeCount,
    this.partNumber,
  });

  final String id;
  final int seasonNumber;

  /// Null when the season aired as one block.
  final int? partNumber;

  /// How many episodes the database holds for it.
  final int episodeCount;

  /// Outside the numbering: never counted in the work's episodes.
  bool get isSpecials => seasonNumber == 0;

  // A value: a work read again after a refresh keeps its open folds' numbers.
  @override
  bool operator ==(Object other) =>
      other is WorkSegment &&
      other.id == id &&
      other.seasonNumber == seasonNumber &&
      other.partNumber == partNumber &&
      other.episodeCount == episodeCount;

  @override
  int get hashCode => Object.hash(id, seasonNumber, partNumber, episodeCount);
}

class WorkRelation {
  const WorkRelation({
    required this.type,
    required this.fromThisWork,
    required this.workId,
    required this.titles,
  });

  final RelationType type;

  /// True when this work is the "from" end: for [RelationType.sequel], the
  /// other work follows this one.
  final bool fromThisWork;
  final String workId;
  final WorkTitles titles;
}

class Work {
  const Work({
    required this.id,
    required this.kind,
    required this.titles,
    this.year,
    this.posterPath,
    this.segments = const [],
    this.relations = const [],
  });

  final String id;

  /// [TitleKind.series] or [TitleKind.film].
  final TitleKind kind;
  final WorkTitles titles;
  final int? year;

  /// TMDB's file of the poster, such as `/abc.jpg`; null when there is none
  /// or it was purged (#204).
  final String? posterPath;

  /// In order of season, then part. Empty for a film.
  final List<WorkSegment> segments;

  /// Only verified relations exist: an empty list means unknown, never none.
  final List<WorkRelation> relations;

  /// The episodes in the numbering, specials left out.
  int get numberedEpisodes => segments
      .where((segment) => !segment.isSpecials)
      .fold(0, (sum, segment) => sum + segment.episodeCount);
}

/// An episode in the numbering of a work (#47): what a room confirms.
class WorkEpisode {
  const WorkEpisode({
    required this.id,
    required this.ordinal,
    this.seasonNumber,
    this.number,
  });

  final String id;

  /// Its place in the whole work, from the first episode: the room's resume
  /// point is one.
  final int ordinal;

  /// Null for a film.
  final int? seasonNumber;

  /// Episode n of its season, as shown to members. Null for a film.
  final int? number;
}

abstract interface class WorkRepository {
  /// The work [workId] with its segments and relations. Throws only a
  /// `DataFailure`: `notFound` for an unknown id.
  Future<Work> work(String workId);

  /// The titles of several works, by id. An unknown id has no entry.
  Future<Map<String, WorkTitles>> titles(Set<String> workIds);

  /// The episode numbers of [segment], in order: episode n of its season, as
  /// shown to members. A special may have none (null). Throws a `DataFailure`
  /// when fewer numbers come back than the segment holds, rather than show a
  /// cut list as complete.
  Future<List<int?>> episodeNumbers(WorkSegment segment);

  /// Every numbered episode of [workId], in order, specials left out. Throws a
  /// `DataFailure` rather than return a cut list.
  Future<List<WorkEpisode>> episodes(String workId);
}

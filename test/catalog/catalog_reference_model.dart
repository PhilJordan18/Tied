// Executable reference for the catalog model of #31 (docs/catalog/model.md).
//
// It lives under test/ on purpose: it is a specification, not app code. When
// #72 and the session/progress features (#46, #48, #49, #52) implement these
// rules for real, they must pass the same cases as catalog_progress_rules_test.dart.

/// A work: one series (all its seasons and parts) or one film.
enum WorkKind { series, film }

/// Regular episodes form the numbered sequence of a work. Specials sit outside
/// it and never move progress. A film has exactly one unit, of kind [film].
enum EpisodeKind { regular, special, film }

/// Typed links between works, curated by Tied (Philippe's decision on #31).
/// Only `sequel` is stored for a chain; `prequel` is its inverse, derived.
enum RelationType { sequel, sideStory, recapFilm, alternativeVersion, spinOff }

class Work {
  Work(this.id, this.kind);
  final String id;
  final WorkKind kind;
}

/// A season or a part of a season. Parts are individually identifiable; a
/// season that aired in one block has a single segment with [part] null.
class Segment {
  Segment({
    required this.id,
    required this.workId,
    required this.season,
    this.part,
    this.isSpecials = false,
  });
  final String id;
  final String workId;
  final int season;
  final int? part;
  final bool isSpecials;
}

/// An episode, identified by a Tied id that never changes.
///
/// [ordinal] is the position in the work's numbered sequence (1, 2, 3...
/// across all seasons). It is null for specials. [number] is the number shown
/// within its season (continuous across parts of the same season).
class Episode {
  Episode({
    required this.id,
    required this.workId,
    required this.segmentId,
    required this.kind,
    required this.number,
    required this.ordinal,
  }) : assert(
         (kind == EpisodeKind.special) == (ordinal == null),
         'only specials have no ordinal',
       );
  final String id;
  final String workId;
  final String segmentId;
  final EpisodeKind kind;
  final int? number;
  final int? ordinal;
}

class RoomSession {
  RoomSession(this.workId, this.episodeIds, this.attendees, this.at);
  final String workId;
  final Set<String> episodeIds;
  final Set<String> attendees;
  final DateTime at;
}

/// A viewing: one person's pass through a work, with its own coverage and
/// rating (docs/product.md: a rewatch is a new viewing; the earlier one is
/// kept). [cycleId] is the room cycle this viewing follows, or null for a
/// viewing outside any room (for example Phil's complete 2021 solo viewing).
/// A new collective viewing of the same work is a new cycle.
///
/// A solo catch-up (S6) is its own viewing, with [cycleId] null and
/// [attachedTo] set to the member's viewing in the cycle (decision on #31,
/// 2026-12-17).
class Viewing {
  Viewing(
    this.id,
    this.member,
    this.workId,
    this.cycleId,
    Set<String> episodes, {
    this.attachedTo,
  }) : episodes = {...episodes};
  final String id;
  final String member;
  final String workId;
  final String? cycleId;
  final String? attachedTo;
  final Set<String> episodes;
}

/// Coverage a cycle's catch-up is measured against: the member's viewing in
/// that cycle plus the solo viewings explicitly attached to it. Nothing else
/// (an earlier viewing, another room or cycle, an unattached solo) counts.
Set<String> roomCoverage(
  String cycleId,
  String member,
  String workId,
  List<Viewing> viewings,
) {
  final mine = viewings.where((v) => v.member == member && v.workId == workId);
  final inCycle = mine.where((v) => v.cycleId == cycleId).map((v) => v.id);
  return mine
      .where((v) => v.cycleId == cycleId || inCycle.contains(v.attachedTo))
      .expand((v) => v.episodes)
      .toSet();
}

class Catalog {
  final Map<String, Work> works = {};
  final Map<String, Segment> segments = {};
  final Map<String, Episode> episodes = {};

  void addWork(Work w) => works[w.id] = w;
  void addSegment(Segment s) => segments[s.id] = s;

  void addEpisode(Episode e) {
    final work = works[e.workId]!;
    if (segments[e.segmentId]?.workId != e.workId) {
      throw StateError('segment ${e.segmentId} does not belong to ${e.workId}');
    }
    if (work.kind == WorkKind.film) {
      if (e.kind != EpisodeKind.film) {
        throw StateError('a film only holds its film unit');
      }
      if (episodes.values.any((x) => x.workId == e.workId)) {
        throw StateError('a film has exactly one unit');
      }
    } else if (e.kind == EpisodeKind.film) {
      throw StateError('a series has no film unit');
    }
    if (e.ordinal != null &&
        episodes.values.any(
          (x) => x.workId == e.workId && x.ordinal == e.ordinal,
        )) {
      throw StateError('ordinal ${e.ordinal} already used in ${e.workId}');
    }
    episodes[e.id] = e;
  }

  /// Regular (or film) episodes of a work, in sequence order.
  List<Episode> sequence(String workId) {
    final list =
        episodes.values
            .where((e) => e.workId == workId && e.ordinal != null)
            .toList()
          ..sort((a, b) => a.ordinal!.compareTo(b.ordinal!));
    return list;
  }

  /// Episodes that count for progress: same work, in the numbered sequence.
  Set<String> _counted(String workId, Iterable<String> ids) => ids
      .where(
        (id) => episodes[id]?.workId == workId && episodes[id]?.ordinal != null,
      )
      .toSet();

  /// Room marker: the first episode after the highest one confirmed in a room
  /// session. Null when the work is finished. Specials never move it.
  Episode? roomMarker(String workId, List<RoomSession> sessions) {
    final confirmed = _counted(
      workId,
      sessions.where((s) => s.workId == workId).expand((s) => s.episodeIds),
    );
    final seq = sequence(workId);
    if (confirmed.isEmpty) return seq.isEmpty ? null : seq.first;
    final highest = confirmed
        .map((id) => episodes[id]!.ordinal!)
        .reduce((a, b) => a > b ? a : b);
    for (final e in seq) {
      if (e.ordinal! > highest) return e;
    }
    return null;
  }

  /// Catch-up gap of one member in one room: episodes confirmed in that room's
  /// sessions held while they were a member, minus [roomViewingCoverage], the
  /// coverage of their viewing for that room (see [roomCoverage]). A set, not a
  /// counter: attending a later session never closes a gap.
  List<Episode> catchUp(
    String workId,
    String member,
    List<RoomSession> sessions,
    Set<String> roomViewingCoverage, {
    DateTime? joinedAt,
  }) {
    final confirmed = _counted(
      workId,
      sessions
          .where((s) => s.workId == workId)
          .where((s) => joinedAt == null || !s.at.isBefore(joinedAt))
          .expand((s) => s.episodeIds),
    );
    final missing = confirmed.difference(roomViewingCoverage);
    return missing.map((id) => episodes[id]!).toList()
      ..sort((a, b) => a.ordinal!.compareTo(b.ordinal!));
  }

  /// Groups episodes into runs of consecutive ordinals, e.g. [6,7,8,9] -> one
  /// run, [7,9] -> two runs. Adjacency is by ordinal, so a run may cross a part
  /// or a season boundary.
  List<List<Episode>> runs(List<Episode> sorted) {
    final out = <List<Episode>>[];
    for (final e in sorted) {
      if (out.isNotEmpty && out.last.last.ordinal! + 1 == e.ordinal) {
        out.last.add(e);
      } else {
        out.add([e]);
      }
    }
    return out;
  }
}

/// A link from a Tied entity to a provider id. Progress never references it.
class ExternalRef {
  ExternalRef({
    required this.provider,
    required this.externalId,
    required this.tiedId,
    required this.fetchedAt,
  });
  final String provider; // 'tmdb', 'wikidata', 'mal'
  final String externalId;
  final String tiedId;
  final DateTime fetchedAt;
}

/// Mapping store. TMDB rows must be refreshed or deleted within 6 months
/// (TMDB API terms §1.C, docs/catalog/source-evaluation.md); Wikidata (CC0)
/// has no limit.
class ExternalMapping {
  final List<ExternalRef> refs = [];

  void put(ExternalRef r) {
    refs.removeWhere(
      (x) => x.provider == r.provider && x.externalId == r.externalId,
    );
    refs.removeWhere((x) => x.provider == r.provider && x.tiedId == r.tiedId);
    refs.add(r);
  }

  String? tiedIdFor(String provider, String externalId) => refs
      .where((r) => r.provider == provider && r.externalId == externalId)
      .map((r) => r.tiedId)
      .firstOrNull;

  /// Rows that must be refreshed or deleted now.
  List<ExternalRef> due(DateTime now) => refs
      .where((r) => r.provider == 'tmdb')
      .where((r) => !now.isBefore(_addMonths(r.fetchedAt, 6)))
      .toList();

  void removeWhere(bool Function(ExternalRef) test) => refs.removeWhere(test);

  static DateTime _addMonths(DateTime d, int months) =>
      DateTime.utc(d.year, d.month + months, d.day, d.hour, d.minute);
}

class Relation {
  Relation(this.from, this.to, this.type);
  final String from;
  final String to;
  final RelationType type;
}

enum RelationState { verified, unknown }

/// Curated relations between works. Only verified relations are stored; an
/// absent relation reads as unknown, never as "none".
class Relations {
  Relations(this.catalog);
  final Catalog catalog;
  final List<Relation> _links = [];

  void add(Relation r) {
    if (r.from == r.to) throw StateError('a work cannot relate to itself');
    if (!catalog.works.containsKey(r.from) ||
        !catalog.works.containsKey(r.to)) {
      throw StateError('both works must exist');
    }
    if (_links.any(
      (l) => l.from == r.from && l.to == r.to && l.type == r.type,
    )) {
      throw StateError('duplicate relation');
    }
    if (r.type == RelationType.sequel && _reachesBySequel(r.to, r.from)) {
      throw StateError('sequel chain would loop');
    }
    _links.add(r);
  }

  bool _reachesBySequel(String start, String target) {
    final seen = <String>{};
    final stack = [start];
    while (stack.isNotEmpty) {
      final w = stack.removeLast();
      if (w == target) return true;
      if (!seen.add(w)) continue;
      stack.addAll(
        _links
            .where((l) => l.from == w && l.type == RelationType.sequel)
            .map((l) => l.to),
      );
    }
    return false;
  }

  List<String> sequelsOf(String work) => _links
      .where((l) => l.from == work && l.type == RelationType.sequel)
      .map((l) => l.to)
      .toList();

  /// Derived inverse of `sequel`.
  List<String> prequelsOf(String work) => _links
      .where((l) => l.to == work && l.type == RelationType.sequel)
      .map((l) => l.from)
      .toList();

  RelationState stateBetween(String a, String b) =>
      _links.any(
        (l) => (l.from == a && l.to == b) || (l.from == b && l.to == a),
      )
      ? RelationState.verified
      : RelationState.unknown;
}

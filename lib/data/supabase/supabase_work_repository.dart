import 'package:supabase_flutter/supabase_flutter.dart';

import '../catalog_repository.dart' show TitleKind;
import '../data_errors.dart';
import '../retry.dart';
import '../work_repository.dart';
import 'rows.dart';

/// A work read from the catalog tables (#34), with the columns already
/// granted to a signed-in person. Nothing is written here.
class SupabaseWorkRepository implements WorkRepository {
  const SupabaseWorkRepository(this._client);

  final SupabaseClient _client;

  // postgrest-dart sorts in descending order unless told otherwise.

  /// The API's default limit. A page shorter than this is the last one; a
  /// server that sends fewer per page is caught by the total check.
  static const _page = 1000;

  @override
  Future<Work> work(String workId) => withRetry(() async {
    final id = checkedUuid(workId);
    final worksCall = Future.value(
      _client
          .from('works')
          .select(
            'id,kind,title,title_fr,original_title,first_date,poster_path',
          )
          .eq('id', id)
          .retry(enabled: false),
    );
    final segmentsCall = Future.value(
      _client
          .from('segments')
          .select('id,season_number,part_number')
          .eq('work_id', id)
          .order('season_number', ascending: true)
          .order('part_number', ascending: true, nullsFirst: true)
          .retry(enabled: false),
    );
    final relationsCall = Future.value(
      _client
          .from('editorial_relations')
          .select('from_work_id,to_work_id,relation_type')
          .or('from_work_id.eq.$id,to_work_id.eq.$id')
          .retry(enabled: false),
    );
    final countsCall = _episodeCounts(id);
    // Each builder is wrapped once: awaiting a builder sends it again.
    // `Future.wait` lets the first error through for `withRetry` to read;
    // `.wait` on a record would hide it in a ParallelWaitError.
    await Future.wait(<Future<Object?>>[
      worksCall,
      segmentsCall,
      relationsCall,
      countsCall,
    ]);
    final (works, segments, relations, counts) = (
      await worksCall,
      await segmentsCall,
      await relationsCall,
      await countsCall,
    );
    if (works.isEmpty) throw const DataFailure(FailureKind.notFound);
    final others = {
      for (final row in relations)
        if (row case {
          'from_work_id': final String from,
          'to_work_id': final String to,
        })
          from == id ? to : from,
    };
    final titles = await _titlesOf(others);
    final row = rowOf(works, (row) => row is Map<String, dynamic> ? row : null);
    return Work(
      id: id,
      kind: switch (row['kind']) {
        'series' => TitleKind.series,
        'film' => TitleKind.film,
        _ => throw const DataFailure(FailureKind.unexpected),
      },
      titles: workTitlesFrom(row),
      year: switch (row['first_date']) {
        final String date => DateTime.tryParse(date)?.year,
        _ => null,
      },
      posterPath: switch (row['poster_path']) {
        final String path => path,
        _ => null,
      },
      segments: rowsOf(
        segments,
        (row) => switch (row) {
          {
            'id': final String segment,
            'season_number': final int season,
            'part_number': final int? part,
          } =>
            WorkSegment(
              id: segment,
              seasonNumber: season,
              partNumber: part,
              episodeCount: counts[segment] ?? 0,
            ),
          _ => null,
        },
      ),
      relations: rowsOf(
        relations,
        (row) => switch (row) {
          {
            'from_work_id': final String from,
            'to_work_id': final String to,
            'relation_type': final String type,
          } =>
            WorkRelation(
              type: switch (type) {
                'sequel' => RelationType.sequel,
                'side_story' => RelationType.sideStory,
                'recap_film' => RelationType.recapFilm,
                'alternative_version' => RelationType.alternativeVersion,
                'spin_off' => RelationType.spinOff,
                _ => throw const DataFailure(FailureKind.unexpected),
              },
              fromThisWork: from == id,
              workId: from == id ? to : from,
              titles: titles[from == id ? to : from] ?? const WorkTitles(),
            ),
          _ => null,
        },
      ),
    );
  }, idempotent: true);

  @override
  Future<Map<String, WorkTitles>> titles(Set<String> workIds) =>
      withRetry(() => _titlesOf(workIds), idempotent: true);

  /// 100 at a time: the ids are part of the address.
  Future<Map<String, WorkTitles>> _titlesOf(Set<String> workIds) async {
    final ids = [for (final id in workIds) checkedUuid(id)];
    final answers = await Future.wait([
      for (var from = 0; from < ids.length; from += 100)
        Future.value(
          _client
              .from('works')
              .select('id,title,title_fr,original_title,poster_path')
              .inFilter('id', ids.skip(from).take(100).toList())
              .retry(enabled: false),
        ),
    ]);
    return {
      for (final rows in answers)
        for (final row in rows)
          if (row case {'id': final String id}) id: workTitlesFrom(row),
    };
  }

  @override
  Future<List<int?>> episodeNumbers(WorkSegment segment) => withRetry(() async {
    final numbers = <int?>[];
    for (var from = 0; ; from += _page) {
      final rows = await _client
          .from('episodes')
          .select('episode_number')
          .eq('segment_id', checkedUuid(segment.id))
          // Specials have no ordinal: they follow their own numbers.
          .order('ordinal', ascending: true)
          .order('episode_number', ascending: true)
          .range(from, from + _page - 1)
          .retry(enabled: false);
      numbers.addAll(
        rowsOf(
          rows,
          (row) => switch (row) {
            {'episode_number': final int? number} => (number,),
            _ => null,
          },
        ).map((row) => row.$1),
      );
      if (rows.length < _page) break;
    }
    // A cut answer must never look complete (#34, QA condition 1). More is
    // fine: the daily refresh may add an episode while the page is open.
    if (numbers.length < segment.episodeCount) {
      throw const DataFailure(FailureKind.unexpected);
    }
    return numbers;
  }, idempotent: true);

  @override
  Future<List<WorkEpisode>> episodes(String workId) => withRetry(() async {
    final id = checkedUuid(workId);
    final found = <WorkEpisode>[];
    for (var from = 0; ; from += _page) {
      final page = await _client
          .from('episodes')
          .select('id,ordinal,season_number,episode_number')
          .eq('work_id', id)
          .not('ordinal', 'is', null)
          .order('ordinal', ascending: true)
          .range(from, from + _page - 1)
          .count(CountOption.exact)
          .retry(enabled: false);
      found.addAll(
        rowsOf(
          page.data,
          (row) => switch (row) {
            {
              'id': final String episode,
              'ordinal': final int ordinal,
              'season_number': final int? season,
              'episode_number': final int? number,
            } =>
              WorkEpisode(
                id: episode,
                ordinal: ordinal,
                seasonNumber: season,
                number: number,
              ),
            _ => null,
          },
        ),
      );
      // The API cuts a long answer without an error (#47, QA condition 2).
      if (found.length >= page.count || page.data.isEmpty) {
        if (found.length != page.count) {
          throw const DataFailure(FailureKind.unexpected);
        }
        return found;
      }
    }
  }, idempotent: true);

  /// How many episodes each segment of [workId] holds. A signed-in person
  /// may read named columns only, so an embedded `count` is refused: the
  /// segment of every episode is read in pages and checked against the
  /// server's exact count.
  Future<Map<String, int>> _episodeCounts(String workId) async {
    final counts = <String, int>{};
    var read = 0;
    for (var from = 0; ; from += _page) {
      final page = await _client
          .from('episodes')
          .select('segment_id')
          .eq('work_id', workId)
          .order('id', ascending: true)
          .range(from, from + _page - 1)
          .count(CountOption.exact)
          .retry(enabled: false);
      for (final row in page.data) {
        read++;
        // A film's episode belongs to no segment.
        if (row case {'segment_id': final String segment}) {
          counts.update(segment, (n) => n + 1, ifAbsent: () => 1);
        }
      }
      if (read >= page.count || page.data.isEmpty) {
        if (read != page.count) throw const DataFailure(FailureKind.unexpected);
        return counts;
      }
    }
  }
}

/// The names in a row of `works`. The purge (#32) leaves `?` as the title: that
/// is no title.
WorkTitles workTitlesFrom(Map<String, dynamic> row) => WorkTitles(
  title: switch (row['title']) {
    final String title when title != '?' => title,
    _ => null,
  },
  titleFr: switch (row['title_fr']) {
    final String title => title,
    _ => null,
  },
  originalTitle: switch (row['original_title']) {
    final String title => title,
    _ => null,
  },
  posterPath: switch (row['poster_path']) {
    final String path => path,
    _ => null,
  },
);

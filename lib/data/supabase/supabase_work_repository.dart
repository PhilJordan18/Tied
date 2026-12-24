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

  /// The API's default limit. A page shorter than this is the last one; a
  /// server that sends fewer per page is caught by the total check.
  static const _page = 1000;

  @override
  Future<Work> work(String workId) => withRetry(() async {
    final id = checkedUuid(workId);
    final (works, segments, relations) = await (
      _client
          .from('works')
          .select('id,kind,title,title_fr,original_title,first_date')
          .eq('id', id)
          .retry(enabled: false),
      _client
          .from('segments')
          .select('id,season_number,part_number,episodes(count)')
          .eq('work_id', id)
          .order('season_number')
          .order('part_number', nullsFirst: true)
          .retry(enabled: false),
      _client
          .from('editorial_relations')
          .select('from_work_id,to_work_id,relation_type')
          .or('from_work_id.eq.$id,to_work_id.eq.$id')
          .retry(enabled: false),
    ).wait;
    if (works.isEmpty) throw const DataFailure(FailureKind.notFound);
    final others = {
      for (final row in relations)
        if (row case {
          'from_work_id': final String from,
          'to_work_id': final String to,
        })
          from == id ? to : from,
    };
    final titles = <String, WorkTitles>{};
    if (others.isNotEmpty) {
      final rows = await _client
          .from('works')
          .select('id,title,title_fr,original_title')
          .inFilter('id', others.toList())
          .retry(enabled: false);
      for (final row in rows) {
        if (row case {'id': final String other}) titles[other] = _titles(row);
      }
    }
    final row = rowOf(works, (row) => row is Map<String, dynamic> ? row : null);
    return Work(
      id: id,
      kind: switch (row['kind']) {
        'series' => TitleKind.series,
        'film' => TitleKind.film,
        _ => throw const DataFailure(FailureKind.unexpected),
      },
      titles: _titles(row),
      year: switch (row['first_date']) {
        final String date => DateTime.tryParse(date)?.year,
        _ => null,
      },
      segments: rowsOf(segments, _segment),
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
  Future<List<int?>> episodeNumbers(WorkSegment segment) => withRetry(() async {
    final numbers = <int?>[];
    for (var from = 0; ; from += _page) {
      final rows = await _client
          .from('episodes')
          .select('episode_number')
          .eq('segment_id', checkedUuid(segment.id))
          // Specials have no ordinal: they follow their own numbers.
          .order('ordinal', nullsFirst: false)
          .order('episode_number')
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
    // A cut answer must never look complete (#34, QA condition 1).
    if (numbers.length != segment.episodeCount) {
      throw const DataFailure(FailureKind.unexpected);
    }
    return numbers;
  }, idempotent: true);

  /// The purge (#32) leaves `?` as the title: that is no title.
  static WorkTitles _titles(Map<String, dynamic> row) => WorkTitles(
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
  );

  static WorkSegment? _segment(Object? row) => switch (row) {
    {
      'id': final String id,
      'season_number': final int season,
      'part_number': final int? part,
      'episodes': [{'count': final int count}],
    } =>
      WorkSegment(
        id: id,
        seasonNumber: season,
        partNumber: part,
        episodeCount: count,
      ),
    _ => null,
  };
}

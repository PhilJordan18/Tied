import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/catalog_repository.dart' show TitleKind;
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/supabase/supabase_work_repository.dart';
import 'package:tied/data/work_repository.dart';

import 'support.dart';

const _work = '3f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
const _film = '7a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const _segment = '11111111-2222-4333-8444-555555555555';

/// The repository on a server whose tables answer [tables] (by path), and
/// what it was sent.
(SupabaseWorkRepository, List<http.Request>) _on(
  Map<String, http.Response Function(http.Request)> tables,
) {
  final sent = <http.Request>[];
  final client = SupabaseClient(
    origin,
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      sent.add(request);
      final answer = tables[request.url.pathSegments.last];
      final response = answer == null ? _rows([]) : answer(request);
      return http.Response.bytes(
        response.bodyBytes,
        response.statusCode,
        headers: response.headers,
        request: request,
      );
    }),
  );
  addTearDown(client.dispose);
  return (SupabaseWorkRepository(client), sent);
}

/// [rows], with the exact count PostgREST adds when asked: [total], else
/// as many as sent.
http.Response _rows(List<Object?> rows, {int? total}) => http.Response(
  jsonEncode(rows),
  200,
  headers: {
    'content-type': 'application/json; charset=utf-8',
    'content-range':
        '${rows.isEmpty ? '*' : '0-${rows.length - 1}'}'
        '/${total ?? rows.length}',
  },
);

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((failure) => failure.kind, 'kind', kind));

String _segmentId(int season, int? part) =>
    _segment.replaceFirst('5555', '${season}0${part ?? 0}0');

Map<String, Object?> _segmentRow(int season, int? part) => {
  'id': _segmentId(season, part),
  'season_number': season,
  'part_number': part,
};

/// The segment of each episode, as the count read gets them.
List<Map<String, Object?>> _episodesOf(Map<(int, int?), int> counts) => [
  for (final MapEntry(key: (season, part), value: n) in counts.entries)
    for (var i = 0; i < n; i++) {'segment_id': _segmentId(season, part)},
];

void main() {
  test('86: the work, its segments with their counts, and an unknown '
      'relation; only granted columns are asked', () async {
    final (works, sent) = _on({
      'works': (_) => _rows([
        {
          'id': _work,
          'kind': 'series',
          'title': '86 EIGHTY-SIX',
          'title_fr': null,
          'original_title': '86―エイティシックス―',
          'first_date': '2021-04-11',
          'poster_path': '/86.jpg',
        },
      ]),
      'segments': (_) =>
          _rows([_segmentRow(0, null), _segmentRow(1, 1), _segmentRow(1, 2)]),
      'episodes': (_) =>
          _rows(_episodesOf({(0, null): 5, (1, 1): 11, (1, 2): 12})),
    });
    final work = await works.work(_work);
    expect(work.kind, TitleKind.series);
    expect(work.titles.shown('fr'), '86 EIGHTY-SIX');
    expect(work.year, 2021);
    expect(work.posterPath, '/86.jpg');
    expect(
      [for (final s in work.segments) (s.seasonNumber, s.partNumber)],
      [(0, null), (1, 1), (1, 2)],
    );
    expect(work.numberedEpisodes, 23);
    expect(work.relations, isEmpty);
    final segments = sent.firstWhere(
      (request) => request.url.path.endsWith('/segments'),
    );
    expect(
      segments.url.queryParameters['order'],
      'season_number.asc.nullslast,part_number.asc.nullsfirst',
    );
    final asked = {
      for (final request in sent)
        request.url.pathSegments.last: request.url.queryParameters['select'],
    };
    expect(asked, {
      'works': 'id,kind,title,title_fr,original_title,first_date,poster_path',
      'segments': 'id,season_number,part_number',
      'episodes': 'segment_id',
      'editorial_relations': 'from_work_id,to_work_id,relation_type',
    });
  });

  test('a network cut on one of the parallel reads is offline, not '
      'unexpected; each table is asked once', () async {
    final (works, sent) = _on({
      'segments': (_) => throw http.ClientException('connection refused'),
    });
    await expectLater(works.work(_work), _fails(FailureKind.offline));
    final first = sent.takeWhile((r) => !r.url.path.endsWith('/segments'));
    expect(first.where((r) => r.url.path.endsWith('/works')), hasLength(1));
  });

  test('a work no row describes is not found; an id that is not a UUID '
      'sends nothing', () async {
    final (works, sent) = _on({});
    await expectLater(works.work(_work), _fails(FailureKind.notFound));
    sent.clear();
    await expectLater(works.work('fx-title-86'), _fails(FailureKind.notFound));
    expect(sent, isEmpty);
  });

  test('a purged work has no title, never "?"', () async {
    final (works, _) = _on({
      'works': (_) => _rows([
        {
          'id': _work,
          'kind': 'film',
          'title': '?',
          'title_fr': null,
          'original_title': null,
          'first_date': null,
        },
      ]),
    });
    final work = await works.work(_work);
    expect(work.titles.shown('fr'), isNull);
    expect(work.year, isNull);
  });

  test(
    'a sequel reads from both ends, with the other work\'s titles',
    () async {
      final (works, _) = _on({
        'works': (request) => _rows([
          if ('${request.url}'.contains('in.'))
            {
              'id': _film,
              'title': 'The Dumpster Battle',
              'title_fr': 'La Bataille de la décharge',
              'original_title': null,
            }
          else
            {
              'id': _work,
              'kind': 'series',
              'title': 'Haikyu!!',
              'title_fr': null,
              'original_title': null,
              'first_date': '2014-04-06',
            },
        ]),
        'editorial_relations': (_) => _rows([
          {
            'from_work_id': _work,
            'to_work_id': _film,
            'relation_type': 'sequel',
          },
          {
            'from_work_id': _film,
            'to_work_id': _work,
            'relation_type': 'alternative_version',
          },
        ]),
      });
      final work = await works.work(_work);
      expect(work.relations, hasLength(2));
      final [sequel, other] = work.relations;
      expect(sequel.type, RelationType.sequel);
      expect(sequel.fromThisWork, isTrue);
      expect(sequel.workId, _film);
      expect(sequel.titles.shown('fr'), 'La Bataille de la décharge');
      expect(other.type, RelationType.alternativeVersion);
      expect(other.fromThisWork, isFalse);
    },
  );

  test('an unknown relation type is a failure, not a guess', () async {
    final (works, _) = _on({
      'works': (_) => _rows([
        {
          'id': _work,
          'kind': 'series',
          'title': 'A',
          'title_fr': null,
          'original_title': null,
          'first_date': null,
        },
      ]),
      'editorial_relations': (_) => _rows([
        {'from_work_id': _work, 'to_work_id': _film, 'relation_type': 'remake'},
      ]),
    });
    await expectLater(works.work(_work), _fails(FailureKind.unexpected));
  });

  test('segment counts: a count read cut short fails, never looks '
      'complete', () async {
    final (works, _) = _on({
      'works': (_) => _rows([
        {
          'id': _work,
          'kind': 'series',
          'title': 'A',
          'title_fr': null,
          'original_title': null,
          'first_date': null,
        },
      ]),
      'segments': (_) => _rows([_segmentRow(1, null)]),
      'episodes': (request) =>
          (request.url.queryParameters['offset'] ?? '0') == '0'
          ? _rows(_episodesOf({(1, null): 500}), total: 1219)
          : _rows([], total: 1219),
    });
    await expectLater(works.work(_work), _fails(FailureKind.unexpected));
  });

  group('episode numbers (QA condition 1: 1,000 rows at most per answer)', () {
    /// A server that holds [total] episodes and sends at most [cap] a page.
    (SupabaseWorkRepository, List<http.Request>) server(
      int total,
      int cap,
    ) => _on({
      'episodes': (request) {
        final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
        final limit = int.parse(request.url.queryParameters['limit'] ?? '$cap');
        final end = [
          offset + limit,
          offset + cap,
          total,
        ].reduce((a, b) => a < b ? a : b);
        return _rows([
          for (var n = offset + 1; n <= end; n++) {'episode_number': n},
        ]);
      },
    });

    test('1,219 episodes come back whole, in pages, in order', () async {
      final (works, sent) = server(1219, 1000);
      final numbers = await works.episodeNumbers(
        const WorkSegment(id: _segment, seasonNumber: 1, episodeCount: 1219),
      );
      expect(numbers, [for (var n = 1; n <= 1219; n++) n]);
      expect(sent, hasLength(2));
      // Ascending: postgrest-dart sorts in descending order by default.
      expect(
        sent.first.url.queryParameters['order'],
        'ordinal.asc.nullslast,episode_number.asc.nullslast',
      );
    });

    test(
      'a server that cuts its answers fails, never looks complete',
      () async {
        final (works, _) = server(1219, 500);
        await expectLater(
          works.episodeNumbers(
            const WorkSegment(
              id: _segment,
              seasonNumber: 1,
              episodeCount: 1219,
            ),
          ),
          _fails(FailureKind.unexpected),
        );
      },
    );

    test('an episode added since the work was read is kept, not '
        'refused', () async {
      final (works, _) = server(13, 1000);
      expect(
        await works.episodeNumbers(
          const WorkSegment(id: _segment, seasonNumber: 1, episodeCount: 12),
        ),
        [for (var n = 1; n <= 13; n++) n],
      );
    });

    test('a special may have no number', () async {
      final (works, _) = _on({
        'episodes': (_) => _rows([
          {'episode_number': 1},
          {'episode_number': null},
        ]),
      });
      expect(
        await works.episodeNumbers(
          const WorkSegment(id: _segment, seasonNumber: 0, episodeCount: 2),
        ),
        [1, null],
      );
    });
  });

  test('the titles of several works: none asked for nothing, no entry for an '
      'unknown one, at most 100 at a time', () async {
    final (works, sent) = _on({
      'works': (request) => _rows([
        if (request.url.query.contains(_work))
          {
            'id': _work,
            'title': 'Haikyu!!',
            'title_fr': null,
            'original_title': null,
            'poster_path': '/haikyu.jpg',
          },
      ]),
    });
    expect(await works.titles({}), isEmpty);
    expect(sent, isEmpty);
    final ids = {
      _work,
      for (var i = 0; i < 100; i++)
        _film.replaceRange(33, 36, '$i'.padLeft(3, '0')),
    };
    final titles = await works.titles(ids);
    expect(titles.keys, [_work]);
    expect(titles[_work]!.shown('fr'), 'Haikyu!!');
    expect(titles[_work]!.posterPath, '/haikyu.jpg');
    expect(sent, hasLength(2));
    final asked = [
      for (final request in sent)
        ids.where(request.url.queryParameters['id']!.contains).toSet(),
    ];
    expect(asked.map((some) => some.length), [100, 1]);
    expect(asked.first.union(asked.last), ids);
    expect(
      sent.first.url.queryParameters['select'],
      'id,title,title_fr,original_title,poster_path',
    );
  });
}

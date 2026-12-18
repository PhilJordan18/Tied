// Durable protection of the progression rules of the catalog model (#31).
// Scenario #1 (Haikyu!! gap 6–9), non-contiguous gaps, the part change of 86,
// specials, films, curated relations and the survival of recorded progress
// when external numbering changes. See docs/catalog/model.md.
//
// External ids below are placeholders on purpose: no provider data is stored
// in the test suite.

import 'package:flutter_test/flutter_test.dart';

import 'catalog_reference_model.dart';

Catalog buildCatalog() {
  final c = Catalog();

  // Haikyu!!: one work, four seasons, season 4 in two parts, plus specials.
  c.addWork(Work('haikyu', WorkKind.series));
  final seasons = <(String, int, int?, int)>[
    ('hq-s1', 1, null, 25),
    ('hq-s2', 2, null, 25),
    ('hq-s3', 3, null, 10),
    ('hq-s4p1', 4, 1, 13),
    ('hq-s4p2', 4, 2, 12),
  ];
  var ordinal = 0;
  final numberInSeason = <int, int>{};
  for (final (id, season, part, count) in seasons) {
    c.addSegment(Segment(id: id, workId: 'haikyu', season: season, part: part));
    for (var i = 0; i < count; i++) {
      ordinal++;
      final n = (numberInSeason[season] ?? 0) + 1;
      numberInSeason[season] = n;
      c.addEpisode(
        Episode(
          id: 'hq-s${season}e$n',
          workId: 'haikyu',
          segmentId: id,
          kind: EpisodeKind.regular,
          number: n,
          ordinal: ordinal,
        ),
      );
    }
  }
  c.addSegment(
    Segment(id: 'hq-sp', workId: 'haikyu', season: 0, isSpecials: true),
  );
  c.addEpisode(
    Episode(
      id: 'hq-sp1',
      workId: 'haikyu',
      segmentId: 'hq-sp',
      kind: EpisodeKind.special,
      number: 1,
      ordinal: null,
    ),
  );

  // 86: one work, one season aired in two parts, numbered continuously.
  c.addWork(Work('86', WorkKind.series));
  c.addSegment(Segment(id: '86-p1', workId: '86', season: 1, part: 1));
  c.addSegment(Segment(id: '86-p2', workId: '86', season: 1, part: 2));
  for (var n = 1; n <= 23; n++) {
    c.addEpisode(
      Episode(
        id: '86-e$n',
        workId: '86',
        segmentId: n <= 11 ? '86-p1' : '86-p2',
        kind: EpisodeKind.regular,
        number: n,
        ordinal: n,
      ),
    );
  }

  // Films: each one is its own work with exactly one unit.
  for (final id in [
    'pancreas-anime-2018',
    'pancreas-live-2017',
    'haikyu-film-2024',
  ]) {
    c.addWork(Work(id, WorkKind.film));
    c.addSegment(Segment(id: '$id-seg', workId: id, season: 1));
    c.addEpisode(
      Episode(
        id: '$id-unit',
        workId: id,
        segmentId: '$id-seg',
        kind: EpisodeKind.film,
        number: 1,
        ordinal: 1,
      ),
    );
  }
  return c;
}

Set<String> hq(Iterable<int> numbers, {int season = 1}) =>
    numbers.map((n) => 'hq-s${season}e$n').toSet();

List<int?> numbers(List<Episode> eps) => eps.map((e) => e.number).toList();

void main() {
  late Catalog c;
  setUp(() => c = buildCatalog());

  group('Scenario #1: Haikyu!! gap 6–9', () {
    final t0 = DateTime.utc(2026, 1, 1);
    const members = ['lina', 'noah', 'phil'];

    test(
      'S1–S6: the gap is a set, attending 10 keeps 6–9, solo 6 and 7 leave 8–9',
      () {
        // S1: everyone has 1–5.
        final recorded = {
          for (final m in members) m: hq([1, 2, 3, 4, 5]),
        };
        final sessions = <RoomSession>[];

        // S2: one session for 6–9 with Lina and Noah.
        final s69 = RoomSession('haikyu', hq([6, 7, 8, 9]), {
          'lina',
          'noah',
        }, t0);
        sessions.add(s69);
        for (final m in s69.attendees) {
          recorded[m]!.addAll(s69.episodeIds);
        }

        // S3: the room resumes at 10.
        expect(c.roomMarker('haikyu', sessions)!.id, 'hq-s1e10');

        // S4: Phil has to catch up 6–9, as one run.
        var gap = c.catchUp('haikyu', 'phil', sessions, recorded['phil']!);
        expect(numbers(gap), [6, 7, 8, 9]);
        expect(c.runs(gap).length, 1);

        // S5: Phil attends the session for 10. The gap 6–9 remains.
        final s10 = RoomSession('haikyu', hq([10]), {
          'lina',
          'noah',
          'phil',
        }, t0.add(const Duration(days: 7)));
        sessions.add(s10);
        for (final m in s10.attendees) {
          recorded[m]!.addAll(s10.episodeIds);
        }
        expect(c.roomMarker('haikyu', sessions)!.id, 'hq-s1e11');
        gap = c.catchUp('haikyu', 'phil', sessions, recorded['phil']!);
        expect(numbers(gap), [6, 7, 8, 9]);
        expect(recorded['phil'], contains('hq-s1e10'));

        // S6: Phil watches 6 and 7 alone. The reminder becomes 8–9.
        final sessionsBefore = List.of(sessions);
        recorded['phil']!.addAll(hq([6, 7]));
        gap = c.catchUp('haikyu', 'phil', sessions, recorded['phil']!);
        expect(numbers(gap), [8, 9]);
        // Room history and marker are untouched by solo viewing.
        expect(sessions, sessionsBefore);
        expect(c.roomMarker('haikyu', sessions)!.id, 'hq-s1e11');

        // Lina and Noah have nothing to catch up.
        for (final m in ['lina', 'noah']) {
          expect(c.catchUp('haikyu', m, sessions, recorded[m]!), isEmpty);
        }
      },
    );

    test('S7: an earlier complete viewing never closes the room gap', () {
      final all = c.sequence('haikyu').map((e) => e.id).toSet();
      final viewings = [
        // Phil's complete 2021 solo viewing, rated 9/10, outside any room.
        Viewing('phil-2021', 'phil', 'haikyu', null, all),
        // Phil's viewing for the room: 1–5, then session 10.
        Viewing(
          'phil-room',
          'phil',
          'haikyu',
          'room-1',
          hq([1, 2, 3, 4, 5, 10]),
        ),
      ];
      final sessions = [
        RoomSession('haikyu', hq([6, 7, 8, 9]), {'lina', 'noah'}, t0),
        RoomSession('haikyu', hq([10]), {
          'lina',
          'noah',
          'phil',
        }, t0.add(const Duration(days: 7))),
      ];
      var coverage = roomCoverage('room-1', 'phil', 'haikyu', viewings);
      expect(numbers(c.catchUp('haikyu', 'phil', sessions, coverage)), [
        6,
        7,
        8,
        9,
      ]);

      // An unattached solo viewing of 6 and 7 does not count.
      viewings.add(
        Viewing('phil-solo-free', 'phil', 'haikyu', null, hq([6, 7])),
      );
      coverage = roomCoverage('room-1', 'phil', 'haikyu', viewings);
      expect(numbers(c.catchUp('haikyu', 'phil', sessions, coverage)), [
        6,
        7,
        8,
        9,
      ]);

      // S6: a separate solo catch-up, explicitly attached, counts.
      viewings.add(
        Viewing(
          'phil-solo',
          'phil',
          'haikyu',
          null,
          hq([6, 7]),
          attachedTo: 'phil-room',
        ),
      );
      coverage = roomCoverage('room-1', 'phil', 'haikyu', viewings);
      expect(numbers(c.catchUp('haikyu', 'phil', sessions, coverage)), [8, 9]);

      // The 2021 viewing is untouched, and another room's viewing does not count.
      expect(viewings[0].episodes, all);
      viewings.add(
        Viewing('phil-room2', 'phil', 'haikyu', 'room-2', hq([8, 9])),
      );
      coverage = roomCoverage('room-1', 'phil', 'haikyu', viewings);
      expect(numbers(c.catchUp('haikyu', 'phil', sessions, coverage)), [8, 9]);
    });

    test(
      'non-contiguous gap: with 6 and 8 watched, the reminder is 7 and 9',
      () {
        final sessions = [
          RoomSession('haikyu', hq([6, 7, 8, 9]), {'lina'}, t0),
        ];
        final gap = c.catchUp(
          'haikyu',
          'phil',
          sessions,
          hq([1, 2, 3, 4, 5, 6, 8]),
        );
        expect(numbers(gap), [7, 9]);
        final runs = c.runs(gap);
        expect(runs.map(numbers).toList(), [
          [7],
          [9],
        ]);
      },
    );

    test(
      'episodes confirmed before a member joined are not theirs to catch up',
      () {
        final sessions = [
          RoomSession('haikyu', hq([6, 7, 8, 9]), {'lina'}, t0),
        ];
        final gap = c.catchUp(
          'haikyu',
          'newcomer',
          sessions,
          {},
          joinedAt: t0.add(const Duration(days: 1)),
        );
        expect(gap, isEmpty);
      },
    );

    test('no session yet: the marker is the first episode', () {
      expect(c.roomMarker('haikyu', [])!.id, 'hq-s1e1');
    });

    test('the marker crosses a season boundary', () {
      final sessions = [
        RoomSession('haikyu', hq([25]), {'lina'}, t0),
      ];
      expect(c.roomMarker('haikyu', sessions)!.id, 'hq-s2e1');
    });

    test('season 4 parts: numbering continues within the season', () {
      final p2First = c.episodes.values
          .where((e) => e.segmentId == 'hq-s4p2')
          .reduce((a, b) => a.ordinal! < b.ordinal! ? a : b);
      expect(p2First.number, 14);
      expect(c.segments['hq-s4p2']!.season, 4);
      expect(c.segments['hq-s4p2']!.part, 2);
    });

    test('the finished work has no next episode', () {
      final last = c.sequence('haikyu').last;
      final sessions = [
        RoomSession('haikyu', {last.id}, {'lina'}, t0),
      ];
      expect(c.roomMarker('haikyu', sessions), isNull);
    });
  });

  group('86: change of part', () {
    final t0 = DateTime.utc(2026, 1, 1);
    Set<String> e86(Iterable<int> n) => n.map((x) => '86-e$x').toSet();

    test('a session 10–12 crosses parts and stays one range', () {
      final sessions = [
        RoomSession('86', e86([10, 11, 12]), {'lina'}, t0),
      ];
      final marker = c.roomMarker('86', sessions)!;
      expect(marker.number, 13);
      expect(c.segments[marker.segmentId]!.part, 2);

      final gap = c.catchUp(
        '86',
        'phil',
        sessions,
        e86(List.generate(9, (i) => i + 1)),
      );
      final runs = c.runs(gap);
      expect(runs.length, 1);
      expect(runs.single.map((e) => c.segments[e.segmentId]!.part).toList(), [
        1,
        1,
        2,
      ]);
    });

    test('part 2 starts at episode 12 of season 1, not at 1', () {
      final first = c.sequence('86').firstWhere((e) => e.segmentId == '86-p2');
      expect(first.number, 12);
      expect(first.ordinal, 12);
    });
  });

  group('specials', () {
    final t0 = DateTime.utc(2026, 1, 1);

    test('a special never moves the marker and never enters a gap', () {
      final sessions = [
        RoomSession('haikyu', hq([1, 2]), {'lina'}, t0),
        RoomSession(
          'haikyu',
          {'hq-sp1'},
          {'lina'},
          t0.add(const Duration(days: 1)),
        ),
      ];
      expect(c.roomMarker('haikyu', sessions)!.id, 'hq-s1e3');
      final gap = c.catchUp('haikyu', 'phil', sessions, {});
      expect(gap.map((e) => e.id), isNot(contains('hq-sp1')));
      expect(numbers(gap), [1, 2]);
    });

    test('a special has no ordinal and a regular episode must have one', () {
      expect(c.episodes['hq-sp1']!.ordinal, isNull);
      expect(
        () => Episode(
          id: 'x',
          workId: 'haikyu',
          segmentId: 'hq-s1',
          kind: EpisodeKind.regular,
          number: 99,
          ordinal: null,
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('films', () {
    test('a film has exactly one unit', () {
      expect(
        () => c.addEpisode(
          Episode(
            id: 'second',
            workId: 'pancreas-anime-2018',
            segmentId: 'pancreas-anime-2018-seg',
            kind: EpisodeKind.film,
            number: 2,
            ordinal: 2,
          ),
        ),
        throwsStateError,
      );
    });

    test(
      'a film unit cannot be added to a series, nor an episode to a film',
      () {
        expect(
          () => c.addEpisode(
            Episode(
              id: 'x',
              workId: 'haikyu',
              segmentId: 'hq-s1',
              kind: EpisodeKind.film,
              number: 1,
              ordinal: 999,
            ),
          ),
          throwsStateError,
        );
        expect(
          () => c.addEpisode(
            Episode(
              id: 'y',
              workId: 'pancreas-live-2017',
              segmentId: 'pancreas-live-2017-seg',
              kind: EpisodeKind.regular,
              number: 1,
              ordinal: 1,
            ),
          ),
          throwsStateError,
        );
      },
    );

    test('a film is next until watched, then finished', () {
      const film = 'pancreas-anime-2018';
      expect(c.roomMarker(film, [])!.id, '$film-unit');
      final sessions = [
        RoomSession(film, {'$film-unit'}, {'lina'}, DateTime.utc(2026)),
      ];
      expect(c.roomMarker(film, sessions), isNull);
      expect(numbers(c.catchUp(film, 'phil', sessions, {})), [1]);
    });

    test('the animated film and the live-action film are distinct works', () {
      expect(
        c.works['pancreas-anime-2018'],
        isNot(same(c.works['pancreas-live-2017'])),
      );
      final sessions = [
        RoomSession(
          'pancreas-anime-2018',
          {'pancreas-anime-2018-unit'},
          {'lina'},
          DateTime.utc(2026),
        ),
      ];
      expect(
        c.roomMarker('pancreas-live-2017', sessions)!.id,
        'pancreas-live-2017-unit',
      );
    });
  });

  group('ranges never span works', () {
    test('episodes of another work are ignored', () {
      final sessions = [
        RoomSession(
          'haikyu',
          {
            '86-e5',
            ...hq([1]),
          },
          {'lina'},
          DateTime.utc(2026),
        ),
      ];
      expect(c.roomMarker('haikyu', sessions)!.id, 'hq-s1e2');
      expect(c.roomMarker('86', sessions)!.id, '86-e1');
    });

    test('an ordinal is unique within a work', () {
      expect(
        () => c.addEpisode(
          Episode(
            id: 'dup',
            workId: 'haikyu',
            segmentId: 'hq-s1',
            kind: EpisodeKind.regular,
            number: 6,
            ordinal: 6,
          ),
        ),
        throwsStateError,
      );
    });
  });

  group('external mapping: recorded progress survives', () {
    final fetched = DateTime.utc(2026, 12, 16);

    test(
      'renumbering at the provider changes the mapping, not the progress',
      () {
        final m = ExternalMapping()
          ..put(
            ExternalRef(
              provider: 'tmdb',
              externalId: 'ep-A',
              tiedId: 'hq-s1e6',
              fetchedAt: fetched,
            ),
          );
        final recorded = hq([1, 2, 3, 4, 5, 6]);

        // The provider now exposes the same episode under another id.
        m.put(
          ExternalRef(
            provider: 'tmdb',
            externalId: 'ep-B',
            tiedId: 'hq-s1e6',
            fetchedAt: fetched.add(const Duration(days: 30)),
          ),
        );
        expect(m.tiedIdFor('tmdb', 'ep-A'), isNull);
        expect(m.tiedIdFor('tmdb', 'ep-B'), 'hq-s1e6');
        expect(recorded, contains('hq-s1e6'));
        expect(c.episodes['hq-s1e6']!.ordinal, 6);
      },
    );

    test('a vanished mapping leaves the episode and the gap intact', () {
      final m = ExternalMapping()
        ..put(
          ExternalRef(
            provider: 'tmdb',
            externalId: 'ep-A',
            tiedId: 'hq-s1e7',
            fetchedAt: fetched,
          ),
        );
      final sessions = [
        RoomSession('haikyu', hq([6, 7, 8, 9]), {'lina'}, DateTime.utc(2026)),
      ];
      final before = c.catchUp('haikyu', 'phil', sessions, hq([1, 2, 3, 4, 5]));
      m.removeWhere((r) => r.tiedId == 'hq-s1e7');
      final after = c.catchUp('haikyu', 'phil', sessions, hq([1, 2, 3, 4, 5]));
      expect(m.refs, isEmpty);
      expect(numbers(after), numbers(before));
      expect(c.episodes, contains('hq-s1e7'));
    });

    test('TMDB rows are due for refresh at 6 months; Wikidata rows never', () {
      final m = ExternalMapping()
        ..put(
          ExternalRef(
            provider: 'tmdb',
            externalId: 'tv-1',
            tiedId: 'haikyu',
            fetchedAt: fetched,
          ),
        )
        ..put(
          ExternalRef(
            provider: 'wikidata',
            externalId: 'Q1',
            tiedId: 'haikyu',
            fetchedAt: fetched,
          ),
        );
      expect(m.due(DateTime.utc(2027, 6, 15)), isEmpty);
      expect(m.due(DateTime.utc(2027, 6, 16)).map((r) => r.provider), ['tmdb']);
      expect(m.due(DateTime.utc(2030)).map((r) => r.provider), ['tmdb']);
    });

    test('one provider id maps to one Tied entity', () {
      final m = ExternalMapping()
        ..put(
          ExternalRef(
            provider: 'tmdb',
            externalId: 'tv-1',
            tiedId: 'haikyu',
            fetchedAt: fetched,
          ),
        )
        ..put(
          ExternalRef(
            provider: 'tmdb',
            externalId: 'tv-1',
            tiedId: '86',
            fetchedAt: fetched,
          ),
        );
      expect(m.refs.where((r) => r.externalId == 'tv-1').length, 1);
      expect(m.tiedIdFor('tmdb', 'tv-1'), '86');
    });
  });

  group('curated relations', () {
    late Relations r;
    setUp(() => r = Relations(c));

    test('a verified sequel and its derived prequel', () {
      r.add(Relation('haikyu', 'haikyu-film-2024', RelationType.sequel));
      expect(r.sequelsOf('haikyu'), ['haikyu-film-2024']);
      expect(r.prequelsOf('haikyu-film-2024'), ['haikyu']);
      expect(
        r.stateBetween('haikyu', 'haikyu-film-2024'),
        RelationState.verified,
      );
    });

    test('an unrecorded relation reads as unknown, never as none', () {
      expect(r.stateBetween('haikyu', '86'), RelationState.unknown);
    });

    test('animated film and live action are alternative versions', () {
      r.add(
        Relation(
          'pancreas-anime-2018',
          'pancreas-live-2017',
          RelationType.alternativeVersion,
        ),
      );
      expect(
        r.stateBetween('pancreas-live-2017', 'pancreas-anime-2018'),
        RelationState.verified,
      );
      expect(r.sequelsOf('pancreas-anime-2018'), isEmpty);
    });

    test('no self-link, no duplicate, no sequel loop', () {
      expect(
        () => r.add(Relation('86', '86', RelationType.sequel)),
        throwsStateError,
      );
      r.add(Relation('haikyu', 'haikyu-film-2024', RelationType.sequel));
      expect(
        () =>
            r.add(Relation('haikyu', 'haikyu-film-2024', RelationType.sequel)),
        throwsStateError,
      );
      expect(
        () =>
            r.add(Relation('haikyu-film-2024', 'haikyu', RelationType.sequel)),
        throwsStateError,
      );
    });
  });
}

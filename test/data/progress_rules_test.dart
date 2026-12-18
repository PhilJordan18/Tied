import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/episode_ranges.dart';
import 'package:tied/data/fixtures/progress_rules.dart';
import 'package:tied/data/sessions_repository.dart';

WatchSession session(Set<int> episodes, Set<String> attendees) => WatchSession(
  id: 's',
  roomId: 'r',
  titleId: 't',
  episodes: episodes,
  attendeeIds: attendees,
  confirmedAt: DateTime.utc(2026),
);

void main() {
  group('catchUpEpisodes', () {
    final sessions = [
      session({1, 2, 3, 4, 5}, {'a', 'b', 'c'}),
      session({6, 7, 8, 9}, {'a', 'b'}),
      session({10}, {'a', 'b', 'c'}),
    ];

    test('the 6–9 gap of #1', () {
      Set<int> gap(String member, Set<int> watched) => catchUpEpisodes(
        sessions: sessions,
        memberId: member,
        watched: watched,
      );
      expect(gap('c', {1, 2, 3, 4, 5, 10}), {6, 7, 8, 9});
      expect(gap('c', {1, 2, 3, 4, 5, 6, 7, 10}), {8, 9});
      expect(gap('c', {1, 2, 3, 4, 5, 6, 8, 10}), {7, 9});
      expect(gap('c', {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}), isEmpty);
      expect(gap('a', {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}), isEmpty);
    });

    test('no session, nothing to catch up', () {
      expect(
        catchUpEpisodes(sessions: const [], memberId: 'c', watched: const {}),
        isEmpty,
      );
    });
  });

  group('resumeEpisode', () {
    test('is the episode after the highest one the room watched', () {
      expect(resumeEpisode(sessions: const [], episodeCount: 12), 1);
      expect(
        resumeEpisode(
          sessions: [
            session({1, 2, 3, 4, 5}, {'a'}),
            session({6, 7, 8, 9}, {'a'}),
          ],
          episodeCount: 12,
        ),
        10,
      );
    });

    test('a skipped episode does not hold the room back: 1–5 then 7 '
        'gives 8', () {
      expect(
        resumeEpisode(
          sessions: [
            session({1, 2, 3, 4, 5}, {'a'}),
            session({7}, {'a'}),
          ],
          episodeCount: 12,
        ),
        8,
      );
    });

    test('is null when the last episode is watched', () {
      expect(
        resumeEpisode(
          sessions: [
            session({1}, {'a'}),
          ],
          episodeCount: 1,
        ),
        isNull,
      );
    });
  });

  test('contiguousRanges groups consecutive episodes', () {
    expect(contiguousRanges({}), isEmpty);
    expect(contiguousRanges({9, 6, 8, 7}), [(first: 6, last: 9)]);
    expect(contiguousRanges({7, 9}), [
      (first: 7, last: 7),
      (first: 9, last: 9),
    ]);
    expect(contiguousRanges({1, 2, 5, 6, 7, 10}), [
      (first: 1, last: 2),
      (first: 5, last: 7),
      (first: 10, last: 10),
    ]);
  });
}

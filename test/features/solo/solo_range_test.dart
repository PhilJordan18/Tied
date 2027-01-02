import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/solo/solo_provider.dart';
import 'package:tied/features/solo/solo_range.dart';

import '../../support/l10n.dart';
import 'solo_support.dart';

/// Two seasons of 12, ids "1" to "24".
final two = [
  for (var i = 1; i <= 24; i++)
    WorkEpisode(
      id: '$i',
      ordinal: i,
      seasonNumber: i <= 12 ? 1 : 2,
      number: i <= 12 ? i : i - 12,
    ),
];
final one = two.sublist(0, 12);

SoloView seen(Iterable<int> all, [Iterable<int> alone = const []]) => SoloView(
  episodes: two,
  viewings: FakeSolo(all: all, alone: alone).list,
);

(int, int) ends(EpisodeRange range) => (range.from + 1, range.to + 1);

void main() {
  test('starts after the evening alone, else after what was seen, else 1', () {
    int start(SoloView s) => EpisodeRange.start(s).from + 1;
    expect(start(seen([])), 1);
    expect(start(seen([1, 2, 3])), 4);
    expect(start(seen([1, 2, 3, 9], [1, 2])), 3, reason: 'a room is ahead');
    expect(start(seen([2, 7])), 8, reason: 'after the highest');
    expect(start(seen([], [24])), 1, reason: 'the first one missing');
  });

  test('a number: from the next one in its season, else alone', () {
    (int, int) tap(SoloView s, int season, int number) =>
        ends(EpisodeRange.start(s, at: (season: season, number: number)));
    final five = seen([1, 2, 3, 4, 5]);
    expect(tap(five, 1, 9), (6, 9));
    expect(tap(five, 1, 6), (6, 6));
    expect(tap(five, 1, 3), (3, 3), reason: 'already seen');
    expect(tap(five, 2, 3), (15, 15), reason: 'another season');
    expect(tap(seen([2, 7]), 1, 5), (5, 5), reason: 'before the next one');
    expect(tap(five, 9, 9), (6, 6), reason: 'no such episode');
  });

  test('the last one moves, then the first one when asked', () {
    var range = const EpisodeRange(5, 5).pick(8);
    expect(ends(range), (6, 9));
    range = range.pick(2);
    expect(ends(range), (3, 3), reason: 'the end takes the start along');
    range = const EpisodeRange(5, 8).moving(start: true).pick(6);
    expect(ends(range), (7, 9));
    expect(range.movesStart, isFalse, reason: 'then the end again');
    range = const EpisodeRange(5, 8).moving(start: true).pick(10);
    expect(ends(range), (11, 11));
  });

  test('words: exactly what was added, never a range over a hole', () {
    final fr = l10nOf(AppLanguage.fr), en = l10nOf(AppLanguage.en);
    List<WorkEpisode> of(List<int> n) => [for (final i in n) two[i - 1]];
    String said(List<int> n) => fr.episodesAdded(of(n), severalSeasons: false);
    expect(said([5, 6, 8, 9]), '5, 6, 8 et 9');
    expect(said([6, 7, 8, 9]), '6 à 9');
    expect(said([5, 7, 8, 9]), '5 et 7 à 9');
    expect(said([4]), '4');
    expect(
      fr.episodesAdded(of([11, 12, 13, 14, 15]), severalSeasons: true),
      '11 et 12 de la saison 1 et 1 à 3 de la saison 2',
    );
    expect(en.episodesAdded(of([6, 7, 8, 9]), severalSeasons: false), '6 to 9');
  });

  test('several seasons', () {
    expect(severalSeasons(one), isFalse);
    expect(severalSeasons(two), isTrue);
  });
}

import 'dart:math' as math;

import '../../data/solo_repository.dart';
import '../../data/work_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';

/// An episode as it is chosen on the title page: its season and its number.
typedef EpisodePlace = ({int season, int number});

/// The episodes someone says they watched alone, from one place in the list of
/// the title to another, both included. It may cross seasons.
class EpisodeRange {
  const EpisodeRange(this.from, this.to, {this.movesStart = false})
    : assert(from <= to);

  /// Where the screen opens: the episode after what they watched alone, or
  /// after what they have seen anywhere. [at] is the number they touched: the
  /// end of the range when it goes on from there in the same season, else that
  /// episode alone.
  factory EpisodeRange.start(
    List<WorkEpisode> episodes,
    SoloSeen seen, {
    EpisodePlace? at,
  }) {
    int last(Set<String> ids) =>
        episodes.lastIndexWhere((e) => ids.contains(e.id));
    final alone = last(seen.alone);
    final next = math.min(
      (alone < 0 ? last(seen.all) : alone) + 1,
      episodes.length - 1,
    );
    final touched = at == null
        ? -1
        : episodes.indexWhere(
            (e) => e.seasonNumber == at.season && e.number == at.number,
          );
    if (touched < 0) return EpisodeRange(next, next);
    final goesOn =
        touched >= next &&
        episodes[touched].seasonNumber == episodes[next].seasonNumber &&
        !seen.all.contains(episodes[touched].id);
    return EpisodeRange(goesOn ? next : touched, touched);
  }

  final int from;
  final int to;

  /// Whether the next episode touched is the first one, not the last.
  final bool movesStart;

  EpisodeRange moving({required bool start}) =>
      EpisodeRange(from, to, movesStart: start);

  EpisodeRange pick(int episode) => movesStart
      ? EpisodeRange(episode, math.max(to, episode))
      : EpisodeRange(math.min(from, episode), episode);
}

bool severalSeasons(List<WorkEpisode> episodes) =>
    {for (final e in episodes) ?e.seasonNumber}.length > 1;

extension SoloWords on AppLocalizations {
  /// Episodes in order, each season in its own words. Never a range over one
  /// that is not there; two in a row are both named.
  String episodesAdded(
    List<WorkEpisode> episodes, {
    required bool severalSeasons,
  }) {
    final seasons = <int?, List<int>>{};
    for (final e in episodes) {
      (seasons[e.seasonNumber] ??= []).add(e.number ?? e.ordinal);
    }
    return listOf([
      for (final MapEntry(key: season, value: numbers) in seasons.entries)
        severalSeasons && season != null
            ? sessionOfSeason(_runs(numbers), season)
            : _runs(numbers),
    ]);
  }

  String _runs(List<int> numbers) {
    final items = <String>[];
    var start = 0;
    for (var i = 1; i <= numbers.length; i++) {
      if (i < numbers.length && numbers[i] == numbers[i - 1] + 1) continue;
      final run = numbers.sublist(start, i);
      items.addAll(
        run.length < 3
            ? [for (final n in run) '$n']
            : [titleRange(run.first, run.last)],
      );
      start = i;
    }
    return listOf(items);
  }
}

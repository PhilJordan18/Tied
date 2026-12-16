import 'app_localizations.dart';

/// Episode numbers as a person reads them, in the language of the interface.
extension EpisodeFormat on AppLocalizations {
  /// A range of episodes: "6 à 9" · "6–9"; a single number when the range
  /// holds one episode.
  String episodeSpan(int first, int last) =>
      first == last ? '$first' : episodeRange(first, last);

  /// A list: "4" · "4 et 7" · "4, 7 et 9" · "4, 7, and 9".
  String listOf(List<String> items) => switch (items.length) {
    0 => '',
    1 => items.single,
    2 => listTwo(items.first, items.last),
    _ => listLast(
      items.sublist(0, items.length - 1).join(listSeparator),
      items.last,
    ),
  };

  /// Episode numbers in any order, written as runs: 6, 7, 8, 9 gives
  /// "6 à 9"; 4, 7 gives "4 et 7"; 2, 6, 7, 8 gives "2 et 6 à 8".
  String episodeNumbers(Iterable<int> episodes) {
    final sorted = episodes.toSet().toList()..sort();
    final runs = <String>[];
    var start = 0;
    for (var i = 1; i <= sorted.length; i++) {
      if (i == sorted.length || sorted[i] != sorted[i - 1] + 1) {
        // Two neighbours are a list, three or more a range.
        if (i - start == 2) {
          runs
            ..add('${sorted[start]}')
            ..add('${sorted[i - 1]}');
        } else {
          runs.add(episodeSpan(sorted[start], sorted[i - 1]));
        }
        start = i;
      }
    }
    return listOf(runs);
  }
}

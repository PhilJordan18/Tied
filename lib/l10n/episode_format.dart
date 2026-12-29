import 'app_localizations.dart';

/// Episode numbers as a person reads them, in the language of the interface.
extension EpisodeFormat on AppLocalizations {
  /// A range of episodes: "6 à 9" · "6–9"; a single number when the range
  /// holds one episode.
  String episodeSpan(int first, int last) =>
      first == last ? '$first' : episodeRange(first, last);

  /// Where a room or a person resumes, by its place in the whole title. Null at
  /// the first episode, which also means that nothing was watched yet.
  String? resumePoint(int? resume) =>
      resume == null || resume <= 1 ? null : resumeEpisode(resume);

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
  String episodeNumbers(Iterable<int> episodes) =>
      _numbers(episodes, episodeSpan);

  /// [episodeNumbers] for a narrow block: a line breaks between runs, never
  /// inside "6 à 9" or "6–9".
  String episodeNumbersKept(Iterable<int> episodes) => _numbers(
    episodes,
    // No break at a space or around the word or sign between the numbers.
    (first, last) => episodeSpan(first, last)
        .replaceAll(' ', '\u00A0')
        .replaceAllMapped(
          RegExp(r'[^\d\u00A0]+'),
          (m) => '\u2060${m[0]}\u2060',
        ),
  );

  /// [episodeNumbers] as it is said aloud: "6 to 9", where the en dash of
  /// "6–9" has no reliable spoken form.
  String episodeNumbersSpoken(Iterable<int> episodes) => _numbers(
    episodes,
    (first, last) => first == last ? '$first' : episodeRangeSpoken(first, last),
  );

  String _numbers(Iterable<int> episodes, String Function(int, int) span) {
    final sorted = episodes.toSet().toList()..sort();
    final runs = <String>[];
    var start = 0;
    for (var i = 1; i <= sorted.length; i++) {
      if (i == sorted.length || sorted[i] != sorted[i - 1] + 1) {
        runs.add(span(sorted[start], sorted[i - 1]));
        start = i;
      }
    }
    return listOf(runs);
  }
}

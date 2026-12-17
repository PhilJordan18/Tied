/// A run of consecutive episodes, both ends included.
typedef EpisodeRange = ({int first, int last});

/// How a set of episodes is shown: as its runs of consecutive numbers.
/// {6, 7, 8, 9} is one range; {7, 9} is two.
///
/// Episode numbers are provisional: the catalog identifiers and the rule for
/// range operations belong to #31.
List<EpisodeRange> contiguousRanges(Set<int> episodes) {
  final sorted = episodes.toList()..sort();
  final ranges = <EpisodeRange>[];
  for (final episode in sorted) {
    if (ranges.isNotEmpty && ranges.last.last == episode - 1) {
      ranges[ranges.length - 1] = (first: ranges.last.first, last: episode);
    } else {
      ranges.add((first: episode, last: episode));
    }
  }
  return ranges;
}

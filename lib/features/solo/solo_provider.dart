import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repository_providers.dart';
import '../../data/solo_repository.dart';
import '../../data/work_repository.dart';

/// Every numbered episode of a title, in order, and the person's own viewings
/// of it, the latest first. The page of the title, "Mes visionnages" and the
/// recording page all count with it.
class SoloView {
  const SoloView({required this.episodes, this.viewings = const []});

  final List<WorkEpisode> episodes;
  final List<OwnViewing> viewings;

  /// The one a recording alone joins: their latest viewing alone.
  OwnViewing? get alone => viewings.where((v) => v.alone).firstOrNull;

  /// The one the page of the title speaks of (#53).
  OwnViewing? get shown => alone ?? viewings.firstOrNull;

  /// What counts for [shown], by id.
  Set<String> get counted => switch (shown) {
    final shown? => countedFor(shown),
    null => const {},
  };

  /// Nothing is left to record: the title can only be started again.
  bool get finished =>
      episodes.isNotEmpty && episodes.every((e) => counted.contains(e.id));

  /// Where the next recording starts, in [episodes]: after the last one seen
  /// alone, as on Home, else after the last one counted. At the end of the
  /// title, the first one that is missing.
  int get next {
    final counted = this.counted;
    final seen = alone?.episodes ?? counted;
    final at = episodes.lastIndexWhere((e) => seen.contains(e.id)) + 1;
    if (at < episodes.length) return at;
    final missing = episodes.indexWhere((e) => !counted.contains(e.id));
    return missing < 0 ? episodes.length - 1 : missing;
  }

  /// The numbered episodes that count for [viewing]. One that goes on counts
  /// with those before it, back to the last one that started the title again.
  Set<String> countedFor(OwnViewing viewing) {
    final ids = {for (final e in episodes) e.id};
    final counted = <String>{};
    for (var at = viewings.indexOf(viewing); at < viewings.length; at++) {
      counted.addAll(viewings[at].episodes.where(ids.contains));
      if (_startsAgain(at)) break;
    }
    return counted;
  }

  /// The server does not say it. An episode seen once more is no new start:
  /// see the plan of #53 for the rare cases this cannot tell.
  bool _startsAgain(int at) {
    final viewing = viewings[at];
    final earlier = viewings.skip(at + 1);
    if (earlier.isEmpty || episodes.isEmpty) return false;
    final first = episodes.first.id;
    // Only "Recommencer" opens a second one alone.
    return viewing.alone && earlier.any((v) => v.alone) ||
        viewing.episodes.contains(first) &&
            earlier.any((v) => v.episodes.contains(first)) ||
        episodes.every((e) => earlier.any((v) => v.episodes.contains(e.id))) &&
            earlier.every((v) => !v.last.isAfter(viewing.first));
  }
}

/// No hidden retry: the recording page has its own button, and the page of the
/// title goes without the marks.
final soloProvider = FutureProvider.autoDispose.family<SoloView, String>((
  ref,
  workId,
) async {
  final episodes = ref.watch(workRepositoryProvider).episodes(workId);
  final viewings = ref.watch(soloRepositoryProvider).viewings(workId);
  // Lets the DataFailure of a call through, as `.wait` would not.
  await Future.wait(<Future<Object?>>[episodes, viewings]);
  return SoloView(episodes: await episodes, viewings: await viewings);
}, retry: (_, _) => null);

/// The title whose sheet "before the end" was just answered on another page:
/// the recording page does not ask twice. In memory only, so that a page
/// opened again from its address asks.
final startAgainAskedProvider = Provider<StartAgainAsked>(
  (_) => StartAgainAsked(),
);

class StartAgainAsked {
  String? _workId;

  void answered(String workId) => _workId = workId;

  /// True once.
  bool take(String workId) {
    final mine = _workId == workId;
    _workId = null;
    return mine;
  }
}

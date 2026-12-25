import 'work_repository.dart';

/// A session a room confirmed, as its members read it later (#48).
class PastSession {
  const PastSession({
    required this.id,
    required this.workId,
    required this.cycleId,
    required this.cycleNumber,
    required this.confirmedAt,
    required this.episodes,
    required this.attended,
    required this.others,
  });

  final String id;
  final String workId;

  /// The viewing it belongs to: a title watched again has another one.
  final String cycleId;
  final int cycleNumber;
  final DateTime confirmedAt;

  /// Ascending, on the scale of the resume point. A film is episode 1.
  final List<int> episodes;

  /// Whether the person reading was there. Never found out by comparing names.
  final bool attended;

  /// The others who were there, under their name of that day.
  final List<String> others;
}

/// What the past sessions say of a title.
typedef PastWork = ({WorkTitles titles, bool film, bool airing});

/// The past of a room. The sessions themselves are confirmed elsewhere (#47).
abstract interface class HistoryRepository {
  /// How many sessions come at once: fewer means that there are no more.
  static const pageSize = 50;

  /// Newest first, all titles. [before] is the last session received, null for
  /// the first ones. Throws `notFound` when the room is closed to the person,
  /// and also when [before] does not exist any more.
  Future<List<PastSession>> sessions(String roomId, {required String? before});

  /// The next episode of a viewing, or null when there is none.
  Future<int?> resume(String cycleId);

  /// The episodes [memberId] missed in a viewing and has not seen since.
  Future<List<int>> toCatchUp(String cycleId, {required String memberId});

  /// By id. An unknown one has no entry.
  Future<Map<String, PastWork>> works(Set<String> workIds);
}

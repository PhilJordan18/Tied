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
    this.revision = 1,
    this.correctedBy,
    this.correctedAt,
    this.attendeeIds = const [],
    this.canCorrect = false,
    this.former = const [],
    this.previousEpisodes,
    this.previousAttended,
    this.previousOthers,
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

  /// 1 when never corrected (#51); how many corrections is one less.
  final int revision;

  /// Who made the last correction, under their name of that day, and when.
  final String? correctedBy;
  final DateTime? correctedAt;

  /// The admissions of the people of the session still in the room: those a
  /// correction may send.
  final List<String> attendeeIds;

  /// For display only: the server checks again.
  final bool canCorrect;

  /// Names of people who stay in the session because their admission ended.
  final List<String> former;

  /// What the last correction replaced; null on a side it did not change.
  final List<int>? previousEpisodes;
  final bool? previousAttended;
  final List<String>? previousOthers;

  int get corrections => revision - 1;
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

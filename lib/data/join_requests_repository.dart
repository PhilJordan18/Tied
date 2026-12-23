import 'data_errors.dart';

/// Someone who asks to join a room, as its creator sees them (#17).
class JoinRequest {
  const JoinRequest({required this.id, required this.displayName});

  final String id;

  /// Accepting sends it back as it was read: the server refuses if the person
  /// has changed it since.
  final String displayName;
}

/// Why an answer was not taken, when the list has to be read again.
enum JoinRefusal {
  /// Answered otherwise, ended with its link, or too old.
  closed,
  nameChanged,
}

class JoinAnswerRefused extends DataFailure {
  const JoinAnswerRefused(this.refusal, [Object? cause])
    : super(FailureKind.refused, cause);

  final JoinRefusal refusal;
}

/// The requests to join a room. For the creator of the room only.
abstract interface class JoinRequestsRepository {
  /// Those that wait for an answer, the oldest first.
  Future<List<JoinRequest>> waiting(String roomId);

  /// The same answer sent twice has the effect of one. Throws
  /// [JoinAnswerRefused].
  Future<void> answer(JoinRequest request, {required bool accept});
}

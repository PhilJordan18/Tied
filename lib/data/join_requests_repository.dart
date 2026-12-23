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

/// Where the person stands with the room of an invitation.
enum InvitationStanding { none, waiting, member }

/// What a link shows to someone who is signed in, and nothing else of the room.
class InvitationPreview {
  const InvitationPreview({
    required this.roomName,
    required this.inviterName,
    required this.standing,
    this.roomId,
  });

  final String roomName;
  final String inviterName;
  final InvitationStanding standing;

  /// Null unless they are a member.
  final String? roomId;
}

/// A request of the person that still waits for its answer.
class MyJoinRequest {
  const MyJoinRequest({required this.id, required this.roomName});

  final String id;
  final String roomName;
}

/// The link opens nothing: unknown, expired, ended, or not for this person any
/// more. The server never says which.
class InvitationUnavailable extends DataFailure {
  const InvitationUnavailable([Object? cause])
    : super(FailureKind.notFound, cause);
}

/// Asking needs a display name first.
class JoinNameRequired extends DataFailure {
  const JoinNameRequired([Object? cause]) : super(FailureKind.refused, cause);
}

/// The requests to join a room.
abstract interface class JoinRequestsRepository {
  /// Reads the invitation that [token] opens. Throws [InvitationUnavailable].
  Future<InvitationPreview> preview(String token);

  /// Asks to join. Asking twice has the effect of asking once. Gives the room
  /// if the person is already in it, otherwise null: the request waits. Throws
  /// [InvitationUnavailable] and [JoinNameRequired].
  Future<String?> ask(String token);

  /// Those of the signed-in person that wait, the newest first.
  Future<List<MyJoinRequest>> mine();

  /// Those that wait for an answer, the oldest first. For the creator of the
  /// room only, like [answer].
  Future<List<JoinRequest>> waiting(String roomId);

  /// The same answer sent twice has the effect of one. Throws
  /// [JoinAnswerRefused].
  Future<void> answer(JoinRequest request, {required bool accept});
}

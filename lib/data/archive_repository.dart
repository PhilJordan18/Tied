import 'data_errors.dart';

/// Where a request to archive a room is (#60).
enum ArchiveState { waiting, agreed, refused, cancelled }

/// Nothing here says who refused: the server never does.
typedef ArchiveRequest = ({
  String id,
  ArchiveState state,

  /// The name the person who asked had then.
  String askedBy,

  /// The signed-in person asked: they can cancel, the others answer.
  bool mine,

  /// Only once agreed.
  String? agreedBy,
  bool agreedByMe,
});

/// Why nothing was asked, answered or archived.
enum ArchiveRefusal {
  /// A request waits already.
  alreadyAsked,

  /// The request was answered or cancelled meanwhile.
  requestOver,

  /// Nobody can answer now. The page never says why: it would reveal that an
  /// account is blocked.
  nobodyToAnswer,

  /// The person who asked is blocked: the request can only be refused. Not to
  /// be revealed either.
  notNow,

  /// Someone is in the room: it takes their agreement.
  membersRemain,
  archived,
}

class ArchiveRefused extends DataFailure {
  const ArchiveRefused(this.refusal, [Object? cause])
    : super(FailureKind.refused, cause);

  final ArchiveRefusal refusal;
}

/// Archiving a room for good. Each write can be sent again: it has the effect
/// of once. It throws [ArchiveRefused], and says nothing of what the room is
/// now: read [latest] and the room.
abstract interface class ArchiveRepository {
  /// The latest request of the room, whatever became of it, or null. A room
  /// archived by someone alone can still have an old one, refused or cancelled:
  /// its names are those of the archive only when it is
  /// [ArchiveState.agreed].
  Future<ArchiveRequest?> latest(String roomId);

  /// Asks the other members, for the person who runs the room. One
  /// [requestKey] is one request, even once it is over.
  Future<void> ask(
    String roomId,
    String membershipId, {
    required String requestKey,
  });

  /// The first answer decides. A yes archives the room at once.
  Future<void> answer(String requestId, {required bool accept});

  /// For the person who asked.
  Future<void> cancel(String requestId);

  /// Archives at once, for someone alone in the room they run. They stay and
  /// can read it.
  Future<void> archiveAlone(String roomId, String membershipId);
}

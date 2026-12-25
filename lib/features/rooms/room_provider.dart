import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/invitations_repository.dart';
import '../../data/join_requests_repository.dart';
import '../../data/playlist_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../data/work_repository.dart';
import 'rooms_list_provider.dart';

/// A room as the signed-in person sees it.
typedef RoomView = ({
  Room room,
  List<Member> members,
  String viewer,

  /// Whether the creator's actions are shown. The server decides again.
  bool creator,
});

/// The rooms already read since the app started for this person. One that is
/// closed to them later may say so: it reveals nothing they had not seen.
final roomsSeenProvider = Provider((_) => <String>{});

/// The room if the signed-in person belongs to it, otherwise null: a missing
/// room and a room of other people give the same answer, so the page cannot
/// tell which rooms exist.
final roomProvider = FutureProvider.autoDispose.family<RoomView?, String>(
  (ref, roomId) async {
    final viewer = ref.watch(sessionGateProvider).currentMemberId;
    final rooms = ref.watch(roomsRepositoryProvider);
    try {
      final roomCall = rooms.room(roomId);
      final membersCall = rooms.members(roomId);
      await Future.wait([roomCall, membersCall]);
      final members = await membersCall;
      final me = members.where((member) => member.id == viewer).firstOrNull;
      if (me != null) ref.read(roomsSeenProvider).add(roomId);
      return me == null
          ? null
          : (
              room: await roomCall,
              members: members,
              viewer: me.id,
              creator: me.role == MemberRole.creator,
            );
    } on DataFailure catch (failure) {
      if (failure.kind == FailureKind.notFound) return null;
      rethrow;
    }
  },
  // No hidden retry: the page shows the error and its own Retry button.
  retry: (_, _) => null,
);

/// Who asks to join a room, for its creator (#17). After a failed read it keeps
/// its last answer.
final joinRequestsProvider = FutureProvider.autoDispose
    .family<List<JoinRequest>, String>(
      (ref, roomId) =>
          ref.watch(joinRequestsRepositoryProvider).waiting(roomId),
      retry: (_, _) => null,
    );

/// The requests of the signed-in person that wait (#17). After a failed read it
/// keeps its last answer.
final myJoinRequestsProvider = FutureProvider.autoDispose<List<MyJoinRequest>>(
  (ref) => ref.watch(joinRequestsRepositoryProvider).mine(),
  retry: (_, _) => null,
);

/// Reads the Rooms tab again, also for an answer that comes once the page is
/// gone.
final readRoomsAgainProvider = Provider<void Function()>(
  (ref) => () {
    if (!ref.mounted) return;
    ref
      ..invalidate(myJoinRequestsProvider)
      ..invalidate(roomsListProvider);
  },
);

/// The room the person has just been let into, until its page welcomes them.
class Arrival {
  String? roomId;
}

final arrivalProvider = Provider((_) => Arrival());

/// Reads a room, its requests and its link again, also for an answer that comes once the
/// page is gone.
final readRoomAgainProvider = Provider<void Function(String roomId)>(
  (ref) => (roomId) {
    if (!ref.mounted) return;
    ref
      ..invalidate(joinRequestsProvider(roomId))
      ..invalidate(newestInvitationProvider(roomId))
      ..invalidate(roomProvider(roomId))
      ..invalidate(roomsListProvider);
  },
);

/// What a room has still to watch, with the titles of the works (#38). After a
/// failed read it keeps its last answer.
final playlistProvider = FutureProvider.autoDispose
    .family<
      ({List<PlaylistEntry> entries, Map<String, WorkTitles> titles}),
      String
    >((ref, roomId) async {
      final works = ref.watch(workRepositoryProvider);
      final entries = await ref
          .watch(playlistRepositoryProvider)
          .playlist(roomId);
      return (
        entries: entries,
        titles: await works.titles({for (final e in entries) e.workId}),
      );
    }, retry: (_, _) => null);

/// Reads the playlist of a room again, also for an answer that comes once the
/// page is gone.
final readPlaylistAgainProvider = Provider<void Function(String roomId)>(
  (ref) => (roomId) {
    if (ref.mounted) ref.invalidate(playlistProvider(roomId));
  },
);

/// The newest link of a room, for its creator. After a failed read it keeps its
/// last answer, which may be wrong by then: check `hasError` before `value`.
final newestInvitationProvider = FutureProvider.autoDispose
    .family<Invitation?, String>(
      (ref, roomId) => ref.watch(invitationsRepositoryProvider).newest(roomId),
      retry: (_, _) => null,
    );

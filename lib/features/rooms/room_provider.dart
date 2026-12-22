import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/invitations_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';

/// A room as the signed-in person sees it.
typedef RoomView = ({
  Room room,
  List<Member> members,
  String viewer,

  /// Whether the creator's actions are shown. The server decides again.
  bool creator,
});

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

/// The links ended from this app. When the list cannot be read again after
/// that, its last answer still says that they work.
final endedLinksProvider = Provider<Set<String>>((ref) => {});

/// The newest link of a room, for its creator.
final newestInvitationProvider = FutureProvider.autoDispose
    .family<Invitation?, String>(
      (ref, roomId) => ref.watch(invitationsRepositoryProvider).newest(roomId),
      retry: (_, _) => null,
    );

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../components/member_avatars.dart';
import '../../components/state_views.dart' show loadingLimit;
import '../../data/repository_providers.dart';

/// What the Rooms tab shows of one room.
typedef RoomSummary = ({
  String id,
  String name,
  List<AvatarMember> members,

  /// The first title of the room's playlist, or null when it is empty.
  String? currentTitle,

  /// Where the room resumes that title, or null when the room has not
  /// started it, has finished it, or it is a single film.
  int? resumeEpisode,

  /// What the viewer has to catch up on that title. Empty when nothing.
  Set<int> catchUp,
});

/// The rooms of the signed-in member, read-only (#6).
final roomsListProvider = FutureProvider.autoDispose<List<RoomSummary>>(
  (ref) => _load(ref).timeout(loadingLimit),
  // Nothing is retried behind the person's back: the page has a button.
  retry: (_, _) => null,
);

Future<List<RoomSummary>> _load(Ref ref) async {
  final viewer = ref.watch(sessionGateProvider).currentMemberId;
  if (viewer == null) return const [];
  final roomsRepository = ref.watch(roomsRepositoryProvider);
  final playlists = ref.watch(playlistRepositoryProvider);
  final sessions = ref.watch(sessionsRepositoryProvider);
  final catalog = ref.watch(catalogRepositoryProvider);

  final (rooms, catchUps) = await (
    roomsRepository.rooms(viewer),
    sessions.catchUps(viewer),
  ).wait;
  return Future.wait([
    for (final room in rooms)
      () async {
        final (members, playlist) = await (
          roomsRepository.members(room.id),
          playlists.playlist(room.id),
        ).wait;
        final titleId = playlist.firstOrNull?.titleId;
        final title = titleId == null ? null : await catalog.title(titleId);
        final resume = title == null || title.episodeCount == 1
            ? null
            : await sessions.resumeEpisode(roomId: room.id, titleId: title.id);
        return (
          id: room.id,
          name: room.name,
          members: [
            for (final member in members)
              (
                name: member.displayName,
                kind: member.id == viewer
                    ? AvatarKind.viewer
                    : AvatarKind.member,
              ),
          ],
          currentTitle: title?.name,
          // 1 means that the room has watched nothing yet.
          resumeEpisode: resume == 1 ? null : resume,
          catchUp: {
            for (final entry in catchUps)
              if (entry.roomId == room.id && entry.titleId == titleId)
                ...entry.episodes,
          },
        );
      }(),
  ]);
}

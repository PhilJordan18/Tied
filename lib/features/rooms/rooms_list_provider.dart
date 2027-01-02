import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../components/member_avatars.dart';
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/retry.dart' show operationBudget;
import '../../data/playlist_repository.dart' show TitleState;
import '../../data/resumes_repository.dart';
import '../../data/rooms_repository.dart' show Member, MemberRole, Room;
import '../../data/work_repository.dart' show WorkTitles;
import '../../config/data_source.dart';

/// What the Rooms tab shows of one room.
typedef RoomSummary = ({
  String id,
  String name,

  /// Null while the room is in use. An archive has nothing else to show: the
  /// rest is not read (#61).
  DateTime? archivedAt,

  /// Null when they could not be read (#213), which is not an empty room.
  List<AvatarMember>? members,

  /// Whether the viewer answers its requests (#17). False too when [members]
  /// is null: the role comes with them.
  bool creator,

  /// The first title of the room's playlist, or null when it is empty or when
  /// titles cannot be read yet ([titlesKnown]).
  String? currentTitle,
  bool titlesKnown,

  /// [currentTitle] in each language, and its poster, when read from the
  /// server (#213). The screen picks the name of the interface language.
  WorkTitles? titles,

  /// Where the room resumes that title, or null when the room has not
  /// started it, has finished it, or it is a single film.
  int? resumeEpisode,

  /// What the viewer has to catch up on that title. Empty when nothing.
  Set<int> catchUp,
});

/// The limit is for the whole list, which takes several calls.
const _listBudget = operationBudget;

/// What one card waits for: less than the list, or a call that never answers
/// would take the whole page with it (#213).
final _cardBudget = _listBudget - const Duration(seconds: 1);

/// The rooms of the signed-in member (#6).
final roomsListProvider = FutureProvider.autoDispose<List<RoomSummary>>(
  (ref) => _load(ref).timeout(
    _listBudget,
    onTimeout: () => throw const DataFailure(FailureKind.timeout),
  ),
  // Nothing is retried behind the person's back: the page has a button.
  retry: (_, _) => null,
);

Future<List<RoomSummary>> _load(Ref ref) async {
  final viewer = ref.watch(sessionGateProvider).currentMemberId;
  if (viewer == null) return const [];
  final roomsRepository = ref.watch(roomsRepositoryProvider);
  List<AvatarMember> avatars(List<Member> members) => [
    for (final member in members)
      (
        name: member.displayName,
        kind: member.id == viewer ? AvatarKind.viewer : AvatarKind.member,
      ),
  ];
  bool creates(List<Member> members) => members.any(
    (member) => member.id == viewer && member.role == MemberRole.creator,
  );
  if (!ref.watch(roomTitlesAvailableProvider)) {
    return Future.wait([
      for (final room in await roomsRepository.rooms(viewer))
        () async {
          if (room.archived) return _archived(room);
          final members = await roomsRepository.members(room.id);
          return (
            id: room.id,
            name: room.name,
            archivedAt: null,
            members: avatars(members),
            creator: creates(members),
            currentTitle: null,
            titles: null,
            titlesKnown: false,
            resumeEpisode: null,
            catchUp: const <int>{},
          );
        }(),
    ]);
  }
  if (ref.watch(dataSourceProvider) == DataSource.supabase) {
    return _fromServer(ref, viewer, avatars, creates);
  }
  final playlists = ref.watch(playlistRepositoryProvider);
  final sessions = ref.watch(sessionsRepositoryProvider);
  final catalog = ref.watch(catalogRepositoryProvider);

  // `Future.wait` lets the DataFailure of a call through; `.wait` on a record
  // would wrap it, and its cause would read as unexpected.
  final roomsCall = roomsRepository.rooms(viewer);
  final catchUpsCall = sessions.catchUps(viewer);
  await Future.wait([roomsCall, catchUpsCall]);
  final rooms = await roomsCall;
  final catchUps = await catchUpsCall;
  return Future.wait([
    for (final room in rooms)
      () async {
        if (room.archived) return _archived(room);
        final membersCall = roomsRepository.members(room.id);
        final playlistCall = playlists.playlist(room.id);
        final currentCall = playlists.current(room.id);
        await Future.wait([membersCall, playlistCall, currentCall]);
        final members = await membersCall;
        final playlist = await playlistCall;
        final titleId =
            (await currentCall)?.workId ?? playlist.firstOrNull?.workId;
        final title = titleId == null ? null : await catalog.title(titleId);
        final resume = title == null || title.episodeCount == 1
            ? null
            : await sessions.resumeEpisode(roomId: room.id, titleId: title.id);
        return (
          id: room.id,
          name: room.name,
          archivedAt: null,
          members: avatars(members),
          creator: creates(members),
          currentTitle: title?.name,
          titles: null,
          titlesKnown: true,
          // 1 means that the room has watched nothing yet.
          resumeEpisode: resume == 1 ? null : resume,
          catchUp: {
            for (final entry in catchUps)
              if (entry.roomId == room.id &&
                  entry.titleId == titleId &&
                  !entry.dropped)
                ...entry.episodes,
          },
        );
      }(),
  ]);
}

/// On the server: N + 3 requests for N rooms (#213). `rooms`, `list_resumes`
/// once, `members` for each room, and the names and posters of every title
/// at once. What fails or never answers is missing from its card: the title,
/// or the members of one room. Only a failed `rooms`, or a session that is
/// over, is the page's error.
Future<List<RoomSummary>> _fromServer(
  Ref ref,
  String viewer,
  List<AvatarMember> Function(List<Member>) avatars,
  bool Function(List<Member>) creates,
) async {
  final tooLate = Completer<void>();
  final timer = Timer(_cardBudget, tooLate.complete);
  Future<T?> orNull<T>(Future<T> call) =>
      Future.any<T?>([_orNull(call), tooLate.future.then((_) => null)]);
  try {
    final roomsRepository = ref.watch(roomsRepositoryProvider);
    final roomsCall = roomsRepository.rooms(viewer);
    final resumesCall = orNull(ref.watch(resumesRepositoryProvider).resumes());
    await Future.wait([roomsCall, resumesCall]);
    final rooms = await roomsCall;
    final resumes = {
      // Titles watched alone have no room: they are Home's only.
      for (final line in await resumesCall ?? const <Resume>[])
        if (line.room case final room?) room.id: line,
    };
    // The title in progress, unless finished; else the next one to start.
    String? shownWork(Resume? line) => line == null
        ? null
        : (line.state == TitleState.finished ? null : line.workId) ??
              line.next?.workId ??
              line.workId;
    final works = {for (final room in rooms) ?shownWork(resumes[room.id])};
    final membersCalls = [
      for (final room in rooms)
        room.archived
            ? Future<List<Member>?>.value()
            : orNull(roomsRepository.members(room.id)),
    ];
    final titlesCall = works.isEmpty
        ? Future.value(const <String, WorkTitles>{})
        : orNull(ref.watch(workRepositoryProvider).titles(works));
    await Future.wait([...membersCalls, titlesCall]);
    final titles = await titlesCall;
    return [
      for (final (i, room) in rooms.indexed)
        if (room.archived)
          _archived(room)
        else
          _summary(
            room,
            await membersCalls[i],
            resumes[room.id],
            titles,
            shownWork,
            avatars,
            creates,
          ),
    ];
  } finally {
    timer.cancel();
  }
}

RoomSummary _archived(Room room) => (
  id: room.id,
  name: room.name,
  archivedAt: room.archivedAt,
  members: null,
  creator: false,
  currentTitle: null,
  titles: null,
  titlesKnown: false,
  resumeEpisode: null,
  catchUp: const {},
);

RoomSummary _summary(
  Room room,
  List<Member>? members,
  Resume? line,
  Map<String, WorkTitles>? titles,
  String? Function(Resume?) shownWork,
  List<AvatarMember> Function(List<Member>) avatars,
  bool Function(List<Member>) creates,
) {
  final known = line != null && titles != null;
  final work = known ? shownWork(line) : null;
  final inProgress = work != null && work == line?.workId;
  final resume = inProgress && line!.state == TitleState.toWatch
      ? line.resume
      : null;
  return (
    id: room.id,
    name: room.name,
    archivedAt: null,
    members: members == null ? null : avatars(members),
    creator: members != null && creates(members),
    currentTitle: work == null ? null : titles![work]?.title,
    titles: work == null ? null : titles![work],
    titlesKnown: known,
    // 1 means that the room has watched nothing yet.
    resumeEpisode: resume == null || resume <= 1 ? null : resume,
    catchUp: inProgress ? line!.missed.toSet() : const <int>{},
  );
}

/// A read that may fail without failing the list.
Future<T?> _orNull<T>(Future<T> call) async {
  try {
    return await call;
  } on DataFailure catch (failure) {
    if (failure.kind == FailureKind.authExpired) rethrow;
    return null;
  }
}

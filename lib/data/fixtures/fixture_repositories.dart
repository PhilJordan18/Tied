import '../archive_repository.dart';
import '../catalog_repository.dart';
import '../corrections_repository.dart';
import '../history_repository.dart';
import '../invitations_repository.dart';
import '../join_requests_repository.dart';
import '../library_repository.dart';
import '../my_list_repository.dart';
import '../notifications_repository.dart';
import '../playlist_repository.dart';
import '../profile_repository.dart';
import '../resumes_repository.dart';
import '../rewatch_repository.dart';
import '../rooms_repository.dart';
import '../data_errors.dart';
import '../deletions_repository.dart';
import '../sessions_repository.dart';
import '../solo_repository.dart';
import '../title_import_repository.dart';
import '../title_search_repository.dart';
import '../work_repository.dart';
import 'fixture_data.dart';
import 'fixture_store.dart';
import 'progress_rules.dart' as rules;

class FixtureCatalogRepository implements CatalogRepository {
  const FixtureCatalogRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<CatalogTitle>> titles() => _store.answer(() => Fx.titles);

  @override
  Future<CatalogTitle> title(String titleId) =>
      _store.answer(() => _store.title(titleId));

  @override
  Future<List<CatalogTitle>> relatedTitles(String titleId) => _store.answer(
    () => [
      for (final title in Fx.titles)
        if (title.relation?.toTitleId == _store.title(titleId).id) title,
    ],
  );

  /// No offer is known in the fixtures: the catalog source is not chosen.
  @override
  Future<OfferAvailability> offerAvailability(
    String titleId, {
    required String countryCode,
  }) => _store.answer(() {
    _store.title(titleId);
    return OfferAvailability.unknown;
  });
}

/// A fixture title read as a work of #31 (#34). Haikyu's special entry is
/// its season 0, not a work: TMDB has no special work kind.
class FixtureWorkRepository implements WorkRepository {
  const FixtureWorkRepository(this._store);

  final FixtureStore _store;

  @override
  Future<Work> work(String workId) => _store.answer(() => _work(workId));

  @override
  Future<Map<String, WorkTitles>> titles(Set<String> workIds) => _store.answer(
    () => {
      for (final title in Fx.titles)
        if (workIds.contains(title.id) && title.kind != TitleKind.special)
          title.id: _work(title.id).titles,
    },
  );

  @override
  Future<List<int?>> episodeNumbers(WorkSegment segment) => _store.answer(() {
    final work = _work(segment.id.split('/').first);
    final found = work.segments.firstWhere(
      (s) => s.id == segment.id,
      orElse: () => throw DataNotFoundError('segment', segment.id),
    );
    final first = switch (found.partNumber) {
      final part? when part > 1 =>
        Fx.partBreaks[work.id]![found.seasonNumber]![part - 2] + 1,
      _ => 1,
    };
    return [for (var i = 0; i < found.episodeCount; i++) first + i];
  });

  @override
  Future<List<WorkEpisode>> episodes(String workId) => _store.answer(() {
    final title = _store.title(workId);
    if (title.kind == TitleKind.special) {
      throw DataNotFoundError('work', workId);
    }
    if (title.seasons.isEmpty) {
      return [
        for (var i = 1; i <= title.episodeCount; i++)
          WorkEpisode(id: fixtureEpisodeId(workId, i), ordinal: i),
      ];
    }
    return [
      for (final season in title.seasons)
        for (var i = season.firstEpisode; i <= season.lastEpisode; i++)
          WorkEpisode(
            id: fixtureEpisodeId(workId, i),
            ordinal: i,
            seasonNumber: season.number,
            number: i - season.firstEpisode + 1,
          ),
    ];
  });

  Work _work(String workId) {
    final title = _store.title(workId);
    if (title.kind == TitleKind.special) {
      throw DataNotFoundError('work', workId);
    }
    final entry = Fx.searchEntries
        .where((e) => e.byLanguage.values.first.key == title.id)
        .firstOrNull;
    final specials = Fx.specials[title.id] ?? 0;
    return Work(
      id: title.id,
      kind: title.kind,
      titles: WorkTitles(
        title: entry?.byLanguage['en']?.title ?? title.name,
        titleFr: entry?.byLanguage['fr']?.title,
        originalTitle: entry?.byLanguage['en']?.originalTitle,
      ),
      year: entry?.byLanguage['en']?.year,
      segments: [
        if (specials > 0)
          WorkSegment(
            id: '${title.id}/0',
            seasonNumber: 0,
            episodeCount: specials,
          ),
        for (final season in title.seasons)
          ..._parts(title.id, season.number, season.episodeCount),
      ],
      relations: [
        for (final other in Fx.titles)
          if (other.relation case TitleRelation(
            kind: TitleRelationKind.sequel,
            :final toTitleId,
          ))
            if (toTitleId == title.id || other.id == title.id)
              WorkRelation(
                type: RelationType.sequel,
                fromThisWork: toTitleId == title.id,
                workId: toTitleId == title.id ? other.id : toTitleId,
                titles: WorkTitles(
                  title: _store
                      .title(toTitleId == title.id ? other.id : toTitleId)
                      .name,
                ),
              ),
      ],
    );
  }

  static List<WorkSegment> _parts(String workId, int season, int count) {
    final breaks = Fx.partBreaks[workId]?[season] ?? const <int>[];
    final ends = [...breaks, count];
    return [
      for (var p = 0; p < ends.length; p++)
        WorkSegment(
          id: '$workId/$season/${p + 1}',
          seasonNumber: season,
          partNumber: breaks.isEmpty ? null : p + 1,
          episodeCount: ends[p] - (p == 0 ? 0 : ends[p - 1]),
        ),
    ];
  }
}

/// A fixture search key is already a fixture title id (#32 slice 2).
class FixtureTitleImportRepository implements TitleImportRepository {
  const FixtureTitleImportRepository(this._store);

  final FixtureStore _store;

  @override
  Future<String> open(String key) => _store.answer(() {
    // An unknown key fails as the real source does, never with a random title.
    if (!Fx.searchEntries.any((e) => e.byLanguage.values.first.key == key)) {
      throw DataNotFoundError('search result', key);
    }
    return _store.title(key).id;
  });

  @override
  Future<void> refresh(String workId) => _store.answer(() {});
}

/// Matches the query inside any name of a work, ignoring case and accents,
/// as the real source does for its own titles (#33).
class FixtureTitleSearchRepository implements TitleSearchRepository {
  const FixtureTitleSearchRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<TitleSearchResult>> search(
    String query, {
    required String languageCode,
    Future<void>? cancel,
  }) => _store.answer(() {
    final wanted = foldForSearch(query);
    if (wanted.isEmpty) return const [];
    return [
      for (final entry in Fx.searchEntries)
        if ([
          ...entry.byLanguage.values.expand(
            (result) => [result.title, ?result.originalTitle],
          ),
          ...entry.aliases,
        ].any((name) => foldForSearch(name).contains(wanted)))
          entry.byLanguage[languageCode] ?? entry.byLanguage['en']!,
    ];
  });
}

class FixtureLibraryRepository implements LibraryRepository {
  const FixtureLibraryRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<Viewing>> viewings(String memberId, {String? titleId}) =>
      _store.answer(
        () => [
          for (final viewing in _store.viewings)
            if (viewing.memberId == memberId &&
                (titleId == null || viewing.titleId == titleId))
              viewing,
        ]..sort((a, b) => a.startedOn.compareTo(b.startedOn)),
      );

  @override
  Future<List<RewatchReminder>> rewatchReminders(String memberId) =>
      _store.answer(
        () => [
          for (final reminder in Fx.rewatchReminders)
            if (reminder.memberId == memberId) reminder,
        ],
      );

  @override
  Future<Viewing> recordSoloViewing({
    required String memberId,
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required String idempotencyKey,
  }) => _store.answer(
    () => _store.recordSoloViewing(
      memberId: memberId,
      roomId: roomId,
      titleId: titleId,
      episodes: episodes,
      idempotencyKey: idempotencyKey,
    ),
  );
}

class FixtureMyListRepository implements MyListRepository {
  const FixtureMyListRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<ListEntry>> entries() => _store.answer(_store.listEntries);

  @override
  Future<ListEntry?> entry(String workId) => _store.answer(
    () => _store.listEntries().where((e) => e.workId == workId).firstOrNull,
  );

  @override
  Future<ListStatus> add(String workId, ListStatus status) => _store.answer(
    () => _store.myList.putIfAbsent(_store.title(workId).id, () => status),
  );

  @override
  Future<void> change(String workId, ListStatus status) =>
      _store.answer(() => _store.myList[_store.title(workId).id] = status);

  @override
  Future<void> remove(String workId) =>
      _store.answer(() => _store.myList.remove(workId));
}

class FixtureRewatchRepository implements RewatchRepository {
  const FixtureRewatchRepository(this._store);

  final FixtureStore _store;

  @override
  Future<Set<String>> pins() => _store.answer(() => {..._store.pins});

  @override
  Future<void> pin(String workId) =>
      _store.answer(() => _store.pins.add(_store.title(workId).id));

  @override
  Future<void> unpin(String workId) =>
      _store.answer(() => _store.pins.remove(workId));
}

class FixtureNotificationsRepository implements NotificationsRepository {
  const FixtureNotificationsRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<RoomNotification>> list() =>
      _store.answer(() => [..._store.notifications]);

  @override
  Future<void> markRead(Set<String> ids) =>
      _store.answer(() => _store.markRead(ids));
}

class FixtureProfileRepository implements ProfileRepository {
  const FixtureProfileRepository(this._store);

  final FixtureStore _store;

  @override
  Future<String?> displayName() => _store.answer(() => _store.viewerName);

  @override
  Future<String> setDisplayName(String name) =>
      _store.answer(() => _store.viewerName = name);
}

class FixtureRoomsRepository implements RoomsRepository {
  const FixtureRoomsRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<Room>> rooms(String memberId) => _store.answer(
    () => [
      for (final entry in _store.rooms)
        if (entry.memberIds.contains(memberId)) entry.room,
    ],
  );

  @override
  Future<Room> room(String roomId) => _store.answer(() => _store.room(roomId));

  @override
  Future<List<Member>> members(String roomId) =>
      _store.answer(() => _store.members(roomId));

  @override
  Future<void> remove(String roomId, String membershipId) =>
      _store.answer(() => _store.removeMember(roomId, membershipId));

  @override
  Future<void> leave(String roomId, String membershipId) =>
      _store.answer(() => _store.leaveRoom(roomId, membershipId));

  @override
  Future<void> close(String roomId, String membershipId) =>
      _store.answer(() => _store.closeRoom(roomId, membershipId));

  @override
  Future<void> handOver(
    String roomId,
    String membershipId,
    String successorMembershipId,
  ) => _store.answer(
    () => _store.handOverRoom(roomId, membershipId, successorMembershipId),
  );

  @override
  Future<Room> createRoom({required String name, required String requestKey}) =>
      _store.answer(
        () => _store.createRoom(name: name, requestKey: requestKey),
      );
}

class FixtureArchiveRepository implements ArchiveRepository {
  const FixtureArchiveRepository(this._store);

  final FixtureStore _store;

  @override
  Future<ArchiveRequest?> latest(String roomId) =>
      _store.answer(() => _store.archiveRequest(roomId));

  @override
  Future<void> ask(
    String roomId,
    String membershipId, {
    required String requestKey,
  }) => _store.answer(
    () => _store.askToArchive(roomId, membershipId, requestKey),
  );

  @override
  Future<void> answer(String requestId, {required bool accept}) =>
      _store.answer(() => _store.answerArchive(requestId, accept: accept));

  @override
  Future<void> cancel(String requestId) =>
      _store.answer(() => _store.cancelArchive(requestId));

  @override
  Future<void> archiveAlone(String roomId, String membershipId) =>
      _store.answer(() => _store.archiveAlone(roomId, membershipId));
}

class FixtureInvitationsRepository implements InvitationsRepository {
  const FixtureInvitationsRepository(this._store);

  final FixtureStore _store;

  @override
  Future<NewInvitation> create(String roomId) =>
      _store.answer(() => _store.createInvitation(roomId));

  @override
  Future<Invitation?> newest(String roomId) =>
      _store.answer(() => _store.newestInvitation(roomId));

  @override
  Future<Invitation> revoke(String invitationId) =>
      _store.answer(() => _store.revokeInvitation(invitationId));
}

class FixtureJoinRequestsRepository implements JoinRequestsRepository {
  const FixtureJoinRequestsRepository(this._store);

  final FixtureStore _store;

  @override
  Future<InvitationPreview> preview(String token) =>
      _store.answer(() => _store.previewInvitation(token));

  @override
  Future<String?> ask(String token) =>
      _store.answer(() => _store.askToJoin(token));

  @override
  Future<List<MyJoinRequest>> mine() => _store.answer(_store.myJoinRequests);

  @override
  Future<List<JoinRequest>> waiting(String roomId) =>
      _store.answer(() => _store.joinRequests(roomId));

  @override
  Future<void> answer(JoinRequest request, {required bool accept}) =>
      _store.answer(() => _store.answerJoin(request.id, accept: accept));
}

class FixturePlaylistRepository implements PlaylistRepository {
  const FixturePlaylistRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<PlaylistEntry>> playlist(String roomId) =>
      _store.answer(() => _store.playlistOf(roomId));

  @override
  Future<void> propose(String roomId, String workId) =>
      _store.answer(() => _store.propose(roomId, workId));

  @override
  Future<void> withdraw(String roomId, String entryId) =>
      _store.answer(() => _store.withdraw(roomId, entryId));

  @override
  Future<void> move(
    String roomId,
    String entryId, {
    required String? afterId,
  }) => _store.answer(() => _store.move(roomId, entryId, afterId));

  @override
  bool get canReorder => true;

  @override
  Future<Map<String, int>> groups(String roomId) =>
      _store.answer(() => _store.groupsOf(roomId));

  @override
  Future<void> reorder(
    String roomId, {
    required List<String> base,
    required List<String> order,
  }) => _store.answer(() => _store.reorder(roomId, base, order));

  @override
  bool get canFreeze => true;

  @override
  Future<FreezeState> freezeState(String roomId) =>
      _store.answer(() => _store.freezeOf(roomId));

  @override
  Future<void> freeze(String roomId, {required List<String> base}) =>
      _store.answer(() => _store.freeze(roomId, base));

  @override
  Future<void> unfreeze(String roomId, String freezeId) =>
      _store.answer(() => _store.unfreeze(roomId, freezeId));

  @override
  Future<CurrentTitle?> current(String roomId) =>
      _store.answer(() => _store.currentOf(roomId));

  @override
  Future<void> start(String roomId, String entryId) =>
      _store.answer(() => _store.start(roomId, entryId));

  @override
  Future<bool> stop(
    String roomId,
    String entryId, {
    required bool inProgress,
  }) =>
      _store.answer(() => _store.stop(roomId, entryId, inProgress: inProgress));

  @override
  Future<Map<String, String>> proposedIn(String workId) => _store.answer(
    () => {
      for (final entry in _store.playlist)
        if (entry.titleId == workId &&
            _store.memberIds(entry.roomId).contains(Fx.phil))
          entry.roomId: _store.nameOf(entry.by),
    },
  );
}

class FixtureSessionsRepository implements SessionsRepository {
  const FixtureSessionsRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<WatchSession>> sessions(String roomId, {String? titleId}) =>
      _store.answer(() {
        _store.room(roomId);
        return [
          for (final session in _store.sessions)
            if (session.roomId == roomId &&
                (titleId == null || session.titleId == titleId))
              session,
        ];
      });

  @override
  Future<int?> resumeEpisode({
    required String roomId,
    required String titleId,
  }) => _store.answer(() {
    _store.room(roomId);
    return rules.resumeEpisode(
      sessions: _store.sessionsOf(roomId, titleId),
      episodeCount: _store.title(titleId).episodeCount,
    );
  });

  @override
  Future<List<CatchUp>> catchUps(String memberId) => _store.answer(() {
    final found = <CatchUp>[];
    for (final (:room, :memberIds, since: _) in _store.rooms) {
      if (!memberIds.contains(memberId)) continue;
      final titleIds = {
        for (final session in _store.sessions)
          if (session.roomId == room.id) session.titleId,
      };
      for (final titleId in titleIds) {
        final episodes = rules.catchUpEpisodes(
          sessions: _store.sessionsOf(room.id, titleId),
          memberId: memberId,
          watched:
              _store.roomViewing(memberId, room.id, titleId)?.watched ??
              const {},
        );
        if (episodes.isNotEmpty) {
          found.add(
            CatchUp(
              memberId: memberId,
              roomId: room.id,
              titleId: titleId,
              cycleId: fixtureCycleId(room.id, titleId),
              episodeIds: Map.unmodifiable({
                for (final n in episodes.toList()..sort())
                  n: fixtureEpisodeId(titleId, n),
              }),
              dropped: _store.dropped(titleId),
            ),
          );
        }
      }
    }
    return found;
  });

  @override
  Future<ConfirmedSession> confirmSession({
    required String roomId,
    required String workId,
    required String? cycleId,
    required int resumeOrdinal,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required String key,
  }) => _store.answer(() {
    final room = _store.room(roomId);
    final ordinals = {
      for (final id in episodeIds)
        if (id.split('#') case [final work, final n] when work == workId)
          int.tryParse(n) ??
              (throw const InvalidDataRequestError('Unknown episode.'))
        else
          throw const InvalidDataRequestError('Unknown episode.'),
    };
    final attendees = {
      for (final id in attendeeMembershipIds)
        _store.memberOf(roomId, id) ??
            (throw const SessionRefused(SessionRefusal.attendeeLeft)),
    };
    int? resume() => rules.resumeEpisode(
      sessions: _store.sessionsOf(roomId, workId),
      episodeCount: _store.title(workId).episodeCount,
    );
    // A replay is recognised before anything else, as on the server.
    final known = _store.sessionsOf(roomId, workId).isNotEmpty;
    final now = resume();
    final replay = _store.hasSessionKey(key);
    if (!replay) {
      if (room.archived) throw const SessionRefused(SessionRefusal.archived);
      if ((known ? now ?? 0 : 1) != resumeOrdinal) {
        throw const SessionRefused(SessionRefusal.progressChanged);
      }
    }
    final (:session, replay: again) = _store.confirmSession(
      roomId: roomId,
      titleId: workId,
      episodes: ordinals,
      attendeeIds: attendees,
      idempotencyKey: key,
    );
    return ConfirmedSession(
      id: session.id,
      cycleId: fixtureCycleId(roomId, workId),
      confirmedAt: session.confirmedAt,
      episodeIds: [
        for (final n in session.episodes.toList()..sort())
          fixtureEpisodeId(workId, n),
      ],
      attendeeNames: [for (final id in session.attendeeIds) _store.nameOf(id)]
        ..sort(),
      resumeOrdinal: resume(),
      alreadyRecorded: again,
    );
  });

  @override
  Future<String?> confirmation({required String roomId, required String key}) =>
      _store.answer(() {
        _store.room(roomId);
        return _store.sessionIdByKey(roomId, key);
      });

  @override
  Future<Set<String>> lastAttendees(String roomId) => _store.answer(() {
    final mine = _store.sessions.where((s) => s.roomId == roomId);
    if (mine.isEmpty) return const <String>{};
    final last = mine.reduce(
      (a, b) => b.confirmedAt.isBefore(a.confirmedAt) ? a : b,
    );
    return {
      for (final member in _store.members(roomId))
        if (last.attendeeIds.contains(member.id)) member.membershipId,
    };
  });

  @override
  Future<CycleProgress> cycleProgress(String? cycleId) => _store.answer(() {
    if (cycleId == null) return const CycleProgress();
    final [roomId, workId] = cycleId.substring('fx-cycle-'.length).split('__');
    return CycleProgress(
      roomSeen: {
        for (final session in _store.sessionsOf(roomId, workId))
          for (final n in session.episodes) fixtureEpisodeId(workId, n),
      },
      coveredBy: {
        for (final member in _store.members(roomId))
          member.membershipId: {
            for (final n
                in _store.roomViewing(member.id, roomId, workId)?.watched ??
                    const <int>{})
              fixtureEpisodeId(workId, n),
          },
      },
    );
  });
}

/// What the sample viewer can resume, in the order of the server. No signal
/// (#23): the sample episodes have no date.
class FixtureResumesRepository implements ResumesRepository {
  const FixtureResumesRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<Resume>> resumes() => _store.answer(_store.resumes);

  @override
  Future<bool> everWatched() => _store.answer(
    () => _store.viewings.any((viewing) => viewing.memberId == Fx.phil),
  );
}

class FixtureSoloRepository implements SoloRepository {
  const FixtureSoloRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<OwnViewing>> viewings(String workId) =>
      _store.answer(() => _store.ownViewings(workId));

  @override
  Future<SoloRecording> record(
    String workId, {
    required Set<String> episodeIds,
    required String key,
    String? catchUpCycleId,
    String? after,
  }) => _store.answer(
    () => catchUpCycleId == null
        ? _store.recordAlone(workId, episodeIds, key, after: after)
        : _store.recordCatchUp(workId, catchUpCycleId, episodeIds, key),
  );
}

/// The past sessions of the sample rooms. The rules of the server apply to the
/// sample viewer.
class FixtureHistoryRepository implements HistoryRepository {
  const FixtureHistoryRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<PastSession>> sessions(
    String roomId, {
    required String? before,
  }) => _store.answer(() {
    _store.room(roomId);
    final all = [
      for (final session in _store.sessions)
        if (session.roomId == roomId) session,
    ]..sort((a, b) => b.confirmedAt.compareTo(a.confirmedAt));
    final from = before == null ? 0 : all.indexWhere((s) => s.id == before) + 1;
    if (before != null && from == 0) throw DataNotFoundError('session', before);
    return [
      for (final session in all.skip(from).take(HistoryRepository.pageSize))
        _corrected(
          roomId,
          session,
          episodes: session.episodes.toList()..sort(),
          attended: session.attendeeIds.contains(Fx.phil),
          others: [
            for (final id in session.attendeeIds)
              if (id != Fx.phil) _store.nameOf(id),
          ]..sort(),
        ),
    ];
  });

  /// A past session, with what #51 adds to it.
  PastSession _corrected(
    String roomId,
    WatchSession session, {
    required List<int> episodes,
    required bool attended,
    required List<String> others,
  }) {
    final members = _store.members(roomId);
    final last = _store.corrections[session.id]?.firstOrNull;
    final here = {for (final m in members) m.id: m.membershipId};
    return PastSession(
      id: session.id,
      workId: session.titleId,
      cycleId: fixtureCycleId(roomId, session.titleId),
      cycleNumber: 1,
      confirmedAt: session.confirmedAt,
      episodes: episodes,
      attended: attended,
      others: others,
      revision: _store.revisionOf(session.id),
      correctedBy: last?.correctedBy,
      correctedAt: last?.correctedAt,
      attendeeIds: [for (final id in session.attendeeIds) ?here[id]],
      canCorrect:
          !_store.room(roomId).archived &&
          (session.attendeeIds.contains(Fx.phil) ||
              members.any(
                (m) => m.id == Fx.phil && m.role == MemberRole.creator,
              )),
      former: [
        for (final id in session.attendeeIds)
          if (!here.containsKey(id)) _store.nameOf(id),
      ]..sort(),
      previousEpisodes: last?.episodesBefore,
      previousAttended: last?.attendedBefore,
      previousOthers: last?.othersBefore,
    );
  }

  @override
  Future<int?> resume(String cycleId) => _store.answer(() {
    final (room, work) = _parts(cycleId);
    return rules.resumeEpisode(
      sessions: _store.sessionsOf(room, work),
      episodeCount: _store.title(work).episodeCount,
    );
  });

  @override
  Future<List<int>> toCatchUp(String cycleId, {required String memberId}) =>
      _store.answer(() {
        final (room, work) = _parts(cycleId);
        return rules
            .catchUpEpisodes(
              sessions: _store.sessionsOf(room, work),
              memberId: memberId,
              watched:
                  _store.roomViewing(memberId, room, work)?.watched ?? const {},
            )
            .toList()
          ..sort();
      });

  @override
  Future<Map<String, PastWork>> works(Set<String> workIds) async {
    final titles = await FixtureWorkRepository(_store).titles(workIds);
    return {
      for (final MapEntry(key: id, value: names) in titles.entries)
        id: (
          titles: names,
          film: _store.title(id).kind == TitleKind.film,
          airing: false,
        ),
    };
  }

  static (String, String) _parts(String cycleId) {
    final [room, work] = cycleId.substring('fx-cycle-'.length).split('__');
    return (room, work);
  }
}

/// Corrections on the sample data (#51), done by the sample viewer.
class FixtureCorrectionsRepository implements CorrectionsRepository {
  const FixtureCorrectionsRepository(this._store);

  final FixtureStore _store;

  WatchSession _session(String id) {
    if (_store.deletedSessions.containsKey(id)) {
      throw const CorrectionRefused(CorrectionRefusal.deleted);
    }
    return _store.sessions.where((s) => s.id == id).firstOrNull ??
        (throw DataNotFoundError('session', id));
  }

  Set<int> _episodes(WatchSession session, Set<String> episodeIds) => {
    for (final id in episodeIds)
      if (id.split('#') case [final work, final n]
          when work == session.titleId && int.tryParse(n) != null)
        int.parse(n)
      else
        throw const InvalidDataRequestError('Unknown episode.'),
  };

  int? _resume(WatchSession session) => rules.resumeEpisode(
    sessions: _store.sessionsOf(session.roomId, session.titleId),
    episodeCount: _store.title(session.titleId).episodeCount,
  );

  /// Each person's gap in the viewing of [session], by member.
  Map<String, Set<int>> _gaps(WatchSession session) => {
    for (final member in _store.members(session.roomId))
      member.id: rules.catchUpEpisodes(
        sessions: _store.sessionsOf(session.roomId, session.titleId),
        memberId: member.id,
        watched:
            _store
                .roomViewing(member.id, session.roomId, session.titleId)
                ?.watched ??
            const {},
      ),
  };

  @override
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  }) => _store.answer(() {
    final session = _session(sessionId);
    final episodes = _episodes(session, episodeIds);
    final (session: corrected, :replay) = _store.correctSession(
      sessionId: sessionId,
      episodes: episodes,
      admissions: attendeeMembershipIds,
      expectedRevision: expectedRevision,
      key: key,
      by: Fx.phil,
    );
    return CorrectedSession(
      id: corrected.id,
      revision: _store.revisionOf(sessionId),
      episodeIds: [
        for (final n in corrected.episodes.toList()..sort())
          fixtureEpisodeId(corrected.titleId, n),
      ],
      attendeeNames: [for (final id in corrected.attendeeIds) _store.nameOf(id)]
        ..sort(),
      resumeOrdinal: _resume(corrected),
      alreadyRecorded: replay,
    );
  });

  @override
  Future<CorrectionPreview> preview({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
  }) => _store.answer(() {
    final session = _session(sessionId);
    final episodes = _episodes(session, episodeIds);
    final before = _gaps(session);
    return _store.dryRun(() {
      _store.correctSession(
        sessionId: sessionId,
        episodes: episodes,
        admissions: attendeeMembershipIds,
        expectedRevision: expectedRevision,
        key: 'preview-${_store.sessions.length}-$expectedRevision',
        by: Fx.phil,
      );
      final after = _gaps(session);
      return CorrectionPreview(
        resumeOrdinal: _resume(session),
        gaps: [
          for (final member in _store.members(session.roomId))
            if (GapChange(
                  membershipId: member.membershipId,
                  name: member.displayName,
                  entering:
                      after[member.id]!.difference(before[member.id]!).toList()
                        ..sort(),
                  leaving:
                      before[member.id]!.difference(after[member.id]!).toList()
                        ..sort(),
                )
                case final change
                when change.entering.isNotEmpty || change.leaving.isNotEmpty)
              change,
        ],
      );
    });
  });

  @override
  Future<List<SessionCorrection>> corrections(String sessionId) =>
      _store.answer(() {
        final session = _session(sessionId);
        _store.room(session.roomId);
        return [...?_store.corrections[sessionId]];
      });
}

/// Deleting a session on the sample data (#256), with the server's checks and
/// announcements.
class FixtureDeletionsRepository implements DeletionsRepository {
  const FixtureDeletionsRepository(this._store);

  final FixtureStore _store;

  WatchSession _session(String id) {
    if (_store.deletedSessions.containsKey(id)) {
      throw const DeletionRefused(DeletionRefusal.deleted);
    }
    return _store.sessions.where((s) => s.id == id).firstOrNull ??
        (throw DataNotFoundError('session', id));
  }

  /// What each member of the room has covered, and has to catch up.
  Map<String, ({Set<int> covered, Set<int> gap})> _progress(
    WatchSession session,
  ) => {
    for (final member in _store.members(session.roomId))
      member.id: (
        covered: {
          ...?_store
              .roomViewing(member.id, session.roomId, session.titleId)
              ?.watched,
        },
        gap: rules.catchUpEpisodes(
          sessions: _store.sessionsOf(session.roomId, session.titleId),
          memberId: member.id,
          watched:
              _store
                  .roomViewing(member.id, session.roomId, session.titleId)
                  ?.watched ??
              const {},
        ),
      ),
  };

  @override
  Future<DeletionPreview> preview({
    required String sessionId,
    required int expectedRevision,
  }) => _store.answer(() {
    final session = _session(sessionId);
    final roomId = session.roomId;
    final titleId = session.titleId;
    final before = _progress(session);
    final resumeBefore = _store.resumeOf(roomId, titleId);
    final stateBefore = _store.stateOf(roomId, titleId);
    final only = _store.sessionsOf(roomId, titleId).length == 1;
    return _store.dryRun(() {
      _store.deleteSession(
        sessionId: sessionId,
        expectedRevision: expectedRevision,
        by: Fx.phil,
      );
      final after = _progress(session);
      List<int> sorted(Set<int> all) => all.toList()..sort();
      return DeletionPreview(
        resumeBefore: resumeBefore,
        resumeAfter: _store.resumeOf(roomId, titleId),
        stateBefore: stateBefore,
        stateAfter: _store.stateOf(roomId, titleId),
        isCurrentTitle: _store.currentOf(roomId)?.workId == titleId,
        wasOnlySession: only,
        people: [
          for (final member in _store.members(roomId))
            if (DeletionChange(
                  membershipId: member.membershipId,
                  name: member.displayName,
                  removed: sorted(
                    before[member.id]!.covered.difference(
                      after[member.id]!.covered,
                    ),
                  ),
                  entering: sorted(
                    after[member.id]!.gap.difference(before[member.id]!.gap),
                  ),
                  leaving: sorted(
                    before[member.id]!.gap.difference(after[member.id]!.gap),
                  ),
                )
                case final change
                when change.removed.isNotEmpty ||
                    change.entering.isNotEmpty ||
                    change.leaving.isNotEmpty)
              change,
        ],
      );
    });
  });

  @override
  Future<DeletedSessionResult> delete({
    required String sessionId,
    required int expectedRevision,
  }) => _store.answer(() {
    final already = _store.deleteSession(
      sessionId: sessionId,
      expectedRevision: expectedRevision,
      by: Fx.phil,
    );
    final session = _store.deletedSessions[sessionId]!.session;
    return DeletedSessionResult(
      sessionId: sessionId,
      resumeOrdinal: _store.resumeOf(session.roomId, session.titleId),
      alreadyDeleted: already,
    );
  });

  @override
  Future<List<DeletedSession>> deleted(String roomId) => _store.answer(() {
    _store.room(roomId);
    final here = _store.memberIds(roomId);
    final all = [
      for (final gone in _store.deletedSessions.values)
        if (gone.session.roomId == roomId) gone,
    ]..sort((a, b) => b.at.compareTo(a.at));
    return [
      for (final (:session, :by, :at) in all)
        DeletedSession(
          id: session.id,
          workId: session.titleId,
          cycleNumber: 1,
          confirmedAt: session.confirmedAt,
          deletedBy: _store.nameOf(by),
          deletedAt: at,
          episodes: session.episodes.toList()..sort(),
          attended: session.attendeeIds.contains(Fx.phil),
          others: [
            for (final id in session.attendeeIds)
              if (id != Fx.phil) _store.nameOf(id),
          ]..sort(),
          former: [
            for (final id in session.attendeeIds)
              if (id != Fx.phil && !here.contains(id)) _store.nameOf(id),
          ]..sort(),
        ),
    ];
  });
}

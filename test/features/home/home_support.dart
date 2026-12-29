import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/fixtures/fixture_data.dart' show Fx;
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/join_requests_repository.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/resumes_repository.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/work_repository.dart';

/// What Home reads and does, on a server the test controls. The names of the
/// calls: resumes, ever, works, members, mine, start.
class FakeHome {
  List<Resume> cards = [];
  bool ever = true;
  Map<String, PastWork> names = {};
  List<String> members = ['Phil', 'Lina', 'Sam'];
  List<MyJoinRequest> requests = [];
  final List<String> calls = [];

  /// Thrown instead of the answers of the calls named here.
  final Map<String, Object> failures = {};
  final Map<String, Completer<void>> holds = {};

  /// What a start changes on the server, also when its answer is lost.
  void Function(String room, String entry)? onStart;

  Future<T> answer<T>(String call, T Function() compute) async {
    calls.add(call);
    await holds[call]?.future;
    if (failures[call] case final failure?) throw failure;
    return compute();
  }

  int count(String call) => calls.where((c) => c == call).length;
}

class HomeResumes implements ResumesRepository {
  HomeResumes(this.server);
  final FakeHome server;

  @override
  Future<List<Resume>> resumes() =>
      server.answer('resumes', () => [...server.cards]);

  @override
  Future<bool> everWatched() => server.answer('ever', () => server.ever);
}

class HomeHistory extends Fake implements HistoryRepository {
  HomeHistory(this.server);
  final FakeHome server;

  @override
  Future<Map<String, PastWork>> works(Set<String> workIds) => server.answer(
    'works',
    () => {for (final id in workIds) id: ?server.names[id]},
  );
}

class HomeRooms extends Fake implements RoomsRepository {
  HomeRooms(this.server);
  final FakeHome server;

  @override
  Future<List<Room>> rooms(String memberId) async => [];

  @override
  Future<List<Member>> members(String roomId) => server.answer(
    'members',
    () => [
      for (final (i, name) in server.members.indexed)
        Member(
          // The first one is the person signed in.
          id: i == 0 ? Fx.phil : 'm$i',
          membershipId: 's$i',
          displayName: name,
          role: i == 0 ? MemberRole.creator : MemberRole.member,
          since: DateTime.utc(2026),
        ),
    ],
  );
}

class HomeRequests extends Fake implements JoinRequestsRepository {
  HomeRequests(this.server);
  final FakeHome server;

  @override
  Future<List<MyJoinRequest>> mine() =>
      server.answer('mine', () => [...server.requests]);
}

class HomePlaylist extends Fake implements PlaylistRepository {
  HomePlaylist(this.server);
  final FakeHome server;

  @override
  Future<void> start(String roomId, String entryId) {
    server.onStart?.call(roomId, entryId);
    return server.answer('start', () {});
  }
}

PastWork named(String title, {bool film = false}) =>
    (titles: WorkTitles(title: title), film: film, airing: false);

/// A room, by its name. What it watches is [work].
Resume inRoom(
  String name, {
  String? work,
  TitleState state = TitleState.toWatch,
  int? resume = 1,
  List<int> missed = const [],
  ({String entryId, String workId})? next,
  int people = 3,
  int? newEpisodes,
  DateTime? quietSince,
}) => Resume(
  room: (id: 'room-$name', name: name, memberCount: people),
  workId: work,
  state: work == null ? null : state,
  resume: work == null || state != TitleState.toWatch ? null : resume,
  missed: missed,
  next: next,
  newEpisodes: newEpisodes,
  quietSince: quietSince,
);

Resume alone(
  String work, {
  int? resume = 1,
  int? newEpisodes,
  DateTime? quietSince,
}) => Resume(
  room: null,
  workId: work,
  state: TitleState.toWatch,
  resume: resume,
  newEpisodes: newEpisodes,
  quietSince: quietSince,
);

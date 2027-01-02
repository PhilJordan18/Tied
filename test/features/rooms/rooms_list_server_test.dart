import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/join_requests_repository.dart';
import 'package:tied/data/playlist_repository.dart' show TitleState;
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/resumes_repository.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/rooms/rooms_list_provider.dart';
import 'package:tied/components/member_avatars.dart';
import 'package:tied/components/title_row.dart';
import 'package:tied/data/retry.dart' show operationBudget;
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';

import 'playlist_support.dart';
import 'support.dart';

/// The members of one room can fail, or never come.
class _Server extends FakeServer {
  final Map<String, DataFailure> unreadable = {};
  final Set<String> silent = {};

  @override
  Future<List<Member>> members(String roomId) async {
    final members = await super.members(roomId);
    if (unreadable[roomId] case final failure?) throw failure;
    if (silent.contains(roomId)) await Completer<void>().future;
    return members;
  }
}

class _Resumes implements ResumesRepository {
  _Resumes(this.lines);

  final List<Resume> lines;
  Object? failure;
  var calls = 0;

  @override
  Future<List<Resume>> resumes() async {
    calls++;
    if (failure case final failure?) throw failure;
    return lines;
  }

  @override
  Future<bool> everWatched() async => false;
}

Resume _line(
  String room, {
  String? work,
  TitleState? state,
  int? resume,
  Set<int> missed = const {},
  String? next,
}) => Resume(
  room: (id: room, name: room, memberCount: 2),
  workId: work,
  state: state,
  resume: resume,
  missed: missed.toList()..sort(),
  next: next == null ? null : (entryId: 'entry-$next', workId: next),
);

/// A title watched alone: never a card of the rooms list.
const _solo = Resume(
  room: null,
  workId: 'w2',
  state: TitleState.toWatch,
  resume: 3,
);

void main() {
  setUpAll(loadTiedFonts);
  late _Server server;
  late FakePlaylists works;

  setUp(() {
    server = _Server()
      ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2)
      ..addRoom('r2', 'Nous deux', role: MemberRole.creator, others: 1)
      ..addRoom('r3', 'Vide', role: MemberRole.member, others: 0);
    works = FakePlaylists(
      names: {
        'w1': const WorkTitles(
          title: 'Haikyu!!',
          titleFr: 'Haikyu!! FR',
          posterPath: '/h.jpg',
        ),
        'w2': const WorkTitles(title: 'Pancreas'),
      },
    );
  });

  Future<List<RoomSummary>> load(_Resumes resumes) async {
    final container = ProviderContainer(
      overrides: [
        dataSourceProvider.overrideWithValue(DataSource.supabase),
        sessionGateProvider.overrideWithValue(MemorySessionGate('me')),
        roomsRepositoryProvider.overrideWithValue(server),
        resumesRepositoryProvider.overrideWithValue(resumes),
        workRepositoryProvider.overrideWithValue(works),
      ],
    );
    addTearDown(container.dispose);
    return container.read(roomsListProvider.future);
  }

  RoomSummary of(List<RoomSummary> rooms, String id) =>
      rooms.singleWhere((room) => room.id == id);

  test('in progress: its title, poster, resume and catch-up; nothing '
      'started: the next title; no line: nothing playing', () async {
    final rooms = await load(
      _Resumes([
        _line(
          'r1',
          work: 'w1',
          state: TitleState.toWatch,
          resume: 10,
          missed: {7, 8},
        ),
        _line('r2', next: 'w2'),
        _line('r3'),
        _solo,
      ]),
    );
    expect(rooms, hasLength(3), reason: 'no card for a solo title');
    final r1 = of(rooms, 'r1');
    expect(r1.titles?.shown('fr'), 'Haikyu!! FR');
    expect(r1.titles?.posterPath, '/h.jpg');
    expect(r1.resumeEpisode, 10);
    expect(r1.catchUp, {7, 8});
    final r2 = of(rooms, 'r2');
    expect(r2.currentTitle, 'Pancreas');
    expect(r2.resumeEpisode, isNull);
    expect(r2.catchUp, isEmpty);
    final r3 = of(rooms, 'r3');
    expect(r3.titlesKnown, isTrue);
    expect(r3.currentTitle, isNull);
  });

  test('finished: the next title, without the old resume point; up to '
      'date or nothing watched yet: no resume point', () async {
    final rooms = await load(
      _Resumes([
        _line(
          'r1',
          work: 'w1',
          state: TitleState.finished,
          next: 'w2',
          missed: {4},
        ),
        _line('r2', work: 'w1', state: TitleState.upToDate, resume: 13),
        _line('r3', work: 'w2', state: TitleState.toWatch, resume: 1),
      ]),
    );
    expect(of(rooms, 'r1').currentTitle, 'Pancreas');
    expect(of(rooms, 'r1').resumeEpisode, isNull);
    expect(of(rooms, 'r1').catchUp, isEmpty, reason: 'gap of the old title');
    expect(of(rooms, 'r2').currentTitle, 'Haikyu!!');
    expect(of(rooms, 'r2').resumeEpisode, isNull);
    expect(of(rooms, 'r3').resumeEpisode, isNull);
  });

  test('N + 3 requests for N rooms', () async {
    final resumes = _Resumes([
      _line('r1', work: 'w1', state: TitleState.toWatch, resume: 3),
      _line('r2', next: 'w2'),
      _line('r3'),
    ]);
    await load(resumes);
    final calls = [
      ...server.calls,
      ...works.calls,
      for (var i = 0; i < resumes.calls; i++) 'list_resumes',
    ];
    expect(calls, hasLength(3 + 3));
    expect(works.calls, ['titles'], reason: 'one call for every title');
  });

  test('an archive: its members are not read (#61)', () async {
    server.archive('r2', DateTime.utc(2026, 12, 28));
    final rooms = await load(_Resumes([]));
    expect(of(rooms, 'r2').archivedAt, isNotNull);
    expect(server.calls.where((call) => call == 'members'), hasLength(2));
  });

  test('list_resumes fails: the list still shows, without titles', () async {
    final resumes = _Resumes([])
      ..failure = const DataFailure(FailureKind.offline);
    final rooms = await load(resumes);
    expect(rooms, hasLength(3));
    expect(rooms.every((room) => !room.titlesKnown), isTrue);
    expect(works.calls, isEmpty);
  });

  test('titles fails: the list still shows, without titles', () async {
    works.failures['titles'] = const DataFailure(FailureKind.server);
    final rooms = await load(
      _Resumes([_line('r1', work: 'w1', state: TitleState.toWatch)]),
    );
    expect(rooms, hasLength(3));
    expect(rooms.every((room) => !room.titlesKnown), isTrue);
  });

  testWidgets('the card shows the name of the interface language, its '
      'poster and where it resumes', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms',
      dataSource: DataSource.supabase,
      session: MemorySessionGate('me'),
      resumes: _Resumes([
        _line('r1', work: 'w1', state: TitleState.toWatch, resume: 10),
      ]),
      overrides: [
        roomsRepositoryProvider.overrideWithValue(server),
        workRepositoryProvider.overrideWithValue(works),
      ],
    );
    final row = tester.widget<TitleRow>(find.byType(TitleRow));
    expect(row.title, 'Haikyu!! FR');
    expect(row.posterFile, '/h.jpg');
    expect(find.text('Reprise · épisode 10'), findsOneWidget);
  });

  const offline = DataFailure(FailureKind.offline);
  _Resumes watching() => _Resumes([
    _line('r1', work: 'w1', state: TitleState.toWatch, resume: 10, missed: {7}),
    _line('r2', work: 'w1', state: TitleState.toWatch, resume: 10, missed: {7}),
    _line('r3', next: 'w2'),
  ]);

  test('the members of one room fail: they are unknown, not none, and the '
      'rest of the list is complete', () async {
    server.unreadable['r2'] = offline;
    final rooms = await load(watching());
    expect(rooms, hasLength(3));
    final r2 = of(rooms, 'r2');
    expect(r2.members, isNull);
    expect(r2.creator, isFalse, reason: 'the role came with the members');
    expect(r2.titles?.posterPath, '/h.jpg');
    expect(r2.resumeEpisode, 10);
    expect(r2.catchUp, {7});
    expect(of(rooms, 'r1').members, hasLength(3));
    expect(of(rooms, 'r3').members, hasLength(1));
  });

  test('the members of every room fail: the names stay', () async {
    server.failures['members'] = offline;
    final rooms = await load(watching());
    expect(rooms.map((room) => room.name), [
      'Les Corbeaux',
      'Nous deux',
      'Vide',
    ]);
    expect(rooms.every((room) => room.members == null), isTrue);
  });

  test('the session is over: that is the page error, not a card', () async {
    server.unreadable['r2'] = const DataFailure(FailureKind.authExpired);
    await expectLater(
      load(watching()),
      throwsA(
        isA<DataFailure>().having(
          (failure) => failure.kind,
          'kind',
          FailureKind.authExpired,
        ),
      ),
    );
  });

  Future<void> open(WidgetTester tester, {bool settle = true}) => pumpApp(
    tester,
    settle: settle,
    language: AppLanguage.fr,
    location: '/rooms',
    dataSource: DataSource.supabase,
    session: MemorySessionGate('me'),
    resumes: watching(),
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      workRepositoryProvider.overrideWithValue(works),
    ],
  );
  Finder inCard(String room, Finder what) => find.descendant(
    of: find.byKey(ValueKey('room-card-$room')),
    matching: what,
  );

  testWidgets('a room without its members: no avatars and no empty label; a '
      'pull brings them back, with the requests', (tester) async {
    final semantics = tester.ensureSemantics();
    server.asks['r2'] = [const JoinRequest(id: 'q1', displayName: 'Sami')];
    server.unreadable['r2'] = offline;
    await open(tester);
    final avatars = find.byType(MemberAvatarStack);
    expect(inCard('r1', avatars), findsOneWidget);
    expect(inCard('r2', avatars), findsNothing);
    expect(inCard('r2', find.text('Reprise · épisode 10')), findsOneWidget);
    expect(inCard('r2', find.text('1 demande')), findsNothing);
    String said() =>
        tester.getSemantics(find.byKey(const ValueKey('room-card-r2'))).label;
    expect(said(), contains('Nous deux'));
    expect(said(), isNot(contains('Membre')));

    server.unreadable.clear();
    await tester.fling(find.text('Les Corbeaux'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(inCard('r2', avatars), findsOneWidget);
    expect(inCard('r2', find.text('1 demande')), findsOneWidget);
    expect(said(), contains('Membre'));
    semantics.dispose();
  });

  testWidgets('the members of one room never come: the list shows before its '
      'own limit', (tester) async {
    server.silent.add('r2');
    await open(tester, settle: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Nous deux'), findsNothing);
    await tester.pump(operationBudget - const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('Nous deux'), findsOneWidget);
    expect(inCard('r1', find.byType(MemberAvatarStack)), findsOneWidget);
    expect(inCard('r2', find.byType(MemberAvatarStack)), findsNothing);
  });

  test('rooms fails: that is the page error', () async {
    server.failures['rooms'] = const DataFailure(FailureKind.offline);
    expect(load(_Resumes([])), throwsA(isA<DataFailure>()));
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/history/history_provider.dart';
import 'package:tied/session/session_gate.dart';

import '../rooms/playlist_support.dart';
import 'history_support.dart';

const _offline = DataFailure(FailureKind.offline);
const _gone = DataFailure(FailureKind.notFound);

ProviderContainer _container(FakeHistory history, {CurrentTitle? current}) {
  final playlists = FakePlaylists();
  if (current != null) playlists.playing['r1'] = current;
  final container = ProviderContainer.test(
    overrides: [
      historyRepositoryProvider.overrideWithValue(history),
      playlistRepositoryProvider.overrideWithValue(playlists),
      sessionGateProvider.overrideWithValue(MemorySessionGate('me')),
    ],
  );
  container.listen(roomHistoryProvider('r1'), (_, _) {});
  return container;
}

CurrentTitle _watching(String cycle) => CurrentTitle(
  id: 'entry',
  workId: cycle[0],
  state: TitleState.toWatch,
  resume: 10,
  cycleId: cycle,
);

Future<RoomHistory> _read(ProviderContainer container) =>
    container.read(roomHistoryProvider('r1').future);
RoomHistory _now(ProviderContainer container) =>
    container.read(roomHistoryProvider('r1')).requireValue;
Future<OlderSessions?> _older(ProviderContainer container) =>
    container.read(roomHistoryProvider('r1').notifier).older();

List<PastSession> _many(int count, {String cycle = 'a1'}) => [
  for (var i = 0; i < count; i++) past('s$i', cycle: cycle),
];

void main() {
  test('one read of where it is for each viewing, none for the current one, '
      'however many sessions', () async {
    final history = FakeHistory([
      past('1', cycle: 'c1'),
      past('2'),
      past('3', cycle: 'b1'),
      past('4'),
      past('5', cycle: 'b1'),
    ]);
    await _read(_container(history, current: _watching('c1')));
    expect(history.only('resume'), unorderedEquals(['resume a1', 'resume b1']));
    expect(history.only('works'), hasLength(1));
    expect(history.only('missed'), ['missed c1 me']);
  });

  test('viewings: the current one first, then as they appear; a title watched '
      'twice makes two', () async {
    final history = FakeHistory([
      past('1', cycle: 'b1'),
      past('2', cycle: 'a2'),
      past('3', cycle: 'c1'),
      past('4', cycle: 'a1'),
      past('5', cycle: 'b1'),
    ]);
    final read = await _read(_container(history, current: _watching('c1')));
    expect(read.viewings.keys, ['c1', 'b1', 'a2', 'a1']);
    expect([for (final one in read.viewings['b1']!) one.id], ['1', '5']);
  });

  test('a new title in progress has no viewing yet: nothing is asked '
      'about it', () async {
    final history = FakeHistory([past('1')]);
    final read = await _read(
      _container(
        history,
        current: const CurrentTitle(
          id: 'entry',
          workId: 'z',
          state: TitleState.toWatch,
          resume: 1,
        ),
      ),
    );
    expect(history.only('missed'), isEmpty);
    expect(read.works.keys, containsAll(['a', 'z']));
    expect(read.viewings.keys, ['a1']);
  });

  test('finished, up to date or stopped partway comes from the viewing '
      'itself', () async {
    final history = FakeHistory([
      past('1', cycle: 'a1'),
      past('2', cycle: 'b1'),
      past('3', cycle: 'c1'),
    ]);
    history.resumes['c1'] = 6;
    history.known['b'] = (
      titles: const WorkTitles(title: 'B'),
      film: false,
      airing: true,
    );
    final read = await _read(_container(history));
    expect(
      [for (final session in read.sessions) read.stateOf(session)],
      [TitleState.finished, TitleState.upToDate, TitleState.toWatch],
    );
  });

  test('50 sessions offer older ones, 49 do not', () async {
    for (final (count, more) in [(0, false), (49, false), (50, true)]) {
      final read = await _read(_container(FakeHistory(_many(count))));
      expect(read.more, more, reason: '$count');
    }
  });

  test('older sessions follow, and what is known is not asked again', () async {
    final history = FakeHistory([
      ..._many(50),
      past('old-a'),
      past('old-b', cycle: 'b1'),
    ]);
    final container = _container(history);
    await _read(container);
    expect(await _older(container), OlderSessions.added);
    final read = _now(container);
    expect(read.sessions, hasLength(52));
    expect(read.more, isFalse);
    expect(read.viewings.keys, ['a1', 'b1']);
    expect(read.viewings['a1'], hasLength(51));
    expect(history.only('older'), ['older s49']);
    expect(history.only('resume'), ['resume a1', 'resume b1']);
    expect(history.only('works'), ['works a', 'works b']);
  });

  for (final call in ['older', 'resume', 'works']) {
    test('older sessions that fail keep what is shown ($call)', () async {
      final history = FakeHistory([..._many(50), past('old', cycle: 'b1')]);
      final container = _container(history);
      final before = await _read(container);
      history.failures[call] = _offline;
      await expectLater(_older(container), throwsA(same(_offline)));
      expect(_now(container), same(before));
      history.failures.clear();
      expect(await _older(container), OlderSessions.added);
      expect(_now(container).sessions, hasLength(51));
    });
  }

  test('the last session has left: read once from the start', () async {
    final history = FakeHistory(_many(50));
    final container = _container(history);
    await _read(container);
    history.all = [past('new'), past('other')];
    expect(await _older(container), OlderSessions.restarted);
    expect(
      [for (final one in _now(container).sessions) one.id],
      ['new', 'other'],
    );
    expect(history.only('first'), hasLength(2));
    expect(history.only('older'), hasLength(1));
  });

  test('the room is closed: only the first page says it, once', () async {
    final history = FakeHistory(_many(50));
    final container = _container(history);
    final before = await _read(container);
    history.failures['older'] = _gone;
    history.failures['first'] = _gone;
    await expectLater(_older(container), throwsA(same(_gone)));
    expect(_now(container), same(before));
    expect(history.only('first'), hasLength(2));
  });

  test('without the network the first page fails with the reason', () async {
    for (final call in ['first', 'resume', 'works', 'missed']) {
      final history = FakeHistory([past('1'), past('2', cycle: 'b1')]);
      history.failures[call] = _offline;
      await expectLater(
        _read(_container(history, current: _watching('a1'))),
        throwsA(same(_offline)),
        reason: call,
      );
    }
  });
}

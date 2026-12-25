import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/sessions/session_provider.dart';
import 'package:tied/features/sessions/session_selection.dart';

/// Two seasons of 25 episodes, numbered 1 to 50 across the work.
final _series = [
  for (var i = 1; i <= 50; i++)
    WorkEpisode(
      id: 'e$i',
      ordinal: i,
      seasonNumber: i <= 25 ? 1 : 2,
      number: i <= 25 ? i : i - 25,
    ),
];

List<int> _ordinals(Iterable<WorkEpisode> episodes) => [
  for (final e in episodes) e.ordinal,
];

void main() {
  test('tapping 9 selects 6-9 from the resume point; the room will resume at '
      '10', () {
    final s = SessionSelection.start(_series, 6).tap(9);
    expect(_ordinals(s.selected), [6, 7, 8, 9]);
    expect(s.resumeAfter, 10);
    expect(s.skipped, isEmpty);
  });

  test('a range crosses seasons: from the end of season 1 to episode 3 of '
      'season 2, every episode is selected', () {
    final s = SessionSelection.start(_series, 24).tap(28);
    expect(_ordinals(s.selected), [24, 25, 26, 27, 28]);
    expect(s.resumeAfter, 29);
  });

  test('tapping before the start moves the start, keeping the end', () {
    final s = SessionSelection.start(_series, 6).tap(9).tap(3);
    expect(_ordinals(s.selected), [3, 4, 5, 6, 7, 8, 9]);
    expect(s.skipped, isEmpty);
  });

  test('starting after the resume point skips the episodes between', () {
    final s = SessionSelection.start(_series, 6).tap(9).withFirst(8);
    expect(_ordinals(s.selected), [8, 9]);
    expect(_ordinals(s.skipped), [6, 7]);
    expect(s.resumeAfter, 10);
  });

  test('a single episode after the resume point moves the room past it, and '
      'skips', () {
    final s = SessionSelection.start(
      _series,
      6,
    ).withMode(SelectionMode.single).tap(12);
    expect(_ordinals(s.selected), [12]);
    expect(s.resumeAfter, 13);
    expect(_ordinals(s.skipped), [6, 7, 8, 9, 10, 11]);
  });

  test('a single episode before the resume point keeps it', () {
    final s = SessionSelection.start(
      _series,
      6,
    ).withMode(SelectionMode.single).tap(3);
    expect(s.resumeAfter, 6);
    expect(s.skipped, isEmpty);
  });

  test('the steppers never pass the other end nor leave the work', () {
    final s = SessionSelection.start(_series, 6).tap(9);
    expect(s.withFirst(12).first, 9);
    expect(s.withFirst(-4).first, 1);
    expect(s.withLast(2).last, 6);
    expect(s.withLast(99).last, 50);
  });

  test('a first evening starts at the first episode, and nothing is '
      'skipped', () {
    final s = SessionSelection.start(_series, 1).tap(3);
    expect(_ordinals(s.selected), [1, 2, 3]);
    expect(s.resumeAfter, 4);
    expect(s.skipped, isEmpty);
  });

  test('the last episode finishes the title', () {
    final s = SessionSelection.start(_series, 48).tap(50);
    expect(s.resumeAfter, isNull);
  });

  test('a film is one episode, chosen alone', () {
    const film = [WorkEpisode(id: 'f', ordinal: 1)];
    final s = SessionSelection.start(film, 1);
    expect(s.mode, SelectionMode.single);
    expect(_ordinals(s.selected), [1]);
    expect(s.resumeAfter, isNull);
  });

  group('resumeToSend', () {
    const episodes = [
      WorkEpisode(id: 'a', ordinal: 3),
      WorkEpisode(id: 'b', ordinal: 4),
    ];
    TitleInProgress title({String? cycle, int? resume}) => (
      workId: 'w',
      cycleId: cycle,
      resumeOrdinal: resume,
      state: TitleProgress.watching,
    );
    test('the resume point read', () {
      expect(resumeToSend(title(cycle: 'c', resume: 4), episodes), 4);
    });
    test('no cycle yet: the first ordinal', () {
      expect(resumeToSend(title(), episodes), 3);
    });
    test('a cycle without a resume point: 0', () {
      expect(resumeToSend(title(cycle: 'c'), episodes), 0);
    });
  });
}

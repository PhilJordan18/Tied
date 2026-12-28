import '../../data/work_repository.dart';

/// How the episodes of a session are chosen (#47).
enum SelectionMode {
  /// From the room's resume point to the episode tapped.
  upTo,

  /// One episode, for example one watched out of order.
  single,
}

/// The episodes a room is about to confirm, with the rules of the server
/// (#31, #46): the room resumes after the highest episode it confirmed, so a
/// range that starts after the resume point skips episodes on purpose.
///
/// Ranges are taken on the ordinals of the whole work: one may cross seasons
/// (#47, QA condition 1).
class SessionSelection {
  SessionSelection._(
    this.episodes,
    this.resume,
    this.first,
    this.last,
    this.mode,
  );

  /// [resume] is the resume point the screen sends: the first ordinal when
  /// nothing was watched, 0 when the title is finished.
  factory SessionSelection.start(List<WorkEpisode> episodes, int resume) {
    assert(episodes.isNotEmpty);
    final ordinals = [for (final e in episodes) e.ordinal];
    final at = ordinals.contains(resume) ? resume : ordinals.last;
    return SessionSelection._(
      episodes,
      resume,
      at,
      at,
      episodes.length == 1 ? SelectionMode.single : SelectionMode.upTo,
    );
  }

  /// The same, with the range of [ids] chosen: the episodes of an evening
  /// that waited on the device (#50). Unchanged when none of them is here.
  SessionSelection chosen(Set<String> ids) {
    final ordinals = [
      for (final e in episodes)
        if (ids.contains(e.id)) e.ordinal,
    ];
    if (ordinals.isEmpty) return this;
    return _with(
      ordinals.reduce((a, b) => a < b ? a : b),
      ordinals.reduce((a, b) => a > b ? a : b),
    );
  }

  /// Every numbered episode, in order.
  final List<WorkEpisode> episodes;
  final int resume;

  /// Both ends, included.
  final int first;
  final int last;
  final SelectionMode mode;

  int get _lowest => episodes.first.ordinal;
  int get _highest => episodes.last.ordinal;

  List<WorkEpisode> get selected => [
    for (final e in episodes)
      if (e.ordinal >= first && e.ordinal <= last) e,
  ];

  /// The episode tapped in the grid. Up to it: it moves the end, or the start
  /// when it comes before it. Alone: it is the whole selection.
  SessionSelection tap(int ordinal) => switch (mode) {
    SelectionMode.single => _with(ordinal, ordinal),
    SelectionMode.upTo when ordinal >= first => _with(first, ordinal),
    SelectionMode.upTo => _with(ordinal, last),
  };

  SessionSelection withMode(SelectionMode mode) => SessionSelection._(
    episodes,
    resume,
    first,
    mode == SelectionMode.single ? first : last,
    mode,
  );

  /// The steppers: never past the other end, never outside the work.
  SessionSelection withFirst(int ordinal) => mode == SelectionMode.single
      ? _with(ordinal, ordinal)
      : _with(ordinal.clamp(_lowest, last), last);

  SessionSelection withLast(int ordinal) => mode == SelectionMode.single
      ? _with(ordinal, ordinal)
      : _with(first, ordinal.clamp(first, _highest));

  SessionSelection _with(int first, int last) => SessionSelection._(
    episodes,
    resume,
    first.clamp(_lowest, _highest),
    last.clamp(_lowest, _highest),
    mode,
  );

  /// The highest episode the room has confirmed, or null before any.
  int? get _roomHighest => switch (resume) {
    0 => _highest,
    final next when next > _lowest => next - 1,
    _ => null,
  };

  /// Where the room will resume after this session: the episode after the
  /// highest one confirmed, or null when none is left.
  int? get resumeAfter {
    final top = [?_roomHighest, last].reduce((a, b) => a > b ? a : b);
    for (final e in episodes) {
      if (e.ordinal > top) return e.ordinal;
    }
    return null;
  }

  /// The episodes passed over between the resume point and this session.
  /// Nobody is counted as having seen them (#47, question 3).
  List<WorkEpisode> get skipped => resume == 0 || first <= resume
      ? const []
      : [
          for (final e in episodes)
            if (e.ordinal >= resume && e.ordinal < first) e,
        ];
}

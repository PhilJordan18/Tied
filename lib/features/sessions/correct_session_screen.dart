import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/big_form.dart' show ButtonStatus, bigButtonStyle;
import '../../data/corrections_repository.dart';
import '../../data/data_errors.dart';
import '../../data/deletions_repository.dart';
import '../../data/history_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/request_key.dart';
import '../../data/rooms_repository.dart';
import '../../data/sessions_repository.dart';
import '../../data/work_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../history/deleted_sessions_screen.dart' show deletedSessionsProvider;
import '../history/history_provider.dart';
import '../history/history_ribbon.dart';
import '../rooms/room_link.dart' show shortDay;
import '../rooms/room_loader.dart';
import '../rooms/room_playlist.dart' show NoteBox;
import '../rooms/room_provider.dart';
import '../solo/catch_up_provider.dart';
import 'delete_session_sheet.dart';
import 'session_cells.dart';
import 'session_provider.dart';

/// The episodes of a work and who covered what in one of its viewings.
typedef _Setup = ({List<WorkEpisode> episodes, CycleProgress progress});

final _setupProvider = FutureProvider.autoDispose
    .family<_Setup, ({String workId, String cycleId})>((ref, ids) async {
      final episodes = ref.watch(workRepositoryProvider).episodes(ids.workId);
      final progress = ref
          .watch(sessionsRepositoryProvider)
          .cycleProgress(ids.cycleId);
      return (episodes: await episodes, progress: await progress);
    }, retry: (_, _) => null);

/// Corrects a confirmed session (#51): its episodes and who was there, on one
/// page, with the effects shown before saving.
class CorrectSessionScreen extends StatelessWidget {
  const CorrectSessionScreen({
    super.key,
    required this.roomId,
    required this.sessionId,
    required this.onRooms,
    required this.onDone,
  });

  final String roomId;
  final String sessionId;
  final VoidCallback onRooms;

  /// Back to the past sessions: after saving, or to cancel.
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => RoomLoader(
    roomId: roomId,
    onRooms: onRooms,
    builder: (view) =>
        _Correct(view: view, sessionId: sessionId, onDone: onDone),
  );
}

class _Correct extends ConsumerStatefulWidget {
  const _Correct({
    required this.view,
    required this.sessionId,
    required this.onDone,
  });

  final RoomView view;
  final String sessionId;
  final VoidCallback onDone;

  @override
  ConsumerState<_Correct> createState() => _CorrectState();
}

/// What stops saving for good, after the server said so.
enum _Stop { archived, cycleClosed, deleted, notAllowed }

class _CorrectState extends ConsumerState<_Correct> {
  /// The session as the server last gave it.
  PastSession? _base;
  Set<int> _episodes = {};
  Set<String> _people = {};

  CorrectionPreview? _preview;
  bool _previewFailed = false;
  int _asked = 0;

  bool _saving = false;
  Object? _failure;
  String? _key;

  /// Someone corrected it meanwhile: their name.
  String? _changedBy;
  bool _attendeeRefused = false;
  _Stop? _stop;

  String get _roomId => widget.view.room.id;

  // Where the focus goes after a save that did not go through.
  final _saveNode = FocusNode();
  final _retryNode = FocusNode();
  final _changedNode = FocusNode();
  final _refusedNode = FocusNode();
  final _stopNode = FocusNode();
  final _deleteNode = FocusNode();

  @override
  void dispose() {
    for (final node in [
      _saveNode,
      _retryNode,
      _changedNode,
      _refusedNode,
      _stopNode,
      _deleteNode,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  void _focus(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !(node.context?.mounted ?? false)) return;
        node.requestFocus();
        Scrollable.ensureVisible(node.context!, alignment: 0.3).ignore();
      });

  bool get _changed {
    final base = _base;
    return base != null &&
        (!setEquals(_episodes, base.episodes.toSet()) ||
            !setEquals(_people, base.attendeeIds.toSet()));
  }

  bool get _locked => _saving || _failure != null || _stop != null;

  void _take(PastSession session) {
    _base = session;
    _episodes = session.episodes.toSet();
    _people = session.attendeeIds.toSet();
    _preview = null;
    _previewFailed = false;
    _key = null;
    // A preview still on its way was for the old values.
    _asked++;
  }

  /// Who is ticked and still in the room: someone who left meanwhile is not
  /// sent, or every save would be refused.
  Set<String> get _sent => {
    for (final m in widget.view.members)
      if (_people.contains(m.membershipId)) m.membershipId,
  };

  void _change(VoidCallback change) {
    setState(() {
      change();
      _changedBy = null;
      _attendeeRefused = false;
      _key = null;
    });
    _ask();
  }

  Set<String> _ids(Set<int> ordinals, List<WorkEpisode> episodes) => {
    for (final e in episodes)
      if (ordinals.contains(e.ordinal)) e.id,
  };

  Future<void> _ask() async {
    final base = _base;
    if (base == null) return;
    final setup = ref.read(_setupOf(base)).value;
    if (setup == null) return;
    final asked = ++_asked;
    if (!_changed || _episodes.isEmpty) {
      setState(() {
        _preview = null;
        _previewFailed = false;
      });
      return;
    }
    try {
      final preview = await ref
          .read(correctionsRepositoryProvider)
          .preview(
            sessionId: base.id,
            episodeIds: _ids(_episodes, setup.episodes),
            attendeeMembershipIds: _sent,
            expectedRevision: base.revision,
          );
      if (!mounted || asked != _asked) return;
      setState(() {
        _preview = preview;
        _previewFailed = false;
      });
    } on Object {
      if (!mounted || asked != _asked) return;
      // The button stays: saving does not need the effects.
      setState(() {
        _preview = null;
        _previewFailed = true;
      });
    }
  }

  FutureProvider<_Setup> _setupOf(PastSession base) =>
      _setupProvider((workId: base.workId, cycleId: base.cycleId));

  Future<void> _save(_Setup setup) async {
    final base = _base!;
    if (_episodes.isEmpty) return;
    final again = _failure != null;
    setState(() {
      _saving = true;
      _failure = null;
    });
    // "Réessayer" is gone: the button that says it saves takes the focus.
    if (again) _focus(_saveNode);
    final key = _key ??= newRequestKey();
    try {
      await ref
          .read(correctionsRepositoryProvider)
          .correct(
            sessionId: base.id,
            episodeIds: _ids(_episodes, setup.episodes),
            attendeeMembershipIds: _sent,
            expectedRevision: base.revision,
            key: key,
          );
      _readAgain();
      if (mounted) widget.onDone();
    } on CorrectionRefused catch (refused) {
      if (!mounted) return;
      switch (refused.refusal) {
        case CorrectionRefusal.changed || CorrectionRefusal.keyConflict:
          await _settle(refused);
        case CorrectionRefusal.archived:
          setState(() => _stop = _Stop.archived);
          _focus(_stopNode);
        case CorrectionRefusal.cycleClosed:
          setState(() => _stop = _Stop.cycleClosed);
          _focus(_stopNode);
        case CorrectionRefusal.deleted:
          // The history no longer shows it.
          ref.invalidate(roomHistoryProvider(_roomId));
          setState(() => _stop = _Stop.deleted);
          _focus(_stopNode);
        case CorrectionRefusal.attendeeNotAllowed:
          // Who left goes, here and on the history's next reading.
          ref
            ..invalidate(roomProvider(_roomId))
            ..invalidate(roomHistoryProvider(_roomId));
          setState(() => _attendeeRefused = true);
          _focus(_refusedNode);
      }
      if (mounted) setState(() => _saving = false);
    } on Object catch (failure) {
      if (!mounted) return;
      if (failure is DataFailure && failure.kind == FailureKind.notFound) {
        // Closed to them, the room's page says it. Otherwise they lost the
        // right to correct it: the session as it is now says so.
        ref.invalidate(roomProvider(_roomId));
        await _settle(failure);
        if (mounted) setState(() => _saving = false);
        return;
      }
      setState(() {
        _saving = false;
        _failure = failure;
      });
      _focus(_retryNode);
    }
  }

  /// The session as the server has it now, read again, past the first page
  /// when needed. Null when it is no longer in the history.
  Future<PastSession?> _readSession() async {
    final history = roomHistoryProvider(_roomId);
    ref.invalidate(history);
    var known = await ref.read(history.future);
    while (true) {
      final now = known.sessions
          .where((s) => s.id == widget.sessionId)
          .firstOrNull;
      if (now != null || !known.more || !mounted) return now;
      await ref.read(history.notifier).older();
      if (!mounted) return null;
      known = await ref.read(history.future);
    }
  }

  /// After a refusal that says the session moved: the page takes it as it is
  /// now, and says who changed it or that it can no longer be corrected.
  Future<void> _settle(Object cause) async {
    final PastSession? now;
    try {
      now = await _readSession();
      // Who covered what moved too: the gaps are read again with it.
      if (now != null && mounted) {
        final setup = _setupOf(now);
        ref.invalidate(setup);
        await ref.read(setup.future);
      }
    } on Object {
      if (!mounted) return;
      // Not read: "Réessayer" sends again, and so reads again.
      setState(() => _failure = cause);
      _focus(_retryNode);
      return;
    }
    if (!mounted) return;
    final before = _base!.revision;
    setState(() {
      if (now == null) {
        _stop = _Stop.deleted;
        return;
      }
      _take(now);
      _changedBy = now.revision == before ? null : now.correctedBy;
      if (!now.canCorrect) _stop = _Stop.notAllowed;
    });
    _focus(
      _stop != null
          ? _stopNode
          : _changedBy != null
          ? _changedNode
          : _saveNode,
    );
  }

  /// Asks before deleting the session as it is saved (#256), then says what
  /// came of it. The ticks in progress stay as they are when it is kept.
  Future<void> _delete(RoomHistory history, PastSession base) async {
    final labels = AppLocalizations.of(context);
    final title =
        history.works[base.workId]?.titles.shown(
          Localizations.localeOf(context).languageCode,
        ) ??
        labels.titleUnknown;
    final viewer = widget.view.viewer;
    final outcome = await askToDeleteSession(
      context,
      session: base,
      title: title,
      film: _film(history, base),
      you: widget.view.members
          .where((m) => m.id == viewer)
          .firstOrNull
          ?.membershipId,
    );
    if (!mounted) return;
    switch (outcome) {
      case null:
        _focus(_deleteNode);
      case DeletionOutcome.deleted:
        _readAgain();
        // Said once: the line only leaves the history.
        SemanticsService.sendAnnouncement(
          View.of(context),
          labels.deletedCount(1),
          Directionality.of(context),
        ).ignore();
        widget.onDone();
      case DeletionOutcome.unknown:
        // It may have gone through: the history says it (condition 4).
        _readAgain();
        final PastSession? now;
        try {
          now = await _readSession();
        } on Object {
          return;
        }
        if (now == null && mounted) widget.onDone();
      case DeletionOutcome.gone:
        ref.invalidate(roomHistoryProvider(_roomId));
        setState(() => _stop = _Stop.deleted);
        _focus(_stopNode);
      case DeletionOutcome.changed:
        await _settle(const DeletionRefused(DeletionRefusal.changed));
      case DeletionOutcome.archived:
        setState(() => _stop = _Stop.archived);
        _focus(_stopNode);
      case DeletionOutcome.cycleClosed:
        setState(() => _stop = _Stop.cycleClosed);
        _focus(_stopNode);
      case DeletionOutcome.notAllowed:
        // Closed to them, the room's page says it; otherwise the session as
        // it is now says they can no longer change it.
        ref.invalidate(roomProvider(_roomId));
        await _settle(const DataFailure(FailureKind.notFound));
    }
  }

  void _readAgain() {
    ref
      ..invalidate(roomHistoryProvider(_roomId))
      ..invalidate(deletedSessionsProvider(_roomId))
      ..invalidate(titleInProgressProvider(_roomId))
      ..invalidate(catchUpsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final history = ref.watch(roomHistoryProvider(_roomId));
    final session = history.value?.sessions
        .where((s) => s.id == widget.sessionId)
        .firstOrNull;
    if (_base == null && session != null) _take(session);
    final base = _base;
    // Read only once the session is known: its work and viewing are the key.
    final setup = base == null
        ? const AsyncValue<_Setup>.loading()
        : ref.watch(_setupOf(base));
    if (base == null || setup.value == null) {
      final failed =
          history.hasError ||
          setup.hasError ||
          (history.hasValue && session == null);
      return _Page(
        view: widget.view,
        onCancel: widget.onDone,
        body: [
          const SizedBox(height: TiedSpacing.xl),
          failed
              ? Text(
                  labels.historyLoadError,
                  style: Theme.of(context).textTheme.titleMedium,
                )
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ButtonStatus(labels.loadingLabel),
                ),
        ],
      );
    }
    return _Page(
      view: widget.view,
      onCancel: widget.onDone,
      cancelling: !_saving,
      body: _body(context, labels, history.requireValue, base, setup.value!),
      bottom: _bottom(
        context,
        labels,
        history.requireValue,
        base,
        setup.value!,
      ),
    );
  }

  bool _film(RoomHistory history, PastSession base) =>
      history.works[base.workId]?.film ?? false;

  /// The episodes the room saw in the other sessions of this viewing.
  Set<int> _others(RoomHistory history, PastSession base) => {
    for (final s in history.viewings[base.cycleId] ?? const <PastSession>[])
      if (s.id != base.id) ...s.episodes,
  };

  List<Widget> _body(
    BuildContext context,
    AppLocalizations labels,
    RoomHistory history,
    PastSession base,
    _Setup setup,
  ) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final film = _film(history, base);
    final band = ribbonBand(context, MediaQuery.sizeOf(context).width);
    final members = [
      for (final m in widget.view.members)
        // Someone who joined after the session was not there.
        if (base.attendeeIds.contains(m.membershipId) ||
            !m.since.isAfter(base.confirmedAt))
          m,
    ];
    final now = (_episodes.toList()..sort());
    final was = base.episodes;
    final episodesChanged = !setEquals(now.toSet(), was.toSet());
    // "épisodes 1 à 4", as the history says it.
    String spokenEpisodes(List<int> episodes) => labels
        .sessionEpisodes(episodes.length, labels.episodeNumbersSpoken(episodes))
        .toLowerCase();
    final mark = film
        ? labels.sessionFilm
        // No episode: the block stays empty, the line below says why.
        : now.isEmpty
        ? ''
        : labels.episodeNumbersKept(now);
    final title =
        history.works[base.workId]?.titles.shown(
          Localizations.localeOf(context).languageCode,
        ) ??
        labels.titleUnknown;
    return [
      PageHeading(title: labels.correctTitle),
      const SizedBox(height: TiedSpacing.md),
      if (_changedBy case final name?) ...[
        TiedFocusRing(
          child: Focus(
            focusNode: _changedNode,
            skipTraversal: true,
            child: NoteBox(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  labels.correctChangedMeanwhile(name),
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.md),
      ],
      // The line of the history, redrawn as it will be: one strand per
      // person, as ticked below.
      RibbonRow(
        band: band,
        starts: true,
        ends: true,
        people: [
          for (final m in members) _people.contains(m.membershipId),
          for (final _ in base.former) true,
        ],
        child: MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: band,
                constraints: const BoxConstraints(minHeight: 80),
                padding: const EdgeInsets.fromLTRB(
                  TiedSpacing.xs,
                  TiedSpacing.lg + TiedSpacing.xs,
                  TiedSpacing.xs,
                  TiedSpacing.sm,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BandWords(
                      mark.toUpperCase(),
                      // No episode: nothing to say here, the bar says why.
                      said: film
                          ? labels.sessionFilm
                          : now.isEmpty
                          ? null
                          : episodesChanged
                          ? labels.correctInsteadOf(
                              spokenEpisodes(now),
                              spokenEpisodes(was),
                            )
                          : spokenEpisodes(now),
                      style: theme.textTheme.headlineMedium!.copyWith(
                        color: palette.onAccent,
                        height: 1,
                      ),
                    ),
                    if (episodesChanged && !film)
                      ExcludeSemantics(
                        child: BandWords(
                          labels.episodeNumbersKept(was).toUpperCase(),
                          style: theme.textTheme.titleSmall!.copyWith(
                            color: palette.onAccent,
                            decoration: TextDecoration.lineThrough,
                            decorationColor: palette.onAccent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(width: ribbonGap(band)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: TiedSpacing.md),
                    Text(
                      title.toUpperCase(),
                      semanticsLabel: title,
                      style: theme.textTheme.titleLarge,
                    ),
                    Text(
                      shortDay(context, base.confirmedAt),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: palette.onSurfaceMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: TiedSpacing.md),
      if (!film) ...[
        _grid(labels, base, setup, _others(history, base)),
        const SizedBox(height: TiedSpacing.lg),
      ],
      Semantics(
        header: true,
        child: Text(
          labels.sessionWho.toUpperCase(),
          semanticsLabel: labels.sessionWho,
          style: theme.textTheme.titleLarge,
        ),
      ),
      const SizedBox(height: TiedSpacing.md),
      if (_attendeeRefused) ...[
        Focus(
          focusNode: _refusedNode,
          skipTraversal: true,
          child: NoteBox(
            child: Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    labels.sessionAttendeeLeft,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(labels.sessionAttendeeLeftBody),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.md),
      ],
      for (final member in members) ...[
        _attendee(labels, member, base, setup, film: film),
        const SizedBox(height: TiedSpacing.sm),
      ],
      for (final name in base.former) ...[
        AttendeeRow(
          name: name,
          you: false,
          checked: true,
          subtitle: Text(labels.correctFormer),
          onChanged: null,
          fixed: true,
        ),
        const SizedBox(height: TiedSpacing.sm),
      ],
    ];
  }

  Widget _grid(
    AppLocalizations labels,
    PastSession base,
    _Setup setup,
    Set<int> others,
  ) {
    final all = {...base.episodes, ..._episodes};
    final low = all.isEmpty ? 1 : all.reduce(math.min);
    final high = all.isEmpty ? 1 : all.reduce(math.max);
    final from = (low - 1) ~/ 10 * 10 + 1;
    final to = math.max((high - 1) ~/ 10 * 10 + 10, high + 3);
    final palette = TiedTheme.of(context).palette;
    // Locked while it saves or waits for a retry: dimmed, as the people are.
    return Opacity(
      opacity: _locked ? 0.38 : 1,
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: Wrap(
          spacing: TiedSpacing.sm,
          runSpacing: TiedSpacing.sm,
          children: [
            for (final e in setup.episodes)
              if (e.ordinal >= from && e.ordinal <= to)
                EpisodeCell(
                  key: ValueKey('correct-episode-${e.ordinal}'),
                  // The overall number, as the line above says it.
                  number: e.ordinal,
                  state: _episodes.contains(e.ordinal)
                      ? CellState.selected
                      : others.contains(e.ordinal)
                      ? CellState.roomSeen
                      : CellState.notSeen,
                  palette: palette,
                  onTap: _locked
                      ? null
                      : () => _change(
                          () => _episodes.contains(e.ordinal)
                              ? _episodes.remove(e.ordinal)
                              : _episodes.add(e.ordinal),
                        ),
                ),
          ],
        ),
      ),
    );
  }

  /// Episodes of this session [member] had to catch up before the correction.
  Set<int> _gapBefore(Member member, PastSession base, _Setup setup) {
    if (base.attendeeIds.contains(member.membershipId)) return const {};
    final covered =
        setup.progress.coveredBy[member.membershipId] ?? const <String>{};
    return {
      for (final e in setup.episodes)
        if (base.episodes.contains(e.ordinal) && !covered.contains(e.id))
          e.ordinal,
    };
  }

  Widget _attendee(
    AppLocalizations labels,
    Member member,
    PastSession base,
    _Setup setup, {
    required bool film,
  }) {
    final wasThere = base.attendeeIds.contains(member.membershipId);
    final isThere = _people.contains(member.membershipId);
    final before = _gapBefore(member, base, setup);
    final change = _preview?.gaps
        .where((g) => g.membershipId == member.membershipId)
        .firstOrNull;
    final known = _preview != null || !_changed;
    final after = !known
        ? null
        : change == null
        ? (isThere ? const <int>{} : before)
        : ({...before, ...change.entering}..removeAll(change.leaving));
    Widget? subtitle;
    if (film) {
      subtitle = null;
    } else if (!isThere) {
      if (after == null) {
        subtitle = wasThere ? Text(labels.correctNotThere) : null;
      } else {
        String words(String Function(Iterable<int>) format) => after.isEmpty
            ? labels.sessionAbsentNothing
            : labels.sessionAbsentCatchUp(after.length, format(after));
        final struck =
            !wasThere && !setEquals(before, after) && before.isNotEmpty;
        subtitle = StruckLine(
          now: words(labels.episodeNumbers),
          said: words(labels.episodeNumbersSpoken),
          before: struck ? labels.episodeNumbers(before) : null,
          saidBefore: struck ? labels.episodeNumbersSpoken(before) : null,
        );
      }
    } else if (!wasThere && after != null && before.isNotEmpty) {
      subtitle = StruckLine(
        now: labels.correctNothingLeft,
        before: labels.episodeNumbers(before),
        saidBefore: labels.episodeNumbersSpoken(before),
      );
    }
    return AttendeeRow(
      key: ValueKey('correct-person-${member.membershipId}'),
      name: member.displayName,
      you: member.id == widget.view.viewer,
      checked: isThere,
      was: wasThere == isThere
          ? null
          : wasThere
          ? labels.correctThere
          : labels.correctNotThere,
      subtitle: subtitle,
      onChanged: _locked
          ? null
          : (on) => _change(
              () => on
                  ? _people.add(member.membershipId)
                  : _people.remove(member.membershipId),
            ),
    );
  }

  Widget _bottom(
    BuildContext context,
    AppLocalizations labels,
    RoomHistory history,
    PastSession base,
    _Setup setup,
  ) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final current = history.current;
    final resumeBefore = current?.cycleId == base.cycleId
        ? current?.resume
        : history.resumes[base.cycleId];
    final others = _others(history, base);
    final seen = {...others, ..._episodes};
    final furthest = seen.isEmpty ? 0 : seen.reduce(math.max);
    final hole = [
      for (final n in base.episodes)
        if (!_episodes.contains(n) && !others.contains(n) && n < furthest) n,
    ];
    final nobody = _people.isEmpty && base.former.isEmpty;
    final lines = <Widget>[
      if (_stop case final stop?)
        TiedFocusRing(
          child: Focus(
            focusNode: _stopNode,
            skipTraversal: true,
            child: Text(switch (stop) {
              _Stop.archived => labels.sessionArchived,
              _Stop.cycleClosed => labels.sessionCycleClosed,
              _Stop.deleted => labels.correctDeleted,
              _Stop.notAllowed => labels.correctNotAllowed,
            }, style: theme.textTheme.titleMedium),
          ),
        )
      else if (_episodes.isEmpty)
        Text(labels.correctNoEpisode, style: theme.textTheme.titleSmall)
      else if (nobody)
        Text(labels.sessionNobody, style: theme.textTheme.titleSmall)
      else ...[
        if (hole.isNotEmpty)
          Text(
            labels.correctHole(hole.length, labels.episodeNumbers(hole)),
            semanticsLabel: labels.correctHole(
              hole.length,
              labels.episodeNumbersSpoken(hole),
            ),
            style: theme.textTheme.titleSmall,
          ),
        if (_previewFailed)
          Text(labels.correctEffectsUnavailable)
        else if (_preview case final preview?)
          StruckLine(
            now: preview.resumeOrdinal == null
                ? labels.correctWillFinish
                : labels.correctResumes(preview.resumeOrdinal!),
            before:
                preview.resumeOrdinal == resumeBefore || resumeBefore == null
                ? null
                : '$resumeBefore',
          )
        else if (!_changed)
          Text(
            resumeBefore == null
                ? labels.correctWillFinish
                : labels.correctResumes(resumeBefore),
          ),
      ],
    ];
    final Widget actions;
    if (_failure != null) {
      actions = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: TiedSpacing.sm,
        children: [
          Semantics(
            header: true,
            liveRegion: true,
            child: Text(
              labels.sessionNotSaved.toUpperCase(),
              semanticsLabel: labels.sessionNotSaved,
              style: theme.textTheme.titleLarge,
            ),
          ),
          TiedFocusRing(
            child: FilledButton(
              key: const ValueKey('correct-retry'),
              focusNode: _retryNode,
              style: bigButtonStyle(Theme.of(context)),
              onPressed: () => _save(setup),
              child: Text(labels.sessionRetry),
            ),
          ),
          TiedFocusRing(
            child: OutlinedButton(
              key: const ValueKey('correct-change'),
              style: bigButtonStyle(Theme.of(context)),
              onPressed: () {
                setState(() {
                  _failure = null;
                  _key = null;
                });
                _focus(_saveNode);
              },
              child: Text(labels.sessionChange),
            ),
          ),
        ],
      );
    } else {
      final ready = _changed && !_locked && _episodes.isNotEmpty && !nobody;
      actions = TiedFocusRing(
        child: FilledButton(
          key: const ValueKey('correct-save'),
          focusNode: _saveNode,
          style: bigButtonStyle(Theme.of(context)),
          // Still pressable while it saves, so that it keeps the focus.
          onPressed: ready
              ? () => _save(setup)
              : _saving
              ? () {}
              : null,
          child: _saving
              ? ButtonStatus(labels.sessionSaving)
              : Text(labels.correctSave, textAlign: TextAlign.center),
        ),
      );
    }
    // The ground runs the whole width, the words keep to the column.
    return ColoredBox(
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.all(TiedSpacing.lg),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: TiedSpacing.sm,
              children: [
                // Not saved: the title says it, the effects wait for the retry.
                if (_failure == null)
                  Semantics(
                    liveRegion: true,
                    container: true,
                    child: DefaultTextStyle.merge(
                      style: Theme.of(context).textTheme.bodyMedium!
                          .copyWith(color: palette.onSurface),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: TiedSpacing.xs,
                        children: lines,
                      ),
                    ),
                  ),
                actions,
                // The same right as correcting (#256); never once stopped.
                if (base.canCorrect && _stop == null && _failure == null)
                  TiedFocusRing(
                    child: TextButton(
                      key: const ValueKey('correct-delete'),
                      focusNode: _deleteNode,
                      onPressed: _saving ? null : () => _delete(history, base),
                      child: Text(labels.deleteAction),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The frame of the page: "Annuler" and the room, the body, the bar below.
class _Page extends StatelessWidget {
  const _Page({
    required this.view,
    required this.onCancel,
    required this.body,
    this.bottom,
    this.cancelling = true,
  });

  final RoomView view;
  final VoidCallback onCancel;
  final List<Widget> body;
  final Widget? bottom;
  final bool cancelling;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final large = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
    // While it saves, Android's back stays on the page, as "Annuler" does.
    return PopScope(
      canPop: cancelling,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: 720 + 2 * TiedSpacing.lg,
              ),
              child: Padding(
                // "Annuler" keeps its 12 px inside: its words start at 16.
                padding: const EdgeInsets.symmetric(horizontal: TiedSpacing.xs)
                    .copyWith(right: TiedSpacing.lg),
                child: Row(
                  children: [
                    TiedFocusRing(
                      child: TextButton(
                        key: const ValueKey('correct-cancel'),
                        // 12 px on the left at any text size, so that its
                        // words line up; little on the right, for the room.
                        style: TextButton.styleFrom(
                          padding: const EdgeInsetsDirectional.only(
                            start: TiedSpacing.md,
                            end: TiedSpacing.xs,
                          ),
                        ),
                        onPressed: cancelling ? onCancel : null,
                        child: Text(labels.sheetCancel),
                      ),
                    ),
                    const SizedBox(width: TiedSpacing.sm),
                    Expanded(
                      child: ExcludeSemantics(
                        child: Text(
                          view.room.name.toUpperCase(),
                          textAlign: TextAlign.end,
                          overflow: TextOverflow.ellipsis,
                          // The title face, at the size of a row's title.
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontSize: TiedTypeScale.rowTitle,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            // At the top, under "Annuler", however short the page.
            // Not a lazy list: every control must exist for Tab to reach it.
            // As wide as the page, so that the strands reach its edges.
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(TiedSpacing.lg),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...body,
                      // Large words: the bar scrolls with the page, or it
                      // would leave no room for it.
                      if (large && bottom != null) ...[
                        const SizedBox(height: TiedSpacing.lg),
                        bottom!,
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (!large) ?bottom,
        ],
      ),
    );
  }
}

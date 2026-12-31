import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink;
import '../../app/width_class.dart';
import '../../components/big_form.dart' show ButtonStatus;
import '../../components/state_views.dart';
import '../../components/tied_knot.dart' show secondRibbon;
import '../../components/whole_words.dart';
import '../../data/data_errors.dart';
import '../../data/history_repository.dart';
import '../../data/playlist_repository.dart';
import '../../data/repository_providers.dart';
import '../../app/app_routes.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/episode_format.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/room_archive.dart';
import '../rooms/room_link.dart' show onTop, shortDay;
import '../rooms/room_loader.dart';
import '../rooms/room_playlist.dart' show NoteBox;
import '../rooms/room_provider.dart';
import '../sessions/confirm_session_button.dart';
import 'deleted_sessions_screen.dart' show deletedSessionsProvider;
import 'history_provider.dart';
import 'history_ribbon.dart';

/// What a room watched together (#48): the title in progress and its sessions,
/// then the other viewings. Each session is a knot on the ribbon of its title.
class RoomHistoryScreen extends StatelessWidget {
  const RoomHistoryScreen({
    super.key,
    required this.roomId,
    required this.onRooms,
    required this.onRoom,
    this.onCorrect,
    this.onCorrections,
  });

  final String roomId;
  final VoidCallback onRooms;
  final VoidCallback onRoom;

  /// Opens the correction of a session (#51); without it, no button.
  final ValueChanged<String>? onCorrect;

  /// Opens every correction of a session (#51).
  final ValueChanged<String>? onCorrections;

  @override
  Widget build(BuildContext context) => RoomLoader(
    roomId: roomId,
    onRooms: onRooms,
    builder: (view) => view.room.archived
        ? ArchivedRoom(
            view: view,
            tab: ArchiveTab.sessions,
            onRooms: onRooms,
            onCorrections: onCorrections,
          )
        : _History(
            view: view,
            onRoom: onRoom,
            onCorrect: onCorrect,
            onCorrections: onCorrections,
          ),
  );
}

/// The same past inside another page (#61): each viewing under its title, with
/// nothing to confirm nor to correct.
class RoomHistoryList extends StatelessWidget {
  const RoomHistoryList({
    super.key,
    required this.view,
    required this.onRoom,
    this.onCorrections,
  });

  final RoomView view;
  final VoidCallback onRoom;
  final ValueChanged<String>? onCorrections;

  @override
  Widget build(BuildContext context) => _History(
    view: view,
    inside: true,
    onRoom: onRoom,
    onCorrections: onCorrections,
  );
}

class _History extends ConsumerStatefulWidget {
  const _History({
    required this.view,
    this.inside = false,
    required this.onRoom,
    this.onCorrect,
    this.onCorrections,
  });

  final RoomView view;

  /// In another page, which has the title and scrolls.
  final bool inside;
  final VoidCallback onRoom;
  final ValueChanged<String>? onCorrect;
  final ValueChanged<String>? onCorrections;

  @override
  ConsumerState<_History> createState() => _HistoryState();
}

/// The column of the page and its parts, which depend on the window.
typedef _Sizes = ({
  double column,
  double band,
  double gap,
  double left,
  double right,
  bool wide,
});

class _HistoryState extends ConsumerState<_History>
    with SingleTickerProviderStateMixin {
  late final _time = AnimationController(
    vsync: this,
    upperBound: HistoryRibbon.end,
    duration: Duration(milliseconds: HistoryRibbon.end.round()),
  );
  final _heading = FocusNode();
  final _changedNote = FocusNode();
  final _session = FocusNode();

  /// The button at the end, for older ones or to try again.
  final _end = FocusNode();

  /// The session that [_session] is on.
  String? _focused;
  bool _reading = false;
  Object? _olderFailure;

  /// The list was read again from the start, since its end had moved.
  bool _changed = false;

  String get _roomId => widget.view.room.id;

  @override
  void dispose() {
    _time.dispose();
    _heading.dispose();
    _changedNote.dispose();
    _session.dispose();
    _end.dispose();
    super.dispose();
  }

  void _tieIn() {
    if (_time.value > 0 || _time.isAnimating) return;
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    still ? _time.value = _time.upperBound : _time.forward();
  }

  void _focus(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !onTop(context)) return;
        // What it was on may have left the page meanwhile.
        if (!(node.context?.mounted ?? false)) return;
        node.requestFocus();
        Scrollable.ensureVisible(node.context!, alignment: 0.3).ignore();
      });

  static bool _closed(Object? error) =>
      error is DataFailure && error.kind == FailureKind.notFound;

  /// A failure that was on screen already: its words have not changed, so
  /// nothing else says it.
  void _sayFailed() => SemanticsService.sendAnnouncement(
    View.of(context),
    AppLocalizations.of(context).historyLoadError,
    Directionality.of(context),
  ).ignore();

  Future<void> _again() async {
    setState(() {
      _changed = false;
      _olderFailure = null;
    });
    ref
      ..invalidate(roomHistoryProvider(_roomId))
      ..invalidate(deletedSessionsProvider(_roomId));
    try {
      await ref.read(roomHistoryProvider(_roomId).future);
    } on Object {
      // The page says it.
    }
  }

  /// From a button, which is gone once it worked.
  Future<void> _retry() async {
    if (ref.read(roomHistoryProvider(_roomId)).isLoading) return;
    await _again();
    if (!mounted) return;
    final now = ref.read(roomHistoryProvider(_roomId));
    if (now.hasError) return _sayFailed();
    // Inside another page, the first session stands for the title.
    final first = widget.inside
        ? now.value?.viewings.values.firstOrNull?.firstOrNull
        : null;
    if (first != null) setState(() => _focused = first.id);
    _focus(first == null ? _heading : _session);
  }

  Future<void> _older() async {
    final history = roomHistoryProvider(_roomId);
    if (_reading || ref.read(history).isLoading) return;
    final before = {
      for (final session in ref.read(history).requireValue.sessions) session.id,
    };
    setState(() {
      _reading = true;
      _changed = false;
    });
    final failedBefore = _olderFailure != null;
    OlderSessions? outcome;
    Object? failure;
    try {
      outcome = await ref.read(history.notifier).older();
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    if (_closed(failure)) {
      ref.invalidate(roomProvider(_roomId));
    }
    final now = ref.read(history).value;
    // In the order of the page: an older session may join a viewing above.
    final first = outcome == OlderSessions.added
        ? now?.viewings.values
              .expand((sessions) => sessions)
              .where((session) => !before.contains(session.id))
              .firstOrNull
        : null;
    setState(() {
      _reading = false;
      _olderFailure = failure;
      _changed = outcome == OlderSessions.restarted;
      _focused = (first ?? now?.sessions.lastOrNull)?.id;
    });
    if (_changed) {
      // Nothing left: the page itself says it.
      _focus(now!.sessions.isEmpty ? _heading : _changedNote);
    } else if (outcome == OlderSessions.added) {
      _focus(_session);
    } else if (failure != null) {
      _focus(_end);
      if (failedBefore) _sayFailed();
    }
  }

  static _Sizes _sizes(BuildContext context, double width) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final wide = WidthClass.of(width, textScale: scale).usesRail;
    final column = math.min(720.0, width - 2 * TiedSpacing.xl);
    final aside = (width - column) / 2;
    return (
      column: column,
      band: ribbonBand(context, width),
      gap: wide ? 28 : 18,
      left: wide ? math.min(60, aside) : aside,
      right: wide ? 0 : aside,
      wide: wide,
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = roomHistoryProvider(_roomId);
    ref.listen(provider, (_, now) {
      // The room may be closed to them: its page says it.
      if (_closed(now.error) && !now.isLoading) {
        ref.invalidate(roomProvider(_roomId));
      }
    });
    final state = ref.watch(provider);
    // Closed to them: nothing stays, even if the room cannot be read again.
    final history = _closed(state.error) || _closed(_olderFailure)
        ? null
        : state.value;
    if (history != null) _tieIn();
    if (widget.inside) {
      return LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ..._body(context, state, history, (
              column: constraints.maxWidth,
              band: ribbonBand(context, constraints.maxWidth),
              gap: 18,
              left: 0,
              right: 0,
              wide: false,
            )),
            _DeletedLink(roomId: _roomId, left: 0),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _again,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final sizes = _sizes(context, constraints.maxWidth);
          // Not a lazy list: every control must exist for Tab to reach it.
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(context, history, sizes),
                Center(
                  child: SizedBox(
                    width: sizes.column,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ..._body(context, state, history, sizes),
                        _DeletedLink(roomId: _roomId, left: sizes.left),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: TiedSpacing.xl),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _body(
    BuildContext context,
    AsyncValue<RoomHistory> state,
    RoomHistory? history,
    _Sizes sizes,
  ) {
    final labels = AppLocalizations.of(context);
    final error =
        state.error ?? (_closed(_olderFailure) ? _olderFailure : null);
    final failed = error != null
        ? _failure(
            error,
            key: 'history-retry',
            // Alone on the page, it takes over from the one at the end.
            focusNode: history == null ? _end : null,
            working: state.isLoading,
            onRetry: _retry,
          )
        : null;
    if (history == null) {
      return [
        const SizedBox(height: TiedSpacing.xl),
        failed ??
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ButtonStatus(labels.loadingLabel),
            ),
      ];
    }
    if (history.sessions.isEmpty && widget.inside) {
      return [
        ?failed,
        TiedFocusRing(
          child: Focus(
            focusNode: _heading,
            skipTraversal: true,
            child: WholeWords(
              labels.historyNone,
              style: Theme.of(context).textTheme.titleMedium!,
            ),
          ),
        ),
      ];
    }
    if (history.sessions.isEmpty) {
      final confirm = history.current?.state == TitleState.toWatch
          ? ConfirmSessionButton(roomId: _roomId)
          : null;
      // Large words need the whole width for the button.
      final under = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
      final none = Padding(
        padding: const EdgeInsets.only(top: TiedSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: TiedSpacing.lg,
          children: [
            WholeWords(
              labels.historyNone,
              style: Theme.of(context).textTheme.titleMedium!,
            ),
            if (!under) ?confirm,
          ],
        ),
      );
      final palette = TiedTheme.of(context).palette;
      return [
        if (failed != null)
          Padding(
            padding: const EdgeInsets.only(top: TiedSpacing.xl),
            child: failed,
          ),
        if (history.current == null)
          none
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CustomPaint(
                size: Size(sizes.band, 96),
                painter: HistoryRibbon(
                  ground: palette.background,
                  ribbon: palette.accent,
                  strand: palette.onSurface,
                  width: sizes.band,
                  ends: true,
                  time: _time,
                ),
              ),
              SizedBox(width: sizes.gap),
              Expanded(child: none),
            ],
          ),
        if (under && confirm != null) ...[
          const SizedBox(height: TiedSpacing.lg),
          confirm,
        ],
      ];
    }
    var at = 0;
    return [
      if (failed != null || _changed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: TiedSpacing.lg),
          child:
              failed ??
              NoteBox(
                child: TiedFocusRing(
                  child: Focus(
                    focusNode: _changedNote,
                    skipTraversal: true,
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        labels.orderListChanged,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                ),
              ),
        ),
      for (final MapEntry(key: cycle, value: sessions)
          in history.viewings.entries) ...[
        if (widget.inside || cycle != history.current?.cycleId)
          _groupHead(context, history, sessions.first, sizes),
        for (final (i, people) in strandsOf(sessions).indexed)
          _sessionRow(
            context,
            history,
            sessions[i],
            people,
            sizes,
            at: at++,
            last: i == sessions.length - 1,
          ),
      ],
      if (_olderFailure case final failure?) ...[
        const SizedBox(height: TiedSpacing.xl),
        _failure(
          failure,
          key: 'history-older',
          focusNode: _end,
          working: _reading,
          onRetry: _older,
        ),
      ] else if (history.more) ...[
        const SizedBox(height: TiedSpacing.xl),
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('history-older'),
            focusNode: _end,
            // Still pressable while it reads, so that it keeps the focus.
            onPressed: _older,
            child: _reading
                ? ButtonStatus(labels.loadingLabel)
                : Text(labels.historyOlder),
          ),
        ),
      ],
    ];
  }

  Widget _failure(
    Object error, {
    required String key,
    required bool working,
    required VoidCallback onRetry,
    FocusNode? focusNode,
  }) {
    final labels = AppLocalizations.of(context);
    final (action, onPressed) = switch (failureAction(error)) {
      FailureAction.retry => (labels.loadErrorRetry, onRetry),
      FailureAction.signIn => (
        labels.errorSignInAgain,
        () => ref.read(authClientProvider).signOut().ignore(),
      ),
      FailureAction.leave => (labels.sessionBackToRoom, widget.onRoom),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: TiedSpacing.md,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            labels.historyLoadError,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        TiedFocusRing(
          child: OutlinedButton(
            key: ValueKey(key),
            focusNode: focusNode,
            onPressed: onPressed,
            child: working ? ButtonStatus(labels.loadingLabel) : Text(action),
          ),
        ),
      ],
    );
  }

  String _name(RoomHistory history, String workId) =>
      history.works[workId]?.titles.shown(
        Localizations.localeOf(context).languageCode,
      ) ??
      AppLocalizations.of(context).titleUnknown;

  Widget _header(BuildContext context, RoomHistory? history, _Sizes sizes) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final room = widget.view.room.name;
    final current = history?.current;
    final film = history?.works[current?.workId]?.film ?? false;
    final resume = film || current?.state != TitleState.toWatch
        ? null
        : current?.resume;
    final viewing = history?.viewings[current?.cycleId]?.first.cycleNumber ?? 1;
    final missed = history?.missed ?? const <int>[];
    final status = switch (current?.state) {
      TitleState.finished => labels.historyFinished,
      TitleState.upToDate => labels.currentUpToDate,
      _ =>
        resume == null
            ? null
            : resume > 1
            ? labels.resumeEpisode(resume)
            : labels.titleEpisode(resume),
    };
    // Nothing in progress: the people, without a title to tie.
    final people = history != null && current == null
        ? List.filled(widget.view.members.length, true)
        : const <bool>[];
    final words = MergeSemantics(
      child: TiedFocusRing(
        color: palette.onAccent,
        child: Focus(
          focusNode: _heading,
          skipTraversal: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: TiedSpacing.sm,
            children: [
              WholeWords.title(
                current == null
                    ? labels.historyTitle
                    : _name(history!, current.workId),
                style:
                    (sizes.wide
                            ? theme.textTheme.displayLarge!
                            : theme.textTheme.displayMedium!)
                        .copyWith(color: palette.onAccent, height: 1),
              ),
              if (viewing > 1)
                WholeWords(
                  labels.historyViewing(viewing),
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: palette.onAccent,
                  ),
                ),
              if (status != null)
                WholeWords(
                  status,
                  style: theme.textTheme.titleMedium!.copyWith(
                    color: palette.onAccent,
                  ),
                ),
              if (missed.isNotEmpty)
                WholeWords(
                  labels.forYouCatchUp(
                    film ? labels.sessionFilm : labels.episodeNumbers(missed),
                  ),
                  said: labels.forYouCatchUp(
                    film
                        ? labels.sessionFilm
                        : labels.episodeNumbersSpoken(missed),
                  ),
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: palette.onAccent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return ColoredBox(
      color: palette.accent,
      child: Column(
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.all(TiedSpacing.sm),
              child: BackLink(
                label: labels.shellBackLink(room),
                semanticsLabel: labels.roomBack(room),
                color: palette.onAccent,
                onTap: widget.onRoom,
              ),
            ),
          ),
          SizedBox(
            width: sizes.column,
            child: CustomPaint(
              painter: HistoryRibbon(
                ground: palette.accent,
                ribbon: current == null ? null : palette.onAccent,
                strand: secondRibbon(context),
                width: sizes.band,
                starts: true,
                people: people,
                bottom: TiedSpacing.lg,
                left: sizes.left,
                right: sizes.right,
                time: _time,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 100),
                child: current == null
                    ? Padding(
                        padding: EdgeInsets.only(
                          bottom:
                              TiedSpacing.xl +
                              TiedSpacing.sm +
                              strandsHeight(people.length),
                        ),
                        child: words,
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: sizes.band,
                            child: resume == null
                                ? null
                                : ExcludeSemantics(
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        TiedSpacing.xs,
                                        26,
                                        TiedSpacing.xs,
                                        TiedSpacing.lg,
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '$resume',
                                          textScaler: TextScaler.noScaling,
                                          style: theme.textTheme.displayLarge
                                              ?.copyWith(
                                                color: palette.accent,
                                                height: 1,
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                          SizedBox(width: sizes.gap),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(
                                bottom: TiedSpacing.xl,
                              ),
                              child: words,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _groupHead(
    BuildContext context,
    RoomHistory history,
    PastSession session,
    _Sizes sizes,
  ) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    if (widget.inside) {
      return Padding(
        padding: const EdgeInsets.only(top: TiedSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WholeWords.title(
              _name(history, session.workId),
              style: theme.textTheme.headlineMedium!,
            ),
            if (session.cycleNumber > 1)
              WholeWords(
                labels.historyViewing(session.cycleNumber),
                style: theme.textTheme.bodyMedium!.copyWith(
                  color: palette.onSurfaceMuted,
                ),
              ),
            // The end of the ribbon, before its first knot.
            Container(
              width: sizes.band,
              height: 10,
              margin: const EdgeInsets.only(top: TiedSpacing.xs, bottom: 6),
              color: palette.accent,
            ),
          ],
        ),
      );
    }
    // Stopped partway: nothing is said.
    final line = [
      if (session.cycleNumber > 1) labels.historyViewing(session.cycleNumber),
      ...switch (history.stateOf(session)) {
        TitleState.finished => [labels.historyFinished],
        TitleState.upToDate => [labels.currentUpToDate],
        TitleState.toWatch || TitleState.unknown => const <String>[],
      },
    ].join(labels.sessionSeparator);
    return Padding(
      padding: const EdgeInsets.only(top: TiedSpacing.xl),
      child: CustomPaint(
        painter: HistoryRibbon(
          ground: palette.background,
          ribbon: palette.accent,
          strand: secondRibbon(context),
          width: sizes.band,
          starts: true,
          time: _time,
        ),
        child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          padding: EdgeInsets.only(
            left: sizes.band + sizes.gap,
            bottom: TiedSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: TiedSpacing.xs,
            children: [
              WholeWords.title(
                _name(history, session.workId),
                style: theme.textTheme.headlineMedium!.copyWith(height: 1),
              ),
              if (line.isNotEmpty)
                WholeWords(
                  line,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: palette.onSurfaceMuted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _day(BuildContext context, DateTime at) {
    final day = at.toLocal();
    final now = DateTime.now();
    return DateUtils.isSameDay(day, now)
        ? AppLocalizations.of(context).historyToday
        : day.year == now.year
        ? shortDay(context, at)
        : MaterialLocalizations.of(context).formatShortDate(day);
  }

  Widget _sessionRow(
    BuildContext context,
    RoomHistory history,
    PastSession session,
    List<bool> people,
    _Sizes sizes, {
    required int at,
    required bool last,
  }) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final film = history.works[session.workId]?.film ?? false;
    final who = session.others.isEmpty && session.attended
        ? labels.historyYouAlone
        : labels.listOf([
            ...session.others,
            if (session.attended) labels.sessionYou,
          ]);
    final day = _day(context, session.confirmedAt);
    final bottom = !last
        ? 10.0
        : widget.inside
        ? 0.0
        : 32.0;
    final spoken = [
      film
          ? labels.sessionFilm
          : labels.sessionEpisodes(
              session.episodes.length,
              labels.episodeNumbersSpoken(session.episodes),
            ),
      who,
      day,
    ].join(labels.listSeparator);
    // The last correction and what it replaced (#51).
    final correctedOn = session.correctedAt ?? session.confirmedAt;
    final corrected = session.correctedBy == null
        ? null
        : labels.historyCorrectedBy(
            session.correctedBy!,
            // Inside a sentence: "aujourd'hui", not "Aujourd'hui".
            DateUtils.isSameDay(correctedOn.toLocal(), DateTime.now())
                ? labels.historyToday.toLowerCase()
                : _day(context, correctedOn),
          );
    final before = corrected == null
        ? null
        : beforeOf(labels, session, film: film, spoken: false);
    final beforeSpoken = corrected == null
        ? null
        : beforeOf(labels, session, film: film, spoken: true);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: palette.onSurfaceMuted,
    );
    final onCorrect = widget.onCorrect;
    final onCorrections = widget.onCorrections;
    final correct = onCorrect != null && session.canCorrect
        ? _LinkButton(
            key: ValueKey('history-correct-${session.id}'),
            label: labels.correctAction,
            // "Corriger la séance, épisodes 6 à 9, 18 déc." (#51).
            spoken: labels.correctActionSpoken(
              [
                film
                    ? labels.sessionFilm.toLowerCase()
                    : labels
                          .sessionEpisodes(
                            session.episodes.length,
                            labels.episodeNumbersSpoken(session.episodes),
                          )
                          .toLowerCase(),
                day,
              ].join(labels.listSeparator),
            ),
            onPressed: () => onCorrect(session.id),
          )
        : null;
    // Large words: the button goes under the words, or they get no room.
    final under = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
    return CustomPaint(
      painter: HistoryRibbon(
        ground: palette.background,
        ribbon: palette.accent,
        strand: secondRibbon(context),
        width: sizes.band,
        people: people,
        bottom: bottom,
        left: sizes.left,
        right: sizes.right,
        at: at,
        time: _time,
      ),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: strandsHeight(people.length) + bottom + 12,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Container(
                width: sizes.band,
                padding: const EdgeInsets.fromLTRB(
                  TiedSpacing.xs,
                  TiedSpacing.lg,
                  TiedSpacing.xs,
                  TiedSpacing.sm,
                ),
                child: Text(
                  (film
                          ? labels.sessionFilm
                          : labels.episodeNumbers(session.episodes))
                      .toUpperCase(),
                  textAlign: TextAlign.center,
                  // The ribbon keeps its width: these are large already.
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.3),
                  style:
                      (sizes.wide
                              ? theme.textTheme.displaySmall
                              : theme.textTheme.headlineMedium)
                          ?.copyWith(color: palette.onAccent, height: 1),
                ),
              ),
            ),
            SizedBox(width: sizes.gap),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: TiedSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MergeSemantics(
                      key: ValueKey('history-session-${session.id}'),
                      child: TiedFocusRing(
                        child: Focus(
                          focusNode: session.id == _focused ? _session : null,
                          canRequestFocus: session.id == _focused,
                          skipTraversal: true,
                          child: Semantics(
                            label: [
                              spoken,
                              ?corrected,
                              ?beforeSpoken,
                            ].join(labels.listSeparator),
                            excludeSemantics: true,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                WholeWords(
                                  who,
                                  style: theme.textTheme.titleMedium!,
                                ),
                                WholeWords(day, style: muted),
                                if (corrected != null) ...[
                                  const SizedBox(height: TiedSpacing.sm),
                                  WholeWords(
                                    corrected,
                                    style: theme.textTheme.bodyMedium!,
                                  ),
                                ],
                                if (before != null)
                                  WholeWords(before, style: muted),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (under && correct != null) correct,
                    if (onCorrections != null && session.corrections >= 2)
                      Padding(
                        padding: const EdgeInsets.only(top: TiedSpacing.xs),
                        child: _LinkButton(
                          key: ValueKey('history-corrections-${session.id}'),
                          label: labels.historySeeCorrections(
                            session.corrections,
                          ),
                          onPressed: () => onCorrections(session.id),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (!under && correct != null)
              Padding(
                padding: const EdgeInsets.only(top: TiedSpacing.sm),
                child: correct,
              ),
          ],
        ),
      ),
    );
  }
}

/// "Avant : 6 à 9 · Noah et toi": only what the last correction changed.
String? beforeOf(
  AppLocalizations labels,
  PastSession session, {
  required bool film,
  required bool spoken,
}) {
  final episodes = session.previousEpisodes;
  final attended = session.previousAttended;
  final others = session.previousOthers;
  final parts = [
    if (episodes != null && !film)
      spoken
          ? labels.episodeNumbersSpoken(episodes)
          : labels.episodeNumbers(episodes),
    if (attended != null || others != null)
      peopleOf(labels, others ?? const [], attended ?? false),
  ];
  return parts.isEmpty
      ? null
      : labels.historyBefore(parts.join(labels.sessionSeparator));
}

/// "Noah et toi", or "Toi" alone.
String peopleOf(AppLocalizations labels, List<String> others, bool you) =>
    others.isEmpty && you
    ? labels.historyYouAlone
    : labels.listOf([...others, if (you) labels.sessionYou]);

/// "2 séances supprimées", to their page (#256), archive included. Nothing
/// while none is known: the past stays readable when the list is not.
class _DeletedLink extends ConsumerWidget {
  const _DeletedLink({required this.roomId, required this.left});

  final String roomId;
  final double left;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(deletedSessionsProvider(roomId)).value?.length ?? 0;
    if (count == 0) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsetsDirectional.only(start: left, top: TiedSpacing.md),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: _LinkButton(
          key: const ValueKey('history-deleted'),
          label: AppLocalizations.of(context).deletedCount(count),
          onPressed: () => context.go(AppPaths.deleted(roomId)),
        ),
      ),
    );
  }
}

/// An underlined action in a line, with a 48 px target.
class _LinkButton extends StatelessWidget {
  const _LinkButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.spoken,
  });

  final String label;
  final String? spoken;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TiedFocusRing(
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(TiedSizes.button, TiedSizes.button),
        // The words line up with the column, not 4 px inside it.
        padding: EdgeInsets.zero,
        alignment: AlignmentDirectional.centerStart,
        foregroundColor: TiedTheme.of(context).palette.onSurface,
      ),
      // No word cut in two, even at 200 % on a small phone.
      child: WholeWords(
        label,
        said: spoken,
        style: Theme.of(context).textTheme.labelLarge!.copyWith(
          decoration: TextDecoration.underline,
          decorationColor: TiedTheme.of(context).palette.onSurface,
        ),
      ),
    ),
  );
}

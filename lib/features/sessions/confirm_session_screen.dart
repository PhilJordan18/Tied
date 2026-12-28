import 'dart:math';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart'
    show BackLink, PageAction, PageHeading, PlaceholderScreen;
import '../../app/system_back.dart';
import '../../components/big_form.dart' show ButtonStatus, bigButtonStyle;
import '../../components/dashed_border.dart';
import '../../components/member_avatars.dart';
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/request_key.dart';
import '../../data/rooms_repository.dart';
import '../../data/sessions_repository.dart';
import '../../data/work_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../rooms/confirm_sheet.dart' show ChoiceSheet, showTiedSheet;
import '../rooms/room_loader.dart';
import '../rooms/room_provider.dart';
import '../solo/solo_provider.dart';
import 'pending_session_store.dart';
import 'pending_sessions.dart';
import 'session_provider.dart';
import 'session_selection.dart';

/// Confirms what the room watched and who was there (#47), in two steps:
/// how far, then who. A film has only the second one.
class ConfirmSessionScreen extends ConsumerStatefulWidget {
  const ConfirmSessionScreen({
    super.key,
    required this.roomId,
    required this.onRooms,
    required this.onRoom,
  });

  final String roomId;
  final VoidCallback onRooms;

  /// Back to the room, after a session or without one.
  final VoidCallback onRoom;

  @override
  ConsumerState<ConfirmSessionScreen> createState() =>
      _ConfirmSessionScreenState();
}

class _ConfirmSessionScreenState extends ConsumerState<ConfirmSessionScreen> {
  /// The last setup read: the screen keeps its state while the room is read
  /// again, and when the title has just become finished meanwhile.
  SessionSetup? _shown;

  /// The title was found finished, by someone else: the room page must not
  /// keep offering it on the way back, however the screen is left.
  var _nothingLeft = false;

  late final ProviderContainer _container = ProviderScope.containerOf(
    context,
    listen: false,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Taken while mounted, for [dispose].
    _container;
  }

  @override
  void dispose() {
    if (_nothingLeft) _readRoomAgainLater(_container, widget.roomId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RoomLoader(
    roomId: widget.roomId,
    onRooms: widget.onRooms,
    builder: (view) {
      final labels = AppLocalizations.of(context);
      final setup = ref.watch(sessionSetupProvider(widget.roomId));
      final current = setup.hasValue && !setup.isLoading ? setup.value : null;
      if (current != null) _shown = current;
      if (setup case AsyncData(value: null)) _nothingLeft = true;
      if (_shown case final shown?) {
        return _Confirmation(
          key: ValueKey(shown.title.workId),
          view: view,
          setup: shown,
          finishedMeanwhile:
              setup.hasValue && !setup.isLoading && setup.value == null,
          rereading: setup.isLoading,
          rereadError: setup.isLoading ? null : setup.error,
          onReadAgain: () => ref
            ..invalidate(titleInProgressProvider(widget.roomId))
            ..invalidate(sessionSetupProvider(widget.roomId)),
          onRoom: widget.onRoom,
        );
      }
      if (setup case AsyncData(value: null)) {
        return PlaceholderScreen(
          back: _backLink(labels, view, widget.onRoom),
          title: labels.sessionNothingToConfirm,
          body: '',
          children: [
            PageAction(
              label: labels.sessionBackToRoom,
              onPressed: widget.onRoom,
            ),
          ],
        );
      }
      return Padding(
        padding: const EdgeInsets.all(TiedSpacing.lg),
        child: AsyncStateView(
          value: setup,
          onRetry: () => ref
            ..invalidate(titleInProgressProvider(widget.roomId))
            ..invalidate(sessionSetupProvider(widget.roomId)),
          onSignIn: () => ref.read(authClientProvider).signOut(),
          leaveLabel: labels.sessionBackToRoom,
          onLeave: widget.onRoom,
          errorTitle: labels.loadErrorTitle,
          loading: const LoadingSkeleton.rows(),
          builder: (_) => const SizedBox.shrink(),
        ),
      );
    },
  );
}

BackLink _backLink(
  AppLocalizations labels,
  RoomView view,
  VoidCallback onRoom,
) => BackLink(
  label: labels.shellBackLink(view.room.name),
  semanticsLabel: labels.roomBack(view.room.name),
  onTap: onRoom,
);

/// Reads the room, its title and its playlist again once the screen is gone.
void _readRoomAgainLater(ProviderContainer container, String roomId) {
  // After the tree is finalised, which no provider may change; not at all
  // when the app itself is closing.
  Future.microtask(() {
    try {
      container
        ..invalidate(titleInProgressProvider(roomId))
        ..invalidate(sessionSetupProvider(roomId))
        // The episodes seen, on the page of a title open elsewhere (#49).
        ..invalidate(soloProvider);
      container.read(readRoomAgainProvider)(roomId);
      container.read(readPlaylistAgainProvider)(roomId);
    } on StateError {
      // The container went with the app: nothing is left to read again.
    }
  });
}

enum _Step { episodes, attendees }

enum _Phase { editing, sending, failed, saved }

/// What the server answered instead of saving.
enum _Notice {
  /// Someone confirmed meanwhile; the screen starts again from the new
  /// resume point, with the same key, since nothing was written.
  alreadyNoted,
  attendeeLeft,

  /// The rest cannot be changed by trying again.
  finishedMeanwhile,
  alreadySaved,
  archived,
  cycleClosed;

  bool get isFinal => index >= finishedMeanwhile.index;
}

class _Confirmation extends ConsumerStatefulWidget {
  const _Confirmation({
    super.key,
    required this.view,
    required this.setup,
    required this.finishedMeanwhile,
    required this.rereading,
    required this.rereadError,
    required this.onReadAgain,
    required this.onRoom,
  });

  final RoomView view;
  final SessionSetup setup;

  /// The room has nothing left to confirm since [setup] was read.
  final bool finishedMeanwhile;

  /// The setup is being read again, or that read failed with [rereadError].
  final bool rereading;
  final Object? rereadError;
  final VoidCallback onReadAgain;
  final VoidCallback onRoom;

  @override
  ConsumerState<_Confirmation> createState() => _ConfirmationState();
}

class _ConfirmationState extends ConsumerState<_Confirmation> {
  /// The key of the last send, so trying again never records a second
  /// session (#46). While an evening waits on the device, its key is decided
  /// by [PendingSessions.keyFor] instead (#50, QA condition 3).
  String? _key;

  late SessionSelection _selection;
  late Set<String> _attendees;
  late _Step _step;
  var _adjusting = false;
  var _phase = _Phase.editing;

  /// One for the main button, whatever it says: the focus stays on it.
  final _main = FocusNode();
  final _previousSeason = FocusNode();
  final _nextSeason = FocusNode();

  /// Around the page, and around the controls of the step.
  final _page = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _controls = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _noticeKey = GlobalKey();
  DataFailure? _failure;
  _Notice? _notice;
  ConfirmedSession? _saved;

  /// The season the grid shows, when the person chose another one than that
  /// of the end of the range.
  int? _season;

  /// Which part of a long season the grid shows: its first ordinal.
  int? _window;

  /// Something was sent: whichever way the page is left, the room is read
  /// again, since the session may be saved even when the answer was lost.
  var _sent = false;

  /// Set by "already noted": the first new setup read after it restarts the
  /// choice, once; later reads keep it.
  var _restartOnRead = false;

  /// A failure that trying again cannot solve: removed, or signed out.
  DataFailure? _lost;

  late final ProviderContainer _container = ProviderScope.containerOf(
    context,
    listen: false,
  );

  /// After "already noted", the new resume point is not known yet.
  bool get _stale =>
      _notice == _Notice.alreadyNoted &&
      (widget.rereading || widget.rereadError != null);

  SessionSetup get _setup => widget.setup;
  bool get _film => _setup.episodes.length == 1;
  bool get _locked => _phase != _Phase.editing;

  @override
  void initState() {
    super.initState();
    _selection = SessionSelection.start(
      _setup.episodes,
      resumeToSend(_setup.title, _setup.episodes),
    );
    _attendees = _defaultAttendees();
    // "Modifier" and "Revoir la séance" start from the waiting evening (#50).
    final waiting = ref.read(pendingSessionsProvider)[widget.view.room.id];
    if (waiting != null && waiting.workId == _setup.title.workId) {
      _selection = _selection.chosen(waiting.episodeIds);
      final here = {for (final m in widget.view.members) m.membershipId};
      final kept = waiting.attendeeMembershipIds.intersection(here);
      if (kept.isNotEmpty) _attendees = kept;
    }
    _step = _film ? _Step.attendees : _Step.episodes;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Taken while mounted, for [dispose].
    _container;
  }

  @override
  void dispose() {
    if (_sent) _readRoomAgainLater(_container, widget.view.room.id);
    _main.dispose();
    _previousSeason.dispose();
    _nextSeason.dispose();
    _page.dispose();
    _controls.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_Confirmation old) {
    super.didUpdateWidget(old);
    // Only after "already noted" does a new read restart the choice: with
    // #40 any read of the list builds a new setup, which must neither undo
    // what someone is choosing nor what a lost answer may have saved.
    if (widget.setup != old.setup && _restartOnRead) {
      _restartOnRead = false;
      // Read again after someone else confirmed: start from where the room
      // is now. The key stays, since nothing was written with it.
      _selection = SessionSelection.start(
        _setup.episodes,
        resumeToSend(_setup.title, _setup.episodes),
      );
      _season = null;
      _window = null;
    }
    final here = {for (final m in widget.view.members) m.membershipId};
    _attendees = _attendees.intersection(here);
    if (widget.finishedMeanwhile && _notice == _Notice.alreadyNoted) {
      _notice = _Notice.finishedMeanwhile;
    }
    if (_page.hasFocus) _focusNext(() => _usable ? null : _next);
  }

  /// The people of the last session who are still here; everyone when there
  /// is none, or when none of them is left (#47, QA condition 4).
  Set<String> _defaultAttendees() {
    final here = {for (final m in widget.view.members) m.membershipId};
    final last = _setup.lastAttendees.intersection(here);
    return last.isEmpty ? here : last;
  }

  // ---------------------------------------------------------------------------
  // Words

  bool get _seasons =>
      {for (final e in _setup.episodes) e.seasonNumber}
          .whereType<int>()
          .length >
      1;

  String _name(AppLocalizations labels, WorkEpisode e) =>
      _seasons && e.seasonNumber != null && e.number != null
      ? labels.sessionOfSeason('${e.number}', e.seasonNumber!)
      : '${e.number ?? e.ordinal}';

  /// Runs of consecutive episodes, each in the words of its season.
  /// [spoken] for a screen reader: "6 to 9", the en dash of "6–9" having no
  /// reliable spoken form.
  String _names(
    AppLocalizations labels,
    List<WorkEpisode> episodes, {
    bool spoken = false,
  }) {
    if (episodes.isEmpty) return '';
    final range = spoken ? labels.episodeRangeSpoken : labels.episodeRange;
    final runs = <String>[];
    var start = 0;
    for (var i = 1; i <= episodes.length; i++) {
      if (i < episodes.length &&
          episodes[i].ordinal == episodes[i - 1].ordinal + 1) {
        continue;
      }
      final (a, b) = (episodes[start], episodes[i - 1]);
      runs.add(switch ((a, b)) {
        _ when a.ordinal == b.ordinal => _name(labels, a),
        _ when !_seasons || a.seasonNumber == b.seasonNumber =>
          _seasons && a.seasonNumber != null
              ? labels.sessionOfSeason(
                  range(a.number!, b.number!),
                  a.seasonNumber!,
                )
              : range(a.number ?? a.ordinal, b.number ?? b.ordinal),
        _ => labels.sessionSpan(_name(labels, a), _name(labels, b)),
      });
      start = i;
    }
    return switch (runs.length) {
      1 => runs.single,
      2 => labels.listTwo(runs.first, runs.last),
      _ => labels.listLast(
        runs.sublist(0, runs.length - 1).join(labels.listSeparator),
        runs.last,
      ),
    };
  }

  WorkEpisode? _byOrdinal(int? ordinal) {
    if (ordinal == null) return null;
    for (final e in _setup.episodes) {
      if (e.ordinal == ordinal) return e;
    }
    return null;
  }

  String _whereNext(AppLocalizations labels) =>
      switch (_byOrdinal(_selection.resumeAfter)) {
        final next? => labels.sessionResumesAt(_name(labels, next)),
        null => labels.sessionWillFinish,
      };

  String _title(AppLocalizations labels) =>
      _setup.work.titles.shown(labels.localeName) ?? labels.titleUnknown;

  List<Member> get _present => [
    for (final m in widget.view.members)
      if (_attendees.contains(m.membershipId)) m,
  ];

  // ---------------------------------------------------------------------------
  // Sending

  Future<void> _confirm() async {
    final labels = AppLocalizations.of(context);
    if (_selection.skipped case final skipped when skipped.isNotEmpty) {
      final sure = await showTiedSheet<bool>(
        context,
        ChoiceSheet(
          title: labels.sessionSkipTitle(
            skipped.length,
            _names(labels, skipped),
          ),
          children: [
            Text(labels.sessionSkipBody),
            TiedFocusRing(
              child: FilledButton(
                onPressed: () =>
                    Navigator.of(context, rootNavigator: true).pop(true),
                child: Text(labels.sessionSkipConfirm),
              ),
            ),
            TiedFocusRing(
              child: OutlinedButton(
                onPressed: () =>
                    Navigator.of(context, rootNavigator: true).pop(false),
                child: Text(labels.sessionSkipChange),
              ),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    await _send();
  }

  Future<void> _send() async {
    // A second tap while the first is under way sends nothing more.
    if (_phase == _Phase.sending) return;
    setState(() {
      _phase = _Phase.sending;
      _failure = null;
      _notice = null;
      _sent = true;
    });
    final sessions = ref.read(sessionsRepositoryProvider);
    final waiting = ref.read(pendingSessionsProvider.notifier);
    final roomId = widget.view.room.id;
    final draft = PendingSession(
      roomId: roomId,
      roomName: widget.view.room.name,
      workId: _setup.title.workId,
      cycleId: _setup.title.cycleId,
      resumeOrdinal: _selection.resume,
      episodeIds: {for (final e in _selection.selected) e.id},
      episodeNumbers: [
        for (final e in _selection.selected) e.number ?? e.ordinal,
      ],
      film: _film,
      // A copy: the screen's set still changes after this (#50, rule 3).
      attendeeMembershipIds: {..._attendees},
      key: '',
      createdAt: DateTime.now().toUtc(),
    );
    try {
      if (ref.read(pendingSessionsProvider).containsKey(roomId)) {
        switch (await waiting.keyFor(draft)) {
          case PendingKeySend(:final key):
            _key = key;
          case PendingKeySaved(:final sessionId):
            // The first send arrived after all: say so, save nothing else.
            throw SessionRefused(
              SessionRefusal.alreadySaved,
              savedSessionId: sessionId,
            );
        }
      }
      final key = _key ??= newRequestKey();
      // Written before it is sent (#50); a device that cannot keep it still
      // sends.
      final before = ref.read(pendingSessionsProvider)[roomId]?.key;
      if (!await waiting.keep(draft.withKey(key)) && before != key) {
        // The server said the old key is absent: no evening to resend.
        await waiting.forget(roomId, key: before);
      }
      final saved = await sessions.confirmSession(
        roomId: widget.view.room.id,
        workId: _setup.title.workId,
        cycleId: _setup.title.cycleId,
        resumeOrdinal: _selection.resume,
        episodeIds: {for (final e in _selection.selected) e.id},
        attendeeMembershipIds: _attendees,
        key: key,
      );
      await waiting.forget(roomId, key: key);
      if (!mounted) return;
      _change(() {
        _phase = _Phase.saved;
        _saved = saved;
      });
      SemanticsService.sendAnnouncement(
        View.of(context),
        AppLocalizations.of(context).sessionSaved,
        Directionality.of(context),
      );
    } on SessionRefused catch (refused) {
      // Answered: only a room that moved on keeps the evening, to review.
      if (refused.refusal != SessionRefusal.progressChanged) {
        await waiting.forget(roomId, key: _key);
      }
      if (mounted) _refused(refused);
    } on DataFailure catch (failure) {
      if (!mounted) return;
      if (failureAction(failure) != FailureAction.retry) {
        // The room page says it is no longer available once read again.
        ref.invalidate(roomProvider(widget.view.room.id));
      }
      _change(() {
        if (failureAction(failure) == FailureAction.retry) {
          _phase = _Phase.failed;
          _failure = failure;
        } else {
          _phase = _Phase.editing;
          _lost = failure;
        }
      });
    }
  }

  void _refused(SessionRefused refused) {
    final roomId = widget.view.room.id;
    final notice = switch (refused.refusal) {
      SessionRefusal.progressChanged => _Notice.alreadyNoted,
      SessionRefusal.attendeeLeft => _Notice.attendeeLeft,
      SessionRefusal.alreadySaved => _Notice.alreadySaved,
      SessionRefusal.archived => _Notice.archived,
      SessionRefusal.cycleClosed => _Notice.cycleClosed,
    };
    switch (notice) {
      case _Notice.alreadyNoted:
        _restartOnRead = true;
        ref
          ..invalidate(titleInProgressProvider(roomId))
          ..invalidate(sessionSetupProvider(roomId));
      case _Notice.attendeeLeft:
        ref.invalidate(roomProvider(roomId));
      default:
      // Read again on the way back (_done), not under the person's eyes.
    }
    setState(() {
      _phase = _Phase.editing;
      _notice = notice;
      _adjusting = false;
      _step = switch (notice) {
        _Notice.alreadyNoted when !_film => _Step.episodes,
        _Notice.attendeeLeft => _Step.attendees,
        _ => _step,
      };
    });
    // The step starts again under the notice: both are at the top.
    if (_page.hasFocus) _focusNext(() => _firstControl ?? _next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_noticeKey.currentContext case final context?) _show(context);
    });
  }

  ({String title, String body}) _noticeText(
    AppLocalizations labels,
    _Notice notice,
  ) => switch (notice) {
    _Notice.alreadyNoted => (
      title: labels.sessionAlreadyNoted,
      // The number only once the new resume point was read.
      body: widget.rereading
          ? labels.loadingLabel
          : widget.rereadError != null
          ? failureText(labels, widget.rereadError!)
          : switch (_byOrdinal(_selection.resume)) {
              final next? when _selection.resume > 0 =>
                labels.sessionAlreadyNotedBody(_name(labels, next)),
              _ => labels.sessionAlreadyNotedFinished,
            },
    ),
    _Notice.finishedMeanwhile => (
      title: labels.sessionAlreadyNoted,
      body: labels.sessionAlreadyNotedFinished,
    ),
    _Notice.attendeeLeft => (
      title: labels.sessionAttendeeLeft,
      body: labels.sessionAttendeeLeftBody,
    ),
    _Notice.alreadySaved => (
      title: labels.sessionAlreadySaved,
      body: labels.sessionAlreadySavedBody,
    ),
    _Notice.archived => (
      title: labels.sessionArchived,
      body: labels.sessionArchivedBody,
    ),
    _Notice.cycleClosed => (
      title: labels.sessionCycleClosed,
      body: labels.sessionCycleClosedBody,
    ),
  };

  /// The room is read again when the page goes ([dispose]).
  void _done() => widget.onRoom();

  // ---------------------------------------------------------------------------
  // Building

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final notice = _notice;
    final VoidCallback? back = switch ((_phase, _step, _adjusting)) {
      (_Phase.sending, _, _) => () {},
      (_, _, true) => () => _change(() => _adjusting = false),
      (_Phase.editing || _Phase.failed, _Step.attendees, _) when !_film =>
        () => _change(() => _step = _Step.episodes),
      _ => null,
    };
    final Widget body;
    if (_lost case final lost?) {
      final signIn = failureAction(lost) == FailureAction.signIn;
      body = _Final(
        title: labels.loadErrorTitle,
        body: failureText(labels, lost),
        actionLabel: signIn ? labels.errorSignInAgain : labels.noAccessAction,
        onAction: signIn
            ? () => ref.read(authClientProvider).signOut()
            : widget.onRoom,
      );
    } else if (notice != null && notice.isFinal) {
      final text = _noticeText(labels, notice);
      body = _Final(
        title: text.title,
        body: text.body,
        actionLabel: labels.sessionBackToRoom,
        onAction: _done,
      );
    } else if (_phase == _Phase.saved) {
      body = _Saved(
        session: _saved!,
        resumeAt: switch (_byOrdinal(_saved!.resumeOrdinal)) {
          final next? => labels.sessionRoomResumes(_name(labels, next)),
          null => labels.sessionRoomFinished,
        },
        onDone: _done,
      );
    } else {
      body = _editing(context, labels, notice);
    }
    return BackCloses(
      onBack: back,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          // From 600 px, a centred column (P6, frame 10).
          constraints: const BoxConstraints(maxWidth: 560),
          child: Focus(focusNode: _page, child: body),
        ),
      ),
    );
  }

  Widget _editing(
    BuildContext context,
    AppLocalizations labels,
    _Notice? notice,
  ) {
    final top = switch ((_step, _adjusting)) {
      (_Step.episodes, false) => _episodesStep(context, labels),
      (_Step.episodes, true) => _adjustStep(context, labels),
      (_Step.attendees, _) => _attendeesStep(context, labels),
    };
    // One scroll for the page: the summary and its button stay at the
    // bottom while there is room, and scroll with the rest at large text.
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(TiedSpacing.lg),
          sliver: SliverList.list(
            children: [
              _header(labels),
              const SizedBox(height: TiedSpacing.sm),
              if (notice != null) ...[
                StateCard(
                  key: _noticeKey,
                  title: _noticeText(labels, notice).title,
                  message: _noticeText(labels, notice).body,
                  actionLabel: _stale && widget.rereadError != null
                      ? labels.loadErrorRetry
                      : null,
                  onAction: _stale && widget.rereadError != null
                      ? widget.onReadAgain
                      : null,
                ),
                const SizedBox(height: TiedSpacing.md),
              ],
              Focus(focusNode: _controls, child: top),
            ],
          ),
        ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                TiedSpacing.lg,
                0,
                TiedSpacing.lg,
                TiedSpacing.lg,
              ),
              child: _bottom(context, labels),
            ),
          ),
        ),
      ],
    );
  }

  Widget _header(AppLocalizations labels) {
    final room = widget.view.room.name;
    final Widget link = switch ((_step, _adjusting, _film)) {
      (_Step.attendees, _, false) || (_, true, _) => BackLink(
        label: labels.shellBackLink(labels.sessionEpisodesStep),
        semanticsLabel: labels.sessionBackToEpisodes,
        onTap: () => setState(() {
          _adjusting = false;
          _step = _Step.episodes;
        }),
      ),
      _ => BackLink(
        label: labels.sheetClose,
        semanticsLabel: labels.roomBack(room),
        onTap: widget.onRoom,
      ),
    };
    return Row(
      children: [
        // Leaving is disabled until the request settles.
        IgnorePointer(
          ignoring: _phase == _Phase.sending,
          child: ExcludeFocus(excluding: _phase == _Phase.sending, child: link),
        ),
        const Spacer(),
        Flexible(
          child: Text(
            room.toUpperCase(),
            semanticsLabel: room,
            textAlign: TextAlign.end,
            maxLines: 2,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
      ],
    );
  }

  // How far -------------------------------------------------------------------

  Widget _episodesStep(BuildContext context, AppLocalizations labels) {
    final theme = Theme.of(context);
    final muted = TiedTheme.of(context).palette.onSurfaceMuted;
    final end = _byOrdinal(_selection.last) ?? _setup.episodes.last;
    final season = _season ?? end.seasonNumber;
    final inSeason = [
      for (final e in _setup.episodes)
        if (e.seasonNumber == season) e,
    ];
    final seasons = [
      for (final e in _setup.episodes) e.seasonNumber,
    ].whereType<int>().toSet().toList()..sort();
    final at = season == null ? -1 : seasons.indexOf(season);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(title: labels.sessionHowFar),
        Text(
          [
            _title(labels),
            if (season != null) labels.sessionSeason(season),
            labels.sessionTapLast,
          ].join(labels.sessionSeparator),
          style: theme.textTheme.bodyMedium?.copyWith(color: muted),
        ),
        const SizedBox(height: TiedSpacing.md),
        Wrap(
          spacing: TiedSpacing.sm,
          runSpacing: TiedSpacing.sm,
          children: [
            for (final mode in SelectionMode.values)
              TiedFocusRing(
                child: ChoiceChip(
                  label: Text(switch (mode) {
                    SelectionMode.upTo => labels.sessionUpTo,
                    SelectionMode.single => labels.sessionSingle,
                  }),
                  selected: _selection.mode == mode,
                  onSelected: _locked
                      ? null
                      : (_) => setState(
                          () => _selection = _selection.withMode(mode),
                        ),
                ),
              ),
          ],
        ),
        if (seasons.length > 1) ...[
          const SizedBox(height: TiedSpacing.sm),
          Row(
            children: [
              TiedFocusRing(
                child: IconButton(
                  focusNode: _previousSeason,
                  tooltip: labels.sessionPreviousSeason,
                  onPressed: at > 0 && !_locked
                      ? () => _showSeason(seasons[at - 1], last: at == 1)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
              ),
              Expanded(
                child: Text(
                  labels.sessionSeason(season!),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              TiedFocusRing(
                child: IconButton(
                  focusNode: _nextSeason,
                  tooltip: labels.sessionNextSeason,
                  onPressed: at < seasons.length - 1 && !_locked
                      ? () => _showSeason(
                          seasons[at + 1],
                          last: at == seasons.length - 2,
                        )
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: TiedSpacing.sm),
        _grid(labels, inSeason),
      ],
    );
  }

  /// Another season is only shown: a tap there moves the end of the range
  /// into it, so a range still runs across seasons (QA condition 1).
  void _showSeason(int season, {required bool last}) {
    final (used, other) = _previousSeason.hasFocus
        ? (_previousSeason, _nextSeason)
        : (_nextSeason, _previousSeason);
    final keyboard = used.hasFocus;
    setState(() {
      _season = season;
      _window = null;
    });
    // The arrow used is off at the last season: the focus stays in the pair.
    if (keyboard && last) _focusNext(() => other);
  }

  /// Gives the focus to a control that the next frame shows or switches on,
  /// and brings it on screen.
  void _focusNext(FocusNode? Function() node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final next = mounted ? node() : null;
        if (next?.context case final context?) {
          next!.requestFocus();
          _show(context);
        }
      });

  void _show(BuildContext context) {
    for (final edge in [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      Scrollable.ensureVisible(context, alignmentPolicy: edge);
    }
  }

  /// [setState] for a change that moves, removes or switches off the control
  /// in use: the keyboard stays on it, or goes to the next one, in sight.
  void _change(VoidCallback change) {
    if (_page.hasFocus) {
      _focusNext(() => _usable ? FocusManager.instance.primaryFocus : _next);
    }
    setState(change);
  }

  /// From the keyboard, on the first person: the button that confirms is at
  /// the same place as "Continue", and would be pressed without the list
  /// being read. The question is above that person: it is said, and shown when
  /// both fit.
  void _toPeople() {
    if (!_main.hasFocus) return _change(() => _step = _Step.attendees);
    setState(() => _step = _Step.attendees);
    SemanticsService.sendAnnouncement(
      View.of(context),
      AppLocalizations.of(context).sessionWho,
      Directionality.of(context),
    );
    _focusNext(() {
      Scrollable.ensureVisible(_controls.context!);
      return _firstControl ?? _next;
    });
  }

  /// Whether the control that had the focus is still there and on.
  bool get _usable =>
      _page.traversalDescendants.contains(FocusManager.instance.primaryFocus);

  FocusNode? get _firstControl => _controls.traversalDescendants.firstOrNull;

  FocusNode? get _next => _page.traversalDescendants.contains(_main)
      ? _main
      : _page.traversalDescendants.firstOrNull;

  /// At most this many cells at once: a long season is reached by tens.
  static const _windowSize = 30;

  Widget _grid(AppLocalizations labels, List<WorkEpisode> season) {
    var shown = season;
    Widget? jump;
    if (season.length > _windowSize) {
      final starts = [
        for (var i = 0; i < season.length; i += 10) season[i].ordinal,
      ];
      // The tens that hold the end of the range, with the ten before it.
      final end = _selection.last;
      final at = starts.lastIndexWhere((s) => s <= end);
      final from = _window ?? starts[at <= 0 ? 0 : at - 1];
      shown = [
        for (final e in season)
          if (e.ordinal >= from && e.ordinal < from + _windowSize) e,
      ];
      jump = SizedBox(
        // A 48 px target that grows with the text.
        height: MediaQuery.textScalerOf(context).scale(TiedSizes.button),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: starts.length,
          separatorBuilder: (_, _) => const SizedBox(width: TiedSpacing.xs),
          itemBuilder: (context, i) {
            final a = season[i * 10];
            final b = season[min(i * 10 + 9, season.length - 1)];
            final na = a.number ?? a.ordinal;
            final nb = b.number ?? b.ordinal;
            return TiedFocusRing(
              // The list cuts what is outside it.
              inside: true,
              child: OutlinedButton(
                onPressed: _locked
                    ? null
                    : () => setState(() => _window = starts[i]),
                child: Text(
                  labels.episodeRange(na, nb),
                  semanticsLabel: labels.sessionJumpTo(na, nb),
                ),
              ),
            );
          },
        ),
      );
    }
    final palette = TiedTheme.of(context).palette;
    final selected = {for (final e in _selection.selected) e.ordinal};
    final me = widget.view.members
        .where((m) => m.id == widget.view.viewer)
        .firstOrNull
        ?.membershipId;
    final mine = me == null
        ? const <String>{}
        : _setup.progress.coveredBy[me] ?? const <String>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?jump,
        if (jump != null) const SizedBox(height: TiedSpacing.sm),
        // Arrow keys move from cell to cell; Space or Enter selects.
        Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowLeft):
                DirectionalFocusIntent(TraversalDirection.left),
            SingleActivator(LogicalKeyboardKey.arrowRight):
                DirectionalFocusIntent(TraversalDirection.right),
            SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
              TraversalDirection.up,
            ),
            SingleActivator(LogicalKeyboardKey.arrowDown):
                DirectionalFocusIntent(TraversalDirection.down),
          },
          child: FocusTraversalGroup(
            policy: ReadingOrderTraversalPolicy(),
            child: Wrap(
              spacing: TiedSpacing.sm,
              runSpacing: TiedSpacing.sm,
              children: [
                for (final e in shown)
                  _Cell(
                    key: ValueKey(e.ordinal),
                    number: e.number ?? e.ordinal,
                    state: selected.contains(e.ordinal)
                        ? _CellState.selected
                        : _setup.progress.roomSeen.contains(e.id)
                        ? (mine.contains(e.id) || me == null
                              ? _CellState.roomSeen
                              : _CellState.notMine)
                        : _CellState.notSeen,
                    palette: palette,
                    onTap: _locked
                        ? null
                        : () => setState(() {
                            _selection = _selection.tap(e.ordinal);
                            _season = e.seasonNumber;
                          }),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // Adjust --------------------------------------------------------------------

  Widget _adjustStep(BuildContext context, AppLocalizations labels) {
    final first = _byOrdinal(_selection.first)!;
    final last = _byOrdinal(_selection.last)!;
    final single = _selection.mode == SelectionMode.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(title: labels.sessionAdjust),
        Text(_title(labels)),
        const SizedBox(height: TiedSpacing.md),
        _Stepper(
          label: single ? labels.sessionSingle : labels.sessionFrom,
          value: _name(labels, first),
          onEarlier: _neighbour(first.ordinal, -1) == null || _locked
              ? null
              : () => setState(
                  () => _selection = _selection.withFirst(
                    _neighbour(first.ordinal, -1)!,
                  ),
                ),
          onLater:
              _neighbour(first.ordinal, 1) == null ||
                  (!single && first.ordinal >= last.ordinal) ||
                  _locked
              ? null
              : () => setState(
                  () => _selection = _selection.withFirst(
                    _neighbour(first.ordinal, 1)!,
                  ),
                ),
        ),
        if (!single) ...[
          const SizedBox(height: TiedSpacing.md),
          _Stepper(
            label: labels.sessionTo,
            value: _name(labels, last),
            onEarlier: last.ordinal <= first.ordinal || _locked
                ? null
                : () => setState(
                    () => _selection = _selection.withLast(
                      _neighbour(last.ordinal, -1)!,
                    ),
                  ),
            onLater: _neighbour(last.ordinal, 1) == null || _locked
                ? null
                : () => setState(
                    () => _selection = _selection.withLast(
                      _neighbour(last.ordinal, 1)!,
                    ),
                  ),
          ),
        ],
        const SizedBox(height: TiedSpacing.md),
        TiedFocusRing(
          child: CheckboxListTile(
            value: single,
            title: Text(labels.sessionSingle),
            subtitle: Text(_whereNext(labels)),
            onChanged: _locked
                ? null
                : (on) => setState(
                    () => _selection = _selection.withMode(
                      on ?? false ? SelectionMode.single : SelectionMode.upTo,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  int? _neighbour(int ordinal, int direction) {
    final i =
        _setup.episodes.indexWhere((e) => e.ordinal == ordinal) + direction;
    return i < 0 || i >= _setup.episodes.length
        ? null
        : _setup.episodes[i].ordinal;
  }

  // Who -----------------------------------------------------------------------

  Widget _attendeesStep(BuildContext context, AppLocalizations labels) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final selected = {for (final e in _selection.selected) e.id};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(title: labels.sessionWho),
        Text(
          _film
              ? [
                  _title(labels),
                  labels.sessionFilm,
                ].join(labels.sessionSeparator)
              : [
                  _title(labels),
                  labels
                      .sessionEpisodes(
                        selected.length,
                        _names(labels, _selection.selected),
                      )
                      .toLowerCase(),
                ].join(labels.sessionSeparator),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: palette.onSurfaceMuted,
          ),
        ),
        const SizedBox(height: TiedSpacing.md),
        for (final member in widget.view.members) ...[
          _AttendeeRow(
            name: member.displayName,
            you: member.id == widget.view.viewer,
            checked: _attendees.contains(member.membershipId),
            consequence: _consequence(labels, member, selected),
            onChanged: _locked
                ? null
                : (on) => setState(
                    () => on
                        ? _attendees.add(member.membershipId)
                        : _attendees.remove(member.membershipId),
                  ),
          ),
          const SizedBox(height: TiedSpacing.sm),
        ],
      ],
    );
  }

  /// What not being there means for [member], written before confirming.
  String _consequence(
    AppLocalizations labels,
    Member member,
    Set<String> selected,
  ) {
    final covered =
        _setup.progress.coveredBy[member.membershipId] ?? const <String>{};
    final missing = [
      for (final e in _selection.selected)
        if (!covered.contains(e.id)) e,
    ];
    return missing.isEmpty
        ? labels.sessionAbsentNothing
        : labels.sessionAbsentCatchUp(missing.length, _names(labels, missing));
  }

  // Summary and button -------------------------------------------------------

  Widget _bottom(BuildContext context, AppLocalizations labels) {
    final theme = Theme.of(context);
    final count = _selection.selected.length;
    final present = _present;
    final heading = _step == _Step.attendees
        ? [
            _film ? labels.sessionFilm : labels.episodeCount(count),
            labels.sessionPeopleCount(present.length),
          ].join(labels.sessionSeparator)
        : labels.sessionEpisodes(count, _names(labels, _selection.selected));
    final spokenHeading = _step == _Step.attendees
        ? heading
        : labels.sessionEpisodes(
            count,
            _names(labels, _selection.selected, spoken: true),
          );
    final detail = _step == _Step.attendees
        ? [
            '${_title(labels)} ${_film ? '' : _names(labels, _selection.selected)}'
                .trim(),
            if (present.isNotEmpty)
              labels.listOfNames([for (final m in present) m.displayName]),
            _whereNext(labels),
          ].join(labels.sessionSeparator)
        : [
            labels.episodeCount(count),
            _whereNext(labels),
          ].join(labels.sessionSeparator);
    final nobody = _step == _Step.attendees && present.isEmpty;
    final Widget button = switch ((_step, _adjusting, _phase)) {
      (_Step.episodes, true, _) => FilledButton(
        focusNode: _main,
        style: bigButtonStyle(theme),
        onPressed: () => _change(() => _adjusting = false),
        child: Text(labels.sessionApplyRange),
      ),
      (_Step.episodes, false, _) => FilledButton(
        focusNode: _main,
        style: bigButtonStyle(theme),
        onPressed: _stale ? null : _toPeople,
        child: Text(labels.sessionContinue),
      ),
      (_, _, _Phase.sending) => FilledButton(
        focusNode: _main,
        style: bigButtonStyle(theme),
        // Still pressable, so that it keeps the focus: it sends nothing more.
        onPressed: _send,
        child: ButtonStatus(labels.sessionSaving),
      ),
      (_, _, _Phase.failed) => FilledButton(
        focusNode: _main,
        style: bigButtonStyle(theme),
        onPressed: _send,
        child: Text(labels.sessionRetry),
      ),
      _ => FilledButton(
        focusNode: _main,
        style: bigButtonStyle(theme),
        onPressed: nobody || _stale ? null : _confirm,
        child: Text(labels.sessionConfirm),
      ),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_phase == _Phase.failed) ...[
          StateCard(
            title: labels.sessionNotSaved,
            message: [
              failureText(labels, _failure!),
              labels.sessionRetryOnce,
            ].join(' '),
          ),
          const SizedBox(height: TiedSpacing.sm),
        ],
        // The summary, the last thing before the button.
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: TiedTheme.of(context).palette.outline),
            borderRadius: BorderRadius.circular(TiedRadii.card),
          ),
          child: Padding(
            padding: const EdgeInsets.all(TiedSpacing.lg),
            child: Row(
              children: [
                Expanded(
                  // Read as one sentence; "Adjust" stays its own button.
                  child: MergeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          heading.toUpperCase(),
                          semanticsLabel: spokenHeading,
                          style: theme.textTheme.headlineSmall,
                        ),
                        Text(detail, style: theme.textTheme.bodyMedium),
                      ],
                    ),
                  ),
                ),
                if (_step == _Step.episodes && !_adjusting)
                  TiedFocusRing(
                    child: OutlinedButton(
                      onPressed: _locked
                          ? null
                          : () {
                              setState(() => _adjusting = true);
                              _focusNext(() => _firstControl);
                            },
                      child: Text(labels.sessionAdjust),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: TiedSpacing.md),
        // The key keeps the ring when the card above comes and goes.
        TiedFocusRing(key: const ValueKey('session-main'), child: button),
        if (nobody)
          Padding(
            padding: const EdgeInsets.only(top: TiedSpacing.xs),
            child: Text(labels.sessionNobody, textAlign: TextAlign.center),
          ),
        if (_phase == _Phase.failed)
          Padding(
            padding: const EdgeInsets.only(top: TiedSpacing.sm),
            child: TiedFocusRing(
              child: OutlinedButton(
                // The key stays: if the first send went through, the server
                // answers with a conflict, never a second session.
                onPressed: () {
                  setState(() {
                    _phase = _Phase.editing;
                    _failure = null;
                  });
                  _focusNext(() => _main);
                },
                child: Text(labels.sessionChange),
              ),
            ),
          ),
      ],
    );
  }
}

extension on AppLocalizations {
  String listOfNames(List<String> names) => switch (names.length) {
    0 => '',
    1 => names.single,
    2 => listTwo(names.first, names.last),
    _ => listLast(
      names.sublist(0, names.length - 1).join(listSeparator),
      names.last,
    ),
  };
}

enum _CellState { selected, roomSeen, notMine, notSeen }

/// One episode of the grid: a 48 px toggle. Its four states differ by fill,
/// outline and mark, never by colour alone (notes §3).
class _Cell extends StatelessWidget {
  const _Cell({
    super.key,
    required this.number,
    required this.state,
    required this.palette,
    required this.onTap,
  });

  final int number;
  final _CellState state;
  final TiedPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final (fill, ink) = switch (state) {
      _CellState.selected => (palette.accent, palette.onAccent),
      _CellState.roomSeen => (palette.avatarFill, palette.onAvatar),
      _ => (palette.background, palette.onSurface),
    };
    // Grows with the text, and shrinks to fit the 48 px square, clear of its
    // outline.
    final text = Padding(
      padding: const EdgeInsets.all(TiedSpacing.xs),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$number',
              style: theme.textTheme.titleMedium?.copyWith(color: ink),
            ),
            // The room saw it; dashes add "not you".
            if (state == _CellState.roomSeen || state == _CellState.notMine)
              Icon(Icons.check, size: 14, color: ink),
          ],
        ),
      ),
    );
    final shape = switch (state) {
      _CellState.notMine => DashedBorder(
        color: palette.onSurfaceMuted,
        radius: TiedRadii.control,
        child: Center(child: text),
      ),
      _CellState.notSeen => DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(
            color: palette.onSurfaceMuted,
            width: TiedSizes.stateOutline,
          ),
          borderRadius: BorderRadius.circular(TiedRadii.control),
        ),
        child: Center(child: text),
      ),
      _ => Center(child: text),
    };
    return Semantics(
      button: true,
      enabled: onTap != null,
      selected: state == _CellState.selected,
      label: labels.sessionCell(number, switch (state) {
        _CellState.selected => labels.sessionCellSelected,
        _CellState.roomSeen => labels.sessionCellRoomSeen,
        _CellState.notMine => labels.sessionCellNotMine,
        _CellState.notSeen => labels.sessionCellNotSeen,
      }),
      excludeSemantics: true,
      onTap: onTap,
      child: TiedFocusRing(
        child: SizedBox.square(
          dimension: TiedSizes.episodeCell,
          child: Material(
            color: fill,
            borderRadius: BorderRadius.circular(TiedRadii.control),
            child: InkWell(
              borderRadius: BorderRadius.circular(TiedRadii.control),
              onTap: onTap,
              child: shape,
            ),
          ),
        ),
      ),
    );
  }
}

/// One end of the range, moved one episode at a time, its value read out at
/// each change.
class _Stepper extends StatefulWidget {
  const _Stepper({
    required this.label,
    required this.value,
    required this.onEarlier,
    required this.onLater,
  });

  final String label;
  final String value;
  final VoidCallback? onEarlier;
  final VoidCallback? onLater;

  @override
  State<_Stepper> createState() => _StepperState();
}

class _StepperState extends State<_Stepper> {
  final _earlier = FocusNode();
  final _later = FocusNode();

  @override
  void didUpdateWidget(_Stepper old) {
    super.didUpdateWidget(old);
    // The button used is now off: the focus stays in the pair.
    final next = _earlier.hasFocus && widget.onEarlier == null
        ? _later
        : _later.hasFocus && widget.onLater == null
        ? _earlier
        : null;
    if (next == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) next.requestFocus();
    });
  }

  @override
  void dispose() {
    _earlier.dispose();
    _later.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final _Stepper(:label, :value, :onEarlier, :onLater) = widget;
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(TiedRadii.card),
      child: Padding(
        padding: const EdgeInsets.all(TiedSpacing.md),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: TiedSpacing.md,
          runSpacing: TiedSpacing.sm,
          children: [
            Text(label, style: theme.textTheme.titleMedium),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TiedFocusRing(
                  child: IconButton.outlined(
                    tooltip: [
                      labels.sessionEarlier,
                      label,
                    ].join(labels.sessionSeparator),
                    focusNode: _earlier,
                    onPressed: onEarlier,
                    icon: const Icon(Icons.remove),
                  ),
                ),
                Flexible(
                  child: Semantics(
                    liveRegion: true,
                    label: label,
                    value: value,
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: TiedSpacing.md,
                      ),
                      child: Text(
                        value,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                  ),
                ),
                TiedFocusRing(
                  child: IconButton.outlined(
                    tooltip: [
                      labels.sessionLater,
                      label,
                    ].join(labels.sessionSeparator),
                    focusNode: _later,
                    onPressed: onLater,
                    icon: const Icon(Icons.add),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A member of the room, checked when they were there. The whole row toggles;
/// unchecked, it says what that means for them.
class _AttendeeRow extends StatelessWidget {
  const _AttendeeRow({
    required this.name,
    required this.you,
    required this.checked,
    required this.consequence,
    required this.onChanged,
  });

  final String name;
  final bool you;
  final bool checked;
  final String consequence;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final palette = TiedTheme.of(context).palette;
    final fill = Theme.of(context).colorScheme.surfaceContainer;
    final tile = CheckboxListTile(
      value: checked,
      controlAffinity: ListTileControlAffinity.leading,
      onChanged: onChanged == null ? null : (on) => onChanged!(on ?? false),
      secondary: ExcludeSemantics(
        child: MemberAvatar(initial: initialOf(name)),
      ),
      title: Text(
        you ? [name, labels.sessionYou].join(labels.sessionSeparator) : name,
      ),
      subtitle: checked ? null : Text(consequence),
    );
    return TiedFocusRing(
      radius: TiedRadii.card,
      // The same widgets both ways, or the line loses the keyboard when its box
      // changes; a ticked line has no dashes, which mean "absent".
      child: DashedBorder(
        color: checked ? null : palette.onSurfaceMuted,
        radius: TiedRadii.card,
        child: Material(
          color: checked ? fill : palette.background,
          borderRadius: BorderRadius.circular(TiedRadii.card),
          clipBehavior: Clip.antiAlias,
          child: tile,
        ),
      ),
    );
  }
}

/// The session is saved: where the room resumes now.
class _Saved extends StatelessWidget {
  const _Saved({
    required this.session,
    required this.resumeAt,
    required this.onDone,
  });

  final ConfirmedSession session;
  final String resumeAt;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(TiedSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeading(title: labels.sessionSaved),
          const SizedBox(height: TiedSpacing.sm),
          Text(resumeAt, style: Theme.of(context).textTheme.titleMedium),
          if (session.attendeeNames.isNotEmpty)
            Text(labels.listOfNames(session.attendeeNames)),
          const SizedBox(height: TiedSpacing.xl),
          TiedFocusRing(
            child: FilledButton(
              style: bigButtonStyle(Theme.of(context)),
              onPressed: onDone,
              child: Text(labels.sessionDone),
            ),
          ),
        ],
      ),
    );
  }
}

/// A refusal that trying again cannot change: what happened, and the way back.
class _Final extends StatelessWidget {
  const _Final({
    required this.title,
    required this.body,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String body;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(TiedSpacing.lg),
    child: StateCard(
      title: title,
      message: body,
      actionLabel: actionLabel,
      onAction: onAction,
    ),
  );
}

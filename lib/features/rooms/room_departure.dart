import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus;
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../data/sessions_repository.dart'
    show SessionRefusal, SessionRefused;
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../sessions/pending_sessions.dart';
import 'leave_sheets.dart';
import 'member_removal.dart';
import 'room_link.dart' show onTop;
import 'room_provider.dart';

/// What the app does once the person has left a room, also for an answer that
/// comes when the page is gone. Not before: until then an evening that waits
/// can still be sent (#50).
final roomLeftProvider = Provider<void Function(Room room)>(
  (ref) => (room) {
    // Signed out meanwhile: nothing of theirs is here any more.
    if (!ref.mounted) return;
    ref.read(pendingSessionsProvider.notifier).forget(room.id).ignore();
    ref.read(departedRoomProvider.notifier).say(room);
    ref.read(readRoomsAgainProvider)();
  },
);

/// Leaving the room (#59), and handing it over first for the person who runs it
/// (#63) or closing it when they are alone (#64), for the page of the members.
/// The server decides; after an answer that was lost, the page asks it before it
/// says anything.
mixin RoomDeparture<T extends ConsumerStatefulWidget> on MemberRemoval<T> {
  VoidCallback get onRooms;
  VoidCallback get onRoom;

  final _leaveFocus = FocusNode(debugLabel: 'leave');
  final _problemFocus = FocusNode(debugLabel: 'leave-problem');

  bool _working = false;

  /// What the button says while it works; null while a question is open.
  String? _status;

  /// The admissions the server refused to hand the room to, for this visit.
  final Set<String> _cannot = {};

  ({bool unknown, String? message, bool signIn, VoidCallback? again})? _problem;

  /// Whether the tab of this page is the one on screen. If not, no question
  /// opens and the focus stays where it is.
  bool _shown = true;

  @override
  bool get otherwiseBusy => _working || super.otherwiseBusy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _leaveFocus.dispose();
    _problemFocus.dispose();
    super.dispose();
  }

  AppLocalizations get _labels => AppLocalizations.of(context);

  Future<void> _work(Future<void> Function() act) async {
    if (otherwiseBusy || linkBusy) return;
    setState(() {
      _working = true;
      _status = _labels.loadingLabel;
      _problem = null;
    });
    try {
      await act();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> leave() => _work(() async {
    try {
      if (!await _settleUnsent()) return;
    } on Object catch (error) {
      if (mounted) _notLeft(error);
      return;
    }
    await _readThenAsk();
  });

  /// Whether nothing holds the person back any more. The server is asked first
  /// whether the evening arrived: "it will be erased" could be false.
  Future<bool> _settleUnsent() async {
    final waiting = ref.read(pendingSessionsProvider.notifier);
    final pending = ref.read(pendingSessionsProvider)[roomId];
    if (pending == null) return true;
    final String? saved;
    try {
      saved = await ref
          .read(sessionsRepositoryProvider)
          .confirmation(roomId: roomId, key: pending.key);
    } on DataFailure catch (failure) {
      // It had arrived, and someone deleted it since (#256): nothing to send.
      // The fixtures say it without the server's cause.
      final deleted =
          isSessionDeleted(failure) ||
          failure is SessionRefused &&
              failure.refusal == SessionRefusal.deleted;
      if (!deleted) rethrow;
      await waiting.forget(roomId, key: pending.key);
      return mounted;
    }
    if (saved != null) await waiting.forget(roomId, key: pending.key);
    if (!mounted) return false;
    if (saved != null) return true;
    // Nothing can be sent to an archive: its question recalls the evening.
    if (ref.read(roomProvider(roomId)).value?.room.archived ?? false) {
      return true;
    }
    if (!_shown) return false;
    setState(() => _status = null);
    final choice = await askAboutUnsent(
      context,
      pending,
      ref.read(roomProvider(roomId)).value?.members ?? const [],
    );
    if (!mounted) return false;
    switch (choice) {
      case UnsentChoice.sent || UnsentChoice.drop:
        setState(() => _status = _labels.loadingLabel);
        return true;
      case UnsentChoice.refused:
        if (_shown) onRoom();
      case null:
        focusOn(_leaveFocus);
    }
    return false;
  }

  /// With the role, the admission and the members of now.
  Future<void> _readThenAsk() async {
    try {
      final view = await ref.refresh(roomProvider(roomId).future);
      // Null: the page says that it is closed.
      if (mounted && _shown && view != null) await _ask(view);
    } on Object catch (error) {
      if (mounted) _notLeft(error);
    }
  }

  Future<void> _ask(RoomView view) async {
    final me = view.members.firstWhere((one) => one.id == view.viewer);
    // Nobody runs an archive: everyone leaves it alike (#61).
    if (view.room.archived) {
      setState(() => _status = null);
      final sure = await askToLeaveArchive(
        context,
        view.room.name,
        ref.read(pendingSessionsProvider)[roomId],
        view.members,
      );
      if (!mounted) return;
      return sure ? _send(view.room, me, null) : focusOn(_leaveFocus);
    }
    if (!view.creator) {
      setState(() => _status = null);
      final sure = await askToLeave(context, view.room.name);
      if (!mounted) return;
      return sure ? _send(view.room, me, null) : focusOn(_leaveFocus);
    }
    final others = [
      for (final one in view.members)
        if (one != me) one,
    ];
    // Alone, they close the room (#64).
    final alone = others.isEmpty;
    if (!alone && others.every((one) => _cannot.contains(one.membershipId))) {
      setState(() => _status = null);
      await sayNobodyTakesOver(context, others);
      if (mounted) focusOnRemove(others.first);
      return;
    }
    var said = await readEnds();
    if (!mounted || !_shown) return;
    Member? heir;
    if (!alone) {
      setState(() => _status = null);
      heir = await askWhoTakesOver(context, others, _cannot);
      if (!mounted) return;
      if (heir == null) return focusOn(_leaveFocus);
    }
    for (Ends? now = said; now != null; now = await moreEnds(said)) {
      if (!mounted || !_shown) return;
      said = now;
      setState(() => _status = null);
      final sure = await askToHandOver(
        context,
        view.room.name,
        heir,
        live: said.live,
        waiting: said.waiting,
      );
      if (!mounted) return;
      if (!sure) return focusOn(_leaveFocus);
      setState(() => _status = _labels.leaving);
    }
    if (mounted) await _send(view.room, me, heir, closes: alone);
  }

  /// [me] and [heir] are those of the question, on every new try too: the
  /// server then gives its first answer again.
  Future<void> _send(
    Room room,
    Member me,
    Member? heir, {
    bool closes = false,
  }) async {
    setState(() => _status = _labels.leaving);
    final rooms = ref.read(roomsRepositoryProvider);
    final readAgain = ref.read(readRoomAgainProvider);
    final left = ref.read(roomLeftProvider);
    bool? there;
    Object? failure;
    try {
      await (closes
          ? rooms.close(roomId, me.membershipId)
          : heir == null
          ? rooms.leave(roomId, me.membershipId)
          : rooms.handOver(roomId, me.membershipId, heir.membershipId));
      there = false;
    } on Object catch (error) {
      failure = error;
      if (unanswered(error)) there = await _stillThere(rooms, me);
    }
    if (there == false) {
      left(room);
      // Nothing moves under someone who went elsewhere meanwhile.
      if (mounted && _shown && onTop(context)) return onRooms();
      return readAgain(roomId);
    }
    if (!mounted) return readAgain(roomId);
    switch (failure) {
      // They run the room since, so someone has to take it over; or someone
      // came in, and the room does not close under them.
      case LeaveRefused(
        refusal: LeaveRefusal.creatorCannotLeave || LeaveRefusal.membersRemain,
      ):
        return _readThenAsk();
      case LeaveRefused(refusal: LeaveRefusal.memberUnavailable)
          when heir != null:
        _cannot.add(heir.membershipId);
        SemanticsService.sendAnnouncement(
          View.of(context),
          '${heir.displayName}, ${_labels.takeOverCannot}',
          Directionality.of(context),
        ).ignore();
        return _readThenAsk();
      case final error? when unanswered(error):
        readAgain(roomId);
        _fail((
          unknown: there == null,
          message: null,
          signIn: false,
          again: () => _work(() => _send(room, me, heir, closes: closes)),
        ));
      case final error:
        _notLeft(error!);
    }
  }

  /// After an answer that was lost. Null: nobody knows. Only the refusal of the
  /// room itself says that they are out of it, never a read that failed.
  Future<bool?> _stillThere(RoomsRepository rooms, Member me) async {
    try {
      final members = await rooms.members(roomId);
      return members.any((one) => one.membershipId == me.membershipId)
          ? true
          : null;
    } on DataFailure catch (failure) {
      return isRoomUnavailable(failure) ? false : null;
    } on Object {
      return null;
    }
  }

  void _notLeft(Object error) {
    final action = failureAction(error);
    // Lost, or not what this page thinks: read again, the page says it.
    if (action == FailureAction.leave) ref.invalidate(roomProvider(roomId));
    final archived =
        error is LeaveRefused && error.refusal == LeaveRefusal.archived;
    _fail((
      unknown: false,
      message: archived ? _labels.sessionArchived : failureText(_labels, error),
      signIn: action == FailureAction.signIn,
      again: action == FailureAction.retry ? leave : null,
    ));
  }

  void _fail(
    ({bool unknown, String? message, bool signIn, VoidCallback? again}) problem,
  ) {
    setState(() => _problem = problem);
    focusOn(_problemFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _problemFocus.context;
      if (mounted && card != null) Scrollable.ensureVisible(card);
    });
  }

  /// The button at the end of the page, under what went wrong.
  Widget buildLeave(RoomView view) {
    final problem = _problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: TiedSpacing.md),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: TiedSpacing.md),
            child: TiedFocusRing(
              radius: TiedRadii.card,
              child: Focus(
                focusNode: _problemFocus,
                skipTraversal: true,
                child: StateCard(
                  title: problem.unknown
                      ? _labels.leaveUnknownTitle
                      : _labels.leaveFailedTitle,
                  message: problem.message,
                  actionLabel: problem.signIn
                      ? _labels.errorSignInAgain
                      : problem.again == null
                      ? null
                      : _labels.loadErrorRetry,
                  onAction: problem.signIn ? signInAgain : problem.again,
                ),
              ),
            ),
          ),
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('room-leave'),
            focusNode: _leaveFocus,
            // In doubt, only the same request is sent again.
            onPressed: otherwiseBusy || linkBusy || (problem?.unknown ?? false)
                ? null
                : leave,
            child: _working && _status != null
                ? ButtonStatus(_status!)
                : Text(_labels.leaveRoom),
          ),
        ),
      ],
    );
  }
}

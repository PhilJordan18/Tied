import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus;
import '../../components/state_views.dart';
import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import 'confirm_sheet.dart';
import 'room_link.dart';
import 'room_provider.dart';

/// What ends with a removal or a handover: a link that works, and how many requests, or null
/// when nobody knows.
typedef Ends = ({bool live, int? waiting});

/// Removing a member (#58), for the page of the members. The server decides;
/// after a failure the members are read again before anything is said.
mixin MemberRemoval<T extends ConsumerStatefulWidget> on RoomLinkActions<T> {
  /// On the row of the creator, which never leaves.
  final membersFocus = FocusNode(debugLabel: 'members');
  final _removeFocus = FocusNode(debugLabel: 'remove');
  final _problemFocus = FocusNode(debugLabel: 'removal-problem');

  /// The last one that was asked for, whose button has the focus.
  String? _target;
  bool _working = false;

  @override
  bool get otherwiseBusy => _working;

  bool get linkBusy => creatingLink || endingLink || checkingLink;

  /// What the button says while it works; null while the question is open.
  String? _status;

  /// Gone, even if the members could not be read since.
  final Set<String> _removed = {};
  ({Member member, bool unknown, String? message, VoidCallback? again})?
  _problem;

  @override
  void dispose() {
    membersFocus.dispose();
    _removeFocus.dispose();
    _problemFocus.dispose();
    super.dispose();
  }

  List<Member> stillIn(RoomView view) => [
    for (final member in view.members)
      if (!_removed.contains(member.membershipId)) member,
  ];

  Future<void> _work(Member member, Future<void> Function() act) async {
    if (otherwiseBusy || linkBusy) return;
    setState(() {
      _working = true;
      _status = AppLocalizations.of(context).loadingLabel;
      _target = member.membershipId;
      _problem = null;
    });
    try {
      await act();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<RoomView?> _readRoom() => ref.refresh(roomProvider(roomId).future);

  Future<Ends> readEnds() async {
    final waiting = countWaiting();
    return (live: works(await readNewest()), waiting: await waiting);
  }

  /// Whether more would end now than what [said] told. A failed read stops
  /// nobody: the removal says what fails.
  Future<Ends?> moreEnds(Ends said) async {
    final Ends now;
    try {
      now = await readEnds();
    } on Object {
      return null;
    }
    final before = said.waiting;
    final waiting = now.waiting;
    return now.live && !said.live ||
            before != null && waiting != null && waiting > before
        ? now
        : null;
  }

  Future<void> _remove(Member member) => _work(member, () async {
    final Member? now;
    final Ends ends;
    try {
      // An old admission would be ended again, and nobody would leave.
      final view = await _readRoom();
      if (!mounted || view == null) return;
      now = view.members.where((one) => one.id == member.id).firstOrNull;
      if (now == null) return _gone(member, view);
      ends = await readEnds();
      if (!mounted) return;
    } on Object catch (error) {
      if (mounted) _notRemoved(member, error, () => _remove(member));
      return;
    }
    setState(() => _target = now!.membershipId);
    await _askThenSend(now, ends);
  });

  Future<void> _askThenSend(Member member, Ends ends) async {
    for (Ends? more = ends; more != null; more = await moreEnds(ends)) {
      if (!mounted) return;
      ends = more;
      setState(() => _status = null);
      final sure = await askToRemove(
        context,
        member.displayName,
        live: ends.live,
        waiting: ends.waiting,
      );
      if (!mounted) return;
      if (!sure) return focusOn(_removeFocus);
      setState(() => _status = AppLocalizations.of(context).memberRemoving);
    }
    if (mounted) await _send(member, ends);
  }

  /// The same admission, with a question only if more would end than [said].
  Future<void> _sendAgain(Member member, Ends said) => _work(member, () async {
    final more = await moreEnds(said);
    if (!mounted) return;
    await (more == null ? _send(member, said) : _askThenSend(member, more));
  });

  Future<void> _send(Member member, Ends said) async {
    setState(() => _status = AppLocalizations.of(context).memberRemoving);
    final readAgain = ref.read(readRoomAgainProvider);
    Object? failure;
    try {
      await ref
          .read(roomsRepositoryProvider)
          .remove(roomId, member.membershipId);
    } on Object catch (error) {
      failure = error;
    }
    readAgain(roomId);
    if (mounted) await _look(member, said, failure);
  }

  /// Reads the members, then says what became of [member]. [failure] is that of
  /// the removal, or null when the server confirmed it.
  Future<void> _look(Member member, Ends said, Object? failure) async {
    try {
      final view = await _readRoom();
      if (!mounted || view == null) return; // The page says it is closed.
      // The page may still say that the link could not be checked.
      final link = newestInvitationProvider(roomId);
      if (ref.read(link).hasError) ref.invalidate(link);
      final there = view.members.any(
        (one) => one.membershipId == member.membershipId,
      );
      if (failure == null || !there) {
        return _gone(member, view);
      }
    } on Object {
      if (!mounted) return;
      if (failure == null) return _gone(member, null);
      if (unanswered(failure)) {
        return _fail((
          member: member,
          unknown: true,
          message: null,
          again: () => _work(member, () => _look(member, said, failure)),
        ));
      }
    }
    _notRemoved(member, failure, () => _sendAgain(member, said));
  }

  /// Whether the server may have done it all the same.
  bool unanswered(Object failure) =>
      switch (failure is DataFailure ? failure.kind : FailureKind.unexpected) {
        FailureKind.offline ||
        FailureKind.timeout ||
        FailureKind.server ||
        FailureKind.unexpected => true,
        _ => false,
      };

  /// [view] is the room read since, or null. The person may have been let in
  /// again meanwhile: their button then says that they are there.
  void _gone(Member member, RoomView? view) {
    final back = view?.members
        .where((one) => one.id == member.id)
        .where((one) => one.membershipId != member.membershipId)
        .firstOrNull;
    setState(() {
      _removed.add(member.membershipId);
      _problem = null;
      _target = back?.membershipId;
    });
    if (back != null) return focusOn(_removeFocus);
    SemanticsService.sendAnnouncement(
      View.of(context),
      AppLocalizations.of(context).removeDone(member.displayName),
      Directionality.of(context),
    ).ignore();
    focusOn(membersFocus);
  }

  void _notRemoved(Member member, Object error, VoidCallback again) {
    final retry = failureAction(error) == FailureAction.retry;
    _fail((
      member: member,
      unknown: false,
      message: retry ? null : failureText(AppLocalizations.of(context), error),
      again: retry ? again : null,
    ));
  }

  void _fail(
    ({Member member, bool unknown, String? message, VoidCallback? again})
    problem,
  ) {
    setState(() => _problem = problem);
    focusOn(_problemFocus);
    // The row may be far below.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _problemFocus.context;
      if (mounted && card != null) Scrollable.ensureVisible(card);
    });
  }

  /// On the button that removes [member].
  void focusOnRemove(Member member) {
    setState(() => _target = member.membershipId);
    focusOn(_removeFocus);
    // The row may be far above.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final button = _removeFocus.context;
      if (mounted && button != null) Scrollable.ensureVisible(button);
    });
  }

  /// To call from `build`. The room is also read when the app comes back: the
  /// person in doubt may be gone by then.
  void watchRemoval() => ref.listen(roomProvider(roomId), (_, next) {
    final member = _problem?.member;
    final view = next.value;
    if (member == null || view == null || _working) return;
    if (next.isLoading || next.hasError) return;
    if (view.members.any((one) => one.membershipId == member.membershipId)) {
      return;
    }
    _gone(member, view);
  });

  /// Whether the card of the problem has a way to try again.
  bool get removalRetries => _problem?.again != null;

  /// What went wrong, while the person is still among the members of [view].
  Widget buildRemovalProblem(RoomView view) {
    final problem = _problem;
    if (problem == null ||
        !view.members.any(
          (one) => one.membershipId == problem.member.membershipId,
        )) {
      return const SizedBox.shrink();
    }
    final labels = AppLocalizations.of(context);
    final name = problem.member.displayName;
    return Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.sm),
      child: TiedFocusRing(
        radius: TiedRadii.card,
        child: Focus(
          focusNode: _problemFocus,
          skipTraversal: true,
          child: StateCard(
            title: problem.unknown
                ? labels.removeUnknownTitle(name)
                : labels.removeFailedTitle(name),
            message: problem.message,
            actionLabel: problem.again == null ? null : labels.loadErrorRetry,
            onAction: problem.again,
          ),
        ),
      ),
    );
  }

  Widget buildRemove(Member member) {
    final labels = AppLocalizations.of(context);
    final target = _target == member.membershipId;
    final unknown = target && (_problem?.unknown ?? false);
    return TiedFocusRing(
      child: OutlinedButton(
        key: ValueKey('member-remove-${member.id}'),
        focusNode: target ? _removeFocus : null,
        onPressed: otherwiseBusy || unknown || linkBusy
            ? null
            : () => _remove(member),
        child: _working && target && _status != null
            ? ButtonStatus(_status!)
            : Text(
                labels.memberRemove,
                semanticsLabel: labels.memberRemoveSpoken(member.displayName),
              ),
      ),
    );
  }
}

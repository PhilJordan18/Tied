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
    if (_working) return;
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

  Future<void> _remove(Member member) => _work(member, () async {
    final Member? now;
    final bool live;
    final int? waiting;
    try {
      // An old admission would be ended again, and nobody would leave.
      final view = await _readRoom();
      if (!mounted || view == null) return;
      now = view.members.where((one) => one.id == member.id).firstOrNull;
      if (now == null) return _gone(member);
      final count = countWaiting();
      live = works(await readNewest());
      waiting = await count;
      if (!mounted) return;
    } on Object catch (error) {
      if (mounted) _notRemoved(member, error, () => _remove(member));
      return;
    }
    final leaving = now;
    setState(() {
      _target = leaving.membershipId;
      _status = null;
    });
    final sure = await askWith(
      waiting,
      (waiting) => askToRemove(
        context,
        leaving.displayName,
        live: live,
        waiting: waiting,
      ),
    );
    if (!mounted) return;
    if (!sure) return focusOn(_removeFocus);
    await _send(leaving);
  });

  Future<void> _send(Member member) async {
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
    if (mounted) await _look(member, failure);
  }

  /// Reads the members, then says what became of [member]. [failure] is that of
  /// the removal, or null when the server confirmed it.
  Future<void> _look(Member member, Object? failure) async {
    try {
      final view = await _readRoom();
      if (!mounted || view == null) return; // The page says it is closed.
      final there = view.members.any(
        (one) => one.membershipId == member.membershipId,
      );
      if (failure == null || !there) {
        return _gone(
          member,
          back: view.members.any(
            (one) =>
                one.id == member.id && one.membershipId != member.membershipId,
          ),
        );
      }
    } on Object {
      if (!mounted) return;
      if (failure == null) return _gone(member);
      if (_unanswered(failure)) {
        return _fail((
          member: member,
          unknown: true,
          message: null,
          again: () => _work(member, () => _look(member, failure)),
        ));
      }
    }
    _notRemoved(member, failure, () => _work(member, () => _send(member)));
  }

  /// Whether the server may have done it all the same.
  static bool _unanswered(Object failure) =>
      switch (failure is DataFailure ? failure.kind : FailureKind.unexpected) {
        FailureKind.offline ||
        FailureKind.timeout ||
        FailureKind.server ||
        FailureKind.unexpected => true,
        _ => false,
      };

  /// [back] is whether the person was let in again meanwhile.
  void _gone(Member member, {bool back = false}) {
    setState(() => _removed.add(member.membershipId));
    if (!back) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        AppLocalizations.of(context).removeDone(member.displayName),
        Directionality.of(context),
      ).ignore();
    }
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
  }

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
        onPressed:
            _working || unknown || creatingLink || endingLink || checkingLink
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

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/big_form.dart' show ButtonStatus;
import '../../components/member_avatars.dart';
import '../../components/state_views.dart';
import '../../data/join_requests_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import 'confirm_sheet.dart';
import 'room_motion.dart';
import 'room_provider.dart';
import 'rooms_list_provider.dart';

/// Who asks to join, on the page of the room, for its creator (#17). Takes no
/// room when there is nothing to answer.
class RoomRequests extends ConsumerStatefulWidget {
  const RoomRequests({
    super.key,
    required this.roomId,
    required this.motion,
    required this.next,
    required this.endLink,
    required this.onSignIn,
  });

  final String roomId;
  final RoomMotion motion;

  /// Takes the focus once nobody waits any more.
  final FocusNode next;

  /// The button that ends the link, or null when no link works.
  final Widget? endLink;
  final VoidCallback onSignIn;

  @override
  ConsumerState<RoomRequests> createState() => _RoomRequestsState();
}

typedef _Answer = ({JoinRequest request, bool accept});

class _RoomRequestsState extends ConsumerState<RoomRequests> {
  final _title = FocusNode(debugLabel: 'requests');

  /// On its way, or null.
  _Answer? _sending;

  /// The last answer that did not go through, and why.
  ({_Answer answer, Object error})? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _refuse(JoinRequest request) async {
    if (_busy) return;
    _busy = true;
    final sure = await askToRefuse(context, request.displayName);
    _busy = false;
    if (sure && mounted) await _send((request: request, accept: false));
  }

  Future<void> _send(_Answer answer) async {
    if (_busy) return;
    _busy = true;
    setState(() {
      _sending = answer;
      _problem = null;
    });
    final (:request, :accept) = answer;
    final name = request.displayName;
    try {
      await ref
          .read(joinRequestsRepositoryProvider)
          .answer(request, accept: accept);
      if (!mounted) return;
      final labels = AppLocalizations.of(context);
      SemanticsService.sendAnnouncement(
        View.of(context),
        accept ? labels.requestAccepted(name) : labels.requestRefused(name),
        Directionality.of(context),
      ).ignore();
      if (accept) await widget.motion.tie(initialOf(name));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _problem = (answer: answer, error: error));
      widget.motion.refused();
    }
    if (!mounted) return;
    // Also after a failure: the server may have taken the answer all the same.
    final requests = joinRequestsProvider(widget.roomId);
    ref.invalidate(requests);
    try {
      await ref.read(requests.future);
    } on Object {
      // Said on the page.
    }
    _busy = false;
    if (!mounted) return;
    if (accept || _problem != null) {
      ref
        ..invalidate(roomProvider(widget.roomId))
        ..invalidate(roomsListProvider);
    }
    setState(() => _sending = null);
    // The button that was pressed is gone, or could not keep the focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final left = ref.read(requests).value ?? const [];
      (left.isEmpty ? widget.next : _title).requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(joinRequestsProvider(widget.roomId));
    final requests = state.value ?? const <JoinRequest>[];
    final problem = _problemCard(labels, requests);
    final error = state.error;
    final cards = [
      ?problem,
      if (problem == null && error != null)
        StateCard(
          title: labels.requestsLoadError,
          message: failureText(labels, error),
          actionLabel: _signIn(error)
              ? labels.errorSignInAgain
              : labels.loadErrorRetry,
          onAction: _signIn(error)
              ? widget.onSignIn
              : () => ref.invalidate(joinRequestsProvider(widget.roomId)),
        ),
      if (requests.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(TiedSpacing.md),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(TiedRadii.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TiedFocusRing(
                child: Focus(
                  focusNode: _title,
                  skipTraversal: true,
                  child: Semantics(
                    header: true,
                    liveRegion: true,
                    child: Text(
                      labels.requestsCount(requests.length),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
              ),
              for (final request in requests) _row(labels, theme, request),
              if (widget.endLink case final endLink?) ...[
                const SizedBox(height: TiedSpacing.sm),
                endLink,
              ],
            ],
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final card in cards)
          Padding(
            padding: const EdgeInsets.only(top: TiedSpacing.md),
            child: card,
          ),
      ],
    );
  }

  static bool _signIn(Object error) =>
      failureAction(error) == FailureAction.signIn;

  Widget? _problemCard(AppLocalizations labels, List<JoinRequest> requests) {
    final problem = _problem;
    if (problem == null) return null;
    final (:answer, :error) = problem;
    if (error is JoinAnswerRefused) {
      return StateCard(
        title: switch (error.refusal) {
          JoinRefusal.closed => labels.requestClosedTitle,
          JoinRefusal.nameChanged => labels.requestNameChangedTitle,
        },
      );
    }
    // No longer there: the answer was taken, or there is nothing to answer.
    if (!requests.any((request) => request.id == answer.request.id)) {
      return null;
    }
    final action = failureAction(error);
    return StateCard(
      title: answer.accept
          ? labels.requestNotAcceptedTitle
          : labels.requestNotRefusedTitle,
      message: failureText(labels, error),
      actionLabel: switch (action) {
        FailureAction.retry => labels.loadErrorRetry,
        FailureAction.signIn => labels.errorSignInAgain,
        FailureAction.leave => null,
      },
      onAction: switch (action) {
        FailureAction.retry => () => _send(answer),
        FailureAction.signIn => widget.onSignIn,
        FailureAction.leave => null,
      },
    );
  }

  Widget _row(AppLocalizations labels, ThemeData theme, JoinRequest request) {
    final name = request.displayName;
    Widget button({
      required bool accept,
      required String label,
      required String spoken,
      required VoidCallback onPressed,
    }) {
      final sending =
          _sending?.request.id == request.id && _sending?.accept == accept;
      return TiedFocusRing(
        child: OutlinedButton(
          key: ValueKey(
            'request-${accept ? 'accept' : 'refuse'}-${request.id}',
          ),
          onPressed: _sending == null ? onPressed : null,
          child: sending
              ? ButtonStatus(labels.requestAnswering)
              : Text(label, semanticsLabel: spoken),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: TiedSpacing.md),
      // The buttons go under a name that needs the whole width.
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: TiedSpacing.sm,
          runSpacing: TiedSpacing.sm,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: MemberAvatar(
                    initial: initialOf(name),
                    // Dashed: not a member yet.
                    kind: AvatarKind.absent,
                    size: 34,
                  ),
                ),
                const SizedBox(width: TiedSpacing.sm),
                Flexible(child: Text(name, style: theme.textTheme.titleMedium)),
              ],
            ),
            Wrap(
              spacing: TiedSpacing.sm,
              runSpacing: TiedSpacing.sm,
              children: [
                button(
                  accept: false,
                  label: labels.requestRefuse,
                  spoken: labels.requestRefuseSpoken(name),
                  onPressed: () => _refuse(request),
                ),
                button(
                  accept: true,
                  label: labels.requestAccept,
                  spoken: labels.requestAcceptSpoken(name),
                  onPressed: () => _send((request: request, accept: true)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

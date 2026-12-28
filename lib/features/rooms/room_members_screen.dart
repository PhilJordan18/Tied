import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../app/system_back.dart';
import '../../components/big_form.dart' show ButtonStatus;
import '../../components/member_avatars.dart';
import '../../components/state_views.dart';
import '../../data/invitations_repository.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart' show SignInLayout;
import 'member_removal.dart';
import 'room_departure.dart';
import 'room_link.dart';
import 'room_loader.dart';
import 'room_provider.dart';

/// The members of a room and, for its creator, its link (#16) and the way to
/// remove someone (#58).
class RoomMembersScreen extends ConsumerStatefulWidget {
  const RoomMembersScreen({
    super.key,
    required this.roomId,
    required this.onRooms,
    required this.onRoom,
  });

  final String roomId;
  final VoidCallback onRooms;
  final VoidCallback onRoom;

  @override
  ConsumerState<RoomMembersScreen> createState() => _RoomMembersScreenState();
}

class _RoomMembersScreenState extends ConsumerState<RoomMembersScreen>
    with RoomLinkActions, MemberRemoval, RoomDeparture {
  @override
  String get roomId => widget.roomId;

  @override
  VoidCallback get onRooms => widget.onRooms;

  @override
  VoidCallback get onRoom => widget.onRoom;

  @override
  Widget build(BuildContext context) {
    watchLink();
    watchRemoval();
    return BackCloses(
      onBack: link == null ? null : closeLink,
      child: RoomLoader(
        roomId: widget.roomId,
        onRooms: widget.onRooms,
        builder: (view) => _build(context, view),
      ),
    );
  }

  Widget _build(BuildContext context, RoomView view) {
    final labels = AppLocalizations.of(context);
    final link = this.link;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(TiedSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackLink(
            label: labels.shellBackLink(
              link == null ? view.room.name : labels.membersTitle,
            ),
            semanticsLabel: link == null
                ? labels.roomBack(view.room.name)
                : labels.membersBack,
            onTap: link == null ? widget.onRoom : closeLink,
          ),
          const SizedBox(height: TiedSpacing.sm),
          if (link != null)
            SizedBox(width: SignInLayout.formWidth, child: buildLink(link))
          else ...[
            PageHeading(title: labels.membersTitle),
            const SizedBox(height: TiedSpacing.lg),
            if (view.creator) ...[
              _linkCard(context, labels),
              const SizedBox(height: TiedSpacing.lg),
            ],
            buildRemovalProblem(view),
            for (final member in stillIn(view))
              Padding(
                padding: const EdgeInsets.only(bottom: TiedSpacing.sm),
                child: _MemberRow(
                  member: member,
                  viewer: member.id == view.viewer,
                  focusNode: member.role == MemberRole.creator
                      ? membersFocus
                      : null,
                  remove: view.creator && member.role != MemberRole.creator
                      ? buildRemove(member)
                      : null,
                ),
              ),
            buildLeave(view),
          ],
        ],
      ),
    );
  }

  Widget _linkCard(BuildContext context, AppLocalizations labels) {
    final state = ref.watch(newestInvitationProvider(widget.roomId));
    if (!state.hasValue && !state.hasError) {
      return AsyncStateView<Invitation?>(
        value: state,
        onRetry: retryLink,
        onSignIn: signInAgain,
        leaveLabel: labels.noAccessAction,
        onLeave: widget.onRooms,
        errorTitle: labels.linkUnknownTitle,
        loading: const LoadingSkeleton.card(),
        builder: (_) => const SizedBox.shrink(),
      );
    }
    final theme = Theme.of(context);
    // After a failed read the last answer says nothing of now.
    final failure = state.error;
    final newest = failure == null ? state.value : null;
    final live = works(newest);
    final title = failure != null
        ? labels.linkUnknownTitle
        : live
        ? labels.linkActive
        : labels.linkNone;
    final detail = live
        ? labels.linkUntil(shortDay(context, newest!.expiresAt))
        : failure != null && linkProblem == null
        ? failureText(labels, failure)
        : null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(TiedSpacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The button goes under the words when they need the whole width.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: TiedSpacing.sm,
              runSpacing: TiedSpacing.md,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _LinkMark(live: live),
                    const SizedBox(width: TiedSpacing.md),
                    Flexible(
                      child: Semantics(
                        container: true,
                        liveRegion: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: theme.textTheme.titleMedium),
                            if (detail != null)
                              Text(detail, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                // One button for both, so that it keeps the focus. Not beside
                // something else to try again: one button of that name.
                if (live ||
                    failure != null &&
                        !(linkProblem?.retry ?? false) &&
                        !removalRetries)
                  TiedFocusRing(
                    child: OutlinedButton(
                      focusNode: endLinkFocus,
                      onPressed:
                          endingLink ||
                              creatingLink ||
                              checkingLink ||
                              otherwiseBusy
                          ? null
                          : switch (failure == null
                                ? null
                                : failureAction(failure)) {
                              null => endLink,
                              FailureAction.retry => retryLink,
                              FailureAction.signIn => signInAgain,
                              FailureAction.leave => widget.onRooms,
                            },
                      child: endingLink
                          ? ButtonStatus(labels.linkEnding)
                          : checkingLink || failure != null && state.isLoading
                          ? ButtonStatus(labels.loadingLabel)
                          : switch (failure == null
                                ? null
                                : failureAction(failure)) {
                              null => Text(
                                labels.linkEnd,
                                semanticsLabel: labels.linkEndLong,
                              ),
                              FailureAction.retry => Text(
                                labels.loadErrorRetry,
                              ),
                              FailureAction.signIn => Text(
                                labels.errorSignInAgain,
                              ),
                              FailureAction.leave => Text(
                                labels.noAccessAction,
                              ),
                            },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: TiedSpacing.md),
          buildLinkProblem(),
          buildCreateLink(
            live || failure != null ? labels.linkCreateNew : labels.linkCreate,
            secondary: live || failure != null,
          ),
        ],
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.member,
    required this.viewer,
    required this.focusNode,
    required this.remove,
  });

  final Member member;
  final bool viewer;
  final FocusNode? focusNode;

  /// The button that removes them, or null.
  final Widget? remove;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final who = MergeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: MemberAvatar(
              initial: initialOf(member.displayName),
              kind: viewer ? AvatarKind.viewer : AvatarKind.member,
              size: 34,
            ),
          ),
          const SizedBox(width: TiedSpacing.md),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  viewer
                      ? labels.memberYou(member.displayName)
                      : member.displayName,
                  style: theme.textTheme.titleMedium,
                ),
                Text(switch (member.role) {
                  MemberRole.creator => labels.memberCreated,
                  MemberRole.member => labels.memberSince(
                    MaterialLocalizations.of(context)
                        .formatMonthYear(member.since.toLocal()),
                  ),
                }, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
    final remove = this.remove;
    final row = Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: TiedSizes.selectorRow),
      padding: const EdgeInsets.symmetric(
        horizontal: TiedSpacing.md,
        vertical: TiedSpacing.sm,
      ),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(TiedRadii.card),
      ),
      child: remove == null
          ? who
          // The button goes under a name that needs the whole width.
          : SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: TiedSpacing.sm,
                runSpacing: TiedSpacing.sm,
                children: [who, remove],
              ),
            ),
    );
    if (remove != null) return row;
    // A stop for the keyboard, which scrolls the list by moving through it.
    return MergeSemantics(
      child: TiedFocusRing(
        radius: TiedRadii.card,
        child: Focus(focusNode: focusNode, child: row),
      ),
    );
  }
}

/// A small knot: the ribbon of the room, crossed by the open place of a link
/// that works.
class _LinkMark extends StatelessWidget {
  const _LinkMark({required this.live});

  final bool live;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    return CustomPaint(
      size: const Size(44, 32),
      painter: _MarkPainter(
        palette.accent,
        live ? palette.onSurfaceMuted : null,
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.ribbon, this.open);

  final Color ribbon;
  final Color? open;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..strokeWidth = 8;
    final middle = size.center(Offset.zero);
    canvas.drawLine(
      Offset(0, middle.dy),
      Offset(size.width, middle.dy),
      paint..color = ribbon,
    );
    final open = this.open;
    if (open == null) return;
    paint.color = open;
    for (var y = 0.0; y < size.height; y += 9) {
      canvas.drawLine(Offset(middle.dx, y), Offset(middle.dx, y + 5), paint);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.ribbon != ribbon || old.open != open;
}

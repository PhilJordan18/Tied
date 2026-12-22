import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../components/member_avatars.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart';
import 'room_link.dart';
import 'room_loader.dart';
import 'room_motion.dart';
import 'room_provider.dart';

/// A room (#16): its name, its members and, for its creator, the way to
/// invite. What the room watches comes with its own cards.
class RoomScreen extends ConsumerStatefulWidget {
  const RoomScreen({
    super.key,
    required this.roomId,
    required this.onRooms,
    required this.onMembers,
  });

  final String roomId;
  final VoidCallback onRooms;
  final VoidCallback onMembers;

  @override
  ConsumerState<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends ConsumerState<RoomScreen>
    with TickerProviderStateMixin, RoomLinkActions {
  // Keeps what is on screen when the window goes from one pane to two.
  final _form = GlobalKey();
  late final _motion = RoomMotion(this);

  @override
  String get roomId => widget.roomId;

  @override
  void linkRefused() => _motion.refused();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // iOS sets only the second one for its "Reduce Motion".
    _motion.still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    watchLink();
    return RoomLoader(
      roomId: widget.roomId,
      onRooms: widget.onRooms,
      builder: (view) => _build(context, view),
    );
  }

  Widget _build(BuildContext context, RoomView view) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = view.creator
        ? ref.watch(newestInvitationProvider(widget.roomId))
        : null;
    // After a failed read the last answer says nothing of now.
    final unknown = state?.hasError ?? false;
    final newest = unknown ? null : state?.value;
    final live = works(newest);
    final link = this.link;
    final alone = view.members.length == 1;
    _motion.show(
      others: view.members.length - 1,
      open: live || (link != null && !linkEnded)
          ? 1
          : creatingLink
          ? 0.6
          : 0,
    );
    final line = live
        ? labels.linkOpenUntil(shortDay(context, newest!.expiresAt))
        : unknown && linkProblem == null
        ? labels.linkUnknownTitle
        : alone
        ? labels.roomAlone
        : null;
    final color = TiedTheme.of(context).palette.onAccent;
    // The bar of the shell already keeps the page clear of the bottom edge.
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: PopScope<Object?>(
        // Back closes the link before it leaves the room.
        canPop: link == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && this.link != null) closeLink();
        },
        child: SignInLayout(
          knot: _motion,
          back: link == null
              ? BackLink(
                  label: labels.shellBackLink(labels.shellRooms),
                  semanticsLabel: labels.shellBackToRooms,
                  color: color,
                  onTap: widget.onRooms,
                )
              : BackLink(
                  label: labels.shellBackLink(view.room.name),
                  semanticsLabel: labels.roomBack(view.room.name),
                  color: color,
                  onTap: closeLink,
                ),
          form: KeyedSubtree(
            key: _form,
            child: link != null
                ? buildLink(link)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: TiedSpacing.lg,
                        runSpacing: TiedSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          PageHeading(title: view.room.name),
                          MergeSemantics(
                            child: Semantics(
                              label: labels.roomSeeMembers,
                              child: TiedFocusRing(
                                child: TextButton(
                                  key: const ValueKey('room-members'),
                                  onPressed: widget.onMembers,
                                  child: Wrap(
                                    spacing: TiedSpacing.sm,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      MemberAvatarStack(
                                        size: 34,
                                        ringColor: theme.colorScheme.surface,
                                        members: [
                                          for (final member in view.members)
                                            (
                                              name: member.displayName,
                                              kind: member.id == view.viewer
                                                  ? AvatarKind.viewer
                                                  : AvatarKind.member,
                                            ),
                                        ],
                                      ),
                                      ExcludeSemantics(
                                        child: Text(labels.membersTitle),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (line != null) ...[
                        const SizedBox(height: TiedSpacing.sm),
                        Text(
                          line,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (view.creator) ...[
                        const SizedBox(height: TiedSpacing.xl),
                        buildLinkProblem(),
                        buildCreateLink(labels.roomInvite),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

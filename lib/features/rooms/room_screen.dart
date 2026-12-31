import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show BackLink, PageHeading;
import '../../app/system_back.dart';
import '../../components/big_form.dart' show ButtonStatus;
import '../../components/member_avatars.dart';
import '../../components/state_views.dart';
import '../../data/playlist_repository.dart';
import '../../data/join_requests_repository.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart';
import 'archive_request.dart';
import 'room_archive.dart';
import 'room_link.dart';
import 'room_loader.dart';
import 'room_motion.dart';
import 'room_playlist.dart';
import 'room_provider.dart';
import 'room_requests.dart';

/// A room (#16): its name, its members and, for its creator, the way to
/// invite; and what the room has still to watch (#38).
class RoomScreen extends ConsumerStatefulWidget {
  const RoomScreen({
    super.key,
    required this.roomId,
    required this.onRooms,
    this.onNotifications,
    required this.onMembers,
    required this.onPropose,
    this.onCorrections,
  });

  final String roomId;
  final VoidCallback onRooms;

  /// Where the page leads back to when it was opened from there (#62).
  final VoidCallback? onNotifications;
  final VoidCallback onMembers;
  final VoidCallback onPropose;

  /// Opens every correction of a session, from an archive (#61).
  final ValueChanged<String>? onCorrections;

  @override
  ConsumerState<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends ConsumerState<RoomScreen>
    with TickerProviderStateMixin, RoomLinkActions {
  // Keeps what is on screen when the window goes from one pane to two.
  final _form = GlobalKey();
  late final _motion = RoomMotion(this);
  final _members = FocusNode(debugLabel: 'room-members');
  bool _justArrived = false;

  @override
  String get roomId => widget.roomId;

  @override
  void linkRefused() => _motion.refused();

  @override
  void initState() {
    super.initState();
    final arrival = ref.read(arrivalProvider);
    _justArrived = arrival.roomId == roomId;
    arrival.roomId = null;
    // The Rooms tab keeps its last reading: this page needs the one of now.
    // Nothing is read twice: it starts once the room is there.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) readRequests();
    });
  }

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
    _members.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    watchLink();
    return BackCloses(
      // An archive has no link to close (#61).
      onBack:
          link == null ||
              (ref.watch(roomProvider(roomId)).value?.room.archived ?? false)
          ? null
          : closeLink,
      child: RoomLoader(
        roomId: widget.roomId,
        onRooms: widget.onRooms,
        back: _back(AppLocalizations.of(context)),
        builder: (view) => view.room.archived
            ? ArchivedRoom(
                view: view,
                onRooms: widget.onRooms,
                onCorrections: widget.onCorrections,
              )
            : _build(context, view),
      ),
    );
  }

  Widget _back(AppLocalizations labels, [Color? color]) {
    final notifications = widget.onNotifications;
    return BackLink(
      label: labels.shellBackLink(
        notifications == null ? labels.shellRooms : labels.notificationsTitle,
      ),
      semanticsLabel: notifications == null
          ? labels.shellBackToRooms
          : labels.shellBackToNotifications,
      color: color,
      onTap: notifications ?? widget.onRooms,
    );
  }

  Future<void> _refresh() async {
    checkLink().ignore();
    readRequests();
    ref
      ..invalidate(archiveRequestProvider(roomId))
      ..invalidate(playlistProvider(roomId))
      ..invalidate(roomProvider(roomId));
    try {
      await ref.read(roomProvider(roomId).future);
    } on Object {
      // The page says it.
    }
  }

  Widget _endLink(AppLocalizations labels) => TiedFocusRing(
    child: TextButton(
      key: const ValueKey('requests-end-link'),
      focusNode: endLinkFocus,
      // It starts where the names do.
      style: TextButton.styleFrom(padding: EdgeInsets.zero),
      onPressed: creatingLink || checkingLink || endingLink ? null : endLink,
      child: endingLink
          ? ButtonStatus(labels.linkEnding)
          : checkingLink
          ? ButtonStatus(labels.loadingLabel)
          : Text(
              labels.linkEndLong,
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(decoration: TextDecoration.underline),
            ),
    ),
  );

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
    final playlist = ref.watch(playlistShownProvider);
    final titles = playlist ? ref.watch(playlistProvider(roomId)).value : null;
    final resume = titles?.current?.resume ?? 1;
    final alone = view.members.length == 1;
    final requests = view.creator
        ? ref.watch(joinRequestsProvider(widget.roomId)).value ?? const []
        : const <JoinRequest>[];
    _motion.show(
      others: view.members.length - 1,
      open: live || (link != null && !linkEnded)
          ? 1
          : creatingLink
          ? 0.6
          : 0,
      asker: link != null || requests.isEmpty
          ? null
          : initialOf(requests.first.displayName),
      watching: playlist ? titles?.current != null : null,
      episode: resume > 1 ? '$resume' : '',
    );
    final line = live && requests.isNotEmpty
        ? null // The way to end the link is with the requests.
        : live
        ? labels.linkOpenUntil(shortDay(context, newest!.expiresAt))
        : unknown && linkProblem == null
        ? labels.linkUnknownTitle
        : alone && requests.isEmpty
        ? labels.roomAlone
        : null;
    final color = TiedTheme.of(context).palette.onAccent;
    // The bar of the shell already keeps the page clear of the bottom edge.
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            // Without a parent, nothing brings the page back after a pull.
            physics: AlwaysScrollableScrollPhysics(
              parent: ScrollConfiguration.of(context).getScrollPhysics(context),
            ),
          ),
          child: SignInLayout(
            knot: _motion,
            back: link == null
                ? _back(labels, color)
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
                        PageHeading(title: view.room.name),
                        const SizedBox(height: TiedSpacing.xs),
                        MergeSemantics(
                          child: Semantics(
                            label: labels.roomSeeMembers,
                            child: TiedFocusRing(
                              child: TextButton(
                                // The avatars start where the title does.
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.only(
                                    right: TiedSpacing.md,
                                  ),
                                ),
                                key: const ValueKey('room-members'),
                                focusNode: _members,
                                onPressed: widget.onMembers,
                                child: Wrap(
                                  spacing: TiedSpacing.sm,
                                  crossAxisAlignment: WrapCrossAlignment.center,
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
                        if (_justArrived) ...[
                          const SizedBox(height: TiedSpacing.lg),
                          StateCard(
                            title: labels.roomWelcomeTitle(
                              view.members
                                  .firstWhere((one) => one.id == view.viewer)
                                  .displayName,
                            ),
                            message: labels.roomWelcomeBody,
                          ),
                        ],
                        ArchiveRequestCard(view: view, next: _members),
                        if (view.creator)
                          RoomRequests(
                            roomId: widget.roomId,
                            motion: _motion,
                            next: createLinkFocus,
                            endLink: live ? _endLink(labels) : null,
                            onSignIn: signInAgain,
                          ),
                        if (playlist)
                          RoomPlaylist(
                            roomId: widget.roomId,
                            // Alone, the creator first invites someone.
                            proposeFirst: !(view.creator && alone),
                            onPropose: widget.onPropose,
                            onSignIn: signInAgain,
                          ),
                        if (line != null) ...[
                          // It introduces the invitation, not the playlist.
                          SizedBox(
                            height: playlist ? TiedSpacing.xl : TiedSpacing.sm,
                          ),
                          Text(
                            line,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (view.creator) ...[
                          SizedBox(
                            height: playlist && line != null
                                ? TiedSpacing.md
                                : TiedSpacing.xl,
                          ),
                          buildLinkProblem(),
                          buildCreateLink(
                            labels.roomInvite,
                            secondary:
                                playlist &&
                                (!alone ||
                                    titles?.next != null ||
                                    // Confirming a session comes first (#47).
                                    titles?.current?.state ==
                                        TitleState.toWatch),
                          ),
                        ],
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

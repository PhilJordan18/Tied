import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/dashed_border.dart';
import '../../components/episode_range_label.dart';
import '../../components/member_avatars.dart';
import '../../components/state_views.dart';
import '../../components/title_row.dart';
import '../../components/waiting_card.dart';
import '../../data/join_requests_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/failure_text.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../sessions/pending_sessions.dart';
import 'paste_link.dart';
import 'room_link.dart' show onTop;
import 'room_provider.dart';
import 'rooms_list_provider.dart';

/// The Rooms tab: the person's rooms, and the way to create one (#16).
class RoomsListScreen extends ConsumerStatefulWidget {
  const RoomsListScreen({
    super.key,
    required this.onHome,
    required this.onRoom,
    required this.onCreate,
    required this.onRequest,
    required this.onInvitation,
  });

  /// Null when there is no Home to go to (#175).
  final VoidCallback? onHome;
  final ValueChanged<String> onRoom;
  final VoidCallback onCreate;

  /// Opens a request that waits (#17).
  final ValueChanged<String> onRequest;

  /// Opens the invitation of the link that was pasted, by its token.
  final ValueChanged<String> onInvitation;

  @override
  ConsumerState<RoomsListScreen> createState() => _RoomsListScreenState();
}

class _RoomsListScreenState extends ConsumerState<RoomsListScreen> {
  late final AppLifecycleListener _lifecycle;
  final _list = GlobalKey();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref
        ..invalidate(joinRequestsProvider)
        ..invalidate(myJoinRequestsProvider),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref
      ..invalidate(joinRequestsProvider)
      ..invalidate(myJoinRequestsProvider)
      ..invalidate(roomsListProvider);
    try {
      await ref.read(roomsListProvider.future);
    } on Object {
      // The page says it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final mine = ref.watch(myJoinRequestsProvider);
    final waiting = mine.value ?? const <MyJoinRequest>[];
    // One that no longer waits may have become a room.
    ref.listen(myJoinRequestsProvider, (before, now) {
      if (now.isLoading || now.hasError) return;
      final still = {for (final request in now.requireValue) request.id};
      if ((before?.value ?? const []).any((one) => !still.contains(one.id))) {
        ref.invalidate(roomsListProvider);
      }
    });
    final departed = ref.watch(departedRoomProvider);
    // At the top, or it would neither be built nor be said.
    ref.listen(departedRoomProvider, (_, room) {
      final list = _list.currentContext;
      if (room != null && list != null) Scrollable.of(list).position.jumpTo(0);
    });
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(TiedSpacing.lg),
        children: [
          PageHeading(title: labels.shellRooms),
          const SizedBox(height: TiedSpacing.lg),
          if (departed != null)
            _DepartedCard(departed, key: ObjectKey(departed)),
          AsyncStateView(
            key: _list,
            value: ref.watch(roomsListProvider),
            onRetry: ref.read(readRoomsAgainProvider),
            onSignIn: () => ref.read(authClientProvider).signOut(),
            leaveLabel: widget.onHome == null
                ? labels.loadErrorRetry
                : labels.shellNotFoundAction,
            onLeave: widget.onHome ?? ref.read(readRoomsAgainProvider),
            errorTitle: labels.roomsLoadError,
            builder: (rooms) => Column(
              children: [
                // Reading again takes it away, so the press has an effect.
                if (mine.hasError && !mine.isLoading)
                  Padding(
                    padding: const EdgeInsets.only(bottom: TiedSpacing.md),
                    child: StateCard(
                      title: labels.waitLoadError,
                      message: failureText(labels, mine.error!),
                      actionLabel: labels.loadErrorRetry,
                      onAction: () => ref.invalidate(myJoinRequestsProvider),
                    ),
                  ),
                // A room left behind with an evening waiting: said here, or
                // nobody would learn it (#50, QA condition 4).
                for (final gone in ref.watch(pendingSessionsProvider).values)
                  if (!rooms.any((room) => room.id == gone.roomId))
                    Padding(
                      padding: const EdgeInsets.only(bottom: TiedSpacing.md),
                      child: _GoneRoomCard(
                        name: gone.roomName,
                        onTap: () => widget.onRoom(gone.roomId),
                      ),
                    ),
                for (final request in waiting)
                  Padding(
                    padding: const EdgeInsets.only(bottom: TiedSpacing.md),
                    child: WaitingCard(
                      request: request,
                      onTap: () => widget.onRequest(request.id),
                    ),
                  ),
                for (final room in rooms)
                  // The last reading may still have it.
                  if (room.id != departed?.id)
                    Padding(
                      padding: const EdgeInsets.only(bottom: TiedSpacing.md),
                      child: _RoomCard(
                        room: room,
                        onTap: () => widget.onRoom(room.id),
                      ),
                    ),
                if (rooms.isEmpty && waiting.isEmpty && mine.hasValue)
                  StateCard.empty(
                    title: labels.roomsEmptyTitle,
                    message: labels.roomsEmptyBody,
                    actionLabel: labels.roomCreate,
                    onAction: widget.onCreate,
                  )
                else
                  SizedBox(
                    width: double.infinity,
                    child: TiedFocusRing(
                      child: OutlinedButton(
                        key: const ValueKey('rooms-create'),
                        onPressed: widget.onCreate,
                        child: Text(labels.roomCreate),
                      ),
                    ),
                  ),
                const SizedBox(height: TiedSpacing.md),
                PasteLinkButton(onInvitation: widget.onInvitation),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RoomCard extends ConsumerWidget {
  const _RoomCard({required this.room, required this.onTap});

  final RoomSummary room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // Not known: nothing here, and the page of the room says why.
    final requests = room.creator
        ? ref.watch(joinRequestsProvider(room.id)).value?.length ?? 0
        : 0;
    final surface = theme.colorScheme.surfaceContainer;
    final resume = room.resumeEpisode;
    // One stop per room, for a screen reader and for the keyboard.
    return TiedFocusRing(
      radius: TiedRadii.card,
      child: MergeSemantics(
        key: ValueKey('room-card-${room.id}'),
        child: Material(
          color: surface,
          borderRadius: BorderRadius.circular(TiedRadii.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(TiedSpacing.lg),
              child: Semantics(
                button: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: TiedSpacing.sm,
                        runSpacing: TiedSpacing.xs,
                        children: [
                          Text(room.name, style: theme.textTheme.titleLarge),
                          if (ref.watch(
                            pendingSessionsProvider.select(
                              (all) => all.containsKey(room.id),
                            ),
                          ))
                            PendingTag(label: labels.pendingTag),
                          if (requests > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: TiedSpacing.md,
                                vertical: TiedSpacing.xs,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary,
                                borderRadius: BorderRadius.circular(
                                  TiedRadii.card,
                                ),
                              ),
                              child: Text(
                                labels.requestsCount(requests),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: theme.colorScheme.onPrimary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: TiedSpacing.xs),
                    MemberAvatarStack(
                      members: room.members,
                      ringColor: surface,
                    ),
                    if (room.titlesKnown)
                      const SizedBox(height: TiedSpacing.md),
                    if ((room.titles?.shown(
                              Localizations.localeOf(context).languageCode,
                            ) ??
                            room.currentTitle)
                        case final title?)
                      TitleRow(
                        title: title,
                        posterFile: room.titles?.posterPath,
                        detail: resume == null
                            ? null
                            : Text(labels.resumeEpisode(resume)),
                      )
                    else if (room.titlesKnown)
                      Text(
                        labels.roomNothingPlaying,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (room.catchUp.isNotEmpty) ...[
                      const SizedBox(height: TiedSpacing.md),
                      EpisodeRangeLabel(
                        episodes: room.catchUp,
                        wrap: labels.forYouCatchUp,
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Tu as quitté Les Corbeaux", until the person looks at something else.
class _DepartedCard extends ConsumerStatefulWidget {
  const _DepartedCard(this.room, {super.key});

  final Room room;

  @override
  ConsumerState<_DepartedCard> createState() => _DepartedCardState();
}

class _DepartedCardState extends ConsumerState<_DepartedCard> {
  final _focus = FocusNode(debugLabel: 'departed');
  late final _departed = ref.read(departedRoomProvider.notifier);
  bool _seen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page stays alive under the others and behind the other tabs.
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown && !_seen) {
      _seen = true;
      // The frame after: the shell takes the focus back when a page closes.
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) {
        binding
          ..addPostFrameCallback((_) {
            // Not from under a sheet, or when the person is elsewhere.
            if (mounted && onTop(context)) _focus.requestFocus();
          })
          ..scheduleFrame();
      });
    } else if (!shown && _seen) {
      // A provider cannot change while the tree is built.
      Future.microtask(() {
        if (mounted) _departed.said();
      }).ignore();
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: TiedSpacing.md),
      child: TiedFocusRing(
        radius: TiedRadii.card,
        child: Focus(
          focusNode: _focus,
          skipTraversal: true,
          child: StateCard(
            title: labels.leftTitle(widget.room.name),
            message: labels.roomClosedBody,
          ),
        ),
      ),
    );
  }
}

/// A dashed tag: something on this device that the server does not have
/// (#50). The words say it, not only the dashes.
class PendingTag extends StatelessWidget {
  const PendingTag({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DashedBorder(
      color: theme.colorScheme.outline,
      radius: TiedRadii.card,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: TiedSpacing.md,
          vertical: TiedSpacing.xs,
        ),
        child: Text(label, style: theme.textTheme.titleSmall),
      ),
    );
  }
}

/// The room no longer in the list, with "Envoi non confirmé". It opens the
/// page that says the room is no longer open (#50).
class _GoneRoomCard extends StatelessWidget {
  const _GoneRoomCard({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return TiedFocusRing(
      radius: TiedRadii.card,
      child: MergeSemantics(
        child: Material(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(TiedRadii.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(TiedSpacing.lg),
              child: Semantics(
                button: true,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: TiedSpacing.sm,
                  runSpacing: TiedSpacing.xs,
                  children: [
                    Text(name, style: theme.textTheme.titleLarge),
                    PendingTag(label: labels.pendingUnconfirmed),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

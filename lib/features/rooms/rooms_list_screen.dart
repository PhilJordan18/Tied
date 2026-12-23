import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/screens/placeholder_screen.dart' show PageHeading;
import '../../components/episode_range_label.dart';
import '../../components/member_avatars.dart';
import '../../components/state_views.dart';
import '../../components/title_row.dart';
import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import 'room_provider.dart';
import 'rooms_list_provider.dart';

/// The Rooms tab: the person's rooms, and the way to create one (#16).
class RoomsListScreen extends ConsumerStatefulWidget {
  const RoomsListScreen({
    super.key,
    required this.onHome,
    required this.onRoom,
    required this.onCreate,
  });

  final VoidCallback onHome;
  final ValueChanged<String> onRoom;
  final VoidCallback onCreate;

  @override
  ConsumerState<RoomsListScreen> createState() => _RoomsListScreenState();
}

class _RoomsListScreenState extends ConsumerState<RoomsListScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(joinRequestsProvider),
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
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(TiedSpacing.lg),
        children: [
          PageHeading(title: labels.shellRooms),
          const SizedBox(height: TiedSpacing.lg),
          AsyncStateView(
            value: ref.watch(roomsListProvider),
            onRetry: () => ref.invalidate(roomsListProvider),
            onSignIn: () => ref.read(authClientProvider).signOut(),
            leaveLabel: labels.shellNotFoundAction,
            onLeave: widget.onHome,
            errorTitle: labels.roomsLoadError,
            isEmpty: (rooms) => rooms.isEmpty,
            empty: StateCard.empty(
              title: labels.roomsEmptyTitle,
              message: labels.roomsEmptyBody,
              actionLabel: labels.roomCreate,
              onAction: widget.onCreate,
            ),
            builder: (rooms) => Column(
              children: [
                for (final room in rooms)
                  Padding(
                    padding: const EdgeInsets.only(bottom: TiedSpacing.md),
                    child: _RoomCard(
                      room: room,
                      onTap: () => widget.onRoom(room.id),
                    ),
                  ),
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
                    if (room.currentTitle case final title?)
                      TitleRow(
                        title: title,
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

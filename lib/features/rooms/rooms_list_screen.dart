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
import 'rooms_list_provider.dart';

/// The Rooms tab: the person's rooms, read-only. Creating, joining and
/// opening a room come with the room cards.
class RoomsListScreen extends ConsumerWidget {
  const RoomsListScreen({super.key, required this.onHome});

  final VoidCallback onHome;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    return ListView(
      padding: const EdgeInsets.all(TiedSpacing.lg),
      children: [
        PageHeading(title: labels.shellRooms),
        const SizedBox(height: TiedSpacing.lg),
        AsyncStateView(
          value: ref.watch(roomsListProvider),
          onRetry: () => ref.invalidate(roomsListProvider),
          onSignIn: () => ref.read(authClientProvider).signOut(),
          leaveLabel: labels.shellNotFoundAction,
          onLeave: onHome,
          errorTitle: labels.roomsLoadError,
          isEmpty: (rooms) => rooms.isEmpty,
          empty: StateCard.empty(
            title: labels.roomsEmptyTitle,
            message: labels.roomsEmptyBody,
          ),
          builder: (rooms) => Column(
            children: [
              for (final room in rooms)
                Padding(
                  padding: const EdgeInsets.only(bottom: TiedSpacing.md),
                  child: _RoomCard(room: room),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({required this.room});

  final RoomSummary room;

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final surface = theme.colorScheme.surfaceContainer;
    final resume = room.resumeEpisode;
    // One stop per room for a screen reader, and for the keyboard, which
    // scrolls the list by moving through the rooms.
    return TiedFocusRing(
      radius: TiedRadii.card,
      child: Focus(
        child: MergeSemantics(
          child: Container(
            key: ValueKey('room-card-${room.id}'),
            width: double.infinity,
            padding: const EdgeInsets.all(TiedSpacing.lg),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(TiedRadii.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(room.name, style: theme.textTheme.titleLarge),
                const SizedBox(height: TiedSpacing.xs),
                MemberAvatarStack(members: room.members, ringColor: surface),
                const SizedBox(height: TiedSpacing.md),
                if (room.currentTitle case final title?)
                  TitleRow(
                    title: title,
                    detail: resume == null
                        ? null
                        : Text(labels.resumeEpisode(resume)),
                  )
                else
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
    );
  }
}

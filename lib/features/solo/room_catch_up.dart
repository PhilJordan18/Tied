import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_routes.dart';
import '../../components/episode_range_label.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import 'catch_up_provider.dart';

/// On the room's page, what the person missed of the title in progress, and
/// the way to catch it up (#24). Nothing while there is no gap, or while the
/// list cannot be read: the page stands without it.
class RoomCatchUp extends ConsumerWidget {
  const RoomCatchUp({super.key, required this.roomId, required this.workId});

  final String roomId;
  final String workId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gap = gapOf(ref.watch(catchUpsProvider).value, roomId, workId);
    if (gap == null) return const SizedBox.shrink();
    final labels = AppLocalizations.of(context);
    final episodes = gap.episodes.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        EpisodeRangeLabel(
          episodes: episodes,
          wrap: labels.forYouCatchUp,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        TiedFocusRing(
          child: OutlinedButton(
            key: const ValueKey('room-catch-up'),
            // The viewing of the gap read now goes with the tap.
            onPressed: () => context.go(AppPaths.catchUp(roomId, gap.cycleId)),
            child: Text(labels.catchUpAction, textAlign: TextAlign.center),
          ),
        ),
      ],
    );
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_routes.dart';
import '../../components/big_form.dart' show bigButtonStyle;
import '../../data/repository_providers.dart';
import '../../data/rooms_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import 'session_provider.dart';

/// The way to confirm a session, for the block of the title in progress
/// (#40). Hidden when the room is archived, when the playlist is off, and
/// unless a title is being watched: the server refuses the rest anyway.
class ConfirmSessionButton extends ConsumerWidget {
  const ConfirmSessionButton({super.key, required this.room});

  final Room room;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Nothing of the playlist is read when it is off (#38).
    if (room.archived || !ref.watch(playlistShownProvider)) {
      return const SizedBox.shrink();
    }
    final title = ref.watch(titleInProgressProvider(room.id)).value;
    if (title == null || title.state != TitleProgress.watching) {
      return const SizedBox.shrink();
    }
    return TiedFocusRing(
      child: FilledButton(
        style: bigButtonStyle(Theme.of(context)),
        onPressed: () => context.go(AppPaths.session(room.id)),
        child: Text(AppLocalizations.of(context).sessionConfirm),
      ),
    );
  }
}

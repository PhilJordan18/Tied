import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_routes.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';

/// The way to the past sessions of a room (#48). Always there: only that page
/// reads whether there are any.
class RoomHistoryButton extends StatelessWidget {
  const RoomHistoryButton({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context) => TiedFocusRing(
    child: OutlinedButton(
      key: const ValueKey('room-history'),
      onPressed: () => context.go(AppPaths.history(roomId)),
      child: Text(
        AppLocalizations.of(context).historyTitle,
        textAlign: TextAlign.center,
      ),
    ),
  );
}

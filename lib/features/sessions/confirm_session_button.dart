import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_routes.dart';
import '../../components/big_form.dart' show bigButtonStyle;
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import 'pending_session_widgets.dart';

/// The way to confirm a session, in the block of the title in progress
/// (#40), which shows it only while the title is to watch: the server
/// refuses the rest anyway.
class ConfirmSessionButton extends ConsumerWidget {
  const ConfirmSessionButton({super.key, required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      pendingSessionButton(context, ref, roomId) ??
      TiedFocusRing(
        child: FilledButton(
          key: const ValueKey('session-confirm'),
          style: bigButtonStyle(Theme.of(context)),
          onPressed: () => context.go(AppPaths.session(roomId)),
          // Centred also on two lines (UI & Design, #204).
          child: Text(
            AppLocalizations.of(context).sessionConfirm,
            textAlign: TextAlign.center,
          ),
        ),
      );
}

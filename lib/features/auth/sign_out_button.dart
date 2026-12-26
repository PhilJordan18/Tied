import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../rooms/confirm_sheet.dart' show askToSignOut;
import '../sessions/pending_sessions.dart';

/// Signs the person out. It does not navigate: the session gate changes,
/// the redirect leads to sign-in and the session boundary discards the rest.
/// Evenings waiting to be sent are never dropped without asking (#50).
class SignOutButton extends ConsumerWidget {
  const SignOutButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TiedFocusRing(
      child: OutlinedButton(
        key: const ValueKey('auth-sign-out'),
        onPressed: () => _signOut(context, ref),
        child: Text(AppLocalizations.of(context).authSignOut),
      ),
    );
  }

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final waiting = ref.read(pendingSessionsProvider).length;
    if (waiting > 0) {
      if (!await askToSignOut(context, waiting)) return;
      await ref.read(pendingSessionsProvider.notifier).forgetAll();
    }
    await ref.read(authClientProvider).signOut();
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repository_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';

/// Signs the person out. It does not navigate: the session gate changes,
/// the redirect leads to sign-in and the session boundary discards the rest.
class SignOutButton extends ConsumerWidget {
  const SignOutButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TiedFocusRing(
      child: OutlinedButton(
        key: const ValueKey('auth-sign-out'),
        onPressed: () => ref.read(authClientProvider).signOut(),
        child: Text(AppLocalizations.of(context).authSignOut),
      ),
    );
  }
}

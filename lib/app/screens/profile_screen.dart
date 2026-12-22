import 'package:material_ui/material_ui.dart';

import '../../features/auth/sign_out_button.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_tokens.dart';
import '../../l10n/app_localizations.dart';
import 'placeholder_screen.dart';

/// The profile, opened from the avatar. It only leads to the appearance
/// selector for now; the display name and the settings come with #14, #15.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({
    super.key,
    required this.labels,
    required this.onAppearance,
    required this.onLanguage,
  });

  final AppLocalizations labels;
  final VoidCallback onAppearance;
  final VoidCallback onLanguage;

  @override
  Widget build(BuildContext context) {
    return PlaceholderScreen(
      title: labels.shellProfile,
      body: labels.shellPlaceholderBody,
      children: [
        Wrap(
          spacing: TiedSpacing.sm,
          runSpacing: TiedSpacing.sm,
          children: [
            TiedFocusRing(
              child: OutlinedButton(
                onPressed: onAppearance,
                child: Text(labels.shellAppearance),
              ),
            ),
            TiedFocusRing(
              child: OutlinedButton(
                onPressed: onLanguage,
                child: Text(labels.shellLanguage),
              ),
            ),
            const SignOutButton(),
          ],
        ),
      ],
    );
  }
}

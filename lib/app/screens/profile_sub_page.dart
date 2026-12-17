import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/tied_tokens.dart';
import 'placeholder_screen.dart';

/// Hosts a page of the profile (the appearance selector, the language
/// choice) inside the shell, under a back control that names the profile.
class ProfileSubPage extends StatelessWidget {
  const ProfileSubPage({
    super.key,
    required this.labels,
    required this.onBack,
    required this.child,
  });

  final AppLocalizations labels;
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            TiedSpacing.sm,
            TiedSpacing.sm,
            TiedSpacing.sm,
            0,
          ),
          child: BackLink(
            label: labels.shellBackLink(labels.shellProfile),
            semanticsLabel: labels.shellBackToProfile,
            onTap: onBack,
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

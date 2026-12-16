import 'package:material_ui/material_ui.dart';

import '../../features/appearance/appearance_labels.dart';
import '../../features/appearance/appearance_screen.dart';
import '../../theme/tied_tokens.dart';
import '../shell_labels.dart';
import 'placeholder_screen.dart';

/// Hosts the appearance selector of #5 inside the shell, under a back
/// control that names the profile.
class AppearancePage extends StatelessWidget {
  const AppearancePage({
    super.key,
    required this.labels,
    required this.language,
    required this.onBack,
  });

  final ShellLabels labels;
  final AppearanceLanguage language;
  final VoidCallback onBack;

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
            destination: labels.profile,
            semanticsLabel: labels.back(labels.profile),
            onTap: onBack,
          ),
        ),
        Expanded(child: AppearanceScreen(language: language)),
      ],
    );
  }
}

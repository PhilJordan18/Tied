import 'package:material_ui/material_ui.dart';

import '../../theme/tied_focus_ring.dart';
import '../shell_labels.dart';
import 'placeholder_screen.dart';

/// The profile, opened from the avatar. It only leads to the appearance
/// selector for now; the display name and the settings come with #14, #15.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({
    super.key,
    required this.labels,
    required this.onAppearance,
  });

  final ShellLabels labels;
  final VoidCallback onAppearance;

  @override
  Widget build(BuildContext context) {
    return PlaceholderScreen(
      title: labels.profile,
      body: labels.placeholderBody,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TiedFocusRing(
            child: OutlinedButton(
              onPressed: onAppearance,
              child: Text(labels.appearance),
            ),
          ),
        ),
      ],
    );
  }
}

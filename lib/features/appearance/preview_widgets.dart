import 'package:material_ui/material_ui.dart';

import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';

/// The resume pill: the accent, fully rounded.
class PreviewPill extends StatelessWidget {
  const PreviewPill({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tied = TiedTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: TiedSpacing.lg,
        vertical: TiedSpacing.sm,
      ),
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: tied.palette.accent,
      ),
      child: Text(label.toUpperCase(), style: tied.pill),
    );
  }
}

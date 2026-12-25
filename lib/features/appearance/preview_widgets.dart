import 'package:material_ui/material_ui.dart';

import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';

/// The resume pill: the accent, fully rounded.
class PreviewPill extends StatelessWidget {
  const PreviewPill({
    super.key,
    required this.label,
    this.side = TiedSpacing.lg,
    this.textScaler,
  });

  final String label;

  /// The space on each side of the words.
  final double side;

  /// Null keeps the person's text size.
  final TextScaler? textScaler;

  @override
  Widget build(BuildContext context) {
    final tied = TiedTheme.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: side, vertical: TiedSpacing.sm),
      decoration: ShapeDecoration(
        // Round on one line; on two, the ends keep clear of the letters.
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(22)),
        ),
        color: tied.palette.accent,
      ),
      child: Text(
        label.toUpperCase(),
        style: tied.pill,
        textScaler: textScaler,
      ),
    );
  }
}

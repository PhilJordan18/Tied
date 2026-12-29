import 'package:material_ui/material_ui.dart';

import '../../app/width_class.dart';
import '../../components/tied_knot.dart' show secondRibbon;
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import '../auth/sign_in_layout.dart' show SignInLayout;

/// The margins of the Rooms tab and of an archive in a page [width] wide: one
/// column, from the left, as soon as there is room for more.
EdgeInsets roomsColumn(double width) {
  if (WidthClass.of(width) == WidthClass.compact) {
    return const EdgeInsets.all(TiedSpacing.lg);
  }
  const left = 2 * TiedSpacing.xl;
  return EdgeInsets.fromLTRB(
    left,
    TiedSpacing.xl,
    width - left - SignInLayout.formWidth,
    TiedSpacing.xl,
  );
}

/// What says that a room is archived (#61): its ribbon and the one of the
/// person come from the edge of the page and stop together, held by a bar.
/// [bleed] is how far that edge is.
class ArchiveBand extends StatelessWidget {
  const ArchiveBand({
    super.key,
    required this.bleed,
    this.onTap,
    required this.child,
  });

  final double bleed;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    return CustomPaint(
      painter: _BandPainter(
        ground: Theme.of(context).colorScheme.surfaceContainer,
        ribbon: palette.accent,
        strand: secondRibbon(context),
        bleed: bleed,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          canRequestFocus: onTap != null,
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 70),
            alignment: AlignmentDirectional.centerStart,
            padding: EdgeInsets.fromLTRB(
              78 - bleed,
              TiedSpacing.md,
              TiedSpacing.lg,
              TiedSpacing.md,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _BandPainter extends CustomPainter {
  const _BandPainter({
    required this.ground,
    required this.ribbon,
    required this.strand,
    required this.bleed,
  });

  final Color ground;
  final Color ribbon;
  final Color strand;
  final double bleed;

  @override
  void paint(Canvas canvas, Size size) {
    const corner = Radius.circular(TiedRadii.card);
    final middle = size.height / 2;
    canvas
      ..drawRRect(
        RRect.fromLTRBAndCorners(
          -bleed,
          0,
          size.width,
          size.height,
          topRight: corner,
          bottomRight: corner,
        ),
        Paint()..color = ground,
      )
      ..drawRect(
        Rect.fromLTWH(-bleed, middle - 16, 46, 12),
        Paint()..color = ribbon,
      )
      ..drawRect(
        Rect.fromLTWH(-bleed, middle + 4, 46, 12),
        Paint()..color = strand,
      )
      ..drawRect(
        Rect.fromLTWH(52 - bleed, middle - 22, 10, 44),
        Paint()..color = ribbon,
      );
  }

  @override
  bool shouldRepaint(_BandPainter old) =>
      old.ground != ground ||
      old.ribbon != ribbon ||
      old.strand != strand ||
      old.bleed != bleed;
}

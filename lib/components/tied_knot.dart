import 'dart:math' as math;
import 'dart:ui' show ClipOp;

import 'package:material_ui/material_ui.dart';

import '../theme/appearance_mode.dart';
import '../theme/tied_theme.dart';

/// Tied's logo: two ribbons, one from the left and one from the top, tied
/// together. Fills its parent with the accent; the ribbons run off its edges.
class TiedKnot extends StatelessWidget {
  const TiedKnot({super.key, this.topInset = 0});

  /// Height kept clear at the top, for the status bar.
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final tied = TiedTheme.of(context);
    final palette = tied.palette;
    return CustomPaint(
      size: Size.infinite,
      painter: _KnotPainter(
        ground: palette.accent,
        first: palette.onAccent,
        // The accent is white in this mode: a near-white ribbon would vanish.
        second: tied.mode == AppearanceMode.noirEtBlanc
            ? palette.onSurfaceMuted
            : palette.onSurface,
        topInset: topInset,
      ),
    );
  }
}

class _KnotPainter extends CustomPainter {
  const _KnotPainter({
    required this.ground,
    required this.first,
    required this.second,
    required this.topInset,
  });

  final Color ground;
  final Color first;
  final Color second;
  final double topInset;

  // Drawn on a 720 × 900 board, with the middle of the knot at (440, 590).
  static const double _ribbon = 96;
  static const double _withGap = 124;
  static const double _far = -9000;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = ground);
    final height = size.height - topInset;
    if (height <= 0) return;

    const turn = Radius.circular(110);
    final fromLeft = Path()
      ..moveTo(_far, 400)
      ..lineTo(530, 400)
      ..arcToPoint(const Offset(530, 620), radius: turn)
      ..lineTo(_far, 620);
    final fromTop = Path()
      ..moveTo(250, _far)
      ..lineTo(250, 680)
      ..arcToPoint(const Offset(470, 680), radius: turn, clockwise: false)
      ..lineTo(470, _far);
    // Each ribbon is cut where it passes under the other.
    void ribbon(Path path, Color color, List<Rect> under) {
      canvas.save();
      for (final gap in under) {
        canvas.clipRect(gap, clipOp: ClipOp.difference);
      }
      canvas
        ..drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = _ribbon
            ..color = color,
        )
        ..restore();
    }

    Rect gap(double x, double y) =>
        Rect.fromCircle(center: Offset(x, y), radius: _withGap / 2);

    canvas
      ..translate(size.width * 440 / 720, topInset + height * 590 / 900)
      ..scale(math.min(size.width / 720, height / 800))
      ..translate(-440, -590);
    ribbon(fromLeft, first, [gap(470, 400), gap(250, 620)]);
    ribbon(fromTop, second, [gap(250, 400), gap(470, 620)]);
  }

  @override
  bool shouldRepaint(_KnotPainter old) =>
      old.ground != ground ||
      old.first != first ||
      old.second != second ||
      old.topInset != topInset;
}

import 'dart:math' as math;
import 'dart:ui' show ClipOp, PathMetric;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../theme/appearance_mode.dart';
import '../theme/tied_theme.dart';

/// One frame of the knot. The default is the logo at rest.
///
/// Lengths are in the units of the drawing's board, 720 wide.
class KnotPose {
  const KnotPose({
    this.vertical = 1,
    this.horizontal = 1,
    this.scale = 1,
    this.shift = 0,
    this.rings = const [],
    this.glint = 0,
    this.glintStrength = 0,
    this.tip,
  });

  /// How much of each ribbon is drawn, from 0 to 1.
  final double vertical;
  final double horizontal;

  /// Around the middle of the weave.
  final double scale;
  final double shift;

  /// Circles around the middle of the weave, behind the ribbons.
  final List<({double radius, double width, double opacity})> rings;

  /// Where the light is along the ribbons, from 0 to 1, and how visible.
  final double glint;
  final double glintStrength;

  /// The letter in the disc at the end of the vertical ribbon, or null for a
  /// ribbon without a disc. The rings are then around the disc.
  final String? tip;
}

/// Tied's logo: two ribbons, one from the left and one from the top, tied
/// together. Fills its parent with the accent; the ribbons run off its edges.
class TiedKnot extends StatelessWidget {
  const TiedKnot({
    super.key,
    this.topInset = 0,
    this.pose = const AlwaysStoppedAnimation(KnotPose()),
  });

  /// Height kept clear at the top, for the status bar.
  final double topInset;

  /// Repaints the knot, and nothing else, each time it changes.
  final ValueListenable<KnotPose> pose;

  @override
  Widget build(BuildContext context) {
    final tied = TiedTheme.of(context);
    final palette = tied.palette;
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _KnotPainter(
          ground: palette.accent,
          first: palette.onAccent,
          // The accent is white in this mode: a near-white ribbon would vanish.
          second: tied.mode == AppearanceMode.noirEtBlanc
              ? palette.onSurfaceMuted
              : palette.onSurface,
          letter: Theme.of(context).textTheme.displayLarge!
              .copyWith(color: palette.onAccent, fontSize: 144, height: 1),
          topInset: topInset,
          pose: pose,
        ),
      ),
    );
  }
}

class _KnotPainter extends CustomPainter {
  const _KnotPainter({
    required this.ground,
    required this.first,
    required this.second,
    required this.letter,
    required this.topInset,
    required this.pose,
  }) : super(repaint: pose);

  final Color ground;
  final Color first;
  final Color second;
  final TextStyle letter;
  final double topInset;
  final ValueListenable<KnotPose> pose;

  // Drawn on a 720 × 900 board, with the middle of the knot at (440, 590).
  static const double _ribbon = 96;
  static const double _halfGap = 62;
  static const Offset _middle = Offset(360, 510);
  static const double _bend = math.pi * 110;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = ground);
    final height = size.height - topInset;
    if (height <= 0) return;
    final now = pose.value;
    final scale = math.min(size.width / 720, height / 800);

    // The ribbons start just outside the panel, so that drawing them starts
    // at its edge; far enough for the edge to stay covered when they move.
    double outside(double edge, double middle) =>
        edge - 40 - (middle - edge) * 0.05;
    final left = outside(440 - size.width * 440 / 720 / scale, _middle.dx);
    final top = outside(
      590 - (topInset + height * 590 / 900) / scale,
      _middle.dy,
    );

    const turn = Radius.circular(110);
    // From the bottom left, around the bend, back to the left.
    final horizontal =
        (Path()
              ..moveTo(left, 620)
              ..lineTo(530, 620)
              ..arcToPoint(
                const Offset(530, 400),
                radius: turn,
                clockwise: false,
              )
              ..lineTo(left, 400))
            .computeMetrics()
            .single;
    // Down, around the bend, up the right arm.
    final vertical =
        (Path()
              ..moveTo(250, top)
              ..lineTo(250, 680)
              ..arcToPoint(
                const Offset(470, 680),
                radius: turn,
                clockwise: false,
              )
              ..lineTo(470, top))
            .computeMetrics()
            .single;
    final across = horizontal.length * now.horizontal;
    final down = vertical.length * now.vertical;

    canvas
      ..translate(size.width * 440 / 720, topInset + height * 590 / 900)
      ..scale(scale)
      ..translate(_middle.dx - 440 + now.shift, _middle.dy - 590)
      ..scale(now.scale)
      ..translate(-_middle.dx, -_middle.dy);

    final tip = now.tip == null || vertical.length == 0
        ? null
        : vertical.getTangentForOffset(down)?.position;
    for (final ring in now.rings) {
      canvas.drawCircle(
        tip ?? _middle,
        ring.radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ring.width
          ..color = first.withValues(alpha: ring.opacity),
      );
    }

    // Each ribbon is cut where it passes under the other, as far as the
    // other is drawn. [passed]: what is drawn beyond the start of the cut.
    Rect? cut(double passed, Rect Function(double length) rect) =>
        passed <= 0 ? null : rect(math.min(passed, _halfGap * 2));
    const gap = _halfGap * 2;
    _drawRibbon(canvas, horizontal, across, first, now, 0, [
      // The right arm of the vertical one, going up.
      cut(
        down - (680 - top + _bend + 280 - _halfGap),
        (l) => Rect.fromLTWH(470 - _halfGap, 400 + _halfGap - l, gap, l),
      ),
      // Its left arm, going down.
      cut(
        down - (620 - top - _halfGap),
        (l) => Rect.fromLTWH(250 - _halfGap, 620 - _halfGap, gap, l),
      ),
    ]);
    _drawRibbon(canvas, vertical, down, second, now, 0.5, [
      // The top arm of the horizontal one, going left.
      cut(
        across - (530 - left + _bend + 280 - _halfGap),
        (l) => Rect.fromLTWH(250 + _halfGap - l, 400 - _halfGap, l, gap),
      ),
      // Its bottom arm, going right.
      cut(
        across - (470 - left - _halfGap),
        (l) => Rect.fromLTWH(470 - _halfGap, 620 - _halfGap, l, gap),
      ),
    ]);
    if (tip != null) _drawTip(canvas, tip, now.tip!);
  }

  void _drawTip(Canvas canvas, Offset at, String text) {
    const radius = 120.0, line = 24.0;
    canvas
      ..drawCircle(at, radius + line / 2, Paint()..color = second)
      ..drawCircle(at, radius - line / 2, Paint()..color = ground);
    if (text.isEmpty) return;
    final painter = TextPainter(
      text: TextSpan(text: text, style: letter),
      textDirection: TextDirection.ltr,
    )..layout();
    painter
      ..paint(canvas, at - painter.size.center(Offset.zero))
      ..dispose();
  }

  void _drawRibbon(
    Canvas canvas,
    PathMetric path,
    double drawn,
    Color color,
    KnotPose now,
    double glintOffset,
    List<Rect?> cuts,
  ) {
    if (drawn <= 0) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _ribbon
      ..color = color;
    canvas.save();
    for (final cut in cuts.nonNulls) {
      canvas.clipRect(cut, clipOp: ClipOp.difference);
    }
    canvas.drawPath(path.extractPath(0, drawn), paint);
    if (now.glintStrength > 0) {
      // Nested lengths of the ground colour: a light with soft ends.
      const slices = 32, reach = 220.0;
      final at = (now.glint + glintOffset) % 1 * (drawn + 2 * reach) - reach;
      paint.color = ground.withValues(alpha: 0.018 * now.glintStrength);
      for (var i = 1; i <= slices; i++) {
        final from = math.max(0.0, at - reach * i / slices);
        final to = math.min(drawn, at + reach * i / slices);
        if (from < to) canvas.drawPath(path.extractPath(from, to), paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KnotPainter old) =>
      old.ground != ground ||
      old.first != first ||
      old.second != second ||
      old.letter != letter ||
      old.topInset != topInset ||
      old.pose != pose;
}

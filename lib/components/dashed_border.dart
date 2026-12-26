import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A dashed outline: the shape that means "unknown, optional or not saved
/// yet" in every mode. It carries that meaning by its shape, not its colour.
class DashedBorder extends StatelessWidget {
  const DashedBorder({
    super.key,
    required this.color,
    required this.radius,
    required this.child,
  });

  /// Null draws nothing: a control that can lose its dashes keeps the same
  /// widgets, and so its focus.
  final Color? color;

  /// Corner radius; half the height or more gives a pill or a circle.
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: switch (color) {
      final color? => _DashedPainter(color, radius),
      null => null,
    },
    child: child,
  );
}

class _DashedPainter extends CustomPainter {
  const _DashedPainter(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    const dash = 4.0;
    const gap = 3.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.75),
          Radius.circular(math.min(radius, size.shortestSide / 2)),
        ),
      );
    for (final metric in outline.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += dash + gap) {
        canvas.drawPath(metric.extractPath(at, at + dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedPainter old) =>
      old.color != color || old.radius != radius;
}

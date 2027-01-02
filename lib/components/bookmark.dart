import 'package:flutter/widgets.dart';

/// The bookmark of a pinned title (#25), hanging from above. Decoration only:
/// the words next to it say what it is.
class Bookmark extends StatelessWidget {
  const Bookmark({
    super.key,
    required this.size,
    required this.color,
    this.filled = true,
    this.edge,
  });

  final Size size;
  final Color color;

  /// Otherwise only its outline is drawn.
  final bool filled;

  /// Drawn around it, to part it from a poster.
  final Color? edge;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: size,
    painter: _BookmarkPainter(color: color, filled: filled, edge: edge),
  );
}

class _BookmarkPainter extends CustomPainter {
  const _BookmarkPainter({
    required this.color,
    required this.filled,
    required this.edge,
  });

  static const _line = 2.5;

  final Color color;
  final bool filled;
  final Color? edge;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = filled ? 0.0 : _line / 2;
    final path = Path()
      ..moveTo(inset, 0)
      ..lineTo(inset, size.height - inset)
      ..lineTo(size.width / 2, size.height - inset - size.width * 0.42)
      ..lineTo(size.width - inset, size.height - inset)
      ..lineTo(size.width - inset, 0);
    if (edge case final edge?) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * _line
          ..color = edge,
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = _line
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_BookmarkPainter old) =>
      old.color != color || old.filled != filled || old.edge != edge;
}

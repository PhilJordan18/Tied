import 'package:material_ui/material_ui.dart';

import 'tied_theme.dart';
import 'tied_tokens.dart';

/// Draws the focus ring of the design: 3 px in the accent, 2 px away from
/// the control, so it stays visible around a control filled with the accent.
/// The ring is painted outside [child] and does not change its size.
class TiedFocusRingBox extends StatelessWidget {
  const TiedFocusRingBox({
    super.key,
    required this.visible,
    required this.child,
    this.radius = TiedRadii.control,
    this.inside = false,
    this.color,
  });

  /// The accent when null. For a control that sits on the accent.
  final Color? color;

  final bool visible;
  final double radius;

  /// Paints the ring just inside [child], for a control that touches the
  /// edge of the window, where a ring outside would be cut. With a [color] it
  /// sits further in: at the very edge of a control filled with the accent, a
  /// dark ring would melt into the dark page (#10).
  final bool inside;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: visible
          ? _RingPainter(
              color ?? TiedTheme.of(context).palette.accent,
              radius,
              inside,
              onAccent: color != null,
            )
          : null,
      child: child,
    );
  }
}

/// Shows the focus ring around [child] while a control inside it has
/// keyboard focus. Touch and mouse focus show no ring.
class TiedFocusRing extends StatefulWidget {
  const TiedFocusRing({
    super.key,
    required this.child,
    this.radius = TiedRadii.control,
    this.color,
    this.inside = false,
  });

  final double radius;

  /// See [TiedFocusRingBox.inside]: also for a control that others touch.
  final bool inside;

  /// The accent when null. For a control that sits on the accent.
  final Color? color;
  final Widget child;

  @override
  State<TiedFocusRing> createState() => _TiedFocusRingState();
}

class _TiedFocusRingState extends State<TiedFocusRing> {
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onHighlightMode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightMode);
    super.dispose();
  }

  void _onHighlightMode(FocusHighlightMode mode) {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final keyboard =
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: TiedFocusRingBox(
        visible: _focused && keyboard,
        radius: widget.radius,
        color: widget.color,
        inside: widget.inside,
        child: widget.child,
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.color, this.radius, this.inside, {required this.onAccent});

  final Color color;
  final double radius;
  final bool inside;
  final bool onAccent;

  @override
  void paint(Canvas canvas, Size size) {
    final gap = inside
        ? -TiedSizes.focusRingWidth / 2 -
              (onAccent ? TiedSizes.focusRingOffset : 0)
        : TiedSizes.focusRingOffset + TiedSizes.focusRingWidth / 2;
    final ring = RRect.fromRectAndRadius(
      (Offset.zero & size).inflate(gap),
      Radius.circular(radius + (inside ? 0 : gap)),
    );
    canvas.drawRRect(
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = TiedSizes.focusRingWidth
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.inside != inside ||
      oldDelegate.onAccent != onAccent;
}

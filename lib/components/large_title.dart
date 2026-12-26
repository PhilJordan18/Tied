import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The large title. The words are the names of films: one that is wider than
/// the page is made smaller rather than cut in two.
class LargeTitle extends StatelessWidget {
  const LargeTitle(
    this.title, {
    super.key,
    required this.room,
    this.floor,
    this.style,
  });

  final String title;

  /// The width it may take.
  final double room;

  /// When set, the title first gets smaller to stay on one line, down to
  /// this size; it then wraps. A word wider than the room still shrinks.
  final double? floor;

  /// `displayMedium` when null.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final style = this.style ?? Theme.of(context).textTheme.displayMedium!;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
    final painter = TextPainter(
      text: TextSpan(text: title.toUpperCase(), style: style),
      textScaler: scaler,
      textDirection: Directionality.of(context),
    )..layout();
    final widest = painter.minIntrinsicWidth;
    final line = painter.maxIntrinsicWidth;
    painter.dispose();
    final size = style.fontSize!;
    final oneLine = switch (floor) {
      final floor? => (room / line).clamp(floor / size, 1.0),
      null => 1.0,
    };
    // Never cut inside a word: that wins over the floor.
    final fit = math.min(oneLine, math.min(1.0, room / widest));
    return Semantics(
      header: true,
      child: Text(
        title.toUpperCase(),
        semanticsLabel: title,
        // The scaler leaves the space between the letters as it is.
        style: style.copyWith(letterSpacing: (style.letterSpacing ?? 0) * fit),
        textScaler: TextScaler.linear(scaler.scale(size) / size * fit),
      ),
    );
  }
}

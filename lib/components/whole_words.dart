import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Words of which none is cut in two: one that is wider than its place makes
/// them all smaller.
class WholeWords extends StatelessWidget {
  const WholeWords(
    this.words, {
    super.key,
    required this.style,
    this.said,
    this.most = double.infinity,
  }) : header = false;

  /// A heading, in capitals.
  WholeWords.title(String title, {Key? key, required TextStyle style})
    : this._(title.toUpperCase(), style, title, key: key);

  const WholeWords._(this.words, this.style, this.said, {super.key})
    : header = true,
      most = 1.5;

  final String words;
  final TextStyle style;

  /// What a screen reader says when it is not [words].
  final String? said;
  final bool header;

  /// How much larger they get at most.
  final double most;

  @override
  Widget build(BuildContext context) => Semantics(
    header: header,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context)
            .clamp(maxScaleFactor: most);
        final painter = TextPainter(
          text: TextSpan(text: words, style: style),
          textScaler: scaler,
          textDirection: Directionality.of(context),
        )..layout();
        final widest = painter.minIntrinsicWidth + 1;
        painter.dispose();
        final fit = math.min(1.0, constraints.maxWidth / widest);
        final size = style.fontSize!;
        return Text(
          words,
          semanticsLabel: said,
          // The scaler leaves the space between the letters as it is.
          style: style.copyWith(
            letterSpacing: (style.letterSpacing ?? 0) * fit,
          ),
          textScaler: TextScaler.linear(scaler.scale(size) / size * fit),
        );
      },
    ),
  );
}

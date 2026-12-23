import 'dart:math' as math;
import 'dart:ui' show ClipOp, PathMetric;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../theme/appearance_mode.dart';
import '../theme/tied_theme.dart';
import '../theme/tied_tokens.dart';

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
    this.word,
    this.written = 0,
    this.people = 1,
    this.slots = 1,
    this.open = 0,
    this.asking = 0,
    this.asker,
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

  /// Words on the bottom of the horizontal ribbon, which reaches as far as
  /// [written] characters of them, then as far as [horizontal] says. Null for
  /// a ribbon with nothing on it. Decoration: the page says the same words.
  final String? word;
  final double written;

  /// The vertical ribbon splits into strands (#16): [people] of them are tied,
  /// each as wide as one of [slots] places, and the next one lies open, faint,
  /// as far as [open]. The defaults draw the logo; with nobody, only the open
  /// place is there.
  final int people;
  final double slots;
  final double open;

  /// Someone asks for the open place (#17): how far their strand reaches, and
  /// the letter in the disc at its end until they are being tied: an arrow
  /// down when it is empty, and no disc when it is null. At [askingRest] the
  /// disc is between the two arms of the other ribbon.
  final double asking;
  final String? asker;
  static const double askingRest = 0.3;
}

/// The colour of the ribbon from the top.
Color secondRibbon(BuildContext context) {
  final tied = TiedTheme.of(context);
  // The accent is white in this mode: a near-white ribbon would vanish.
  return tied.mode == AppearanceMode.noirEtBlanc
      ? tied.palette.onSurfaceMuted
      : tied.palette.onSurface;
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
    final palette = TiedTheme.of(context).palette;
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _KnotPainter(
          ground: palette.accent,
          first: palette.onAccent,
          second: secondRibbon(context),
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
    // Down, around the bend, up the right arm. One of the strands that share
    // the width of the ribbon, or the whole of it.
    final place = _ribbon / now.slots;
    final width =
        place - math.min(8, place * 0.28) * (now.slots - 1).clamp(0, 1);
    PathMetric strand(int index) {
      final aside = place * (index + 0.5) - _ribbon / 2;
      return (Path()
            ..moveTo(250 - aside, top)
            ..lineTo(250 - aside, 680)
            ..arcToPoint(
              Offset(470 + aside, 680),
              radius: Radius.circular(110 + aside),
              clockwise: false,
            )
            ..lineTo(470 + aside, top))
          .computeMetrics()
          .single;
    }

    final vertical = strand(0);
    // Several strands follow one another; the first one leads.
    final late = now.people > 1 ? 0.5 : 0.0;
    final lead = now.vertical * (1 + late);
    // How far the strand of the person who asks goes, out of [length].
    double asked(double length) {
      const rest = KnotPose.askingRest;
      final middle = _middle.dy - top;
      return now.asking <= rest
          ? middle * now.asking / rest
          : middle +
                (length - middle) *
                    math.min(1, (now.asking - rest) / (1 - rest));
    }

    final down = math.max(
      vertical.length * math.min(1.0, lead),
      asked(vertical.length),
    );

    final word = _word(now.word ?? '', from: _inset(size, scale));
    var across = horizontal.length * now.horizontal;
    if (now.word != null) {
      final reach = math.max(
        horizontal.length * 0.2,
        word == null
            ? 0
            : word.at.dx -
                  left +
                  40 +
                  word.painter.width *
                      now.written /
                      now.word!.characters.length,
      );
      final short = math.min(reach, 530 - left);
      across = short + (horizontal.length - short) * now.horizontal;
    }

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
    if (word != null) {
      // Past the end of the ribbon the words have the colour of the ground.
      word.painter
        ..paint(canvas, word.at)
        ..dispose();
    }
    final under = [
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
    ];
    if (now.open > 0) {
      final free = strand(now.people);
      _drawRibbon(
        canvas,
        free,
        free.length * now.open,
        first.withValues(alpha: 0.16),
        now,
        0.5,
        under,
        width: width,
      );
    }
    for (var i = 0; i < now.people; i++) {
      final path = i == 0 ? vertical : strand(i);
      final behind = i == 0 ? 0.0 : late * i / (now.people - 1);
      _drawRibbon(
        canvas,
        path,
        path.length * (lead - behind).clamp(0, 1),
        second,
        now,
        0.5,
        under,
        width: width,
      );
    }
    if (now.asking > 0) {
      final path = strand(now.people);
      final reach = asked(path.length);
      _drawRibbon(canvas, path, reach, second, now, 0.5, under, width: width);
      final end = path.getTangentForOffset(reach)?.position;
      final asker = now.asker;
      if (end != null && asker != null && now.asking < 0.42) {
        _drawTip(canvas, end, asker, size: 0.44);
        if (asker.isEmpty) _drawArrow(canvas, end);
      }
    }
    if (tip != null) _drawTip(canvas, tip, now.tip!);
  }

  /// Where words start on the ribbon: 24 px from the edge of the panel.
  static double _inset(Size size, double scale) =>
      440 - (size.width * 440 / 720 - 24) / scale;

  /// [text] as large as the straight part of the ribbon allows.
  ({TextPainter painter, Offset at})? _word(
    String text, {
    required double from,
  }) {
    if (text.isEmpty) return null;
    TextPainter layout(double size) => TextPainter(
      text: TextSpan(
        text: text,
        style: letter.copyWith(
          color: ground,
          fontSize: size,
          letterSpacing: size * TiedFonts.displayTracking,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    const largest = 72.0;
    var painter = layout(largest);
    final room = 500 - from;
    if (painter.width > room) {
      final size = largest * room / painter.width;
      painter.dispose();
      painter = layout(size);
    }
    return (painter: painter, at: Offset(from, 620 - painter.height / 2));
  }

  void _drawArrow(Canvas canvas, Offset at) => canvas.drawPath(
    Path()
      ..moveTo(at.dx - 22, at.dy - 8)
      ..lineTo(at.dx, at.dy + 16)
      ..lineTo(at.dx + 22, at.dy - 8),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..color = first,
  );

  void _drawTip(Canvas canvas, Offset at, String text, {double size = 1}) {
    final radius = 120 * size, line = 24 * size;
    canvas
      ..drawCircle(at, radius + line / 2, Paint()..color = second)
      ..drawCircle(at, radius - line / 2, Paint()..color = ground);
    if (text.isEmpty) return;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: letter.copyWith(fontSize: letter.fontSize! * size),
      ),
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
    List<Rect?> cuts, {
    double width = _ribbon,
  }) {
    if (drawn <= 0) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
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

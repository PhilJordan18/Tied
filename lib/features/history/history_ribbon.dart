import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/width_class.dart';
import '../../components/tied_knot.dart' show secondRibbon;
import '../../data/history_repository.dart';
import '../../theme/tied_theme.dart';

/// For each of the [sessions] of a viewing, one strand per person seen in it,
/// always in the same place, and whether they were there. The reader is last.
///
/// The server links no name to a person: two people of one name have two
/// strands, and so has someone who changed names.
List<List<bool>> strandsOf(List<PastSession> sessions) => strandsOfPeople([
  for (final s in sessions) (others: s.others, attended: s.attended),
]);

/// [strandsOf] for any list of who was there, the reader apart.
List<List<bool>> strandsOfPeople(
  List<({List<String> others, bool attended})> sessions,
) {
  Map<String, int> count(({List<String> others, bool attended}) session) {
    final names = <String, int>{};
    for (final name in session.others) {
      names.update(name, (n) => n + 1, ifAbsent: () => 1);
    }
    return names;
  }

  final most = <String, int>{};
  for (final session in sessions) {
    count(session).forEach(
      (name, n) => most.update(name, (m) => math.max(m, n), ifAbsent: () => n),
    );
  }
  final names = most.keys.toList()..sort();
  return [
    for (final session in sessions)
      [
        for (final name in names)
          for (var i = 0; i < most[name]!; i++) i < (count(session)[name] ?? 0),
        session.attended,
      ],
  ];
}

/// The room one strand takes: thinner above six people, so that a session
/// never grows beyond ten of them.
double _place(int people) => people <= 6 ? 10 : math.min(5, 50 / people);

double strandsHeight(int people) => people * _place(people);

/// A length of the ribbon of a title, and the strands of the people tied over
/// it. Decoration: the page says the same in words.
class HistoryRibbon extends CustomPainter {
  HistoryRibbon({
    required this.ground,
    required this.strand,
    this.width = 0,
    this.ribbon,
    this.starts = false,
    this.ends = false,
    this.people = const [],
    this.bottom = 0,
    this.left = 0,
    this.right = 0,
    this.at = 0,
    required this.time,
  }) : super(repaint: time);

  /// Under the ribbon: the strands pass in a cut of this colour.
  final Color ground;
  final Color strand;
  final double width;

  /// Null draws the strands alone.
  final Color? ribbon;

  /// Whether its free end is at the top.
  final bool starts;

  /// Whether it is cut to a point at the bottom: nothing is tied to it yet.
  final bool ends;

  /// Whether each of them was there.
  final List<bool> people;

  /// What is kept under the strands.
  final double bottom;

  /// How far the strands go out of the page's column.
  final double left;
  final double right;

  /// Where this one comes in the order in which they are tied.
  final int at;

  /// Milliseconds since the page showed them.
  final Animation<double> time;

  static const _tie = 620.0;
  static const _between = 130.0;
  static const _late = 70.0;

  /// Those further down are off screen: they do not make the page wait.
  static const _most = 6;
  static const double end = 160 + _between * _most + _late * 10 + _tie;

  @override
  void paint(Canvas canvas, Size size) {
    if (ribbon case final color?) {
      final path = Path()..moveTo(0, 0);
      if (starts) path.lineTo(width / 2, 14);
      path
        ..lineTo(width, 0)
        ..lineTo(width, size.height - (ends ? 14 : 0))
        ..lineTo(ends ? width / 2 : width, size.height)
        ..lineTo(0, size.height - (ends ? 14 : 0))
        ..close();
      canvas.drawPath(path, Paint()..color = color);
    }
    if (people.isEmpty) return;
    final place = _place(people.length);
    final top = size.height - bottom - strandsHeight(people.length);
    if (ribbon != null) {
      canvas.drawRect(
        Rect.fromLTRB(0, top - 4, width, size.height - bottom + 4),
        Paint()..color = ground,
      );
    }
    for (final (i, here) in people.indexed) {
      final since =
          time.value -
          160 -
          _between * math.min(at, _most) -
          _late * math.min(i, 10);
      final drawn = Curves.easeInOutCubic.transform(
        (since / _tie).clamp(0.0, 1.0),
      );
      canvas.drawRect(
        Rect.fromLTWH(
          -left,
          top + place * (i + 0.2),
          (left + size.width + right) * drawn,
          place * 0.6,
        ),
        Paint()..color = here ? strand : strand.withValues(alpha: 0.2),
      );
    }
  }

  @override
  bool shouldRepaint(HistoryRibbon old) => true;
}

/// The width of the ribbon: wider for large words and on a wide screen.
double ribbonBand(BuildContext context, double width) {
  final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
  return WidthClass.of(width, textScale: scale).usesRail
      ? 150
      : scale > 1.3
      ? 118
      : 92;
}

/// The room between the ribbon and the words beside it.
double ribbonGap(double band) => band >= 150 ? 28 : 18;

/// A [child] on a length of ribbon already tied, its strands running to the
/// edges of the page, as on the history (#51). Decoration only.
class RibbonRow extends StatelessWidget {
  const RibbonRow({
    super.key,
    required this.band,
    required this.people,
    required this.child,
    this.starts = false,
    this.ends = false,
  });

  final double band;
  final List<bool> people;
  final Widget child;
  final bool starts;
  final bool ends;

  static const _point = 22.0;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    final screen = MediaQuery.sizeOf(context).width;
    return LayoutBuilder(
      builder: (context, constraints) {
        final aside = math.max(0.0, (screen - constraints.maxWidth) / 2);
        final bottom = ends ? _point : 0.0;
        return CustomPaint(
          painter: HistoryRibbon(
            ground: palette.background,
            ribbon: palette.accent,
            strand: secondRibbon(context),
            width: band,
            starts: starts,
            ends: ends,
            people: people,
            bottom: bottom,
            // Edge to edge: the page's scroll view cuts them at its sides.
            left: aside,
            right: aside,
            time: const AlwaysStoppedAnimation(HistoryRibbon.end),
          ),
          child: Padding(
            padding: EdgeInsets.only(
              bottom: strandsHeight(people.length) + bottom + 12,
            ),
            child: child,
          ),
        );
      },
    );
  }
}

/// Words on the ribbon: centred, at most 1.3 times larger, and smaller still
/// when their widest unbreakable run would not fit ("101 À 103").
class BandWords extends StatelessWidget {
  const BandWords(this.words, {super.key, required this.style, this.said});

  final String words;
  final TextStyle style;

  /// What a screen reader says when it is not [words].
  final String? said;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context)
          .clamp(maxScaleFactor: 1.3);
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
        textAlign: TextAlign.center,
        textScaler: TextScaler.linear(scaler.scale(size) / size * fit),
        style: style,
      );
    },
  );
}

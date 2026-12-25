import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/history_repository.dart';

/// For each of the [sessions] of a viewing, one strand per person seen in it,
/// always in the same place, and whether they were there. The reader is last.
///
/// The server links no name to a person: two people of one name have two
/// strands, and so has someone who changed names.
List<List<bool>> strandsOf(List<PastSession> sessions) {
  Map<String, int> count(PastSession session) {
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

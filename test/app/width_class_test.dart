import 'package:flutter_test/flutter_test.dart';
import 'package:tied/app/width_class.dart';

void main() {
  test('thresholds at 600, 840 and 1200 at the default text size', () {
    expect(WidthClass.of(320), WidthClass.compact);
    expect(WidthClass.of(599), WidthClass.compact);
    expect(WidthClass.of(600), WidthClass.medium);
    expect(WidthClass.of(839), WidthClass.medium);
    expect(WidthClass.of(840), WidthClass.expanded);
    expect(WidthClass.of(1199), WidthClass.expanded);
    expect(WidthClass.of(1200), WidthClass.large);
    expect(WidthClass.of(2560), WidthClass.large);
  });

  test('the bar stays under 840, the rail starts at 840', () {
    expect(WidthClass.of(839).usesRail, isFalse);
    expect(WidthClass.of(840).usesRail, isTrue);
  });

  test('large text falls back: thresholds apply to width over text scale', () {
    // The case drawn in the wireframe: a 720 window at 200 % is a phone.
    expect(WidthClass.of(720, textScale: 2), WidthClass.compact);
    // Both sides of the rail threshold at 200 %.
    expect(WidthClass.of(1679, textScale: 2), WidthClass.medium);
    expect(WidthClass.of(1680, textScale: 2), WidthClass.expanded);
    // Both sides at 130 %.
    expect(WidthClass.of(1091, textScale: 1.3).usesRail, isFalse);
    expect(WidthClass.of(1092, textScale: 1.3).usesRail, isTrue);
  });

  test('text smaller than the default does not promote a window', () {
    expect(WidthClass.of(800, textScale: 0.8), WidthClass.medium);
  });
}

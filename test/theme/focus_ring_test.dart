import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_focus_ring.dart';
import 'package:tied/theme/tied_theme.dart';

void main() {
  /// The space between the edge of a square of 48 and the ring drawn in it.
  Future<double> margin(WidgetTester tester, {Color? color}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: tiedTheme(AppearanceMode.noirEtBlanc),
        home: Center(
          child: TiedFocusRingBox(
            visible: true,
            inside: true,
            color: color,
            child: const SizedBox.square(dimension: 48),
          ),
        ),
      ),
    );
    late double space;
    expect(
      find.descendant(
        of: find.byType(TiedFocusRingBox),
        matching: find.byType(CustomPaint),
      ),
      paints..something((method, arguments) {
        if (method != #drawRRect) return false;
        final ring = arguments[0] as RRect;
        space = ring.left - (arguments[1] as Paint).strokeWidth / 2;
        return true;
      }),
    );
    return space;
  }

  testWidgets('a ring inside a control touches its edge', (tester) async {
    expect(await margin(tester), 0);
  });

  testWidgets('inside a control filled with the accent it leaves the fill '
      'around it, or it would melt into the page', (tester) async {
    expect(await margin(tester, color: const Color(0xFF0B0B0C)), 2);
  });
}

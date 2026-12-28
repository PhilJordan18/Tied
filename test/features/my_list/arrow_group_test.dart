import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/features/my_list/arrow_group.dart';

void main() {
  late List<FocusNode> nodes;
  final after = FocusNode();
  tearDownAll(after.dispose);
  final shown = ValueNotifier(true);
  tearDownAll(shown.dispose);

  Future<void> open(WidgetTester tester) => tester.pumpWidget(
    ValueListenableBuilder(
      valueListenable: shown,
      builder: (context, visible, _) => !visible
          ? const SizedBox()
          : MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    ArrowGroup(
                      label: 'Status',
                      count: 3,
                      chosen: 0,
                      builder: (context, all) {
                        nodes = all;
                        return Column(
                          children: [
                            for (final (i, node) in all.indexed)
                              TextButton(
                                focusNode: node,
                                onPressed: () {},
                                child: Text('$i'),
                              ),
                          ],
                        );
                      },
                    ),
                    TextButton(
                      focusNode: after,
                      onPressed: () {},
                      child: const Text('after'),
                    ),
                  ],
                ),
              ),
            ),
    ),
  );

  List<bool> stops() => [for (final node in nodes) !node.skipTraversal];

  // A browser puts the focus on the button a screen reader presses, which is
  // not always the chosen one. Changing the other nodes while the focus manager
  // goes through its own list made it stop there.
  testWidgets('the focus comes in on a button that is not the chosen one', (
    tester,
  ) async {
    await open(tester);
    nodes[2].requestFocus();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(stops(), [false, false, true]);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(after.hasPrimaryFocus, isTrue);
  });

  testWidgets('the focus leaves from a button that is not the chosen one', (
    tester,
  ) async {
    await open(tester);
    nodes[0].requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(nodes[1].hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(after.hasPrimaryFocus, isTrue);
    expect(stops(), [true, false, false]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(nodes[0].hasPrimaryFocus, isTrue);
  });

  testWidgets('the group closes just after the focus came in', (tester) async {
    await open(tester);
    nodes[2].requestFocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    shown.value = false;
    addTearDown(() => shown.value = true);
    // Closed at once: a pump would first let the waiting change run.
    tester.binding.buildOwner!
      ..buildScope(tester.binding.rootElement!)
      ..finalizeTree();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(ArrowGroup), findsNothing);
  });
}

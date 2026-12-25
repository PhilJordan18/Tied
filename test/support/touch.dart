import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Everything on screen that can be tapped: its name and its area, in logical
/// pixels. `androidTapTargetGuideline` skips what touches the edge of the
/// window, such as the bottom bar; this does not.
List<({String label, Rect rect})> touchAreas(WidgetTester tester) {
  final found = <({String label, Rect rect})>[];
  void visit(SemanticsNode node, Matrix4 parent) {
    final here = node.transform == null
        ? parent
        : parent.multiplied(node.transform!);
    final data = node.getSemanticsData();
    if (!node.isMergedIntoParent &&
        !data.flagsCollection.isHidden &&
        data.hasAction(SemanticsAction.tap)) {
      found.add((
        label: data.label.isEmpty ? data.tooltip : data.label,
        rect: MatrixUtils.transformRect(here, node.rect),
      ));
    }
    node.visitChildren((child) {
      visit(child, here);
      return true;
    });
  }

  final view = tester.binding.renderViews.single;
  visit(
    view.owner!.semanticsOwner!.rootSemanticsNode!,
    Matrix4.diagonal3Values(
      1 / tester.view.devicePixelRatio,
      1 / tester.view.devicePixelRatio,
      1,
    ),
  );
  return found;
}

/// The areas under 48 by 48, and the pairs that share some surface.
List<String> touchProblems(WidgetTester tester) {
  final areas = touchAreas(tester);
  return [
    for (final (:label, :rect) in areas)
      if (rect.width < 47.99 || rect.height < 47.99)
        '"$label" is ${rect.width.toStringAsFixed(1)} × '
            '${rect.height.toStringAsFixed(1)}',
    for (final (i, a) in areas.indexed)
      for (final b in areas.skip(i + 1))
        if (a.rect.deflate(0.01).overlaps(b.rect.deflate(0.01)))
          '"${a.label}" and "${b.label}" overlap',
  ];
}

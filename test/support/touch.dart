import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Everything on screen that can be tapped: its name and its area, in logical
/// pixels. `androidTapTargetGuideline` skips what touches the edge of the
/// window, such as the bottom bar; this does not.
///
/// `cut` is what scrolls around it, whose edge can hide a part of it.
List<({String label, Rect rect, Rect? cut})> touchAreas(WidgetTester tester) {
  final found = <({String label, Rect rect, Rect? cut})>[];
  void visit(SemanticsNode node, Matrix4 parent, Rect? cut) {
    final here = node.transform == null
        ? parent
        : parent.multiplied(node.transform!);
    final data = node.getSemanticsData();
    final rect = MatrixUtils.transformRect(here, node.rect);
    if (!node.isMergedIntoParent &&
        !data.flagsCollection.isHidden &&
        data.hasAction(SemanticsAction.tap)) {
      found.add((
        label: data.label.isEmpty ? data.tooltip : data.label,
        rect: rect,
        cut: cut,
      ));
    }
    node.visitChildren((child) {
      visit(
        child,
        here,
        data.flagsCollection.hasImplicitScrolling ? rect : cut,
      );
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
    null,
  );
  return found;
}

/// The areas under 48 by 48, and the pairs that share some surface. One that a
/// list hides in part, at its edge, is whole once scrolled.
List<String> touchProblems(WidgetTester tester) {
  final areas = touchAreas(tester);
  return [
    for (final (:label, :rect, :cut) in areas)
      if (rect.width < 47.99 &&
              !(cut != null &&
                  (rect.left <= cut.left || rect.right >= cut.right)) ||
          rect.height < 47.99 &&
              !(cut != null &&
                  (rect.top <= cut.top || rect.bottom >= cut.bottom)))
        '"$label" is ${rect.width.toStringAsFixed(1)} × '
            '${rect.height.toStringAsFixed(1)}',
    for (final (i, a) in areas.indexed)
      for (final b in areas.skip(i + 1))
        if (a.rect.deflate(0.01).overlaps(b.rect.deflate(0.01)))
          '"${a.label}" and "${b.label}" overlap',
  ];
}

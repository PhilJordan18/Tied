import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'contrast.dart';

/// The texts on screen under 4.5 to 1.
///
/// `textContrastGuideline` guesses the colour of the letters from the pixels,
/// and small letters are drawn thinner on Linux than on a Mac: it finds 1.5
/// there where the pair is above 4.5. Here the letters have the colour the
/// text was given, and the ground is the most frequent colour around them.
///
/// Left out: icons, and what is disabled, as WCAG does.
Future<List<String>> readingProblems(WidgetTester tester) async {
  final view = tester.binding.renderViews.first;
  final layer = view.debugLayer! as OffsetLayer;
  final scale = 1 / tester.view.devicePixelRatio;
  final (pixels, width, height) = (await tester.runAsync(() async {
    final image = await layer.toImage(view.paintBounds, pixelRatio: scale);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final result = (data!, image.width, image.height);
    image.dispose();
    return result;
  }))!;

  final problems = <String>[];
  var measured = 0;
  for (final element in find.byType(RichText).hitTestable().evaluate()) {
    if (_disabled(element)) continue;
    final paragraph = element.renderObject! as RenderParagraph;
    final area = MatrixUtils.transformRect(
      paragraph.getTransformTo(null),
      Offset.zero & paragraph.size,
    );
    final counts = <int, int>{};
    for (var y = (area.top * scale).floor(); y < area.bottom * scale; y++) {
      for (var x = (area.left * scale).floor(); x < area.right * scale; x++) {
        if (x < 0 || y < 0 || x >= width || y >= height) continue;
        final pixel = pixels.getUint32((y * width + x) * 4);
        counts[pixel] = (counts[pixel] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) continue;
    final most = counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    final ground = Color(0xFF000000 | (most >> 8));

    paragraph.text.visitChildren((span) {
      if (span is! TextSpan || (span.text ?? '').trim().isEmpty) return true;
      final style = span.style ?? paragraph.text.style;
      if (style?.fontFamily?.contains('Icons') ?? false) return true;
      final ink = Color.alphaBlend(style?.color ?? Colors.black, ground);
      measured++;
      final ratio = contrast(ink, ground);
      if (ratio < 4.5) {
        problems.add('"${span.text}" is ${ratio.toStringAsFixed(2)} to 1');
      }
      return true;
    });
  }
  expect(measured, isPositive, reason: 'no text was found');
  return problems;
}

bool _disabled(Element element) {
  var disabled = false;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is ButtonStyleButton && !widget.enabled ||
        widget is Semantics && widget.properties.enabled == false) {
      disabled = true;
    }
    return !disabled;
  });
  return disabled;
}

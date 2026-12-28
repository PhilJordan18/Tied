import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Several buttons that are one stop for Tab: the arrows move the focus among
/// them, and choose nothing.
class ArrowGroup extends StatefulWidget {
  const ArrowGroup({
    super.key,
    required this.label,
    required this.count,
    required this.chosen,
    required this.builder,
  });

  /// The name of the group, for a screen reader.
  final String label;
  final int count;

  /// Where Tab enters.
  final int chosen;

  /// Each button takes the focus node of its place.
  final Widget Function(BuildContext context, List<FocusNode> nodes) builder;

  @override
  State<ArrowGroup> createState() => _ArrowGroupState();
}

class _ArrowGroupState extends State<ArrowGroup> {
  late final _nodes = [
    for (var i = 0; i < widget.count; i++)
      FocusNode(debugLabel: 'choice-$i')..addListener(_later),
  ];

  @override
  void initState() {
    super.initState();
    _oneStop();
  }

  @override
  void didUpdateWidget(ArrowGroup old) {
    super.didUpdateWidget(old);
    _oneStop();
  }

  @override
  void dispose() {
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  /// Not at once: the focus manager is still going through the nodes it tells,
  /// and changing another one then makes it stop there.
  void _later() => scheduleMicrotask(() {
    if (mounted) _oneStop();
  });

  void _oneStop() {
    final at = _nodes.indexWhere((node) => node.hasFocus);
    for (final (i, node) in _nodes.indexed) {
      node.skipTraversal = i != (at < 0 ? widget.chosen : at);
    }
  }

  void _move(int step) {
    final at = _nodes.indexWhere((node) => node.hasFocus);
    if (at < 0) return;
    final next = _nodes[(at + step).clamp(0, widget.count - 1)]..requestFocus();
    if (next.context case final place?) {
      Scrollable.ensureVisible(
        place,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ).ignore();
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
    },
    child: Semantics(
      container: true,
      explicitChildNodes: true,
      label: widget.label,
      child: widget.builder(context, _nodes),
    ),
  );
}

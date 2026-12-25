import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/tied_focus_ring.dart';
import '../theme/tied_theme.dart';
import '../theme/tied_tokens.dart';

/// Episodes in one row that slides, a range of them joined as one ribbon (#49).
/// It knows neither who watched them nor what is done with the choice.
///
/// One stop of the Tab key; the arrow keys go along it, Page Up and Page Down
/// by ten, Home and End to its ends. Nothing needs a drag.
class EpisodeStrip extends StatefulWidget {
  const EpisodeStrip({
    super.key,
    required this.label,
    required this.count,
    required this.number,
    required this.spoken,
    required this.seen,
    required this.from,
    required this.to,
    required this.start,
    required this.edge,
    required this.onPick,
  });

  /// The name of the row, for a screen reader.
  final String label;
  final int count;

  /// What is written on an episode, by its place in the row, and what is said.
  final int Function(int index) number;
  final String Function(int index) spoken;
  final bool Function(int index) seen;

  /// The range, by place. An end may be out of the row, before or after it.
  final int from;
  final int to;

  /// The place it opens at, read once: another row needs another key.
  final int start;

  /// Kept free at both ends of the row, which slides under it.
  final double edge;

  /// Null while nothing can be chosen.
  final ValueChanged<int>? onPick;

  @override
  State<EpisodeStrip> createState() => _EpisodeStripState();
}

class _EpisodeStripState extends State<EpisodeStrip> {
  final Map<int, FocusNode> _nodes = {};
  ScrollController? _scroll;

  /// Where the Tab key enters the row.
  late int _active = widget.start;

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    _scroll?.dispose();
    super.dispose();
  }

  /// Grows with the text, up to what a phone can show several of.
  double get _extent =>
      52 +
      24 *
          (MediaQuery.textScalerOf(context).scale(16) / 16 - 1).clamp(0.0, 1.0);

  void _move(int step) {
    final focused = _nodes.entries.where((e) => e.value.hasFocus).firstOrNull;
    final at = focused?.key ?? _active;
    final next = math.max(0, math.min(at + step, widget.count - 1));
    if (next == at) return;
    final position = _scroll!.position;
    final left = widget.edge + next * _extent;
    // An episode is built only once it is in view.
    final least = left + _extent + widget.edge - position.viewportDimension;
    final most = math.max(left - widget.edge, least);
    position.jumpTo(
      math.max(
        0,
        math.min(
          math.max(least, math.min(position.pixels, most)),
          position.maxScrollExtent,
        ),
      ),
    );
    setState(() => _active = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nodes[next]?.requestFocus();
    });
  }

  /// The stop of the Tab key stays among the episodes in view.
  bool _onScrollEnd(ScrollEndNotification end) {
    final pixels = end.metrics.pixels - widget.edge;
    final first = math.max(0, (pixels / _extent).ceil());
    final after = ((pixels + end.metrics.viewportDimension) / _extent).floor();
    final last = math.max(first, math.min(after, widget.count) - 1);
    final active = math.min(math.max(_active, first), last);
    if (active != _active) setState(() => _active = active);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final extent = _extent;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scroll = _scroll ??= ScrollController(
          initialScrollOffset: math.max(
            0,
            math.min(
              // One before it: where they were.
              (widget.start - 1) * extent,
              widget.count * extent + 2 * widget.edge - constraints.maxWidth,
            ),
          ),
        );
        return Semantics(
          container: true,
          explicitChildNodes: true,
          label: widget.label,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                  _move(-1),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                  _move(1),
              const SingleActivator(LogicalKeyboardKey.pageUp): () =>
                  _move(-10),
              const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                  _move(10),
              const SingleActivator(LogicalKeyboardKey.home): () =>
                  _move(-widget.count),
              const SingleActivator(LogicalKeyboardKey.end): () =>
                  _move(widget.count),
            },
            child: SizedBox(
              height: extent,
              child: NotificationListener<ScrollEndNotification>(
                onNotification: _onScrollEnd,
                child: ScrollConfiguration(
                  // A mouse can drag it too.
                  behavior: ScrollConfiguration.of(context)
                      .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                  child: ListView.builder(
                    controller: scroll,
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: widget.edge),
                    itemExtent: extent,
                    itemCount: widget.count,
                    itemBuilder: (context, index) => _Episode(
                      key: ValueKey('episode-${widget.number(index)}'),
                      number: widget.number(index),
                      spoken: widget.spoken(index),
                      seen: widget.seen(index),
                      inside: index >= widget.from && index <= widget.to,
                      first: index == widget.from,
                      last: index == widget.to,
                      focusNode: (_nodes[index] ??= FocusNode())
                        ..skipTraversal = index != _active,
                      onTap: widget.onPick == null
                          ? null
                          : () {
                              setState(() => _active = index);
                              widget.onPick!(index);
                            },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Episode extends StatelessWidget {
  const _Episode({
    super.key,
    required this.number,
    required this.spoken,
    required this.seen,
    required this.inside,
    required this.first,
    required this.last,
    required this.focusNode,
    required this.onTap,
  });

  final int number;
  final String spoken;
  final bool seen;

  /// In the range, and at one of its ends.
  final bool inside;
  final bool first;
  final bool last;
  final FocusNode focusNode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = TiedTheme.of(context).palette;
    const round = Radius.circular(TiedRadii.card);
    final shape = RoundedRectangleBorder(
      borderRadius: inside
          ? BorderRadius.horizontal(
              left: first ? round : Radius.zero,
              right: last ? round : Radius.zero,
            )
          : const BorderRadius.all(round),
      side: inside || seen
          ? BorderSide.none
          : BorderSide(
              color: palette.onSurfaceMuted,
              width: TiedSizes.stateOutline,
            ),
    );
    final ink = inside
        ? palette.onAccent
        : seen
        ? palette.onSurfaceMuted
        : palette.onSurface;
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      selected: inside,
      label: spoken,
      excludeSemantics: true,
      onTap: onTap,
      child: TiedFocusRing(
        inside: true,
        color: inside ? palette.onAccent : null,
        // The whole width answers a touch; the range has no gap in it.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: inside ? 0 : 4),
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                // Between two pixels, the edges of two squares would let a thin
                // line through the ribbon.
                if (inside && !first)
                  Positioned(
                    left: -1,
                    top: 0,
                    bottom: 0,
                    width: 2,
                    child: ColoredBox(color: palette.accent),
                  ),
                Material(
                  color: inside
                      ? palette.accent
                      : seen
                      ? palette.surface
                      : palette.background,
                  shape: shape,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    focusNode: focusNode,
                    onTap: onTap,
                    child: EpisodeMark(
                      number: '$number',
                      seen: seen,
                      color: ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The number of an episode, over a tick once it is seen. It shrinks to fit
/// its square.
class EpisodeMark extends StatelessWidget {
  const EpisodeMark({
    super.key,
    required this.number,
    required this.seen,
    required this.color,
  });

  final String number;
  final bool seen;
  final Color color;

  @override
  Widget build(BuildContext context) => Center(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            number,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(height: 1.1, color: color),
          ),
          if (seen)
            Icon(Icons.check, size: 14, color: color, applyTextScaling: true),
        ],
      ),
    ),
  );
}

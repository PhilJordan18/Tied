import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/playlist_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';

/// Scrolls the page only when the row that holds [inside] is off the screen.
void revealIfHidden(BuildContext? inside) {
  if (inside == null || !inside.mounted) return;
  // Its place in the list, and not where it still slides from.
  final row = inside.findAncestorStateOfType<_SlideState>()?.context ?? inside;
  for (final policy in const [
    ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  ]) {
    Scrollable.ensureVisible(row, alignmentPolicy: policy).ignore();
  }
}

/// A title that waits: its name, and whether more than moves can be done.
typedef OrderRow = ({PlaylistEntry entry, String title, bool options});

/// The titles that wait, each with a handle that moves it (#39): by dragging,
/// or with the keyboard. Pressed, the handle opens the sheet of the title.
///
/// `ReorderableListView` scrolls only itself, and this list is one part of a
/// page that scrolls.
class RoomOrder extends StatefulWidget {
  const RoomOrder({
    super.key,
    required this.rows,
    required this.nodeOf,
    required this.enabled,
    required this.canMove,
    required this.onMove,
    required this.onPressed,
    required this.builder,
    this.above = 0,
  });

  final List<OrderRow> rows;

  /// How many titles are above these, frozen (#44): the ranks start after.
  final int above;

  /// The focus of the handle of an entry.
  final FocusNode Function(String id) nodeOf;
  final bool enabled;

  /// False while another change is sent.
  final bool Function() canMove;

  /// Called once, when a title is dropped at another place.
  final void Function(String id, String? afterId) onMove;
  final void Function(PlaylistEntry entry) onPressed;
  final Widget Function(OrderRow row, int rank, Widget handle, bool lifted)
  builder;

  @override
  State<RoomOrder> createState() => _RoomOrderState();
}

class _RoomOrderState extends State<RoomOrder> {
  static const _gap = TiedSpacing.sm;

  late final AppLifecycleListener _life;
  final Map<String, GlobalKey> _keys = {};
  Map<String, double> _heights = {};

  /// The title being moved, or null. A list that is read meanwhile waits: the
  /// page shows [_order].
  String? _lifted;
  List<OrderRow> _order = const [];

  /// With a finger or a mouse, and not with the keyboard.
  bool _dragging = false;
  double _finger = 0;
  double _grab = 0;

  /// From the place of the title in the list to where it is held.
  double _shift = 0;
  EdgeDraggingAutoScroller? _scroller;

  List<OrderRow> get _rows => _lifted == null ? widget.rows : _order;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onInactive: _cancel);
  }

  @override
  void didUpdateWidget(RoomOrder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _measure();
  }

  @override
  void dispose() {
    _life.dispose();
    _release();
    super.dispose();
  }

  RenderBox? _box(String id) =>
      _keys[id]?.currentContext?.findRenderObject() as RenderBox?;

  void _measure() => _heights = {
    for (final id in _keys.keys)
      if (_box(id) case final box? when box.hasSize) id: box.size.height,
  };

  void _lift(String id) {
    _measure();
    _order = [...widget.rows];
    _lifted = id;
    // A second finger, or a click elsewhere.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  void _release() {
    if (_lifted == null) return;
    _lifted = null;
    _dragging = false;
    _shift = 0;
    _scroller?.stopAutoScroll();
    _scroller = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) _cancel();
  }

  void _cancel() {
    if (_lifted == null || !mounted) return;
    _measure();
    setState(_release);
  }

  void _drop() {
    final id = _lifted;
    if (id == null) return;
    final at = _at(id);
    final moved = widget.rows.indexWhere((row) => row.entry.id == id) != at;
    final after = at == 0 ? null : _order[at - 1].entry.id;
    final keyboard = !_dragging;
    _measure();
    setState(_release);
    if (moved) {
      widget.onMove(id, after);
    } else if (keyboard) {
      _say(id);
    }
  }

  int _at(String id) => _order.indexWhere((row) => row.entry.id == id);

  void _place(String id, int to) {
    final row = _order.removeAt(_at(id));
    _order.insert(to, row);
  }

  static bool _isEnter(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter;

  void _say(String id, {bool pickedUp = false}) {
    final at = _at(id);
    // It has left the list meanwhile.
    if (at < 0) return;
    final labels = AppLocalizations.of(context);
    final say = pickedUp ? labels.orderPickedUp : labels.orderPosition;
    SemanticsService.sendAnnouncement(
      View.of(context),
      say(
        _order[at].title,
        widget.above + at + 1,
        widget.above + _order.length,
      ),
      Directionality.of(context),
    ).ignore();
  }

  void _onDragStart(String id, DragStartDetails details) {
    final box = _box(id);
    if (_lifted != null || !widget.canMove() || box == null) return;
    setState(() {
      _lift(id);
      _dragging = true;
      _finger = details.globalPosition.dy;
      _grab = _finger - box.localToGlobal(Offset.zero).dy;
    });
    _scroller = EdgeDraggingAutoScroller(
      Scrollable.of(context),
      velocityScalar: 50,
      onScrollViewScrolled: _follow,
    );
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    _finger = details.globalPosition.dy;
    _follow();
  }

  /// Puts the lifted title where it is held, also when the page scrolls under
  /// the finger. It passes a row once it covers half of it.
  void _follow() {
    final id = _lifted;
    if (id == null || !mounted) return;
    final list = context.findRenderObject()! as RenderBox;
    final others = [
      for (final row in _order)
        if (row.entry.id != id) _heights[row.entry.id]!,
    ];
    final total = others.fold(0.0, (sum, height) => sum + height + _gap);
    final top = (_finger - _grab - list.localToGlobal(Offset.zero).dy).clamp(
      0.0,
      total,
    );
    var to = 0;
    var place = 0.0;
    for (final height in others) {
      if (top <= place + (height + _gap) / 2) break;
      place += height + _gap;
      to++;
    }
    setState(() {
      _place(id, to);
      _shift = top - place;
    });
    _scroller?.startAutoScrollIfNecessary(
      Rect.fromCenter(
        center: list
            .localToGlobal(Offset(list.size.width / 2, 0))
            .translate(0, _finger - list.localToGlobal(Offset.zero).dy),
        width: 1,
        height: 96,
      ),
    );
  }

  KeyEventResult _onKey(String id, KeyEvent event) {
    if (event is KeyUpEvent || _dragging) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final space = key == LogicalKeyboardKey.space;
    if (_lifted == null) {
      if (!space) {
        // Held since the drop, Enter would open the sheet.
        return event is KeyRepeatEvent && _isEnter(key)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      if (event is KeyDownEvent && widget.canMove()) {
        setState(() => _lift(id));
        _say(id, pickedUp: true);
      }
      return KeyEventResult.handled;
    }
    final step = switch (key) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (step != 0) {
      _measure();
      setState(() => _place(id, (_at(id) + step).clamp(0, _order.length - 1)));
      _say(id);
      _reveal(id);
    } else if (key == LogicalKeyboardKey.escape) {
      _cancel();
      _order = [...widget.rows];
      _say(id);
      _reveal(id);
    } else if (space || _isEnter(key)) {
      if (event is KeyDownEvent) _drop();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _reveal(String id) => WidgetsBinding.instance.addPostFrameCallback((_) {
    revealIfHidden(_keys[id]?.currentContext);
  });

  Widget _handle(OrderRow row) {
    final labels = AppLocalizations.of(context);
    final id = row.entry.id;
    final lifted = id == _lifted;
    final drag = widget.enabled;
    final name = row.options
        ? labels.orderHandleOptions(row.title)
        : labels.orderHandle(row.title);
    return Listener(
      // The recognizer tells a cancelled drag as one that ends.
      onPointerCancel: (_) => _cancel(),
      child: GestureDetector(
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: drag ? (one) => _onDragStart(id, one) : null,
        onVerticalDragUpdate: drag ? _onDragUpdate : null,
        onVerticalDragEnd: drag ? (_) => _dragging ? _drop() : null : null,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) =>
              drag ? _onKey(id, event) : KeyEventResult.ignored,
          onFocusChange: (focused) {
            if (!focused && lifted && !_dragging) _cancel();
          },
          child: TiedFocusRing(
            color: lifted ? TiedTheme.of(context).palette.onAccent : null,
            // With a mouse only: a long press here starts a drag.
            child: Tooltip(
              message: name,
              excludeFromSemantics: true,
              triggerMode: TooltipTriggerMode.manual,
              child: IconButton(
                key: ValueKey('playlist-options-${row.entry.workId}'),
                focusNode: widget.nodeOf(id),
                mouseCursor: SystemMouseCursors.grab,
                color: lifted ? TiedTheme.of(context).palette.onAccent : null,
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                onPressed: drag
                    ? () {
                        if (_lifted == null) widget.onPressed(row.entry);
                      }
                    : null,
                icon: Icon(Icons.menu, semanticLabel: name),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    _keys.removeWhere((id, _) => rows.every((row) => row.entry.id != id));
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    double? top = 0;
    final children = <Widget>[];
    for (final (index, row) in rows.indexed) {
      final id = row.entry.id;
      final held = _dragging && id == _lifted;
      children.add(
        _Slide(
          key: _keys[id] ??= GlobalKey(),
          index: index,
          top: top,
          held: held ? _shift : null,
          still: still,
          child: Opacity(
            // No lower: these words are read to choose the place (4.5:1).
            opacity: _dragging && !held ? 0.75 : 1,
            child: widget.builder(
              row,
              widget.above + index + 1,
              _handle(row),
              id == _lifted,
            ),
          ),
        ),
      );
      final height = _heights[id];
      top = top == null || height == null ? null : top + height + _gap;
    }
    return _Rows(
      last: _lifted == null ? null : _at(_lifted!),
      spacing: _gap,
      children: children,
    );
  }
}

/// Slides its row from where it was to its new place, or keeps it in the hand.
class _Slide extends StatefulWidget {
  const _Slide({
    super.key,
    required this.index,
    required this.top,
    required this.held,
    required this.still,
    required this.child,
  });

  final int index;

  /// Of its place in the list, or null when it is not known yet.
  final double? top;

  /// How far from its place it is held, or null.
  final double? held;
  final bool still;
  final Widget child;

  @override
  State<_Slide> createState() => _SlideState();
}

class _SlideState extends State<_Slide> with SingleTickerProviderStateMixin {
  late final _way = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: 1,
  );
  double _from = 0;

  double get _offset =>
      widget.held ?? _from * (1 - Curves.easeOutCubic.transform(_way.value));

  @override
  void didUpdateWidget(_Slide old) {
    super.didUpdateWidget(old);
    if (widget.held != null) return;
    if (widget.index == old.index && old.held == null) return;
    final before = old.top, now = widget.top;
    if (widget.still || before == null || now == null) {
      _way.value = 1;
      return;
    }
    _from =
        before +
        (old.held ?? _from * (1 - Curves.easeOutCubic.transform(_way.value))) -
        now;
    _way.forward(from: 0);
  }

  @override
  void dispose() {
    _way.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _way,
    child: widget.child,
    builder: (context, child) => Transform.translate(
      offset: Offset(0, _offset),
      child: Transform.rotate(
        angle: widget.held == null || widget.still ? 0 : -0.021,
        child: child,
      ),
    ),
  );
}

/// A column that paints the row [last] over the others.
class _Rows extends Column {
  const _Rows({
    required this.last,
    required super.spacing,
    required super.children,
  }) : super(crossAxisAlignment: CrossAxisAlignment.stretch);

  final int? last;

  @override
  RenderFlex createRenderObject(BuildContext context) => _RenderRows(
    last,
    crossAxisAlignment: crossAxisAlignment,
    textDirection: getEffectiveTextDirection(context),
    spacing: spacing,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderRows renderObject) {
    super.updateRenderObject(context, renderObject);
    renderObject.last = last;
  }
}

class _RenderRows extends RenderFlex {
  _RenderRows(
    this._last, {
    required super.crossAxisAlignment,
    required super.textDirection,
    required super.spacing,
  }) : super(direction: Axis.vertical);

  int? _last;
  set last(int? value) {
    if (value == _last) return;
    _last = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    RenderBox? over;
    var index = 0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (index++ == _last) {
        over = child;
      } else {
        _paintRow(context, child, offset);
      }
    }
    if (over != null) _paintRow(context, over, offset);
  }

  void _paintRow(PaintingContext context, RenderBox row, Offset offset) =>
      context.paintChild(
        row,
        (row.parentData! as FlexParentData).offset + offset,
      );
}

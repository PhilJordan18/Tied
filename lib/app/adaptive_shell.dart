import 'dart:async' show scheduleMicrotask;
import 'dart:math' as math;
import 'dart:ui' show SemanticsAction, SemanticsActionEvent, SemanticsRole;

import 'package:flutter/gestures.dart'
    show GestureBinding, PointerDownEvent, PointerEvent;
import 'package:flutter/semantics.dart' show SemanticsBinding;
import 'package:flutter/services.dart' show HardwareKeyboard, KeyEvent;
import 'package:material_ui/material_ui.dart';

import '../theme/tied_focus_ring.dart';
import '../theme/tied_theme.dart';
import '../theme/tied_tokens.dart';
import 'app_routes.dart';
import '../l10n/app_localizations.dart';
import 'shell_strings.dart';
import 'width_class.dart';

/// The frame around every page: a bottom bar under 840, a labelled rail from
/// 840, the bell and the avatar that opens the profile. The layout follows the width
/// class alone; the page shown and its state are owned by the router.
class AdaptiveShell extends StatefulWidget {
  const AdaptiveShell({
    super.key,
    required this.labels,
    this.destinations = shownDestinations,
    required this.current,
    required this.profileCurrent,
    this.profileInitial = '',
    this.notificationsCurrent = false,
    this.unread = 0,
    this.address = '',
    required this.onDestination,
    required this.onProfile,
    required this.onNotifications,
    required this.child,
  });

  final AppLocalizations labels;
  final List<AppDestination> destinations;

  /// The destination being shown, or null on the profile pages and on the
  /// notifications.
  final AppDestination? current;

  /// Whether the profile, or one of its pages, is being shown.
  final bool profileCurrent;

  /// First letter of the person's name; empty while it is not known.
  final String profileInitial;

  /// Whether the notifications are being shown (#62).
  final bool notificationsCurrent;

  /// How many are unread.
  final int unread;

  /// The address of the page: another one is another page.
  final String address;
  final ValueChanged<AppDestination> onDestination;
  final VoidCallback onProfile;
  final VoidCallback onNotifications;
  final Widget child;

  /// Width of the rail.
  static const double railWidth = 220;

  @override
  State<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends State<AdaptiveShell> {
  // The focus nodes outlive the bar and the rail, so keyboard focus can be
  // given back to the same destination when the layout switches.
  late final Map<AppDestination, FocusNode> _destinationNodes = {
    for (final destination in widget.destinations)
      destination: FocusNode(debugLabel: 'nav-${destination.name}'),
  };
  final FocusNode _bellNode = FocusNode(debugLabel: 'nav-notifications');
  final FocusNode _profileNode = FocusNode(debugLabel: 'nav-profile');

  // Marks the page area, to list what can take focus inside it.
  final FocusNode _contentNode = FocusNode(
    debugLabel: 'shell-content',
    canRequestFocus: false,
    skipTraversal: true,
  );

  bool? _usedRail;

  /// Whether Tab has already been used in the frame.
  bool _keyboardUsed = false;

  /// Whether the last thing used was a finger, a mouse or a screen reader,
  /// and not the keyboard.
  bool _pointer = false;

  /// The pages left with the keyboard, and the control that was used there.
  /// Flutter remembers it too, but not when the next page is in another tab.
  /// Coming back to one forgets it, and those left after it (#226).
  final List<({String address, FocusNode control})> _left = [];

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) _pointer = true;
  }

  void _onScreenReader(SemanticsActionEvent event) {
    if (event.type == SemanticsAction.tap) _pointer = true;
  }

  bool _onKey(KeyEvent event) => _pointer = false;

  @override
  void initState() {
    super.initState();
    // On the whole window: a page can cover this frame.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    SemanticsBinding.instance.addSemanticsActionListener(_onScreenReader);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void didUpdateWidget(AdaptiveShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.address == oldWidget.address) return;
    if (!_pointer) return _keepControl(oldWidget.address);
    _left.clear();
    // Flutter gives the focus back to the control a page had when it was left.
    // That is where a person with a keyboard was; a ring would come from
    // nowhere for one who changed page in another way (#226).
    _forgetControl();
    // Flutter moves the focus after the frame.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => scheduleMicrotask(() {
        if (mounted && _pointer) _forgetControl();
      }),
    );
  }

  void _keepControl(String address) {
    final back = _left.indexWhere((page) => page.address == widget.address);
    if (back >= 0) {
      final control = _left[back].control;
      _left.removeRange(back, _left.length);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => scheduleMicrotask(() {
          // Only if nothing in the page took the focus, and the control is on
          // screen.
          if (mounted &&
              !_pointer &&
              _focusInPage == null &&
              (ModalRoute.of(context)?.isCurrent ?? true) &&
              _contentStops().contains(control)) {
            control.requestFocus();
          }
        }),
      );
      return;
    }
    final control = _focusInPage;
    if (control != null) _left.add((address: address, control: control));
  }

  /// The control of the page that has the focus, if one has it.
  FocusNode? get _focusInPage {
    final current = FocusManager.instance.primaryFocus;
    return current is! FocusScopeNode &&
            _contentNode.descendants.contains(current)
        ? current
        : null;
  }

  /// Takes the focus from a control of the page or of the navigation. A page
  /// that opens on a field gives it the focus after this.
  void _forgetControl() {
    final current = FocusManager.instance.primaryFocus;
    final ours = [
      ..._destinationNodes.values,
      _bellNode,
      _profileNode,
      ..._contentNode.descendants,
    ];
    if (current is! FocusScopeNode && ours.contains(current)) {
      current!.unfocus();
    }
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    SemanticsBinding.instance.removeSemanticsActionListener(_onScreenReader);
    HardwareKeyboard.instance.removeHandler(_onKey);
    for (final node in _destinationNodes.values) {
      node.dispose();
    }
    _bellNode.dispose();
    _profileNode.dispose();
    _contentNode.dispose();
    super.dispose();
  }

  /// What can take focus in the page on screen, in reading order. Left out:
  /// the pages kept alive by the other branches, which are off stage, and
  /// those under this one, which are hidden but not off stage (#10).
  ///
  /// Where a page has put the focus itself, such as a title after an action,
  /// Tab may not stop; it is counted while the focus is there, so that Tab
  /// goes on from it.
  List<FocusNode> _contentStops() {
    bool onStage(FocusNode node) {
      final context = node.context;
      if (context == null) return false;
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
      var visible = true;
      context.visitAncestorElements((element) {
        final widget = element.widget;
        if (widget is Offstage && widget.offstage) visible = false;
        return visible && widget is! AdaptiveShell;
      });
      return visible;
    }

    final current = FocusManager.instance.primaryFocus;
    final stops = {
      ..._contentNode.traversalDescendants,
      if (_contentNode.descendants.contains(current)) current!,
    }.where((node) => node is! FocusScopeNode && onStage(node)).toList();
    if (stops.length < 2) return stops;
    return ReadingOrderTraversalPolicy()
        .sortDescendants(stops, stops.first)
        .toList();
  }

  /// Tab order of the whole frame, in reading order: the rail, then the
  /// page; or the bell, the avatar, the page, then the bottom bar.
  ///
  /// Each page lives in the focus scope of its own navigator, and Tab does
  /// not leave a scope by itself: without this, the keyboard would never
  /// reach the bar or the rail from a page.
  ///
  /// A page just opened has no focused control yet: Tab enters it, and
  /// Shift+Tab goes to the profile button, just before it (#10). Only the
  /// first Tab in the app starts from the navigation.
  void _moveFocus({required bool forward}) {
    final destinations = _destinationNodes.values;
    final page = _contentStops();
    final order = _usedRail ?? false
        ? [...destinations, _bellNode, _profileNode, ...page]
        : [_bellNode, _profileNode, ...page, ...destinations];
    final current = FocusManager.instance.primaryFocus!;
    var at = order.indexOf(current);
    if (at < 0 && _keyboardUsed) {
      at = order.indexOf(_profileNode) + (forward ? 0 : 1);
    }
    _keyboardUsed = true;
    final next = forward
        ? (at + 1) % order.length
        : (at <= 0 ? order.length - 1 : at - 1);
    final node = order[next];
    // A control of the navigation is forgotten once left. When a page closes,
    // Flutter gives the focus to the last control it remembers: the one that
    // opened the page, not the last one passed on the way (#226).
    if (order.contains(current) && !page.contains(current)) {
      current.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    }
    node.requestFocus();
    final context = node.context;
    if (context != null) {
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: forward
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    }
  }

  void _keepFocusAcross(bool usesRail) {
    final before = _usedRail;
    _usedRail = usesRail;
    if (before == null || before == usesRail) return;
    for (final node in [..._destinationNodes.values, _bellNode, _profileNode]) {
      if (node.hasPrimaryFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) node.requestFocus();
        });
        return;
      }
    }
  }

  /// Runs [action] for the control of [node]. Opening a page moves focus to
  /// that page; when the control was operated from the keyboard, focus is
  /// given back to it, so the person keeps their place in the navigation.
  void _activate(FocusNode node, VoidCallback action) {
    final hadFocus = node.hasPrimaryFocus;
    // A destination starts again from there: nothing to come back to (#226).
    _left.clear();
    action();
    if (!hadFocus) return;
    // After the page has given its own focus: the search gives it to the
    // result that was opened (#226).
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => scheduleMicrotask(() {
        if (mounted) node.requestFocus();
      }),
    );
  }

  void _openDestination(AppDestination destination) => _activate(
    _destinationNodes[destination]!,
    () => widget.onDestination(destination),
  );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final widthClass = WidthClass.of(
      media.size.width,
      textScale: media.textScaler.scale(100) / 100,
    );
    _keepFocusAcross(widthClass.usesRail);

    final scheme = Theme.of(context).colorScheme;
    final avatar = _AvatarButton(
      label: widget.labels.shellProfileAndSettings,
      initial: widget.profileInitial,
      selected: widget.profileCurrent,
      showLabel: widthClass == WidthClass.large,
      focusNode: _profileNode,
      onTap: () => _activate(_profileNode, widget.onProfile),
    );

    final bell = _BellButton(
      labels: widget.labels,
      selected: widget.notificationsCurrent,
      // The page says it itself.
      unread: widget.notificationsCurrent ? 0 : widget.unread,
      rail: widthClass.usesRail,
      focusNode: _bellNode,
      onTap: () => _activate(_bellNode, widget.onNotifications),
    );

    final page = Focus(focusNode: _contentNode, child: widget.child);

    final Widget body;
    if (widthClass.usesRail) {
      body = Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: widthClass == WidthClass.large
                ? WidthClass.largeCap
                : double.infinity,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Rail(
                labels: widget.labels,
                current: widget.current,
                nodes: _destinationNodes,
                onDestination: _openDestination,
                bell: bell,
                avatar: avatar,
              ),
              Expanded(child: page),
            ],
          ),
        ),
      );
    } else {
      body = Column(
        children: [
          _TopBar(labels: widget.labels, bell: bell, avatar: avatar),
          Expanded(
            child: widthClass == WidthClass.medium
                ? Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: WidthClass.mediumContent,
                      ),
                      child: page,
                    ),
                  )
                : page,
          ),
          _BottomBar(
            labels: widget.labels,
            current: widget.current,
            nodes: _destinationNodes,
            onDestination: _openDestination,
          ),
        ],
      );
    }

    return Actions(
      actions: {
        NextFocusIntent: CallbackAction<NextFocusIntent>(
          onInvoke: (_) => _moveFocus(forward: true),
        ),
        PreviousFocusIntent: CallbackAction<PreviousFocusIntent>(
          onInvoke: (_) => _moveFocus(forward: false),
        ),
      },
      // Inside the actions: when a page closes, the focus falls back here and
      // Tab still means the order above.
      child: FocusScope(
        debugLabel: 'shell',
        child: Scaffold(
          backgroundColor: scheme.surface,
          // The bar paints under the home indicator; its items stay above it.
          body: SafeArea(bottom: widthClass.usesRail, child: body),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.labels,
    required this.bell,
    required this.avatar,
  });

  final AppLocalizations labels;
  final Widget bell;
  final Widget avatar;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        TiedSpacing.lg,
        TiedSpacing.sm,
        TiedSpacing.sm,
        TiedSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(child: _Wordmark(labels: labels)),
          bell,
          avatar,
        ],
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark({required this.labels});

  final AppLocalizations labels;

  @override
  Widget build(BuildContext context) {
    return Text(
      labels.appName.toUpperCase(),
      semanticsLabel: labels.appName,
      style: Theme.of(context).textTheme.titleLarge,
    );
  }
}

TextStyle _navStyle(BuildContext context, Color color) =>
    TiedTheme.of(context).overline.copyWith(fontSize: 16, color: color);

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.labels,
    required this.current,
    required this.nodes,
    required this.onDestination,
  });

  final AppLocalizations labels;
  final AppDestination? current;
  final Map<AppDestination, FocusNode> nodes;
  final ValueChanged<AppDestination> onDestination;

  static const double _cellPadding = 2 * TiedSpacing.xs;

  /// Width of each label on one line, with the padding of its cell.
  List<double> _cellWidths(BuildContext context) {
    final style = _navStyle(context, Theme.of(context).colorScheme.primary);
    final scaler = MediaQuery.textScalerOf(context);
    return [
      for (final destination in nodes.keys)
        _lineWidth(
              labels.destination(destination).toUpperCase(),
              style,
              scaler,
              Directionality.of(context),
            ) +
            _cellPadding,
    ];
  }

  static double _lineWidth(
    String text,
    TextStyle style,
    TextScaler scaler,
    TextDirection direction,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget item(AppDestination destination, int flex) => Expanded(
      flex: flex,
      child: _NavItem(
        id: destination.name,
        label: labels.destination(destination),
        selected: destination == current,
        rail: false,
        focusNode: nodes[destination]!,
        onTap: () => onDestination(destination),
      ),
    );
    final destinations = nodes.keys.toList();
    Widget row(Iterable<AppDestination> destinations, [List<int>? flex]) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, destination) in destinations.indexed)
          item(destination, flex?[i] ?? 1),
      ],
    );

    return Semantics(
      container: true,
      explicitChildNodes: true,
      role: SemanticsRole.navigation,
      label: labels.shellNavigation,
      child: Material(
        key: const ValueKey('shell-bar'),
        color: scheme.surfaceContainer,
        child: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Labels are never cut. Equal cells when every label fits in
              // one; cells as wide as their labels when only the sum
              // fits; two rows of two, then one destination per row.
              final cells = _cellWidths(context);
              final width = constraints.maxWidth;
              if (cells.every((cell) => cell <= width / cells.length)) {
                return row(destinations);
              }
              if (cells.fold(0.0, (sum, cell) => sum + cell) <= width) {
                return row(destinations, [
                  for (final cell in cells) cell.round(),
                ]);
              }
              if (cells.every((cell) => cell <= width / 2)) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    row(destinations.take(2)),
                    row(destinations.skip(2)),
                  ],
                );
              }
              // The largest accessibility sizes: one destination per row.
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final destination in destinations)
                    _NavItem(
                      id: destination.name,
                      label: labels.destination(destination),
                      selected: destination == current,
                      rail: false,
                      focusNode: nodes[destination]!,
                      onTap: () => onDestination(destination),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.labels,
    required this.current,
    required this.nodes,
    required this.onDestination,
    required this.bell,
    required this.avatar,
  });

  final AppLocalizations labels;
  final AppDestination? current;
  final Map<AppDestination, FocusNode> nodes;
  final ValueChanged<AppDestination> onDestination;
  final Widget bell;
  final Widget avatar;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      role: SemanticsRole.navigation,
      label: labels.shellNavigation,
      child: Material(
        key: const ValueKey('shell-rail'),
        color: scheme.surfaceContainer,
        child: SizedBox(
          // The rail grows with the text before "Notifications" and its count
          // would be cut in two.
          width:
              AdaptiveShell.railWidth *
              math.max(1, MediaQuery.textScalerOf(context).scale(100) / 125),
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: const EdgeInsets.all(TiedSpacing.md),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 2 * TiedSpacing.md,
                ),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(TiedSpacing.sm),
                        child: _Wordmark(labels: labels),
                      ),
                      const SizedBox(height: TiedSpacing.lg),
                      for (final destination in nodes.keys) ...[
                        _NavItem(
                          id: destination.name,
                          label: labels.destination(destination),
                          selected: destination == current,
                          rail: true,
                          focusNode: nodes[destination]!,
                          onTap: () => onDestination(destination),
                        ),
                        const SizedBox(height: TiedSpacing.sm),
                      ],
                      const Spacer(),
                      const SizedBox(height: TiedSpacing.lg),
                      bell,
                      const SizedBox(height: TiedSpacing.sm),
                      Align(alignment: Alignment.centerLeft, child: avatar),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One destination. The current one is told without colour: a bar under the
/// label in the bottom bar, a filled row in the rail, and the selected state
/// for assistive technology.
class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.id,
    required this.label,
    required this.selected,
    required this.rail,
    required this.focusNode,
    required this.onTap,
  });

  final String id;
  final String label;
  final bool selected;
  final bool rail;
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final Color textColor;
    final Widget content;
    if (rail) {
      textColor = selected ? scheme.onPrimary : scheme.onSurfaceVariant;
      content = Container(
        constraints: const BoxConstraints(minHeight: TiedSizes.button),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(
          horizontal: TiedSpacing.md,
          vertical: TiedSpacing.sm,
        ),
        child: Text(label.toUpperCase(), style: _navStyle(context, textColor)),
      );
    } else {
      textColor = selected ? scheme.primary : scheme.onSurfaceVariant;
      content = Container(
        key: ValueKey('nav-indicator-$id'),
        constraints: const BoxConstraints(minHeight: TiedSizes.button),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(
          horizontal: TiedSpacing.xs,
          vertical: TiedSpacing.sm,
        ),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              // Same width in both states, so the label does not move.
              color: selected ? scheme.primary : TiedColors.none,
              width: TiedSizes.focusRingWidth,
            ),
          ),
        ),
        child: Text(
          label.toUpperCase(),
          textAlign: TextAlign.center,
          style: _navStyle(context, textColor),
        ),
      );
    }

    return _NavControl(
      focusNode: focusNode,
      label: label,
      selected: selected,
      radius: rail ? TiedRadii.control : 0,
      // Bar items touch the edges of the window.
      ringInside: !rail,
      onTap: onTap,
      child: Material(
        key: ValueKey('nav-$id'),
        color: rail && selected ? scheme.primary : TiedColors.none,
        borderRadius: rail ? BorderRadius.circular(TiedRadii.control) : null,
        clipBehavior: Clip.antiAlias,
        child: InkWell(focusNode: focusNode, onTap: onTap, child: content),
      ),
    );
  }
}

/// The avatar opens the profile. It shows the initial of the person, or an
/// icon while the name is not known. On the profile pages it carries a ring, so
/// the current place is told by a shape as well.
class _AvatarButton extends StatelessWidget {
  const _AvatarButton({
    required this.label,
    required this.initial,
    required this.selected,
    required this.showLabel,
    required this.focusNode,
    required this.onTap,
  });

  final String label;
  final String initial;
  final bool selected;
  final bool showLabel;
  final FocusNode focusNode;
  final VoidCallback onTap;

  static const double _disc = 38;
  static const double _ringGap = 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TiedTheme.of(context).palette;
    final disc = Container(
      key: const ValueKey('nav-profile-ring'),
      padding: const EdgeInsets.all(_ringGap),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          // Same width in both states, so the avatar does not move.
          color: selected ? theme.colorScheme.outline : TiedColors.none,
          width: TiedSizes.stateOutline,
        ),
      ),
      child: Container(
        width: _disc,
        height: _disc,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: palette.avatarFill,
        ),
        child: initial.isEmpty
            ? Icon(Icons.person_outline, size: 22, color: palette.onAvatar)
            : Text(
                initial,
                key: const ValueKey('nav-profile-initial'),
                // The disc has a fixed size; the label says the rest.
                textScaler: TextScaler.noScaling,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: palette.onAvatar,
                  fontSize: _disc * 0.46,
                  height: 1,
                ),
              ),
      ),
    );

    return _NavControl(
      focusNode: focusNode,
      label: label,
      selected: selected,
      radius: TiedSizes.button / 2,
      onTap: onTap,
      child: Material(
        key: const ValueKey('nav-profile'),
        color: TiedColors.none,
        borderRadius: BorderRadius.circular(TiedSizes.button / 2),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          focusNode: focusNode,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: TiedSizes.button,
              minHeight: TiedSizes.button,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                disc,
                if (showLabel) ...[
                  const SizedBox(width: TiedSpacing.sm),
                  Flexible(
                    child: Text(label, style: theme.textTheme.bodySmall),
                  ),
                  const SizedBox(width: TiedSpacing.sm),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The bell opens the notifications (#62). On their page it is told as the
/// others are: a ring beside the avatar, a filled row in the rail.
class _BellButton extends StatelessWidget {
  const _BellButton({
    required this.labels,
    required this.selected,
    required this.unread,
    required this.rail,
    required this.focusNode,
    required this.onTap,
  });

  final AppLocalizations labels;
  final bool selected;
  final int unread;
  final bool rail;
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = rail && selected ? scheme.onPrimary : scheme.onSurface;
    final icon = CustomPaint(
      size: const Size.square(22),
      painter: _BellPainter(ink),
    );
    final count = unread == 0
        ? null
        : Container(
            key: const ValueKey('nav-notifications-count'),
            constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: ShapeDecoration(
              color: scheme.primary,
              shape: const StadiumBorder(),
            ),
            child: Text(
              unread > 9 ? '9+' : '$unread',
              // It has its place beside the bell; the label says the rest.
              textScaler: TextScaler.noScaling,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                color: scheme.onPrimary,
                fontSize: 13,
                height: 20 / 13,
              ),
            ),
          );
    final radius = rail ? TiedRadii.control : TiedSizes.button / 2;

    return _NavControl(
      focusNode: focusNode,
      label: unread == 0
          ? labels.notificationsTitle
          : labels.notificationsBell(unread),
      selected: selected,
      radius: radius,
      onTap: onTap,
      child: Material(
        key: const ValueKey('nav-notifications'),
        color: rail && selected ? scheme.primary : TiedColors.none,
        borderRadius: BorderRadius.circular(radius),
        // Not cut to the circle: the count sits on its edge.
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          focusNode: focusNode,
          onTap: onTap,
          child: rail
              ? Container(
                  constraints: const BoxConstraints(
                    minHeight: TiedSizes.button,
                  ),
                  padding: const EdgeInsets.fromLTRB(
                    TiedSpacing.xs,
                    TiedSpacing.sm,
                    TiedSpacing.md,
                    TiedSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      SizedBox(width: 38, child: Center(child: icon)),
                      const SizedBox(width: TiedSpacing.sm),
                      Expanded(
                        child: Text(
                          labels.notificationsTitle,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: ink,
                            fontSize: TiedTypeScale.body,
                          ),
                        ),
                      ),
                      ?count,
                    ],
                  ),
                )
              : SizedBox.square(
                  dimension: TiedSizes.button,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: _AvatarButton._disc + 4,
                        height: _AvatarButton._disc + 4,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected ? ink : TiedColors.none,
                            width: TiedSizes.stateOutline,
                          ),
                        ),
                        child: icon,
                      ),
                      if (count != null)
                        Positioned(top: 0, right: 0, child: count),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// The bell of the mock-up, on 22 by 22.
class _BellPainter extends CustomPainter {
  const _BellPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..moveTo(4, 15.5)
      ..cubicTo(5.5, 14, 5.5, 12, 5.5, 9.5)
      ..arcToPoint(const Offset(16.5, 9.5), radius: const Radius.circular(5.5))
      ..cubicTo(16.5, 12, 16.5, 14, 18, 15.5)
      ..close()
      ..moveTo(9, 18.5)
      ..lineTo(13, 18.5),
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round,
  );

  @override
  bool shouldRepaint(_BellPainter old) => color != old.color;
}

/// One navigation control: a single semantic node (a button with its name,
/// its selected state and whether it has keyboard focus) and the focus ring.
///
/// The ring follows the focus node itself, which outlives the bar and the
/// rail, so it is still drawn after the layout switches.
class _NavControl extends StatefulWidget {
  const _NavControl({
    required this.focusNode,
    required this.label,
    required this.selected,
    required this.radius,
    this.ringInside = false,
    required this.onTap,
    required this.child,
  });

  final FocusNode focusNode;
  final String label;
  final bool selected;
  final double radius;
  final bool ringInside;
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_NavControl> createState() => _NavControlState();
}

class _NavControlState extends State<_NavControl> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onHighlightMode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightMode);
    super.dispose();
  }

  void _onHighlightMode(FocusHighlightMode mode) {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.focusNode,
      builder: (context, child) {
        final focused = widget.focusNode.hasFocus;
        final keyboard =
            FocusManager.instance.highlightMode ==
            FocusHighlightMode.traditional;
        return Semantics(
          container: true,
          button: true,
          selected: widget.selected,
          focusable: true,
          focused: focused,
          label: widget.label,
          onTap: widget.onTap,
          child: ExcludeSemantics(
            child: TiedFocusRingBox(
              visible: focused && keyboard,
              radius: widget.radius,
              inside: widget.ringInside,
              child: child!,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

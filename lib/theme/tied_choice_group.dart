import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'tied_focus_ring.dart';
import 'tied_theme.dart';
import 'tied_tokens.dart';

class _MoveSelectionIntent extends Intent {
  const _MoveSelectionIntent(this.step);

  final int step;
}

/// What one row of a [TiedChoiceGroup] shows and says.
class TiedChoice {
  const TiedChoice({
    required this.key,
    required this.name,
    this.description,
    this.leading,
    required this.semanticsLabel,
    this.semanticsAttributes = const [],
    this.enabled = true,
  });

  /// Key of the row, for tests.
  final Key key;
  final String name;
  final String? description;

  /// A picture of the choice, before its name.
  final Widget? leading;

  /// What a screen reader says for the row.
  final String semanticsLabel;

  /// Parts of [semanticsLabel] in another language than the interface, so
  /// that a screen reader says them with the right voice.
  final List<StringAttribute> semanticsAttributes;

  /// Whether the row can be chosen. Its [description] says why not.
  final bool enabled;
}

/// One radio group of rows: a single tab stop. Arrow keys move the selection
/// and apply it; Tab leaves the group. Choosing a row applies it at once.
///
/// The chosen row is told three ways that do not depend on colour: the radio
/// is checked, the row is outlined, and it carries the [activeLabel] tag, if
/// there is one.
class TiedChoiceGroup<T> extends StatefulWidget {
  const TiedChoiceGroup({
    super.key,
    required this.values,
    required this.selected,
    required this.onSelected,
    required this.choiceOf,
    required this.label,
    this.activeLabel,
    this.autofocus = false,
    required this.positionLabel,
  });

  final List<T> values;
  final T selected;
  final ValueChanged<T> onSelected;
  final TiedChoice Function(T value) choiceOf;

  /// Accessible name of the group.
  final String label;

  /// Text of the tag on the chosen row.
  final String? activeLabel;

  /// Whether the choice has the focus when it appears.
  final bool autofocus;

  /// "2 of 3": the place of a row in the group, for a screen reader.
  final String Function(int index, int count) positionLabel;

  @override
  State<TiedChoiceGroup<T>> createState() => _TiedChoiceGroupState<T>();
}

class _TiedChoiceGroupState<T> extends State<TiedChoiceGroup<T>> {
  List<T> get _modes => widget.values;

  late final _rowKeys = {for (final mode in _modes) mode: GlobalKey()};

  bool _showFocus = false;

  void _move(int step) {
    var at = _modes.indexOf(widget.selected);
    do {
      at = (at + step) % _modes.length;
    } while (!widget.choiceOf(_modes[at]).enabled &&
        _modes[at] != widget.selected);
    final next = _modes[at];
    widget.onSelected(next);
    // The ring follows the selection: bring its row into view, as moving
    // focus would.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _rowKeys[next]?.currentContext;
      if (row == null) return;
      final box = row.findRenderObject();
      if (box == null) return;
      final scrollable = Scrollable.maybeOf(row);
      if (scrollable == null) return;
      // Both ends: wrapping round can put the row on either side.
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        scrollable.position.ensureVisible(box, alignmentPolicy: policy);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      // The rows carry the focus semantics, so a screen reader hears the
      // focused radio and not an unnamed group.
      includeFocusSemantics: false,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowDown): _MoveSelectionIntent(1),
        SingleActivator(LogicalKeyboardKey.arrowRight): _MoveSelectionIntent(1),
        SingleActivator(LogicalKeyboardKey.arrowUp): _MoveSelectionIntent(-1),
        SingleActivator(LogicalKeyboardKey.arrowLeft): _MoveSelectionIntent(-1),
      },
      actions: {
        _MoveSelectionIntent: CallbackAction<_MoveSelectionIntent>(
          onInvoke: (intent) {
            _move(intent.step);
            return null;
          },
        ),
      },
      onShowFocusHighlight: (show) => setState(() => _showFocus = show),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        role: SemanticsRole.radioGroup,
        label: widget.label,
        child: Column(
          children: [
            for (final mode in _modes) ...[
              if (mode != _modes.first) const SizedBox(height: TiedSpacing.sm),
              TiedFocusRingBox(
                key: _rowKeys[mode],
                visible: _showFocus && mode == widget.selected,
                radius: TiedRadii.card,
                child: _ChoiceRow(
                  choice: widget.choiceOf(mode),
                  activeLabel: widget.activeLabel,
                  position: widget.positionLabel(
                    _modes.indexOf(mode) + 1,
                    _modes.length,
                  ),
                  selected: mode == widget.selected,
                  focused: _showFocus && mode == widget.selected,
                  onTap: () => widget.onSelected(mode),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.choice,
    required this.activeLabel,
    required this.position,
    required this.selected,
    required this.focused,
    required this.onTap,
  });

  /// Above this text scale the active tag moves under the description, so
  /// the name keeps the width of the row.
  static const double _stackTagAbove = 1.3;

  final TiedChoice choice;
  final String? activeLabel;
  final String position;
  final bool selected;
  final bool focused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tied = TiedTheme.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(TiedRadii.card),
      side: BorderSide(
        // Same width in both states, so the row does not move when chosen.
        color: selected ? scheme.outline : scheme.surfaceContainer,
        width: TiedSizes.stateOutline,
      ),
    );
    final onTap = choice.enabled ? this.onTap : null;
    final tag = activeLabel == null || !selected
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(
              horizontal: TiedSpacing.sm,
              vertical: TiedSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(TiedSpacing.sm),
            ),
            child: Text(activeLabel!, style: tied.tag),
          );
    final stackTag = MediaQuery.textScalerOf(context).scale(1) > _stackTagAbove;
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: selected,
      enabled: choice.enabled ? null : false,
      focusable: selected,
      focused: focused,
      attributedLabel: AttributedString(
        choice.semanticsLabel,
        attributes: choice.semanticsAttributes,
      ),
      value: position,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          key: choice.key,
          color: scheme.surfaceContainer,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            canRequestFocus: false,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: TiedSizes.selectorRow,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: TiedSpacing.md,
                  vertical: TiedSpacing.sm,
                ),
                child: Row(
                  children: [
                    if (choice.leading != null) ...[
                      choice.leading!,
                      const SizedBox(width: TiedSpacing.md),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(choice.name, style: theme.textTheme.titleMedium),
                          if (choice.description != null)
                            Text(
                              choice.description!,
                              style: theme.textTheme.bodySmall,
                            ),
                          if (stackTag && tag != null) ...[
                            const SizedBox(height: TiedSpacing.xs),
                            tag,
                          ],
                        ],
                      ),
                    ),
                    if (!stackTag && tag != null) ...[
                      const SizedBox(width: TiedSpacing.sm),
                      tag,
                    ],
                    if (choice.enabled) ...[
                      const SizedBox(width: TiedSpacing.md),
                      _RadioMark(selected: selected),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RadioMark extends StatelessWidget {
  const _RadioMark({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? scheme.primary : scheme.outline,
          width: TiedSizes.stateOutline,
        ),
      ),
      child: selected
          ? Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.primary,
              ),
            )
          : null,
    );
  }
}

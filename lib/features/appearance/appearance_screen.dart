import 'dart:ui' show SemanticsRole;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/appearance_mode.dart';
import '../../theme/appearance_mode_provider.dart';
import '../../theme/preview/preview_widgets.dart';
import '../../theme/tied_focus_ring.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import 'appearance_labels.dart';

/// The appearance selector: a preview block, then one radio group of the
/// seven modes. Choosing a row applies the mode at once and saves it; there
/// is no Apply step.
///
/// It is the content of a page: the host provides the `Scaffold`, the back
/// control and the navigation.
class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key, required this.language});

  final AppearanceLanguage language;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppearanceLabels.of(language);
    final theme = Theme.of(context);
    final selected = ref.watch(appearanceModeProvider);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(TiedSpacing.lg),
        children: [
          Semantics(
            header: true,
            child: Text(
              labels.title.toUpperCase(),
              semanticsLabel: labels.title,
              style: theme.textTheme.headlineLarge,
            ),
          ),
          const SizedBox(height: TiedSpacing.xs),
          Text(
            labels.intro,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: TiedSpacing.lg),
          _Preview(labels: labels),
          const SizedBox(height: TiedSpacing.xl),
          Semantics(
            header: true,
            child: Text(
              labels.groupHeading.toUpperCase(),
              semanticsLabel: labels.groupHeading,
              style: theme.textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: TiedSpacing.md),
          _ModeGroup(
            labels: labels,
            selected: selected,
            onSelected: (mode) =>
                ref.read(appearanceModeProvider.notifier).select(mode),
          ),
          const SizedBox(height: TiedSpacing.lg),
          Text(
            labels.footer,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the pill, the two buttons and the avatars in the mode in use.
/// It is a picture, not controls: it takes no focus and no pointer.
class _Preview extends StatelessWidget {
  const _Preview({required this.labels});

  final AppearanceLabels labels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tied = TiedTheme.of(context);
    return Semantics(
      container: true,
      image: true,
      label: labels.previewSemantics,
      child: ExcludeSemantics(
        child: ExcludeFocus(
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.all(TiedSpacing.md),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(TiedRadii.hero),
                border: Border.all(
                  color: theme.colorScheme.outlineVariant,
                  width: TiedSizes.stateOutline,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          labels.previewHeading.toUpperCase(),
                          style: tied.overline.copyWith(
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: TiedSpacing.sm),
                      PreviewAvatarStack(
                        initials: const ['L', 'N', 'P'],
                        viewerIndex: 2,
                        ringColor: theme.colorScheme.surface,
                      ),
                    ],
                  ),
                  const SizedBox(height: TiedSpacing.md),
                  PreviewPill(label: labels.previewPill),
                  const SizedBox(height: TiedSpacing.md),
                  Wrap(
                    spacing: TiedSpacing.sm,
                    runSpacing: TiedSpacing.sm,
                    children: [
                      FilledButton(
                        onPressed: () {},
                        child: Text(labels.previewPrimaryAction),
                      ),
                      OutlinedButton(
                        onPressed: () {},
                        child: Text(labels.previewSecondaryAction),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MoveSelectionIntent extends Intent {
  const _MoveSelectionIntent(this.step);

  final int step;
}

/// One radio group: a single tab stop. Arrow keys move the selection and
/// apply it; Tab leaves the group.
class _ModeGroup extends StatefulWidget {
  const _ModeGroup({
    required this.labels,
    required this.selected,
    required this.onSelected,
  });

  final AppearanceLabels labels;
  final AppearanceMode selected;
  final ValueChanged<AppearanceMode> onSelected;

  @override
  State<_ModeGroup> createState() => _ModeGroupState();
}

class _ModeGroupState extends State<_ModeGroup> {
  static const _modes = AppearanceMode.values;

  final _rowKeys = {for (final mode in _modes) mode: GlobalKey()};

  bool _showFocus = false;

  void _move(int step) {
    final next = _modes[(widget.selected.index + step) % _modes.length];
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
        label: widget.labels.groupHeading,
        child: Column(
          children: [
            for (final mode in _modes) ...[
              if (mode != _modes.first) const SizedBox(height: TiedSpacing.sm),
              TiedFocusRingBox(
                key: _rowKeys[mode],
                visible: _showFocus && mode == widget.selected,
                radius: TiedRadii.card,
                child: _ModeRow(
                  mode: mode,
                  labels: widget.labels,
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

/// One mode. The active row is told three ways that do not depend on colour:
/// the radio is checked, the row is outlined, and it carries the "Actif" tag.
class _ModeRow extends StatelessWidget {
  const _ModeRow({
    required this.mode,
    required this.labels,
    required this.selected,
    required this.focused,
    required this.onTap,
  });

  /// Above this text scale the "Actif" tag moves under the description, so
  /// the name keeps the width of the row.
  static const double _stackTagAbove = 1.3;

  final AppearanceMode mode;
  final AppearanceLabels labels;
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
    final tag = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: TiedSpacing.sm,
        vertical: TiedSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(TiedSpacing.sm),
      ),
      child: Text(labels.active, style: tied.tag),
    );
    final stackTag = MediaQuery.textScalerOf(context).scale(1) > _stackTagAbove;
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: selected,
      focusable: selected,
      focused: focused,
      label: labels.rowLabel(mode),
      value: labels.position(mode.index + 1, AppearanceMode.values.length),
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          key: ValueKey('appearance-row-${mode.id}'),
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
                    _Swatch(mode: mode),
                    const SizedBox(width: TiedSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            labels.modeName(mode),
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            labels.modeDescription(mode),
                            style: theme.textTheme.bodySmall,
                          ),
                          if (selected && stackTag) ...[
                            const SizedBox(height: TiedSpacing.xs),
                            tag,
                          ],
                        ],
                      ),
                    ),
                    if (selected && !stackTag) ...[
                      const SizedBox(width: TiedSpacing.sm),
                      tag,
                    ],
                    const SizedBox(width: TiedSpacing.md),
                    _RadioMark(selected: selected),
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

/// A mode's own background, surface and accent, whatever mode is in use.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.mode});

  final AppearanceMode mode;

  @override
  Widget build(BuildContext context) {
    final own = TiedPalette.of(mode);
    return Container(
      width: 44,
      height: 44,
      padding: const EdgeInsets.all(6),
      alignment: Alignment.bottomLeft,
      decoration: BoxDecoration(
        color: own.background,
        borderRadius: BorderRadius.circular(TiedRadii.control),
        border: Border.all(color: own.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: own.surface,
              borderRadius: BorderRadius.circular(TiedSpacing.xs),
            ),
          ),
          const SizedBox(width: 4),
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: own.accent,
              shape: BoxShape.circle,
            ),
          ),
        ],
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

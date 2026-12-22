import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/appearance_mode.dart';
import '../../theme/appearance_mode_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/tied_choice_group.dart';
import '../../theme/tied_theme.dart';
import '../../theme/tied_tokens.dart';
import 'appearance_strings.dart';
import '../../components/member_avatars.dart';
import 'preview_widgets.dart';

/// The appearance selector: a preview block, then one radio group of the
/// seven modes. Choosing a row applies the mode at once and saves it; there
/// is no Apply step.
///
/// It is the content of a page: the host provides the `Scaffold`, the back
/// control and the navigation.
class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final selected = ref.watch(appearanceModeProvider);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(TiedSpacing.lg),
        children: [
          Semantics(
            header: true,
            child: Text(
              labels.appearanceTitle.toUpperCase(),
              semanticsLabel: labels.appearanceTitle,
              style: theme.textTheme.headlineLarge,
            ),
          ),
          const SizedBox(height: TiedSpacing.xs),
          Text(
            labels.appearanceIntro,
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
              labels.appearanceGroupHeading.toUpperCase(),
              semanticsLabel: labels.appearanceGroupHeading,
              style: theme.textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: TiedSpacing.md),
          TiedChoiceGroup<AppearanceMode>(
            values: AppearanceMode.values,
            label: labels.appearanceGroupHeading,
            activeLabel: labels.appearanceActive,
            positionLabel: labels.countOfTotal,
            choiceOf: (mode) => TiedChoice(
              key: ValueKey('appearance-row-${mode.id}'),
              name: labels.modeName(mode),
              description: labels.modeDescription(mode),
              leading: _Swatch(mode: mode),
              semanticsLabel: labels.choiceRowLabel(
                labels.modeName(mode),
                labels.modeDescription(mode),
              ),
            ),
            selected: selected,
            onSelected: (mode) =>
                ref.read(appearanceModeProvider.notifier).select(mode),
          ),
          const SizedBox(height: TiedSpacing.lg),
          Text(
            labels.appearanceFooter,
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

  final AppLocalizations labels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tied = TiedTheme.of(context);
    return Semantics(
      container: true,
      image: true,
      label: labels.appearancePreviewSemantics,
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
                          labels.appearancePreviewHeading.toUpperCase(),
                          style: tied.overline.copyWith(
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: TiedSpacing.sm),
                      MemberAvatarStack(
                        // Sample members of the preview, not interface text.
                        members: const [
                          (name: 'L', kind: AvatarKind.member),
                          (name: 'N', kind: AvatarKind.member),
                          (name: 'P', kind: AvatarKind.viewer),
                        ],
                        ringColor: theme.colorScheme.surface,
                      ),
                    ],
                  ),
                  const SizedBox(height: TiedSpacing.md),
                  PreviewPill(label: labels.resumeEpisode(10)),
                  const SizedBox(height: TiedSpacing.md),
                  Wrap(
                    spacing: TiedSpacing.sm,
                    runSpacing: TiedSpacing.sm,
                    children: [
                      FilledButton(
                        onPressed: () {},
                        child: Text(labels.appearancePreviewPrimaryAction),
                      ),
                      OutlinedButton(
                        onPressed: () {},
                        child: Text(labels.appearancePreviewSecondaryAction),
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

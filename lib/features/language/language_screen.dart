import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/tied_choice_group.dart';
import '../../theme/tied_tokens.dart';
import 'app_language.dart';
import 'interface_language_provider.dart';

/// The choice of the interface language: follow the device, French or
/// English. Choosing a row applies it at once and saves it on the device.
///
/// It is the content of a page: the host provides the back control and the
/// navigation.
class LanguageScreen extends ConsumerWidget {
  const LanguageScreen({super.key});

  /// The three choices, in order; null follows the device.
  static const List<AppLanguage?> choices = [
    null,
    AppLanguage.fr,
    AppLanguage.en,
  ];

  static String rowId(AppLanguage? language) => language?.code ?? 'device';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final selected = ref.watch(interfaceLanguageProvider);
    // A language is always named in itself, whatever the interface language.
    String nameOf(AppLanguage language) => switch (language) {
      AppLanguage.fr => labels.languageFrench,
      AppLanguage.en => labels.languageEnglish,
    };
    final device = AppLanguage.fromLocales(
      WidgetsBinding.instance.platformDispatcher.locales,
    );
    final deviceLine = labels.languageFollowDeviceCurrently(nameOf(device));
    final deviceLabel = labels.choiceRowLabel(
      labels.languageFollowDevice,
      deviceLine,
    );
    // A language name is said with the voice of that language.
    List<StringAttribute> spoken(AppLanguage language, String label) {
      final start = label.lastIndexOf(nameOf(language));
      return [
        if (start >= 0)
          LocaleStringAttribute(
            range: TextRange(
              start: start,
              end: start + nameOf(language).length,
            ),
            locale: language.locale,
          ),
      ];
    }

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(TiedSpacing.lg),
        children: [
          Semantics(
            header: true,
            child: Text(
              labels.languageTitle.toUpperCase(),
              semanticsLabel: labels.languageTitle,
              style: theme.textTheme.headlineLarge,
            ),
          ),
          const SizedBox(height: TiedSpacing.xs),
          Text(
            labels.languageIntro,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: TiedSpacing.lg),
          TiedChoiceGroup<AppLanguage?>(
            values: choices,
            selected: selected,
            label: labels.languageGroupHeading,
            activeLabel: labels.languageActive,
            positionLabel: labels.countOfTotal,
            choiceOf: (language) => language == null
                ? TiedChoice(
                    key: ValueKey('language-row-${rowId(language)}'),
                    name: labels.languageFollowDevice,
                    description: deviceLine,
                    semanticsLabel: deviceLabel,
                    semanticsAttributes: spoken(device, deviceLabel),
                  )
                : TiedChoice(
                    key: ValueKey('language-row-${rowId(language)}'),
                    name: nameOf(language),
                    semanticsLabel: nameOf(language),
                    semanticsAttributes: spoken(language, nameOf(language)),
                  ),
            onSelected: (language) =>
                ref.read(interfaceLanguageProvider.notifier).select(language),
          ),
          const SizedBox(height: TiedSpacing.lg),
          Text(
            labels.languageFooter,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

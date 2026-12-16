import 'package:material_ui/material_ui.dart';

import '../features/appearance/appearance_labels.dart';

/// The interface language. Until the localisation files exist (#8) it is
/// resolved once, at the root, from the device.
enum AppLanguage {
  fr,
  en;

  /// French for a device in French, English for any other language.
  static AppLanguage fromLocales(List<Locale> locales) =>
      locales.isNotEmpty && locales.first.languageCode == 'fr' ? fr : en;

  AppearanceLanguage get appearance => switch (this) {
    AppLanguage.fr => AppearanceLanguage.fr,
    AppLanguage.en => AppearanceLanguage.en,
  };
}

/// Gives the routed pages the language chosen at the root. Shell widgets do
/// not read it: they take their labels as a parameter.
class AppLanguageScope extends InheritedWidget {
  const AppLanguageScope({
    super.key,
    required this.language,
    required super.child,
  });

  final AppLanguage language;

  static AppLanguage of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppLanguageScope>()!.language;

  @override
  bool updateShouldNotify(AppLanguageScope oldWidget) =>
      oldWidget.language != language;
}

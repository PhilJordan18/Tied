import 'dart:ui' show Locale;

/// The languages of the interface. The interface language is its own
/// setting: it is never derived from a country or from the language of the
/// episodes, and changing it changes nothing else.
enum AppLanguage {
  fr('fr'),
  en('en');

  const AppLanguage(this.code);

  /// Stable id, as stored on the device and as the locale's language code.
  final String code;

  Locale get locale => Locale(code);

  /// The locales the app is translated in, the template language first.
  static const List<Locale> supportedLocales = [Locale('en'), Locale('fr')];

  /// The language of a stored id, or null for a missing or unknown one.
  static AppLanguage? fromCode(String? code) {
    for (final language in values) {
      if (language.code == code) return language;
    }
    return null;
  }

  /// What "follow the device" gives: French when the first language of the
  /// device is French, whatever its country; English for any other.
  static AppLanguage fromLocales(List<Locale>? locales) =>
      locales != null &&
          locales.isNotEmpty &&
          locales.first.languageCode == fr.code
      ? fr
      : en;
}

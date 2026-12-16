import 'package:tied/features/language/app_language.dart';
import 'package:tied/l10n/app_localizations.dart';

/// The strings of [language], read without a widget tree.
AppLocalizations l10nOf(AppLanguage language) =>
    lookupAppLocalizations(language.locale);

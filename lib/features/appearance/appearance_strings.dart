import '../../l10n/app_localizations.dart';
import '../../theme/appearance_mode.dart';

/// The strings of the appearance selector that depend on a mode.
extension AppearanceStrings on AppLocalizations {
  String modeName(AppearanceMode mode) => switch (mode) {
    AppearanceMode.noirEtBlanc => appearanceModeNoirEtBlanc,
    AppearanceMode.minuit => appearanceModeMinuit,
    AppearanceMode.amethyste => appearanceModeAmethyste,
    AppearanceMode.foret => appearanceModeForet,
    AppearanceMode.encre => appearanceModeEncre,
    AppearanceMode.cacao => appearanceModeCacao,
    AppearanceMode.or => appearanceModeOr,
  };

  String modeDescription(AppearanceMode mode) => switch (mode) {
    AppearanceMode.noirEtBlanc => appearanceDescriptionNoirEtBlanc,
    AppearanceMode.minuit => appearanceDescriptionMinuit,
    AppearanceMode.amethyste => appearanceDescriptionAmethyste,
    AppearanceMode.foret => appearanceDescriptionForet,
    AppearanceMode.encre => appearanceDescriptionEncre,
    AppearanceMode.cacao => appearanceDescriptionCacao,
    AppearanceMode.or => appearanceDescriptionOr,
  };
}

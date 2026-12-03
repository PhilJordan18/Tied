import '../../theme/appearance_mode.dart';

/// Interface language of the appearance selector. Passed explicitly until
/// the localisation scaffolding (#8) provides it.
enum AppearanceLanguage { fr, en }

/// Every user-visible string of the appearance selector, in French and in
/// English. No string is written in a widget.
///
/// To migrate to ARB files (#8): each field is one key, named as the field
/// with the prefix `appearance`; [position] takes two integer placeholders.
class AppearanceLabels {
  const AppearanceLabels._({
    required this.title,
    required this.intro,
    required this.previewHeading,
    required this.previewSemantics,
    required this.previewPill,
    required this.previewPrimaryAction,
    required this.previewSecondaryAction,
    required this.groupHeading,
    required this.active,
    required this.footer,
    required this.modeNoirEtBlanc,
    required this.modeMinuit,
    required this.modeAmethyste,
    required this.modeForet,
    required this.modeEncre,
    required this.modeCacao,
    required this.modeOr,
    required this.descriptionNoirEtBlanc,
    required this.descriptionMinuit,
    required this.descriptionAmethyste,
    required this.descriptionForet,
    required this.descriptionEncre,
    required this.descriptionCacao,
    required this.descriptionOr,
    required this.positionPattern,
    required this.rowLabelPattern,
  });

  factory AppearanceLabels.of(AppearanceLanguage language) =>
      switch (language) {
        AppearanceLanguage.fr => fr,
        AppearanceLanguage.en => en,
      };

  final String title;
  final String intro;
  final String previewHeading;
  final String previewSemantics;
  final String previewPill;
  final String previewPrimaryAction;
  final String previewSecondaryAction;
  final String groupHeading;
  final String active;
  final String footer;
  final String modeNoirEtBlanc;
  final String modeMinuit;
  final String modeAmethyste;
  final String modeForet;
  final String modeEncre;
  final String modeCacao;
  final String modeOr;
  final String descriptionNoirEtBlanc;
  final String descriptionMinuit;
  final String descriptionAmethyste;
  final String descriptionForet;
  final String descriptionEncre;
  final String descriptionCacao;
  final String descriptionOr;
  final String positionPattern;
  final String rowLabelPattern;

  String modeName(AppearanceMode mode) => switch (mode) {
    AppearanceMode.noirEtBlanc => modeNoirEtBlanc,
    AppearanceMode.minuit => modeMinuit,
    AppearanceMode.amethyste => modeAmethyste,
    AppearanceMode.foret => modeForet,
    AppearanceMode.encre => modeEncre,
    AppearanceMode.cacao => modeCacao,
    AppearanceMode.or => modeOr,
  };

  String modeDescription(AppearanceMode mode) => switch (mode) {
    AppearanceMode.noirEtBlanc => descriptionNoirEtBlanc,
    AppearanceMode.minuit => descriptionMinuit,
    AppearanceMode.amethyste => descriptionAmethyste,
    AppearanceMode.foret => descriptionForet,
    AppearanceMode.encre => descriptionEncre,
    AppearanceMode.cacao => descriptionCacao,
    AppearanceMode.or => descriptionOr,
  };

  /// "6 sur 7" · "6 of 7".
  String position(int index, int count) => positionPattern
      .replaceFirst('{index}', '$index')
      .replaceFirst('{count}', '$count');

  /// What a screen reader says for a row: "Cacao, Marron et rose".
  String rowLabel(AppearanceMode mode) => rowLabelPattern
      .replaceFirst('{name}', modeName(mode))
      .replaceFirst('{description}', modeDescription(mode));

  static const AppearanceLabels fr = AppearanceLabels._(
    title: 'Apparence',
    intro:
        'Le mode change les couleurs. Les affiches et la disposition '
        'restent les mêmes.',
    previewHeading: 'Aperçu · Les Corbeaux',
    previewSemantics: 'Aperçu du mode',
    previewPill: 'Reprise · Épisode 10',
    previewPrimaryAction: 'Confirmer une séance',
    previewSecondaryAction: 'Rattraper',
    groupHeading: 'Mode',
    active: 'Actif',
    footer: 'Appliqué tout de suite et gardé au prochain lancement.',
    modeNoirEtBlanc: 'Noir et blanc',
    modeMinuit: 'Minuit',
    modeAmethyste: 'Améthyste',
    modeForet: 'Forêt',
    modeEncre: 'Encre',
    modeCacao: 'Cacao',
    modeOr: 'Or',
    descriptionNoirEtBlanc: 'Mode par défaut',
    descriptionMinuit: 'Bleu nuit',
    descriptionAmethyste: 'Violet sombre',
    descriptionForet: 'Vert profond',
    descriptionEncre: 'Noir et corail',
    descriptionCacao: 'Marron et rose',
    descriptionOr: 'Noir chaud et doré',
    positionPattern: '{index} sur {count}',
    rowLabelPattern: '{name}, {description}',
  );

  static const AppearanceLabels en = AppearanceLabels._(
    title: 'Appearance',
    intro: 'The mode changes the colours. Posters and layout stay the same.',
    previewHeading: 'Preview · Les Corbeaux',
    previewSemantics: 'Mode preview',
    previewPill: 'Resume · Episode 10',
    previewPrimaryAction: 'Confirm a session',
    previewSecondaryAction: 'Catch up',
    groupHeading: 'Mode',
    active: 'Active',
    footer: 'Applied right away and kept the next time you open the app.',
    modeNoirEtBlanc: 'Black and white',
    modeMinuit: 'Midnight',
    modeAmethyste: 'Amethyst',
    modeForet: 'Forest',
    modeEncre: 'Ink',
    modeCacao: 'Cocoa',
    modeOr: 'Gold',
    descriptionNoirEtBlanc: 'Default mode',
    descriptionMinuit: 'Dark blue',
    descriptionAmethyste: 'Dark violet',
    descriptionForet: 'Deep green',
    descriptionEncre: 'Black and coral',
    descriptionCacao: 'Brown and pink',
    descriptionOr: 'Warm black and gold',
    positionPattern: '{index} of {count}',
    rowLabelPattern: '{name}, {description}',
  );
}

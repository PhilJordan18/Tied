import 'app_language.dart';
import 'app_routes.dart';

/// The French and English labels of the shell and of its placeholder pages,
/// in one place until #8 moves them to the localisation files. Each field is
/// meant to become one key prefixed `shell`.
class ShellLabels {
  const ShellLabels._({
    required this.appName,
    required this.navigation,
    required this.home,
    required this.rooms,
    required this.discover,
    required this.myList,
    required this.profileAndSettings,
    required this.profile,
    required this.appearance,
    required this.placeholderBody,
    required this.backPattern,
    required this.pageTitlePattern,
    required this.notFoundTitle,
    required this.notFoundBody,
    required this.notFoundAction,
  });

  factory ShellLabels.of(AppLanguage language) => switch (language) {
    AppLanguage.fr => fr,
    AppLanguage.en => en,
  };

  final String appName;

  /// Name of the bar or rail for assistive technology.
  final String navigation;
  final String home;
  final String rooms;
  final String discover;
  final String myList;

  /// Name of the avatar button.
  final String profileAndSettings;

  /// Title of the profile page until the display name exists (#14, #15).
  final String profile;
  final String appearance;
  final String placeholderBody;

  /// What a screen reader says for a back control: "Retour à Profil".
  final String backPattern;

  /// Browser tab title: "Salons · Tied".
  final String pageTitlePattern;
  final String notFoundTitle;
  final String notFoundBody;
  final String notFoundAction;

  String destination(AppDestination destination) => switch (destination) {
    AppDestination.home => home,
    AppDestination.rooms => rooms,
    AppDestination.discover => discover,
    AppDestination.myList => myList,
  };

  String back(String destination) =>
      backPattern.replaceFirst('{destination}', destination);

  String pageTitle(String page) => pageTitlePattern
      .replaceFirst('{page}', page)
      .replaceFirst('{app}', appName);

  static const ShellLabels fr = ShellLabels._(
    appName: 'Tied',
    navigation: 'Navigation principale',
    home: 'Accueil',
    rooms: 'Salons',
    discover: 'Découvrir',
    myList: 'Ma liste',
    profileAndSettings: 'Profil et réglages',
    profile: 'Profil',
    appearance: 'Apparence',
    placeholderBody: 'Cet écran arrive bientôt.',
    backPattern: 'Retour à {destination}',
    pageTitlePattern: '{page} · {app}',
    notFoundTitle: 'Page introuvable',
    notFoundBody: 'Cette adresse ne mène à aucun écran de Tied.',
    notFoundAction: 'Aller à l’accueil',
  );

  static const ShellLabels en = ShellLabels._(
    appName: 'Tied',
    navigation: 'Main navigation',
    home: 'Home',
    rooms: 'Rooms',
    discover: 'Discover',
    myList: 'My list',
    profileAndSettings: 'Profile and settings',
    profile: 'Profile',
    appearance: 'Appearance',
    placeholderBody: 'This screen is coming soon.',
    backPattern: 'Back to {destination}',
    pageTitlePattern: '{page} · {app}',
    notFoundTitle: 'Page not found',
    notFoundBody: 'This address does not lead to any screen of Tied.',
    notFoundAction: 'Go to Home',
  );
}

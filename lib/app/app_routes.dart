/// The paths of the app. They are in English and do not change with the
/// interface language, so a link means the same thing for everyone.
abstract final class AppPaths {
  static const String home = '/';
  static const String rooms = '/rooms';
  static const String discover = '/discover';
  static const String myList = '/my-list';
  static const String profile = '/me';
  static const String appearanceSegment = 'appearance';
  static const String appearance = '$profile/$appearanceSegment';
  static const String languageSegment = 'language';
  static const String language = '$profile/$languageSegment';
}

/// The four destinations of the bar and the rail, in the validated order.
/// The profile is not one of them: it opens from the avatar.
enum AppDestination {
  home(AppPaths.home),
  rooms(AppPaths.rooms),
  discover(AppPaths.discover),
  myList(AppPaths.myList);

  const AppDestination(this.path);

  final String path;
}

/// Index of the profile branch in the shell, after the four destinations.
const int profileBranchIndex = 4;

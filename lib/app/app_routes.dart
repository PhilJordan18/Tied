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
  static const String nameSegment = 'name';
  static const String rename = '$profile/$nameSegment';
  static const String titles = '/titles';
  static const String searchResultSegment = 'result';
  static const String searchResult = '$discover/$searchResultSegment';
  static const String invite = '/invite';
  static const String signIn = '/sign-in';
  static const String name = '/name';

  static const String newRoomSegment = 'new';
  static const String newRoom = '$rooms/$newRoomSegment';
  static const String membersSegment = 'members';

  static String room(String roomId) => '$rooms/$roomId';
  static String members(String roomId) => '${room(roomId)}/$membersSegment';
  static String title(String titleId) => '$titles/$titleId';
  static String invitation(String token) => '$invite/$token';

  /// The sign-in page, which returns to [from] once someone is signed in.
  static String signInFrom(String from) =>
      Uri(path: signIn, queryParameters: {'from': from}).toString();

  /// The page that asks for a display name, which returns to [from] once
  /// there is one.
  static String nameFrom(String from) =>
      Uri(path: name, queryParameters: {'from': from}).toString();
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

/// The paths of the app. They are in English and do not change with the
/// interface language, so a link means the same thing for everyone.
abstract final class AppPaths {
  static const String home = '/';
  static const String rooms = '/rooms';
  static const String discover = '/discover';
  static const String myList = '/my-list';
  static const String profile = '/me';
  static const String notifications = '/notifications';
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

  /// The public address of the page about a person's data (#175). The two
  /// others show it on top of the page it is opened from, which stays as it
  /// was (#192).
  static const String privacy = '/$privacySegment';
  static const String privacySegment = 'privacy';
  static const String signInPrivacy = '$signIn/$privacySegment';
  static const String profilePrivacy = '$profile/$privacySegment';

  static const String newRoomSegment = 'new';
  static const String newRoom = '$rooms/$newRoomSegment';
  static const String membersSegment = 'members';
  static const String sessionSegment = 'session';
  static const String historySegment = 'history';
  static const String requestsSegment = 'requests';

  static String room(String roomId) => '$rooms/$roomId';
  static String members(String roomId) => '${room(roomId)}/$membersSegment';

  /// Confirming what the room watched (#47).
  static String session(String roomId) => '${room(roomId)}/$sessionSegment';

  /// What the room watched together (#48).
  static String history(String roomId) => '${room(roomId)}/$historySegment';

  static const String correctSegment = 'correct';
  static const String correctionsSegment = 'corrections';
  static const String deletedSegment = 'deleted';

  /// The sessions deleted from a room (#256).
  static String deleted(String roomId) => '${history(roomId)}/$deletedSegment';

  /// Correcting a confirmed session (#51).
  static String correct(String roomId, String sessionId) =>
      '${history(roomId)}/$correctSegment/$sessionId';

  /// Every correction of a session (#51).
  static String corrections(String roomId, String sessionId) =>
      '${history(roomId)}/$correctionsSegment/$sessionId';

  static const String catchUpSegment = 'catch-up';

  /// Catching up a gap of [roomId] (#24): the room's viewing [cycleId], the
  /// one the person opened, never one read again later. From Home, the way
  /// back leads there.
  static String catchUp(
    String roomId,
    String cycleId, {
    bool fromHome = false,
  }) => Uri(
    path: '${room(roomId)}/$catchUpSegment/$cycleId',
    queryParameters: fromHome ? {'from': home} : null,
  ).toString();

  /// A request of the signed-in person to join a room (#17).
  static String request(String requestId) =>
      '$rooms/$requestsSegment/$requestId';
  static String title(String titleId) => '$titles/$titleId';
  static const String watchedSegment = 'watched';

  /// Recording what someone watched alone (#49), from the episode they touched
  /// on the page of the title, if any. With [again], the title is started again
  /// from its first episode (#53).
  static String watched(
    String titleId, {
    ({int season, int number})? at,
    bool again = false,
  }) => [
    '${title(titleId)}/$watchedSegment',
    if (again)
      'again=1'
    else if (at != null)
      'season=${at.season}&episode=${at.number}',
  ].join('?');

  static const String viewingsSegment = 'viewings';

  /// The person's own viewings of a title (#53).
  static String viewings(String titleId) =>
      '${title(titleId)}/$viewingsSegment';

  /// The token comes after a `#` (#77): a browser sends that part to no
  /// server, so it is in nobody's logs.
  static String invitation(String token) => '$invite#$token';

  /// The sign-in page, which returns to [from] once someone is signed in.
  static String signInFrom(String from) => _withFrom(signIn, from);

  /// The page that asks for a display name, which returns to [from] once
  /// there is one.
  static String nameFrom(String from) => _withFrom(name, from);

  /// The public page about a person's data (#175), which returns to the
  /// sign-in on its way to [from].
  static String privacyFrom(String from) => _withFrom(privacy, from);

  /// The same page, on top of the sign-in.
  static String signInPrivacyFrom(String from) =>
      _withFrom(signInPrivacy, from);

  /// What follows the `#` in [from] stays after the `#`, never in the query.
  static String _withFrom(String page, String from) {
    final to = Uri.parse(from);
    return Uri(
      path: page,
      queryParameters: {
        'from': to.hasQuery ? '${to.path}?${to.query}' : to.path,
      },
      fragment: to.hasFragment ? to.fragment : null,
    ).toString();
  }
}

/// The four destinations, in the validated order; [shownDestinations] says
/// which ones the bar and the rail show. The profile is not one of them: it
/// opens from the avatar.
enum AppDestination {
  home(AppPaths.home),
  rooms(AppPaths.rooms),
  discover(AppPaths.discover),
  myList(AppPaths.myList);

  const AppDestination(this.path);

  final String path;
}

/// The destinations on screen. The first one is where the app opens, and where
/// the address of a hidden one leads. Home and My list are hidden during the
/// trial (#175).
const List<AppDestination> shownDestinations = [
  AppDestination.rooms,
  AppDestination.discover,
];

/// The same with the playlist on: Home is about what is watched (#22), and My
/// list (#21) comes with it.
const List<AppDestination> destinationsWithHome = [
  AppDestination.home,
  ...shownDestinations,
  AppDestination.myList,
];

/// Index of the profile branch in the shell, after the four destinations.
const int profileBranchIndex = 4;

/// Index of the branch of the notifications (#62), which open from the bell.
const int notificationsBranchIndex = 5;

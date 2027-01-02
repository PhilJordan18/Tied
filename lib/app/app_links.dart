import '../session/name_gate.dart';
import 'app_routes.dart';

/// What a location of the app points to.
enum AppLinkKind {
  home,
  rooms,
  newRoom,
  room,
  members,
  session,
  history,
  catchUp,
  correct,
  corrections,
  deleted,
  request,
  discover,
  searchResult,
  title,
  watched,
  viewings,
  myList,
  profile,
  notifications,
  appearance,
  language,
  rename,
  invitation,
  signIn,
  name,
  privacy,
  signInPrivacy,
  profilePrivacy,
}

/// A location the app knows, with the identifier it carries, if any.
typedef AppLink = ({AppLinkKind kind, String? id});

/// Identifiers are opaque: letters, digits, `-` and `_`.
final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// The page [uri] points to, or null when the app has no such page. Only
/// the path counts, and for an invitation the token after the `#`; one
/// trailing slash is accepted.
AppLink? parseAppLink(Uri uri) {
  final segments = [...uri.pathSegments];
  if (segments.isNotEmpty && segments.last.isEmpty) segments.removeLast();
  AppLink page(AppLinkKind kind) => (kind: kind, id: null);
  AppLink? identified(AppLinkKind kind, String id) =>
      _identifier.hasMatch(id) ? (kind: kind, id: id) : null;
  AppLink? withId(AppLinkKind kind) => identified(kind, segments[1]);
  return switch (segments) {
    [] => page(AppLinkKind.home),
    ['rooms'] => page(AppLinkKind.rooms),
    ['rooms', AppPaths.newRoomSegment] => page(AppLinkKind.newRoom),
    ['rooms', _] => withId(AppLinkKind.room),
    ['rooms', AppPaths.requestsSegment, final id] => identified(
      AppLinkKind.request,
      id,
    ),
    ['rooms', _, AppPaths.membersSegment] => withId(AppLinkKind.members),
    ['rooms', _, AppPaths.sessionSegment] => withId(AppLinkKind.session),
    ['rooms', _, AppPaths.historySegment] => withId(AppLinkKind.history),
    // The room is the id; the viewing must be one too.
    ['rooms', _, AppPaths.catchUpSegment, final cycle]
        when _identifier.hasMatch(cycle) =>
      withId(AppLinkKind.catchUp),
    // The room is the id; the session must be one too (#51).
    [
      'rooms',
      _,
      AppPaths.historySegment,
      AppPaths.correctSegment,
      final session,
    ]
        when _identifier.hasMatch(session) =>
      withId(AppLinkKind.correct),
    [
      'rooms',
      _,
      AppPaths.historySegment,
      AppPaths.correctionsSegment,
      final session,
    ]
        when _identifier.hasMatch(session) =>
      withId(AppLinkKind.corrections),
    ['rooms', _, AppPaths.historySegment, AppPaths.deletedSegment] => withId(
      AppLinkKind.deleted,
    ),
    ['discover'] => page(AppLinkKind.discover),
    ['discover', AppPaths.searchResultSegment] => page(
      AppLinkKind.searchResult,
    ),
    ['titles', _] => withId(AppLinkKind.title),
    ['titles', _, AppPaths.watchedSegment] => withId(AppLinkKind.watched),
    ['titles', _, AppPaths.viewingsSegment] => withId(AppLinkKind.viewings),
    ['my-list'] => page(AppLinkKind.myList),
    ['notifications'] => page(AppLinkKind.notifications),
    ['me'] => page(AppLinkKind.profile),
    ['me', AppPaths.appearanceSegment] => page(AppLinkKind.appearance),
    ['me', AppPaths.languageSegment] => page(AppLinkKind.language),
    ['me', AppPaths.nameSegment] => page(AppLinkKind.rename),
    ['me', AppPaths.privacySegment] => page(AppLinkKind.profilePrivacy),
    ['invite'] => identified(AppLinkKind.invitation, uri.fragment),
    ['sign-in'] => page(AppLinkKind.signIn),
    ['sign-in', AppPaths.privacySegment] => page(AppLinkKind.signInPrivacy),
    ['name'] => page(AppLinkKind.name),
    ['privacy'] => page(AppLinkKind.privacy),
    _ => null,
  };
}

/// The location to return to after sign-in and after the name page, or null
/// when [from] is not a page of the app. [from] comes from the address, so
/// anyone can write it: it must never lead outside the app. An invitation
/// takes its [token] from after the `#`, never from [from].
String? safeFrom(String? from, {String token = ''}) {
  if (from == null || !from.startsWith('/') || from.startsWith('//')) {
    return null;
  }
  if (from.contains(r'\')) return null;
  final uri = Uri.tryParse(from)?.replace(fragment: token);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  final link = parseAppLink(uri);
  if (link == null ||
      link.kind == AppLinkKind.signIn ||
      link.kind == AppLinkKind.name ||
      link.kind == AppLinkKind.privacy ||
      link.kind == AppLinkKind.signInPrivacy ||
      link.kind == AppLinkKind.profilePrivacy) {
    return null;
  }
  return _locationOf(link, uri);
}

/// The page asked for before [uri], which carries it: home when none is.
String fromOf(Uri uri) =>
    safeFrom(uri.queryParameters['from'], token: uri.fragment) ?? AppPaths.home;

/// Where the privacy page at [uri], one of its three addresses, leads back to: the page the person comes
/// from, still on its way to what they asked for, or the profile.
String privacyWayOut(
  Uri uri, {
  required bool signedIn,
  required NameState name,
}) => !signedIn
    ? AppPaths.signInFrom(fromOf(uri))
    : name == NameState.absent
    ? AppPaths.nameFrom(fromOf(uri))
    : AppPaths.profile;

/// The episode that [uri] asks for. Anyone can write an address: one the title
/// does not have changes nothing.
({int season, int number})? episodeIn(Uri uri) {
  final season = int.tryParse(uri.queryParameters['season'] ?? '');
  final number = int.tryParse(uri.queryParameters['episode'] ?? '');
  return season == null || number == null
      ? null
      : (season: season, number: number);
}

/// Whether [uri] asks to start the title again (#53).
bool againIn(Uri uri) => uri.queryParameters['again'] == '1';

/// Where [link], read from [uri], is: its path, the token of an invitation,
/// and the episode or the new start of a recording. Any other `#` or `?` is dropped.
String _locationOf(AppLink link, Uri uri) => switch (link.kind) {
  AppLinkKind.invitation => AppPaths.invitation(link.id!),
  AppLinkKind.watched => AppPaths.watched(
    link.id!,
    at: episodeIn(uri),
    again: againIn(uri),
  ),
  _ => _pathOf(uri.pathSegments),
};

String _pathOf(Iterable<String> segments) =>
    '/${segments.where((segment) => segment.isNotEmpty).map(Uri.encodeComponent).join('/')}';

/// The location inside the app of a link received from the platform:
/// `tied:///rooms/abc` and `tied://rooms/abc` both mean `/rooms/abc`. The `#`
/// is kept for an invitation only.
String inAppLocation(Uri uri) {
  final path = _pathOf([uri.host, ...uri.pathSegments]);
  if (path == AppPaths.invite) return AppPaths.invitation(uri.fragment);
  return uri.hasQuery ? '$path?${uri.query}' : path;
}

/// The token of the first invitation in [text], which a person copied. Whatever
/// its address: only the token is used, and only Tied's server reads it.
String? invitationTokenIn(String text) {
  for (final word in text.split(RegExp(r'\s+'))) {
    final uri = Uri.tryParse(word);
    if (uri == null) continue;
    final link = parseAppLink(
      uri.isScheme('tied') ? Uri.parse(inAppLocation(uri)) : uri,
    );
    if (link?.kind == AppLinkKind.invitation) return link!.id;
  }
  return null;
}

/// Where to go instead of [uri], or null to stay. The single place for
/// "sign in, then come back" (decision record 0001), and for the display name
/// asked in between (#15): only when the server said there is none. A hidden
/// destination leads to the first of [destinations].
String? appRedirect(
  Uri uri, {
  required bool signedIn,
  required NameState name,
  List<AppDestination> destinations = shownDestinations,
}) {
  if (uri.hasScheme) return inAppLocation(uri);
  final link = parseAppLink(uri);
  // An unknown address shows the not-found page, signed in or not.
  if (link == null) return null;
  // Public, and read before there is an account or a name.
  if (link.kind == AppLinkKind.privacy) return null;
  // On top of a page this person cannot see: the public one instead.
  if (link.kind == AppLinkKind.profilePrivacy) {
    return signedIn && name != NameState.absent ? null : AppPaths.privacy;
  }
  if (link.kind == AppLinkKind.signInPrivacy) {
    return signedIn && name != NameState.awaited
        ? AppPaths.privacyFrom(fromOf(uri))
        : null;
  }
  String from() => fromOf(uri);
  if (link.kind == AppLinkKind.signIn) {
    return signedIn && name != NameState.awaited ? from() : null;
  }
  if (link.kind == AppLinkKind.name) {
    if (!signedIn) return AppPaths.signInFrom(from());
    return name == NameState.present ? from() : null;
  }
  if (signedIn) {
    if (name == NameState.absent) {
      return AppPaths.nameFrom(_locationOf(link, uri));
    }
    final destination = switch (link.kind) {
      AppLinkKind.home => AppDestination.home,
      AppLinkKind.myList => AppDestination.myList,
      _ => null,
    };
    return destination == null || destinations.contains(destination)
        ? null
        : destinations.first.path;
  }
  // An invitation is public: it is read before signing in.
  if (link.kind == AppLinkKind.invitation) return null;
  return AppPaths.signInFrom(_locationOf(link, uri));
}

import 'app_routes.dart';

/// What a location of the app points to.
enum AppLinkKind {
  home,
  rooms,
  room,
  discover,
  title,
  myList,
  profile,
  appearance,
  language,
  invitation,
  signIn,
}

/// A location the app knows, with the identifier it carries, if any.
typedef AppLink = ({AppLinkKind kind, String? id});

/// Identifiers are opaque: letters, digits, `-` and `_`.
final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// The page [uri] points to, or null when the app has no such page. Only
/// the path counts; one trailing slash is accepted.
AppLink? parseAppLink(Uri uri) {
  final segments = [...uri.pathSegments];
  if (segments.isNotEmpty && segments.last.isEmpty) segments.removeLast();
  AppLink page(AppLinkKind kind) => (kind: kind, id: null);
  AppLink? withId(AppLinkKind kind) =>
      _identifier.hasMatch(segments[1]) ? (kind: kind, id: segments[1]) : null;
  return switch (segments) {
    [] => page(AppLinkKind.home),
    ['rooms'] => page(AppLinkKind.rooms),
    ['rooms', _] => withId(AppLinkKind.room),
    ['discover'] => page(AppLinkKind.discover),
    ['titles', _] => withId(AppLinkKind.title),
    ['my-list'] => page(AppLinkKind.myList),
    ['me'] => page(AppLinkKind.profile),
    ['me', AppPaths.appearanceSegment] => page(AppLinkKind.appearance),
    ['me', AppPaths.languageSegment] => page(AppLinkKind.language),
    ['invite', _] => withId(AppLinkKind.invitation),
    ['sign-in'] => page(AppLinkKind.signIn),
    _ => null,
  };
}

/// The path to return to after sign-in, or null when [from] is not a page of
/// the app. [from] comes from the address, so anyone can write it: it must
/// never lead outside the app.
String? safeFrom(String? from) {
  if (from == null || !from.startsWith('/') || from.startsWith('//')) {
    return null;
  }
  if (from.contains(r'\')) return null;
  final uri = Uri.tryParse(from);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  final link = parseAppLink(uri);
  if (link == null || link.kind == AppLinkKind.signIn) return null;
  return _pathOf(uri.pathSegments);
}

String _pathOf(Iterable<String> segments) =>
    '/${segments.where((segment) => segment.isNotEmpty).map(Uri.encodeComponent).join('/')}';

/// The location inside the app of a link received from the platform:
/// `tied:///rooms/abc` and `tied://rooms/abc` both mean `/rooms/abc`.
String inAppLocation(Uri uri) {
  final path = _pathOf([uri.host, ...uri.pathSegments]);
  return uri.hasQuery ? '$path?${uri.query}' : path;
}

/// Where to go instead of [uri], or null to stay. The single place for
/// "sign in, then come back" (decision record 0001).
String? appRedirect(Uri uri, {required bool signedIn}) {
  if (uri.hasScheme) return inAppLocation(uri);
  final link = parseAppLink(uri);
  // An unknown address shows the not-found page, signed in or not.
  if (link == null) return null;
  if (link.kind == AppLinkKind.signIn) {
    if (!signedIn) return null;
    return safeFrom(uri.queryParameters['from']) ?? AppPaths.home;
  }
  // An invitation is public: it is read before signing in.
  if (signedIn || link.kind == AppLinkKind.invitation) return null;
  return AppPaths.signInFrom(uri.path);
}

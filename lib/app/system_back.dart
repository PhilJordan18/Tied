import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../session/name_gate.dart';
import '../session/session_gate.dart';
import 'app_links.dart';
import 'app_routes.dart';

/// Where Android's back button leads when the router alone would leave the app
/// or go to the wrong page (#138): the page that was on screen when a link
/// arrived, once, then the parent of a page the router does not stack.
///
/// Kept in memory only: a location may carry an invitation token. Android
/// only: iOS has no back button and the browser keeps its own history.
class SystemBack extends ChangeNotifier with WidgetsBindingObserver {
  SystemBack({this.destinations = shownDestinations});

  final List<AppDestination> destinations;
  late final GoRouter _router;
  late final SessionGate _session;
  late final NameGate _name;
  String? _from;
  Object? _arrival;
  AppDestination _titleFrom = AppDestination.discover;
  String? _noticed;

  static bool get applies =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// The page back leads to, or null to let the router pop or the app close.
  String? get target => !applies
      ? null
      : _from ??
            switch (parseAppLink(_current)?.kind) {
              AppLinkKind.title => _titleFrom.path,
              AppLinkKind.room when _noticed != null => AppPaths.notifications,
              AppLinkKind.invitation || null => AppPaths.home,
              // Opened from Home, as its link says (#24); else the room.
              AppLinkKind.catchUp
                  when _current.queryParameters['from'] == AppPaths.home =>
                AppPaths.home,
              AppLinkKind.privacy => privacyWayOut(
                _current,
                signedIn: _session.currentMemberId != null,
                name: _name.state,
              ),
              _ => null,
            };

  /// The page a title was opened from: its back link leads there (#226).
  AppDestination get titleFrom => _titleFrom;

  /// Opens a title, or what was watched of it, from another page than the
  /// search.
  void openTitle(String location, {required AppDestination from}) {
    _titleFrom = from;
    _router.go(location);
  }

  /// Whether the room on screen was opened from the notifications (#62): its
  /// back link leads there, as for a title.
  bool get roomNoticed => _noticed != null;

  void openRoom(String roomId) {
    _noticed = roomId;
    _router.go(AppPaths.room(roomId));
  }

  Uri get _current => _router.routerDelegate.currentConfiguration.uri;

  /// Call before the router is on screen: observers are told in the order
  /// they came, and this one reads the current page before the link opens.
  void start(GoRouter router, SessionGate session, NameGate name) {
    _router = router;
    _session = session;
    _name = name;
    WidgetsBinding.instance.addObserver(this);
    router.routerDelegate.addListener(_onNavigation);
    session.addListener(_onSession);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.routerDelegate.removeListener(_onNavigation);
    _session.removeListener(_onSession);
    super.dispose();
  }

  void goTo(String location) {
    _from = _arrival = null;
    _router.go(location);
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    // Signed out, the page on screen is the sign-in: nothing to return to.
    // The name page is left for good once there is a name (#15).
    if (applies &&
        _session.currentMemberId != null &&
        parseAppLink(_current)?.kind != AppLinkKind.name) {
      final arrival = _page(_landing(routeInformation.uri));
      // A link to the page on screen changes nothing.
      if (arrival != _page(_current)) {
        _from = _current.toString();
        _arrival = arrival;
      }
    }
    return SynchronousFuture(false); // The router opens the link.
  }

  /// The router cannot pop its error page: it has no route.
  @override
  Future<bool> didPopRoute() {
    final to = _router.routerDelegate.currentConfiguration.isError
        ? target
        : null;
    if (to != null) goTo(to);
    return SynchronousFuture(to != null);
  }

  /// Tells Android whether the app handles back. Since Android 13 the system
  /// closes the app without asking when it does not. The notification alone
  /// is not enough: the navigator of a hidden tab sends one too.
  bool onNavigationNotification(NavigationNotification notification) {
    _tellAndroid(notification.canHandlePop);
    return true;
  }

  // What is said before the app is in front may be lost: say it again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tellAndroid(false);
  }

  void _tellAndroid(bool canHandlePop) {
    if (!applies) return;
    SystemNavigator.setFrameworkHandlesBack(
      canHandlePop || target != null || _router.canPop(),
    );
  }

  void _onNavigation() {
    if (_page(_current) != _arrival) _from = _arrival = null;
    // The name page is on the way to propose a title.
    const around = {
      AppLinkKind.title,
      AppLinkKind.watched,
      AppLinkKind.viewings,
      AppLinkKind.name,
    };
    if (!around.contains(parseAppLink(_current)?.kind)) {
      _titleFrom = AppDestination.discover;
    }
    // Kept on the pages of that room.
    if (parseAppLink(_current)?.id != _noticed) _noticed = null;
    notifyListeners();
  }

  void _onSession() {
    _from = _arrival = null;
    _titleFrom = AppDestination.discover;
    _noticed = null;
    notifyListeners();
  }

  Uri _landing(Uri link) {
    final next = appRedirect(
      link,
      signedIn: true,
      name: NameState.present,
      destinations: destinations,
    );
    return next == null ? link : _landing(Uri.parse(next));
  }

  static Object _page(Uri uri) => switch (parseAppLink(uri)) {
    // Two viewings of one room are two pages (#24).
    (kind: AppLinkKind.catchUp, id: _) => uri.path,
    // Two sessions of one room too (#51).
    (kind: AppLinkKind.correct || AppLinkKind.corrections, id: _) => uri.path,
    final link? => link,
    null => uri.path,
  };
}

/// Wraps a page so that Android's back button follows [back] first.
class SystemBackScope extends StatefulWidget {
  const SystemBackScope({super.key, required this.back, required this.child});

  final SystemBack back;
  final Widget child;

  @override
  State<SystemBackScope> createState() => _SystemBackScopeState();
}

class _SystemBackScopeState extends State<SystemBackScope> {
  /// Whether the page has something of its own to close: see [BackCloses].
  bool _held = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.back,
    builder: (context, child) {
      final target = widget.back.target;
      return PopScope<Object?>(
        canPop: target == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && target != null && !_held) widget.back.goTo(target);
        },
        child: child!,
      );
    },
    child: widget.child,
  );
}

/// Back closes what the page shows before it leaves the page. A plain
/// [PopScope] is not enough: the one of [SystemBackScope] answers the same
/// press. One per page, around all of it.
class BackCloses extends StatefulWidget {
  const BackCloses({super.key, required this.onBack, required this.child});

  /// Null when there is nothing to close.
  final VoidCallback? onBack;
  final Widget child;

  @override
  State<BackCloses> createState() => _BackClosesState();
}

class _BackClosesState extends State<BackCloses> {
  _SystemBackScopeState? _scope;

  // The scope can stay for another page. Not in `dispose`: that comes after
  // the next page is built.
  @override
  void deactivate() {
    _scope?._held = false;
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) {
    final onBack = widget.onBack;
    _scope = context.findAncestorStateOfType<_SystemBackScopeState>()
      ?.._held = onBack != null;
    return PopScope<Object?>(
      canPop: onBack == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBack?.call();
      },
      child: widget.child,
    );
  }
}

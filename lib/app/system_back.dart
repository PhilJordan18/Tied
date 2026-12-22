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
  late final GoRouter _router;
  late final SessionGate _session;
  String? _from;
  Object? _arrival;

  static bool get applies =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// The page back leads to, or null to let the router pop or the app close.
  String? get target => !applies
      ? null
      : _from ??
            switch (parseAppLink(_current)?.kind) {
              AppLinkKind.title => AppPaths.discover,
              AppLinkKind.invitation || null => AppPaths.home,
              _ => null,
            };

  Uri get _current => _router.routerDelegate.currentConfiguration.uri;

  /// Call before the router is on screen: observers are told in the order
  /// they came, and this one reads the current page before the link opens.
  void start(GoRouter router, SessionGate session) {
    _router = router;
    _session = session;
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
    notifyListeners();
  }

  void _onSession() {
    _from = _arrival = null;
    notifyListeners();
  }

  static Uri _landing(Uri link) {
    final next = appRedirect(link, signedIn: true, name: NameState.present);
    return next == null ? link : _landing(Uri.parse(next));
  }

  static Object _page(Uri uri) => parseAppLink(uri) ?? uri.path;
}

/// Wraps a page so that Android's back button follows [back] first.
class SystemBackScope extends StatelessWidget {
  const SystemBackScope({super.key, required this.back, required this.child});

  final SystemBack back;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: back,
    builder: (context, child) {
      final target = back.target;
      return PopScope<Object?>(
        canPop: target == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && target != null) back.goTo(target);
        },
        child: child!,
      );
    },
    child: child,
  );
}

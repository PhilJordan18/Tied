import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'adaptive_shell.dart';
import 'app_routes.dart';
import '../features/appearance/appearance_screen.dart';
import '../features/language/language_screen.dart';
import '../l10n/app_localizations.dart';
import 'screens/not_found_screen.dart';
import 'screens/placeholder_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/profile_sub_page.dart';
import 'shell_strings.dart';

/// Builds the router of the app. It is created once and never rebuilt, or
/// the navigation state would be lost: the theme, the language and the
/// window width reach the pages through the widget tree instead.
///
/// One branch per destination, then the profile branch, so each keeps its
/// own stack while the bar or the rail stays on screen.
GoRouter createAppRouter({String initialLocation = AppPaths.home}) {
  return GoRouter(
    initialLocation: initialLocation,
    errorBuilder: (context, state) => NotFoundScreen(
      labels: AppLocalizations.of(context),
      onHome: () => context.go(AppPaths.home),
    ),
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          final labels = AppLocalizations.of(context);
          final index = navigationShell.currentIndex;
          final current = index < AppDestination.values.length
              ? AppDestination.values[index]
              : null;
          return Title(
            title: labels.pageTitle(pageName(labels, state.uri.path)),
            color: Theme.of(context).colorScheme.surface,
            child: AdaptiveShell(
              labels: labels,
              current: current,
              profileCurrent: index == profileBranchIndex,
              // Choosing the current destination again returns to its root.
              onDestination: (destination) => navigationShell.goBranch(
                destination.index,
                initialLocation: destination == current,
              ),
              onProfile: () => navigationShell.goBranch(
                profileBranchIndex,
                initialLocation: index == profileBranchIndex,
              ),
              child: navigationShell,
            ),
          );
        },
        branches: [
          for (final destination in AppDestination.values)
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: destination.path,
                  builder: (context, state) {
                    final labels = AppLocalizations.of(context);
                    return PlaceholderScreen(
                      title: labels.destination(destination),
                      body: labels.shellPlaceholderBody,
                    );
                  },
                ),
              ],
            ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppPaths.profile,
                builder: (context, state) => ProfileScreen(
                  labels: AppLocalizations.of(context),
                  onAppearance: () => context.go(AppPaths.appearance),
                  onLanguage: () => context.go(AppPaths.language),
                ),
                routes: [
                  GoRoute(
                    path: AppPaths.appearanceSegment,
                    builder: (context, state) => ProfileSubPage(
                      labels: AppLocalizations.of(context),
                      onBack: () => context.go(AppPaths.profile),
                      child: const AppearanceScreen(),
                    ),
                  ),
                  GoRoute(
                    path: AppPaths.languageSegment,
                    builder: (context, state) => ProfileSubPage(
                      labels: AppLocalizations.of(context),
                      onBack: () => context.go(AppPaths.profile),
                      child: const LanguageScreen(),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

/// The name of the page at [path], for the browser tab.
String pageName(AppLocalizations labels, String path) {
  if (path == AppPaths.appearance) return labels.shellAppearance;
  if (path == AppPaths.language) return labels.shellLanguage;
  if (path == AppPaths.profile) return labels.shellProfile;
  for (final destination in AppDestination.values) {
    if (destination.path == path) return labels.destination(destination);
  }
  return labels.shellNotFoundTitle;
}

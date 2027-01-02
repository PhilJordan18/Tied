import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../components/member_avatars.dart' show initialOf;
import '../session/name_gate.dart';
import '../session/session_gate.dart';
import 'adaptive_shell.dart';
import 'app_links.dart';
import 'app_routes.dart';
import '../features/appearance/appearance_screen.dart';
import '../features/history/room_history_screen.dart';
import '../features/history/deleted_sessions_screen.dart';
import '../features/history/session_corrections_screen.dart';
import '../features/sessions/correct_session_screen.dart';
import '../features/home/home_screen.dart';
import '../features/language/language_screen.dart';
import '../features/my_list/my_list_screen.dart';
import '../features/notifications/notifications_provider.dart';
import '../features/notifications/notifications_screen.dart';
import '../features/name/rename_screen.dart';
import '../features/rooms/new_room_screen.dart' show leaveNewRoom;
import '../features/rooms/room_members_screen.dart';
import '../features/sessions/confirm_session_screen.dart';
import '../features/rooms/room_screen.dart';
import '../data/repository_providers.dart';
import '../features/rooms/rooms_list_screen.dart';
import '../features/search/title_search_controller.dart';
import '../features/search/title_search_screen.dart';
import '../features/solo/catch_up_screen.dart';
import '../features/solo/solo_screen.dart';
import '../features/solo/viewings_screen.dart';
import '../features/title/title_screen.dart';
import '../l10n/app_localizations.dart';
import 'screens/link_pages.dart';
import 'screens/not_found_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/profile_sub_page.dart';
import 'shell_strings.dart';
import 'system_back.dart';

/// Builds the router of the app. It is created once and never rebuilt, or
/// the navigation state would be lost: the theme, the language and the
/// window width reach the pages through the widget tree instead.
///
/// One branch per destination, then the profile and the notifications, so each keeps its
/// own stack while the bar or the rail stays on screen.
///
/// [session] says who is signed in. When it changes the redirect runs again:
/// a signed-out person is sent to sign-in and comes back afterwards. [name]
/// does the same for a person who has no display name yet (#15).
///
/// [back] decides what Android's back button does after a link (#138): every
/// page a link can open is wrapped with it.
GoRouter createAppRouter({
  String initialLocation = AppPaths.home,
  bool ignoreLaunchAddress = false,
  required SessionGate session,
  required NameGate name,
  required SystemBack back,
  List<AppDestination> destinations = shownDestinations,
}) {
  // For a page of a tab that takes the whole window.
  final root = GlobalKey<NavigatorState>();
  // One for the life of the router: who is signed in, and their name.
  final person = Listenable.merge([session, name]);
  Widget scoped(Widget page) => SystemBackScope(back: back, child: page);
  Widget notFound(BuildContext context) => NotFoundScreen(
    labels: AppLocalizations.of(context),
    homeLabel: AppLocalizations.of(context).goTo(destinations.first),
    onHome: () => context.go(AppPaths.home),
  );
  // An address that matches a route but carries no valid identifier.
  Widget checked(
    BuildContext context,
    GoRouterState state,
    Widget Function(String id) page,
  ) {
    final id = parseAppLink(state.uri)?.id;
    return scoped(id == null ? notFound(context) : page(id));
  }

  Widget privacyPage(BuildContext context, GoRouterState state) {
    String wayOut() => privacyWayOut(
      state.uri,
      signedIn: session.currentMemberId != null,
      name: name.state,
    );
    return scoped(
      ListenableBuilder(
        listenable: person,
        builder: (context, _) => PrivacyPage(
          wayOut: wayOut(),
          // Read again: a missing name may be known since, unsaid (#15).
          onBack: () => context.go(wayOut()),
        ),
      ),
    );
  }

  void signOut(BuildContext context) =>
      ProviderScope.containerOf(context).read(authClientProvider).signOut();

  late final GoRouter router;
  return router = GoRouter(
    navigatorKey: root,
    initialLocation: initialLocation,
    overridePlatformDefaultLocation: ignoreLaunchAddress,
    refreshListenable: person,
    redirect: (context, state) => appRedirect(
      state.uri,
      signedIn: session.currentMemberId != null,
      name: name.state,
      destinations: destinations,
    ),
    errorBuilder: (context, state) => notFound(context),
    routes: [
      GoRoute(
        path: AppPaths.signIn,
        builder: (context, state) => SignInPage(
          onPrivacy: () =>
              context.go(AppPaths.signInPrivacyFrom(fromOf(state.uri))),
        ),
        routes: [GoRoute(path: AppPaths.privacySegment, builder: privacyPage)],
      ),
      GoRoute(path: AppPaths.privacy, builder: privacyPage),
      GoRoute(path: AppPaths.name, builder: (_, _) => const NamePage()),
      GoRoute(
        path: AppPaths.invite,
        builder: (context, state) {
          final token = parseAppLink(state.uri)?.id;
          void leaveFor(String Function(String from) page) =>
              context.go(page(AppPaths.invitation(token!)));
          return scoped(
            InvitationPage(
              // Two invitations share one path: another token, another page.
              key: ValueKey(token),
              token: token,
              homeLabel: AppLocalizations.of(context).goTo(destinations.first),
              onHome: () => context.go(AppPaths.home),
              onSignIn: () => leaveFor(AppPaths.signInFrom),
              onNameNeeded: () => leaveFor(AppPaths.nameFrom),
              onRooms: () => context.go(AppPaths.rooms),
              onRoom: (id) => context.go(AppPaths.room(id)),
            ),
          );
        },
      ),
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
            child: ListenableBuilder(
              listenable: person,
              builder: (context, child) => Consumer(
                builder: (context, ref, _) => AdaptiveShell(
                  labels: labels,
                  destinations: destinations,
                  current: current,
                  profileCurrent: index == profileBranchIndex,
                  profileInitial: initialOf(name.name),
                  notificationsCurrent: index == notificationsBranchIndex,
                  // Watched on every page: it is what reads them.
                  unread: ref.watch(
                    notificationsProvider.select((now) => now.unread.length),
                  ),
                  address: state.uri.path,
                  // Choosing the current destination again returns to its root.
                  onDestination: (destination) => navigationShell.goBranch(
                    destination.index,
                    initialLocation: destination == current,
                  ),
                  onProfile: () => navigationShell.goBranch(
                    profileBranchIndex,
                    initialLocation: index == profileBranchIndex,
                  ),
                  onNotifications: () =>
                      navigationShell.goBranch(notificationsBranchIndex),
                  child: child!,
                ),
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
                    if (destination == AppDestination.rooms) {
                      return scoped(
                        RoomsListScreen(
                          onHome: destinations.contains(AppDestination.home)
                              ? () => context.go(AppPaths.home)
                              : null,
                          onRoom: (id) => context.go(AppPaths.room(id)),
                          onCreate: () => context.go(AppPaths.newRoom),
                          onRequest: (id) => context.go(AppPaths.request(id)),
                          onInvitation: (token) =>
                              context.go(AppPaths.invitation(token)),
                        ),
                      );
                    }
                    if (destination == AppDestination.home) {
                      return scoped(
                        HomeScreen(
                          onRoom: (id) => context.go(AppPaths.room(id)),
                          onRoomSession: (id) =>
                              context.go(AppPaths.session(id)),
                          onTitle: (id) => back.openTitle(
                            AppPaths.title(id),
                            from: AppDestination.home,
                          ),
                          onWatched: (id) => back.openTitle(
                            AppPaths.watched(id),
                            from: AppDestination.home,
                          ),
                          onCatchUp: (room, cycle) => context.go(
                            AppPaths.catchUp(room, cycle, fromHome: true),
                          ),
                          onSearch: (words) {
                            if (words != null) {
                              ProviderScope.containerOf(context)
                                  .read(titleSearchProvider.notifier)
                                  .lookFor(
                                    words,
                                    languageCode: Localizations.localeOf(
                                      context,
                                    ).languageCode,
                                  );
                            }
                            context.go(AppPaths.discover);
                          },
                          onCreate: () => context.go(AppPaths.newRoom),
                          onRequest: (id) => context.go(AppPaths.request(id)),
                          onInvitation: (token) =>
                              context.go(AppPaths.invitation(token)),
                          onSignIn: () => signOut(context),
                        ),
                      );
                    }
                    if (destination == AppDestination.discover) {
                      return scoped(
                        TitleSearchScreen(
                          // Only from the search: an import that ends after
                          // the person went elsewhere opens nothing.
                          onOpen: (id) {
                            final at = router
                                .routerDelegate
                                .currentConfiguration
                                .uri
                                .path;
                            if (at == AppPaths.discover) {
                              router.go(AppPaths.title(id));
                            }
                          },
                          onSignIn: () => signOut(context),
                        ),
                      );
                    }
                    return scoped(
                      MyListScreen(
                        onTitle: (id) => back.openTitle(
                          AppPaths.title(id),
                          from: AppDestination.myList,
                        ),
                        onSearch: () => context.go(AppPaths.discover),
                        onSignIn: () => signOut(context),
                      ),
                    );
                  },
                  routes: [
                    // The address of the result page before #34: a reload or
                    // an old link finds the search, never an empty page.
                    if (destination == AppDestination.discover)
                      GoRoute(
                        path: AppPaths.searchResultSegment,
                        redirect: (_, _) => AppPaths.discover,
                      ),
                    if (destination == AppDestination.rooms) ...[
                      // Before `:roomId`, which would take it.
                      GoRoute(
                        path: AppPaths.newRoomSegment,
                        parentNavigatorKey: root,
                        builder: (context, state) => scoped(
                          NewRoomPage(
                            onRooms: () => context.go(AppPaths.rooms),
                            onRoom: (id) => context.go(AppPaths.room(id)),
                            onNameNeeded: () =>
                                context.go(AppPaths.nameFrom(AppPaths.newRoom)),
                          ),
                        ),
                        onExit: (context, state) {
                          leaveNewRoom(context);
                          return true;
                        },
                      ),
                      GoRoute(
                        path: '${AppPaths.requestsSegment}/:requestId',
                        parentNavigatorKey: root,
                        builder: (context, state) => checked(
                          context,
                          state,
                          (id) => JoinRequestPage(
                            key: ValueKey(id),
                            requestId: id,
                            onRooms: () => context.go(AppPaths.rooms),
                          ),
                        ),
                      ),
                      GoRoute(
                        path: ':roomId',
                        builder: (context, state) => checked(
                          context,
                          state,
                          (roomId) => ListenableBuilder(
                            // As for a title: the page can stay in its tab.
                            listenable: back,
                            builder: (context, _) => RoomScreen(
                              // Another room is another page: go_router
                              // would keep the state, and its link.
                              key: ValueKey(roomId),
                              roomId: roomId,
                              onRooms: () => context.go(AppPaths.rooms),
                              onNotifications: back.roomNoticed
                                  ? () => context.go(AppPaths.notifications)
                                  : null,
                              onMembers: () =>
                                  context.go(AppPaths.members(roomId)),
                              onPropose: () => context.go(AppPaths.discover),
                              onCorrections: (id) =>
                                  context.go(AppPaths.corrections(roomId, id)),
                            ),
                          ),
                        ),
                        routes: [
                          GoRoute(
                            path: AppPaths.sessionSegment,
                            builder: (context, state) => checked(
                              context,
                              state,
                              (roomId) =>
                                  // With the playlist off, the page does not
                                  // exist (#47, QA condition 5).
                                  ProviderScope.containerOf(context)
                                      .read(playlistShownProvider)
                                  ? ConfirmSessionScreen(
                                      key: ValueKey(roomId),
                                      roomId: roomId,
                                      onRooms: () => context.go(AppPaths.rooms),
                                      onRoom: () =>
                                          context.go(AppPaths.room(roomId)),
                                    )
                                  : notFound(context),
                            ),
                          ),
                          GoRoute(
                            path: AppPaths.historySegment,
                            builder: (context, state) => checked(
                              context,
                              state,
                              (roomId) =>
                                  ProviderScope.containerOf(context)
                                      .read(playlistShownProvider)
                                  ? RoomHistoryScreen(
                                      key: ValueKey(roomId),
                                      roomId: roomId,
                                      onRooms: () => context.go(AppPaths.rooms),
                                      onRoom: () =>
                                          context.go(AppPaths.room(roomId)),
                                      onCorrect: (id) => context.go(
                                        AppPaths.correct(roomId, id),
                                      ),
                                      onCorrections: (id) => context.go(
                                        AppPaths.corrections(roomId, id),
                                      ),
                                    )
                                  : notFound(context),
                            ),
                            routes: [
                              GoRoute(
                                path: '${AppPaths.correctSegment}/:sessionId',
                                builder: (context, state) => checked(
                                  context,
                                  state,
                                  (roomId) =>
                                      ProviderScope.containerOf(context)
                                          .read(playlistShownProvider)
                                      ? CorrectSessionScreen(
                                          key: ValueKey(state.uri.path),
                                          roomId: roomId,
                                          sessionId: state
                                              .pathParameters['sessionId']!,
                                          onRooms: () =>
                                              context.go(AppPaths.rooms),
                                          onDone: () => context.go(
                                            AppPaths.history(roomId),
                                          ),
                                        )
                                      : notFound(context),
                                ),
                              ),
                              GoRoute(
                                path: AppPaths.deletedSegment,
                                builder: (context, state) => checked(
                                  context,
                                  state,
                                  (roomId) =>
                                      ProviderScope.containerOf(context)
                                          .read(playlistShownProvider)
                                      ? DeletedSessionsScreen(
                                          roomId: roomId,
                                          onRooms: () =>
                                              context.go(AppPaths.rooms),
                                          onBack: () => context.go(
                                            AppPaths.history(roomId),
                                          ),
                                        )
                                      : notFound(context),
                                ),
                              ),
                              GoRoute(
                                path:
                                    '${AppPaths.correctionsSegment}/:sessionId',
                                builder: (context, state) => checked(
                                  context,
                                  state,
                                  (roomId) =>
                                      ProviderScope.containerOf(context)
                                          .read(playlistShownProvider)
                                      ? SessionCorrectionsScreen(
                                          key: ValueKey(state.uri.path),
                                          roomId: roomId,
                                          sessionId: state
                                              .pathParameters['sessionId']!,
                                          onRooms: () =>
                                              context.go(AppPaths.rooms),
                                          onBack: () => context.go(
                                            AppPaths.history(roomId),
                                          ),
                                        )
                                      : notFound(context),
                                ),
                              ),
                            ],
                          ),
                          GoRoute(
                            path: '${AppPaths.catchUpSegment}/:cycleId',
                            builder: (context, state) =>
                                checked(context, state, (roomId) {
                                  final labels = AppLocalizations.of(context);
                                  final home =
                                      state.uri.queryParameters['from'] ==
                                      AppPaths.home;
                                  return ProviderScope.containerOf(context)
                                          .read(playlistShownProvider)
                                      ? CatchUpScreen(
                                          key: ValueKey(state.uri.path),
                                          roomId: roomId,
                                          cycleId:
                                              state.pathParameters['cycleId']!,
                                          // From the room, its name.
                                          backLabel: home
                                              ? labels.destination(
                                                  destinations.first,
                                                )
                                              : null,
                                          backSpoken: home
                                              ? labels.shellBackToHome
                                              : null,
                                          onBack: () => context.go(
                                            home
                                                ? AppPaths.home
                                                : AppPaths.room(roomId),
                                          ),
                                          onSignIn: () => signOut(context),
                                        )
                                      : notFound(context);
                                }),
                          ),
                          GoRoute(
                            path: AppPaths.membersSegment,
                            builder: (context, state) => checked(
                              context,
                              state,
                              (roomId) => RoomMembersScreen(
                                key: ValueKey(roomId),
                                roomId: roomId,
                                onRooms: () => context.go(AppPaths.rooms),
                                onRoom: () => context.go(AppPaths.room(roomId)),
                                onCorrections: (id) => context.go(
                                  AppPaths.corrections(roomId, id),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
                // A title page shows in the Discover tab.
                if (destination == AppDestination.discover)
                  GoRoute(
                    path: '${AppPaths.titles}/:titleId',
                    builder: (context, state) => checked(
                      context,
                      state,
                      (titleId) => ListenableBuilder(
                        // The page can stay in its tab and be opened again
                        // from elsewhere: what it says follows where it leads.
                        listenable: back,
                        builder: (context, _) {
                          final labels = AppLocalizations.of(context);
                          final (label, spoken) = switch (back.titleFrom) {
                            AppDestination.home => (
                              labels.shellHome,
                              labels.shellBackToHome,
                            ),
                            AppDestination.myList => (
                              labels.shellMyList,
                              labels.shellBackToMyList,
                            ),
                            _ => (labels.titleBack, labels.titleBackSpoken),
                          };
                          return TitleScreen(
                            // Another title is another page: go_router would
                            // keep the state of the first.
                            key: ValueKey(titleId),
                            workId: titleId,
                            backLabel: label,
                            backSpoken: spoken,
                            onBack: () => context.go(back.titleFrom.path),
                            onWork: (id) => context.go(AppPaths.title(id)),
                            onNewRoom: () => context.go(AppPaths.newRoom),
                            onNameNeeded: () => context.go(
                              AppPaths.nameFrom(AppPaths.title(titleId)),
                            ),
                            onSignIn: () => signOut(context),
                            onWatched: (at) =>
                                context.go(AppPaths.watched(titleId, at: at)),
                            onViewings: () =>
                                context.go(AppPaths.viewings(titleId)),
                            onStartAgain: () => context.go(
                              AppPaths.watched(titleId, again: true),
                            ),
                          );
                        },
                      ),
                    ),
                    routes: [
                      GoRoute(
                        path: AppPaths.watchedSegment,
                        builder: (context, state) => checked(
                          context,
                          state,
                          (titleId) =>
                              ProviderScope.containerOf(context)
                                  .read(playlistShownProvider)
                              ? SoloScreen(
                                  key: ValueKey((titleId, againIn(state.uri))),
                                  workId: titleId,
                                  at: episodeIn(state.uri),
                                  again: againIn(state.uri),
                                  onTitle: () =>
                                      context.go(AppPaths.title(titleId)),
                                  onResume: () =>
                                      context.go(AppPaths.watched(titleId)),
                                  onSignIn: () => signOut(context),
                                )
                              : notFound(context),
                        ),
                      ),
                      GoRoute(
                        path: AppPaths.viewingsSegment,
                        builder: (context, state) => checked(
                          context,
                          state,
                          (titleId) =>
                              ProviderScope.containerOf(context)
                                  .read(playlistShownProvider)
                              ? ViewingsScreen(
                                  key: ValueKey(titleId),
                                  workId: titleId,
                                  onTitle: () =>
                                      context.go(AppPaths.title(titleId)),
                                  onResume: () =>
                                      context.go(AppPaths.watched(titleId)),
                                  onStartAgain: () => context.go(
                                    AppPaths.watched(titleId, again: true),
                                  ),
                                  onSignIn: () => signOut(context),
                                )
                              : notFound(context),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppPaths.profile,
                builder: (context, state) => scoped(
                  ProfileScreen(
                    labels: AppLocalizations.of(context),
                    onName: () => context.go(AppPaths.rename),
                    onAppearance: () => context.go(AppPaths.appearance),
                    onLanguage: () => context.go(AppPaths.language),
                    onPrivacy: () => context.go(AppPaths.profilePrivacy),
                  ),
                ),
                routes: [
                  GoRoute(
                    path: AppPaths.nameSegment,
                    builder: (context, state) => scoped(
                      ProfileSubPage(
                        labels: AppLocalizations.of(context),
                        onBack: () => context.go(AppPaths.profile),
                        child: RenameScreen(
                          onSaved: () => context.go(AppPaths.profile),
                        ),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppPaths.appearanceSegment,
                    builder: (context, state) => scoped(
                      ProfileSubPage(
                        labels: AppLocalizations.of(context),
                        onBack: () => context.go(AppPaths.profile),
                        child: const AppearanceScreen(),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppPaths.languageSegment,
                    builder: (context, state) => scoped(
                      ProfileSubPage(
                        labels: AppLocalizations.of(context),
                        onBack: () => context.go(AppPaths.profile),
                        child: const LanguageScreen(),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppPaths.privacySegment,
                    parentNavigatorKey: root,
                    builder: privacyPage,
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppPaths.notifications,
                builder: (context, state) => scoped(
                  NotificationsScreen(
                    onRoom: back.openRoom,
                    onSignIn: () => signOut(context),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

/// The name of the page at [path], for the browser tab.
String pageName(AppLocalizations labels, String path) =>
    switch (parseAppLink(Uri(path: path))?.kind) {
      AppLinkKind.home => labels.shellHome,
      AppLinkKind.rooms || AppLinkKind.room => labels.shellRooms,
      AppLinkKind.newRoom => labels.roomNewTitle,
      AppLinkKind.members => labels.membersTitle,
      AppLinkKind.session => labels.sessionConfirm,
      AppLinkKind.history => labels.historyTitle,
      AppLinkKind.request => labels.waitTitle,
      AppLinkKind.discover ||
      AppLinkKind.searchResult ||
      AppLinkKind.title => labels.shellDiscover,
      AppLinkKind.catchUp => labels.catchUpAction,
      AppLinkKind.correct => labels.correctTitle,
      AppLinkKind.corrections => labels.correctionsTitle,
      AppLinkKind.deleted => labels.deletedTitle,
      AppLinkKind.watched => labels.soloWatched,
      AppLinkKind.viewings => labels.viewingsTitle,
      AppLinkKind.myList => labels.shellMyList,
      AppLinkKind.profile => labels.shellProfile,
      AppLinkKind.notifications => labels.notificationsTitle,
      AppLinkKind.appearance => labels.shellAppearance,
      AppLinkKind.language => labels.shellLanguage,
      AppLinkKind.rename => labels.nameLabel,
      AppLinkKind.invitation => labels.linkInviteHeading,
      AppLinkKind.signIn => labels.signInTitle,
      AppLinkKind.name => labels.nameTitle,
      AppLinkKind.privacy ||
      AppLinkKind.signInPrivacy ||
      AppLinkKind.profilePrivacy => labels.privacyTitle,
      null => labels.shellNotFoundTitle,
    };

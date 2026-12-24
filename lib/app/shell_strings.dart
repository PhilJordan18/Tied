import '../l10n/app_localizations.dart';
import 'app_routes.dart';

/// The shell strings that depend on a value.
extension ShellStrings on AppLocalizations {
  String destination(AppDestination destination) => switch (destination) {
    AppDestination.home => shellHome,
    AppDestination.rooms => shellRooms,
    AppDestination.discover => shellDiscover,
    AppDestination.myList => shellMyList,
  };

  /// The button that leads to [destination] when a page has nothing to show.
  String goTo(AppDestination destination) =>
      destination == AppDestination.home ? shellNotFoundAction : noAccessAction;

  /// Browser tab title: "Salons · Tied".
  String pageTitle(String page) => shellPageTitle(page, appName);
}

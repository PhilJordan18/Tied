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

  /// Browser tab title: "Salons · Tied".
  String pageTitle(String page) => shellPageTitle(page, appName);
}

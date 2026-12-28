import '../../data/my_list_repository.dart';
import '../../l10n/app_localizations.dart';
import 'my_list_provider.dart';

/// The words of the list (#21), shared by the page and the sheet.

/// Null for a title that Tied had to erase, or does not know.
String? listedName(ListedTitle title, String languageCode) =>
    title.work?.titles.shown(languageCode);

String statusWord(AppLocalizations labels, ListStatus status) =>
    switch (status) {
      ListStatus.watching => labels.listWatching,
      ListStatus.planned => labels.listPlanned,
      ListStatus.onHold => labels.listOnHold,
      ListStatus.completed => labels.listCompleted,
      ListStatus.dropped => labels.listDropped,
    };

String nothingWord(AppLocalizations labels, ListStatus status) =>
    switch (status) {
      ListStatus.watching => labels.listNoWatching,
      ListStatus.planned => labels.listNoPlanned,
      ListStatus.onHold => labels.listNoOnHold,
      ListStatus.completed => labels.listNoCompleted,
      ListStatus.dropped => labels.listNoDropped,
    };

/// How far the person is. [gone]: a title without a name, whose number of
/// episodes says nothing any more.
String progressWord(
  AppLocalizations labels,
  ListedTitle title, {
  required bool gone,
}) {
  final (:seen, :total, status: _, workId: _) = title.entry;
  if (gone) return labels.listSeen(seen);
  if (title.work?.film ?? false) {
    return seen > 0 ? labels.listFilmSeen : labels.searchFilm;
  }
  if (total == null) return labels.listSeen(seen);
  return seen > 0
      ? labels.listProgress(seen, total)
      : labels.listEpisodes(total);
}

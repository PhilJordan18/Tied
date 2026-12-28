import '../catalog_repository.dart';
import '../library_repository.dart';
import '../my_list_repository.dart' show ListStatus;
import '../rooms_repository.dart';
import '../sessions_repository.dart';
import '../title_search_repository.dart';

/// A work the fixture search can find (#33): its result in each interface
/// language, and the other names it answers to (romaji, other spellings),
/// which the real source matches but never returns.
typedef FixtureSearchEntry = ({
  Map<String, TitleSearchResult> byLanguage,
  List<String> aliases,
});

/// A room with its members; the first one created it.
typedef FixtureRoom = ({Room room, List<String> memberIds, DateTime since});

/// A title in the playlist of a room, and the member who proposed it.
typedef FixtureProposal = ({
  String id,
  String roomId,
  String titleId,
  String by,
});

/// Invented data, taken from the design hand-off (`docs/design/`). People,
/// rooms, dates and ratings are made up; titles and episode counts are
/// illustrative, not catalog data. Identifiers are opaque fixture strings
/// until #31 decides the real ones.
abstract final class Fx {
  static const phil = 'fx-member-phil';
  static const lina = 'fx-member-lina';
  static const noah = 'fx-member-noah';
  static const sami = 'fx-member-sami';

  static const lesCorbeaux = 'fx-room-les-corbeaux';
  static const nousDeux = 'fx-room-nous-deux';

  static const pancreas = 'fx-title-pancreas';
  static const haikyu = 'fx-title-haikyu';
  static const haikyuSpecial = 'fx-title-haikyu-special';
  static const haikyuFilm = 'fx-title-haikyu-film';
  static const eightySix = 'fx-title-86';

  static const names = {phil: 'Phil', lina: 'Lina', noah: 'Noah', sami: 'Sami'};

  static final rooms = <FixtureRoom>[
    (
      room: const Room(id: lesCorbeaux, name: 'Les Corbeaux'),
      memberIds: [lina, noah, phil],
      since: DateTime.utc(2026, 11, 20),
    ),
    (
      room: const Room(id: nousDeux, name: 'Nous deux'),
      memberIds: [phil, lina],
      since: DateTime.utc(2026, 11, 27),
    ),
  ];

  static const titles = [
    CatalogTitle(
      id: pancreas,
      name: 'I Want to Eat Your Pancreas',
      kind: TitleKind.film,
      episodeCount: 1,
    ),
    CatalogTitle(
      id: haikyu,
      name: 'Haikyu!!',
      kind: TitleKind.series,
      episodeCount: 85,
      seasons: [
        Season(number: 1, firstEpisode: 1, episodeCount: 25),
        Season(number: 2, firstEpisode: 26, episodeCount: 25),
        Season(number: 3, firstEpisode: 51, episodeCount: 10),
        Season(number: 4, firstEpisode: 61, episodeCount: 25),
      ],
    ),
    CatalogTitle(
      id: haikyuSpecial,
      name: 'Haikyu!! Land vs. Sky',
      kind: TitleKind.special,
      episodeCount: 2,
      relation: TitleRelation(
        kind: TitleRelationKind.special,
        toTitleId: haikyu,
      ),
    ),
    CatalogTitle(
      id: haikyuFilm,
      name: 'Haikyu!! The Dumpster Battle',
      kind: TitleKind.film,
      episodeCount: 1,
      relation: TitleRelation(
        kind: TitleRelationKind.sequel,
        toTitleId: haikyu,
      ),
    ),
    CatalogTitle(
      id: eightySix,
      name: '86',
      kind: TitleKind.series,
      episodeCount: 23,
      seasons: [Season(number: 1, firstEpisode: 1, episodeCount: 23)],
    ),
  ];

  /// The structure of #31 for the title page (#34), beside [titles] so that
  /// nothing they hold changes: for each series, the season whose parts end
  /// after the given episode numbers, and its aired specials. Illustrative.
  static const partBreaks = {
    eightySix: {
      1: [11],
    },
  };
  static const specials = {eightySix: 5, haikyu: 2};

  /// Illustrative, like [titles]. The two Pancreas films reproduce the
  /// homonyms TMDB returns for the investigation titles of #29; "K" is a
  /// one-letter title (#33, QA point 1).
  static final searchEntries = <FixtureSearchEntry>[
    _entry(
      key: pancreas,
      en: 'I Want to Eat Your Pancreas',
      fr: 'Je veux manger ton pancréas',
      original: '君の膵臓をたべたい',
      kind: TitleKind.film,
      year: 2018,
      animation: true,
      aliases: ['Kimi no Suizō o Tabetai', 'Kimi no Suizou wo Tabetai'],
    ),
    _entry(
      key: 'fx-title-pancreas-live-action',
      en: 'Let Me Eat Your Pancreas',
      fr: 'Let Me Eat Your Pancreas',
      original: '君の膵臓をたべたい',
      kind: TitleKind.film,
      year: 2017,
      animation: false,
      aliases: ['Kimi no Suizō o Tabetai', 'Je veux manger ton pancréas'],
    ),
    _entry(
      key: haikyu,
      en: 'Haikyu!!',
      fr: 'Haikyu!!',
      original: 'ハイキュー!!',
      kind: TitleKind.series,
      year: 2014,
      animation: true,
    ),
    _entry(
      key: eightySix,
      en: '86 EIGHTY-SIX',
      fr: '86 EIGHTY-SIX',
      original: '86―エイティシックス―',
      kind: TitleKind.series,
      year: 2021,
      animation: true,
      aliases: ['Eighty Six'],
    ),
    _entry(
      key: 'fx-title-k',
      en: 'K',
      fr: 'K',
      original: 'K',
      kind: TitleKind.series,
      year: 2012,
      animation: true,
    ),
  ];

  static FixtureSearchEntry _entry({
    required String key,
    required String en,
    required String fr,
    required String original,
    required TitleKind kind,
    required int year,
    required bool animation,
    List<String> aliases = const [],
  }) {
    TitleSearchResult result(String title) => TitleSearchResult(
      key: key,
      title: title,
      originalTitle: original,
      kind: kind,
      year: year,
      animation: animation,
    );
    return (byLanguage: {'en': result(en), 'fr': result(fr)}, aliases: aliases);
  }

  static const playlist = <FixtureProposal>[
    (id: 'fx-entry-1', roomId: lesCorbeaux, titleId: haikyu, by: lina),
    (id: 'fx-entry-2', roomId: lesCorbeaux, titleId: pancreas, by: noah),
    (id: 'fx-entry-3', roomId: nousDeux, titleId: eightySix, by: phil),
  ];

  /// S1 of #1: the room watched 1–5 together.
  static final sessions = [
    WatchSession(
      id: 'fx-session-1',
      roomId: lesCorbeaux,
      titleId: haikyu,
      episodes: const {1, 2, 3, 4, 5},
      attendeeIds: const {lina, noah, phil},
      confirmedAt: DateTime.utc(2026, 11, 20, 20),
    ),
  ];

  static final viewings = [
    // S7 of #1: Phil's earlier complete viewing and its rating.
    Viewing(
      id: 'fx-viewing-phil-haikyu-2021',
      memberId: phil,
      titleId: haikyu,
      context: const SoloContext(),
      startedOn: DateTime.utc(2021, 3, 1),
      watched: {for (var episode = 1; episode <= 85; episode++) episode},
      rating: 9,
    ),
    Viewing(
      id: 'fx-viewing-phil-86-2023',
      memberId: phil,
      titleId: eightySix,
      context: const SoloContext(),
      startedOn: DateTime.utc(2023, 5, 1),
      watched: {for (var episode = 1; episode <= 23; episode++) episode},
      rating: 8,
    ),
    // S1 of #1: each member's own progress in the room, 1–5.
    for (final member in const [lina, noah, phil])
      Viewing(
        id: 'fx-viewing-$member-haikyu-corbeaux',
        memberId: member,
        titleId: haikyu,
        context: const RoomContext(lesCorbeaux),
        startedOn: DateTime.utc(2026, 11, 20),
        watched: const {1, 2, 3, 4, 5},
      ),
  ];

  /// The sample viewer's list (#21).
  static const myList = {
    haikyu: ListStatus.watching,
    haikyuFilm: ListStatus.planned,
    eightySix: ListStatus.completed,
  };

  static const rewatchReminders = [
    RewatchReminder(memberId: phil, titleId: eightySix, episode: 11),
  ];
}

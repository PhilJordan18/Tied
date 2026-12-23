import '../catalog_repository.dart';
import '../library_repository.dart';
import '../playlist_repository.dart';
import '../rooms_repository.dart';
import '../sessions_repository.dart';

/// A room with its members; the first one created it.
typedef FixtureRoom = ({Room room, List<String> memberIds, DateTime since});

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

  static const playlist = [
    PlaylistEntry(roomId: lesCorbeaux, titleId: haikyu, proposedBy: lina),
    PlaylistEntry(roomId: lesCorbeaux, titleId: pancreas, proposedBy: noah),
    PlaylistEntry(roomId: nousDeux, titleId: eightySix, proposedBy: phil),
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

  static const rewatchReminders = [
    RewatchReminder(memberId: phil, titleId: eightySix, episode: 11),
  ];
}

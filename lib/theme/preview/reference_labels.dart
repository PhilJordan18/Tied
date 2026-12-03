import 'dart:ui';

/// Sample content of the reference screen, in French and in English. It is
/// fixture text for the theme preview and its tests, not product copy.
class ReferenceLabels {
  const ReferenceLabels._({
    required this.heroTitle,
    required this.room,
    required this.season,
    required this.pill,
    required this.catchUp,
    required this.primaryAction,
    required this.secondaryAction,
    required this.alsoHeading,
    required this.badges,
    required this.tileCaptions,
    required this.roomsHeading,
    required this.roomSubtitles,
    required this.destinations,
  });

  final String heroTitle;
  final String room;
  final String season;
  final String pill;
  final String catchUp;
  final String primaryAction;
  final String secondaryAction;
  final String alsoHeading;
  final List<String> badges;
  final List<String> tileCaptions;
  final String roomsHeading;
  final List<String> roomSubtitles;
  final List<String> destinations;

  static const ReferenceLabels fr = ReferenceLabels._(
    heroTitle: 'Hai\nkyu!!',
    room: 'Les Corbeaux',
    season: 'Haikyu!! · Saison 1',
    pill: 'Reprise · Épisode 10',
    catchUp: 'Pour toi · 6 à 9 à rattraper',
    primaryAction: 'Confirmer une séance',
    secondaryAction: 'Rattraper',
    alsoHeading: 'À voir aussi',
    badges: ['En suspens', '2 nouveaux', 'Proposé'],
    tileCaptions: ['Solo · ép. 12', 'Nous deux', 'Nous deux'],
    roomsHeading: 'Mes salons',
    roomSubtitles: [
      'Prochain : 86 EIGHTY-SIX',
      'Haikyu!! · reprise épisode 10',
    ],
    destinations: ['Accueil', 'Salons', 'Découvrir', 'Ma liste'],
  );

  static const ReferenceLabels en = ReferenceLabels._(
    heroTitle: 'Hai\nkyu!!',
    room: 'Les Corbeaux',
    season: 'Haikyu!! · Season 1',
    pill: 'Resume · Episode 10',
    catchUp: 'For you · 6 to 9 to catch up',
    primaryAction: 'Confirm a session',
    secondaryAction: 'Catch up',
    alsoHeading: 'Also watching',
    badges: ['On hold', '2 new', 'Suggested'],
    tileCaptions: ['Solo · ep. 12', 'Nous deux', 'Nous deux'],
    roomsHeading: 'My rooms',
    roomSubtitles: ['Next: 86 EIGHTY-SIX', 'Haikyu!! · resumes at episode 10'],
    destinations: ['Home', 'Rooms', 'Discover', 'My list'],
  );
}

/// Poster tiles keep their own colours in every mode. These stand in for
/// real artwork.
abstract final class ReferencePosters {
  static const Color haikyu = Color(0xFF1F2A44);
  static const Color frieren = Color(0xFF24403A);
  static const Color danDaDan = Color(0xFF3A2A52);
  static const Color eightySix = Color(0xFF4A2F2B);
  static const Color ink = Color(0xFFF5F1E8);
}

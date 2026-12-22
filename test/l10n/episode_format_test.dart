import 'package:flutter_test/flutter_test.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/l10n/episode_format.dart';

import '../support/l10n.dart';

void main() {
  final fr = l10nOf(AppLanguage.fr);
  final en = l10nOf(AppLanguage.en);

  test('a count of episodes takes the plural of its language', () {
    expect(fr.episodeCount(0), '0 épisode', reason: 'French: zero is singular');
    expect(fr.episodeCount(1), '1 épisode');
    expect(fr.episodeCount(4), '4 épisodes');
    expect(en.episodeCount(0), '0 episodes');
    expect(en.episodeCount(1), '1 episode');
    expect(en.episodeCount(4), '4 episodes');
  });

  test('a range is "6 à 9" in French and "6–9" with an en dash in English', () {
    expect(fr.episodeSpan(6, 9), '6 à 9');
    expect(en.episodeSpan(6, 9), '6–9');
    expect(en.episodeSpan(6, 9).codeUnitAt(1), 0x2013);
  });

  test('a range of one episode is that episode', () {
    expect(fr.episodeSpan(7, 7), '7');
    expect(en.episodeSpan(7, 7), '7');
  });

  test('a list is joined the way each language writes it', () {
    expect(fr.listOf(const []), '');
    expect(fr.listOf(const ['4']), '4');
    expect(fr.listOf(const ['4', '7']), '4 et 7');
    expect(en.listOf(const ['4', '7']), '4 and 7');
    expect(fr.listOf(const ['4', '7', '9']), '4, 7 et 9');
    expect(en.listOf(const ['4', '7', '9']), '4, 7, and 9');
  });

  test('episode numbers are written as runs, whatever their order', () {
    expect(fr.episodeNumbers(const [9, 6, 8, 7]), '6 à 9');
    expect(en.episodeNumbers(const [6, 7, 8, 9]), '6–9');
    expect(fr.episodeNumbers(const [4, 7]), '4 et 7');
    expect(fr.episodeNumbers(const [6, 7]), '6 à 7', reason: 'as 8–9 in #1');
    expect(fr.episodeNumbers(const [2, 6, 7, 8]), '2 et 6 à 8');
    expect(en.episodeNumbers(const [2, 6, 7, 8, 12]), '2, 6–8, and 12');
    expect(en.episodeNumbers(const [5, 5]), '5', reason: 'no duplicate');
    expect(en.episodeNumbers(const []), '');
  });

  test('a range is said "to" aloud, where the dash cannot be heard', () {
    expect(en.episodeNumbersSpoken(const [6, 7, 8, 9]), '6 to 9');
    expect(en.episodeNumbersSpoken(const [2, 6, 7, 8]), '2 and 6 to 8');
    expect(en.episodeNumbersSpoken(const [8]), '8');
    expect(fr.episodeNumbersSpoken(const [6, 7, 8, 9]), '6 à 9');
  });

  test('a count out of a total', () {
    expect(fr.countOfTotal(2, 3), '2 sur 3');
    expect(en.countOfTotal(2, 3), '2 of 3');
  });

  test('the two messages of the mock-ups, in both languages', () {
    expect(fr.resumeEpisode(10), 'Reprise · épisode 10');
    expect(en.resumeEpisode(10), 'Resume · episode 10');
    expect(
      fr.forYouCatchUp(fr.episodeNumbers(const [6, 7, 8, 9])),
      'Pour toi · 6 à 9 à rattraper',
    );
    expect(
      en.forYouCatchUp(en.episodeNumbers(const [6, 7, 8, 9])),
      'For you · 6–9 to catch up',
    );
  });

  test('the shared vocabulary of docs/product.md', () {
    expect((fr.vocabRoom, en.vocabRoom), ('salon', 'room'));
    expect((fr.vocabPlaylist, en.vocabPlaylist), ('playlist', 'playlist'));
    expect(
      (fr.vocabWatchSession, en.vocabWatchSession),
      ('séance', 'watch session'),
    );
    expect((fr.vocabSession, en.vocabSession), ('séance', 'session'));
    expect((fr.vocabCatchUp, en.vocabCatchUp), ('À rattraper', 'Catch up'));
    expect(
      (fr.vocabRewatchReminder, en.vocabRewatchReminder),
      ('À revoir', 'Rewatch reminder'),
    );
  });
}

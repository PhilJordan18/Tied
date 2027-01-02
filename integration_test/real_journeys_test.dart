import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_store.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/l10n/episode_format.dart';
import 'package:tied/main.dart' as app;

import 'support/drive.dart';

/// #11: journeys first built on fixtures, in the real app on a disposable
/// Supabase stack filled with the demo data of #74. Run it with
/// `tool/real_journeys.sh`, which gives the values below.
///
/// Each journey is read twice: on the screen of the person who acts, then by
/// another person of the room, signed in afresh, from what the server kept.
///
/// Demo data: Les Corbeaux (Lina, Noah, Phil) watched Haikyu!! 1–5 together,
/// and Phil had watched the whole series alone before. Nous deux (Phil, Lina)
/// watched 86 1–2, then 3 without Lina.

/// `tool/first_evening_codes.py`, beside the stack.
const _helper = String.fromEnvironment('EVENING_HELPER');

/// `tool/lost_answer.py`, between the app and the stack. Only for `sessions`.
const _relay = String.fromEnvironment('JOURNEY_RELAY');

/// The IDs of Haikyu!!, 86 EIGHTY-SIX and I Want to Eat Your Pancreas, and in
/// the catalog group the long title of `tool/real_journeys_catalog.sql`.
const _titles = String.fromEnvironment('JOURNEY_TITLES');

/// `sessions`, `home`, `catalog` or `endings`.
const _group = String.fromEnvironment('JOURNEY_GROUP');

const _lina = 'lina@example.test';
const _noah = 'noah@example.test';
const _phil = 'phil@example.test';
const _zoe = 'zoe@example.test';
const _corbeaux = 'Les Corbeaux';
const _nousDeux = 'Nous deux';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('journeys on a real server: $_group', (tester) async {
    final run = _Run(tester);
    final pancreas = _titles.split(',')[2];
    await (await openInterfaceLanguageStore()).write(AppLanguage.en);
    await app.main();

    if (_group == 'sessions') {
      await run.step('1. Lina confirms 6–7 with everyone', () async {
        await run.signIn(_lina);
        await run.openRoom(_corbeaux);
        await run.read((l) => l.resumeEpisode(6));
        await run.tap(run.key('session-confirm'));
        await run.read((l) => l.sessionHowFar);
        await run.tap(find.text('7'));
        await run.press((l) => l.sessionContinue);
        await run.read((l) => l.sessionPeopleCount(3));
        await run.press((l) => l.sessionConfirm);
        await run.read((l) => l.sessionSaved);
        await run.press((l) => l.sessionDone);
        await run.read((l) => l.resumeEpisode(8));
        await run.signOut();
      });

      await run.step('1b. Noah reads it: resume at 8, two evenings', () async {
        await run.signIn(_noah);
        await run.see(run.key('home-open'));
        await run.read((l) => l.resumeEpisode(8));
        await run.openHistory(_corbeaux);
        await run.count(run.keyFrom('history-session-'), 2);
        await run.read((l) => l.episodeNumbers([6, 7]));
        await run.signOut();
      });

      await run.step('2. Lina corrects it: Noah was not there', () async {
        await run.signIn(_lina);
        await run.openHistory(_corbeaux);
        await run.tap(run.topmost('history-correct-'));
        await run.tap(run.person('Noah'));
        await run.tap(run.key('correct-save'));
        await run.read((l) => l.historyBefore('').trim());
        await run.read((l) => l.historyCorrectedBy('Lina', '').split(',')[0]);
        await run.signOut();
      });

      await run.step('2b. Noah reads it: 6–7 to catch up', () async {
        await run.signIn(_noah);
        await run.see(run.gap);
        await run.read((l) => l.forYouCatchUp('6–7'));
        await run.openHistory(_corbeaux);
        await run.read((l) => l.historyCorrectedBy('Lina', '').split(',')[0]);
        await run.signOut();
      });

      await run.step('3. Lina deletes it', () async {
        await run.signIn(_lina);
        await run.openHistory(_corbeaux);
        await run.tap(run.topmost('history-correct-'));
        await run.tap(run.key('correct-delete'));
        await run.tap(run.key('delete-confirm'));
        await run.read((l) => l.deletedCount(1));
        await run.count(run.keyFrom('history-session-'), 1);
        await run.tap(run.key('history-deleted'));
        await run.see(run.keyFrom('deleted-'));
        await run.read((l) => l.deletedBy('Lina', '').split(',')[0]);
        await run.openRoom(_corbeaux);
        await run.read((l) => l.resumeEpisode(6));
        await run.signOut();
      });

      await run.step(
        '3b. Noah reads it: nothing to catch up, resume at 6',
        () async {
          await run.signIn(_noah);
          await run.see(run.key('home-open'));
          await run.read((l) => l.resumeEpisode(6));
          await run.stillAbsent(run.gap);
          await run.openHistory(_corbeaux);
          await run.count(run.keyFrom('history-session-'), 1);
          await run.tap(run.key('history-deleted'));
          await run.read((l) => l.deletedBy('Lina', '').split(',')[0]);
          await run.signOut();
        },
      );

      await run.step('4. Lina confirms 6–7, the answer never comes', () async {
        await run.signIn(_lina);
        await run.openRoom(_corbeaux);
        await run.tap(run.key('session-confirm'));
        await run.read((l) => l.sessionHowFar);
        await run.tap(find.text('7'));
        await run.press((l) => l.sessionContinue);
        await run.read((l) => l.sessionPeopleCount(3));
        await run.relay('hold');
        await run.press((l) => l.sessionConfirm);
        // The app gives up by itself, and never says "saved" meanwhile.
        await run.until(() {
          if (run.shows((l) => l.sessionSaved)) {
            fail('saved, without an answer');
          }
          return run.shows((l) => l.sessionNotSaved);
        }, 'not saved yet');
        await run.read((l) => l.errorTimeout);
      });

      await run.step('4b. Lina sends it again: one evening', () async {
        final first = await run.relay('release');
        expect(first, hasLength(1), reason: 'the server recorded it');
        expect(first.single['already'], isFalse);
        await run.openRoom(_corbeaux);
        await run.tap(run.key('pending-send-button'));
        // Exactly: "Not saved yet" has the same word.
        await run.see(find.text(run.labels.pendingSaved));
        await run.gone(run.key('pending-send-button'));
        final both = await run.relay('release');
        expect(both, hasLength(2));
        expect(both.last['session'], first.single['session']);
        expect(both.last['already'], isTrue, reason: 'the same key again');
        await run.openHistory(_corbeaux);
        await run.count(run.keyFrom('history-session-'), 2);
        await run.signOut();
      });

      await run.step('4c. Noah reads it: two evenings, resume at 8', () async {
        await run.signIn(_noah);
        await run.see(run.key('home-open'));
        await run.read((l) => l.resumeEpisode(8));
        await run.openHistory(_corbeaux);
        await run.count(run.keyFrom('history-session-'), 2);
        await run.stillAbsent(run.keyFrom('history-session-').at(2));
        await run.read((l) => l.episodeNumbers([6, 7]));
        await run.signOut();
      });
    } else if (_group == 'endings') {
      final card = run.key('archive-request');
      await run.step(
        '10b. Phil asks to archive Nous deux, then cancels',
        () async {
          await run.signIn(_phil);
          await run.openRoom(_nousDeux);
          await run.tap(run.key('room-members'));
          await run.tap(run.key('room-archive'));
          await run.tap(run.key('leave-other'));
          await run.read((l) => l.archiveAsked);
          await run.openRoom(_nousDeux);
          await run.tap(run.key('archive-cancel'));
          await run.gone(card);
          await run.signOut();
          await run.signIn(_lina);
          await run.openRoom(_nousDeux);
          await run.see(run.key('room-members'));
          await run.stillAbsent(card);
          await run.signOut();
        },
      );
      await run.step(
        '11. Phil asks to archive Nous deux, Lina declines',
        () async {
          await run.signIn(_phil);
          await run.openRoom(_nousDeux);
          await run.tap(run.key('room-members'));
          await run.tap(run.key('room-archive'));
          await run.read((l) => l.archiveNeedsOther);
          await run.tap(run.key('leave-other'));
          await run.read((l) => l.archiveAsked);
          await run.signOut();
          await run.signIn(_lina);
          await run.openRoom(_nousDeux);
          await run.readIn(card, (l) => l.archiveOffer('Phil'));
          await run.tap(run.key('archive-refuse'));
          await run.gone(card);
          await run.signOut();
        },
      );

      await run.step('11b. Phil reads the refusal: the room goes on', () async {
        await run.signIn(_phil);
        await run.see(run.key('nav-notifications-count'));
        await run.open('/notifications');
        await run.read((l) => l.notificationsArchiveRefused);
        await run.openRoom(_nousDeux);
        await run.tap(run.key('room-members'));
        await run.readIn(run.key('room-archive'), (l) => l.archiveRoom);
      });

      await run.step('12. Phil asks again, Lina accepts', () async {
        await run.tap(run.key('room-archive'));
        await run.tap(run.key('leave-other'));
        await run.read((l) => l.archiveAsked);
        await run.signOut();
        await run.signIn(_lina);
        await run.openRoom(_nousDeux);
        await run.tap(run.key('archive-accept'));
        // Accepting shows what the archive ends, then asks again.
        await run.read((l) => l.archiveReadOnly);
        await run.tap(run.key('leave-other'));
        await run.read((l) => l.archivedBy('Phil', 'Lina'));
        await run.signOut();
      });

      await run.step(
        '12b. Phil reads the archive, with nothing to change',
        () async {
          await run.signIn(_phil);
          await run.open('/rooms');
          await run.readIn(run.keyFrom('archive-card-'), (_) => _nousDeux);
          await run.stillAbsent(
            find.ancestor(
              of: find.text(_nousDeux),
              matching: run.keyFrom('room-card-'),
            ),
          );
          await run.tap(run.keyFrom('archive-card-'));
          await run.read((l) => l.archivedBy('Phil', 'Lina'));
          await run.tap(run.key('archive-sessions'));
          await run.read((l) => l.episodeNumbers([3]));
          await run.stillAbsent(run.key('session-confirm'));
          await run.signOut();
        },
      );

      await run.step(
        '13. Lina leaves the archive; Phil still reads it',
        () async {
          await run.signIn(_lina);
          await run.open('/rooms');
          final archive = run.keyFrom('archive-card-');
          await run.see(archive);
          final address =
              (archive.evaluate().first.widget.key! as ValueKey<String>).value
                  .replaceFirst('archive-card-', '/rooms/');
          await run.tap(archive);
          await run.tap(run.key('archive-members'));
          await run.tap(run.key('room-leave'));
          await run.read((l) => l.leaveArchiveBody);
          await run.tap(run.key('leave-other'));
          await run.see(run.key('rooms-create'));
          await run.stillAbsent(run.keyFrom('archive-card-'));
          // The old address shows nothing of the archive any more.
          await run.open(address);
          await run.stillAbsent(find.textContaining('accepted by'));
          await run.stillAbsent(run.key('archive-sessions'));
          await run.signOut();
          await run.signIn(_phil);
          await run.open('/rooms');
          await run.tap(run.keyFrom('archive-card-'));
          await run.read((l) => l.archivedBy('Phil', 'Lina'));
          await run.signOut();
        },
      );

      await run.step('14. Lina hands Les Corbeaux over to Noah', () async {
        await run.signIn(_lina);
        await run.openRoom(_corbeaux);
        await run.tap(run.key('room-members'));
        await run.tap(run.key('room-leave'));
        await run.read((l) => l.takeOverTitle);
        await run.tap(
          find.ancestor(of: find.text('Noah'), matching: run.keyFrom('heir-')),
        );
        await run.press((l) => l.takeOverNext);
        await run.read((l) => l.takeOverBody('Noah'));
        await run.tap(run.key('leave-other'));
        await run.read((l) => l.leftTitle(_corbeaux));
        await run.stillAbsent(find.text(_corbeaux));
        await run.signOut();
      });

      await run.step('14b. Noah runs the room now; Phil leaves it', () async {
        await run.signIn(_noah);
        await run.openRoom(_corbeaux);
        await run.tap(run.key('room-members'));
        await run.see(run.key('room-archive'));
        await run.stillAbsent(find.text('Lina'));
        await run.signOut();
        await run.signIn(_phil);
        await run.openRoom(_corbeaux);
        await run.tap(run.key('room-members'));
        await run.stillAbsent(run.key('room-archive'));
        await run.tap(run.key('room-leave'));
        await run.read((l) => l.leaveBody);
        await run.tap(run.key('leave-other'));
        await run.read((l) => l.leftTitle(_corbeaux));
        await run.stillAbsent(find.text(_corbeaux));
        await run.signOut();
      });

      await run.step('15. Noah, alone, leaves and closes the room', () async {
        await run.signIn(_noah);
        await run.openRoom(_corbeaux);
        await run.tap(run.key('room-members'));
        await run.tap(run.key('room-leave'));
        await run.read((l) => l.closeBody);
        await run.tap(run.key('leave-other'));
        await run.read((l) => l.leftTitle(_corbeaux));
        await run.stillAbsent(find.text(_corbeaux));
        await run.signOut();
      });

      await run.step(
        '15b. Noah again: no room, no archive, his episodes kept',
        () async {
          final haikyu = _titles.split(',').first;
          await run.signIn(_noah);
          await run.open('/rooms');
          await run.read((l) => l.roomsEmptyTitle);
          await run.stillAbsent(find.text(_corbeaux));
          await run.open('/titles/$haikyu');
          // Leaving takes the access away, not what he watched (AGENTS.md): season 1
          // still says 5 of its 25 episodes.
          await run.read((l) => l.countOfTotal(5, 25));
          await run.signOut();
        },
      );
    } else if (_group == 'catalog') {
      final long = _titles.split(',')[3];
      const longEn = 'The Extraordinarily Long and Entirely Made-Up Chronicle';
      const longFr = 'La chronique extraordinairement longue';
      // A drawing that overflows fails the test by itself: Flutter reports it.
      await run.step(
        '8. Zoé: a very long title, without a poster, on 360 px',
        () async {
          // The width of a small phone, whatever the browser window: Chrome
          // without a screen keeps its own size.
          final view = tester.view;
          view.physicalSize = Size(360, 780) * view.devicePixelRatio;
          addTearDown(view.resetPhysicalSize);
          await tester.pump();
          expect(
            MediaQuery.sizeOf(tester.element(find.byType(Scaffold).first))
                .width,
            360,
          );
          await run.signIn(_zoe);
          await run.see(run.key('home-open'));
          await run.read((_) => longEn);
          await run.open('/titles/$long');
          await run.read((_) => longEn);
          await run.openRoom('Soirée longue');
          await run.read((_) => longEn);
          await run.read((_) => 'Pancreas');
          await run.tap(run.key('room-history'));
          await run.see(run.keyFrom('history-session-'));
          await run.read((_) => longEn);
          await run.open('/my-list');
          await run.readIn(run.key('list-row-$long'), (_) => longEn);
        },
      );

      await run.step('9. The same in French', () async {
        await run.open('/me/language');
        await run.tap(run.key('language-row-fr'));
        await run.open('/');
        await run.read((_) => longFr);
        await run.open('/titles/$long');
        await run.read((_) => longFr);
        await run.open('/my-list');
        await run.readIn(run.key('list-row-$long'), (_) => longFr);
        await run.open('/me/language');
        await run.tap(run.key('language-row-en'));
      });

      await run.step(
        '10. Search on the real source, then open a film',
        () async {
          await run.open('/discover');
          await run.type(run.key('search-field'), 'haikyu');
          // In a result row: an empty answer also writes the words searched.
          await run.see(
            find.ancestor(
              of: find.textContaining('Haikyu'),
              matching: find.byType(InkWell),
            ),
          );
          await run.tap(run.key('search-clear'));
          await run.type(run.key('search-field'), 'pancreas');
          // Imported from TMDB by the catalog function, then shown.
          await run.tap(
            find.ancestor(
              of: find.textContaining('Pancreas'),
              matching: find.byType(InkWell),
            ),
          );
          await run.read((l) => l.searchFilm);
          await run.see(run.key('watched-alone'));
          await run.signOut();
        },
      );

      await run.step('11. Phil alternates Nous deux; Lina reads it', () async {
        // Above one another on the screen, from the top.
        Future<void> inOrder(List<String> titles) => run.until(() {
          final tops = [
            for (final title in titles)
              find.text(title).evaluate().firstOrNull?.renderObject,
          ];
          if (tops.contains(null)) return false;
          final ys = [
            for (final box in tops)
              (box! as RenderBox).localToGlobal(Offset.zero).dy,
          ];
          for (var i = 1; i < ys.length; i++) {
            if (ys[i] <= ys[i - 1]) return false;
          }
          return true;
        }, titles.join(' > '));
        const battle = 'Haikyu!! The Dumpster Battle';
        const pancreasTitle = 'I Want to Eat Your Pancreas';
        const haikyu = 'Haikyu!!';
        await run.signIn(_phil);
        await run.openRoom(_nousDeux);
        await inOrder([battle, haikyu, pancreasTitle]);
        await run.tap(run.key('playlist-alternate'));
        await run.read((l) => l.alternateUp(1));
        await run.press((l) => l.alternateApply);
        await inOrder([battle, pancreasTitle, haikyu]);
        await run.signOut();
        await run.signIn(_lina);
        await run.openRoom(_nousDeux);
        await inOrder([battle, pancreasTitle, haikyu]);
        await run.signOut();
      });
    } else {
      await run.step(
        '4. Lina on Home: both rooms, episode 3 to catch up',
        () async {
          await run.signIn(_lina);
          await run.see(run.key('home-open'));
          await run.read((_) => _corbeaux);
          await run.read((_) => _nousDeux);
          // Nous deux first, at 4; Les Corbeaux in the rows below, at 6.
          await run.read((l) => l.resumeEpisode(4));
          await run.read((l) => l.forYouCatchUp('3'));
          await run.see(run.gap);
          await run.readIn(
            find.ancestor(
              of: find.text(_corbeaux),
              matching: run.keyFrom('home-row-'),
            ),
            (_) => '6',
          );
        },
      );

      await run.step('5. Lina catches up episode 3 alone', () async {
        await run.tap(run.gap);
        await run.tap(run.keyFrom('catch-up-3-'));
        await run.tap(run.key('catch-up-confirm'));
        await run.read((l) => l.catchUpUpToDate);
        await run.tap(find.text(run.labels.sessionDone));
        await run.signOut();
      });

      await run.step(
        '5b. Signed in again, Lina has nothing to catch up',
        () async {
          // What she watched alone is hers: Phil's screens do not show it.
          await run.signIn(_lina);
          await run.see(run.key('home-open'));
          await run.read((_) => _nousDeux);
          await run.stillAbsent(run.gap);
          await run.signOut();
        },
      );

      await run.step('5c. Phil reads Nous deux: nothing changed', () async {
        await run.signIn(_phil);
        await run.openRoom(_nousDeux);
        await run.read((l) => l.resumeEpisode(4));
        await run.tap(run.key('room-history'));
        await run.count(run.keyFrom('history-session-'), 2);
        await run.stillAbsent(find.textContaining('Corrected by'));
        await run.signOut();
      });

      await run.step('6. Zoé, in no room, watched a film alone', () async {
        await run.signIn(_zoe);
        await run.open('/titles/$pancreas');
        await run.tap(run.key('watched-alone'));
        await run.tap(run.key('solo-confirm'));
        await run.read((l) => l.soloSaved);
        await run.signOut();
        await run.signIn(_zoe);
        // Its band says it, from what the server kept.
        await run.open('/titles/$pancreas');
        // The word alone: "I watched it" holds it too, and stays to record
        // another viewing.
        await run.see(find.text(run.labels.soloSeen));
        await run.signOut();
      });

      await run.step('7. Phil removes Lina from Nous deux', () async {
        await run.signIn(_phil);
        await run.openRoom(_nousDeux);
        await run.tap(run.key('room-members'));
        // Lina is the only other member: the only Remove button.
        await run.tap(run.keyFrom('member-remove-'));
        await run.tap(run.key('sheet-confirm'));
        await run.gone(find.text('Lina'));
        await run.signOut();
      });

      await run.step('7b. Lina reads the notification', () async {
        await run.signIn(_lina);
        await run.see(run.key('nav-notifications-count'));
        await run.open('/notifications');
        await run.readIn(run.keyFrom('notification-'), (_) => _nousDeux);
        await run.open('/rooms');
        await run.read((_) => _corbeaux);
        await run.gone(find.text(_nousDeux));
        await run.signOut();
      });
    }
    binding.reportData = {
      'journeys': [...run.passed, '$_group passed'],
    };
  }, timeout: const Timeout(Duration(minutes: 7)));
}

/// What the people of the demo do, in the words of the app. Kept apart from
/// the leak watch of `first_evening_test.dart`.
class _Run extends Driver {
  _Run(super.tester);

  final List<String> passed = [];

  /// The highest on screen of the widgets whose key starts with [start]: the
  /// newest evening of a history.
  Finder topmost(String start) {
    double top(Element e) =>
        (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
    return find.byElementPredicate((element) {
      final all = keyFrom(start).evaluate().toList()
        ..sort((one, other) => top(one).compareTo(top(other)));
      return element == all.firstOrNull;
    }, description: 'topmost $start…');
  }

  /// Something to catch up on Home: the button of the first room, or the row
  /// of another one.
  Finder get gap => find.byWidgetPredicate(
    (widget) => switch (widget.key) {
      ValueKey<String>(:final value) =>
        value == 'home-catch-up' || value.startsWith('home-gap-'),
      _ => false,
    },
    description: 'something to catch up',
  );

  /// The row of a person on the correction page.
  Finder person(String name) =>
      find.ancestor(of: find.text(name), matching: keyFrom('correct-person-'));

  Future<void> step(String name, Future<void> Function() body) async {
    try {
      await body();
    } on Object catch (error, stack) {
      // A release build sends no failure details: the driver prints these.
      IntegrationTestWidgetsFlutterBinding.instance.reportData = {
        'journeys': [
          ...passed,
          'FAILED, step $name: $error',
          'On screen: $screen',
        ],
      };
      Error.throwWithStackTrace(
        TestFailure('Real journeys, step $name: $error\nOn screen: $screen'),
        stack,
      );
    }
    passed.add(name);
  }

  /// Words of the app on screen now, whatever their capitals.
  bool shows(String Function(AppLocalizations) words) {
    final wanted = words(labels).toLowerCase();
    return screen.any((text) => text.toLowerCase().contains(wanted));
  }

  /// Tells the relay to `hold` or `release` the answers. Returns the
  /// confirmations the server recorded since the last hold.
  Future<List<Map<String, dynamic>>> relay(String order) async {
    final answer = await http.get(Uri.parse('$_relay/relay/$order'));
    return (jsonDecode(answer.body) as List).cast();
  }

  Future<void> count(Finder finder, int count) =>
      until(() => finder.evaluate().length == count, '$count × $finder');

  /// Absent, and still absent [hold] later: a page that is still loading
  /// does not pass for an empty one.
  Future<void> stillAbsent(
    Finder finder, {
    Duration hold = const Duration(seconds: 4),
  }) async {
    final end = DateTime.now().add(hold);
    while (DateTime.now().isBefore(end)) {
      if (finder.evaluate().isNotEmpty) fail('$finder came back');
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Waits for words of the app inside [scope], whatever their capitals.
  Future<void> readIn(Finder scope, String Function(AppLocalizations) words) =>
      until(() {
        final wanted = words(labels).toLowerCase();
        return find
            .descendant(of: scope, matching: find.byType(RichText))
            .evaluate()
            .any(
              (e) => (e.widget as RichText).text
                  .toPlainText()
                  .toLowerCase()
                  .contains(wanted),
            );
      }, '${words(labels)} in $scope');

  Future<void> signIn(String email) async {
    await type(key('auth-email'), email);
    await tap(key('auth-request'));
    await see(key('auth-code'));
    final answer = await http.get(Uri.parse('$_helper/code?to=$email'));
    if (answer.statusCode != 200) fail('code of $email: ${answer.statusCode}');
    final code = (jsonDecode(answer.body) as Map)['code'] as String;
    await type(key('auth-code'), code);
    await tap(key('auth-verify'));
    await gone(key('auth-code'));
  }

  Future<void> signOut() async {
    await open('/me');
    await tap(key('auth-sign-out'));
    await see(key('auth-email'));
  }

  Future<void> openRoom(String name) async {
    await open('/rooms');
    await tap(
      find.ancestor(of: find.text(name), matching: keyFrom('room-card-')),
    );
  }

  Future<void> openHistory(String room) async {
    await openRoom(room);
    await tap(key('room-history'));
    await see(keyFrom('history-session-'));
  }
}

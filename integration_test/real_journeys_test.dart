import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_store.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/l10n/episode_format.dart';
import 'package:tied/main.dart' as app;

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

/// The IDs of Haikyu!!, 86 EIGHTY-SIX and I Want to Eat Your Pancreas.
const _titles = String.fromEnvironment('JOURNEY_TITLES');

/// `sessions` or `home`.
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
    final [_, _, pancreas] = _titles.split(',');
    await (await openInterfaceLanguageStore()).write(AppLanguage.en);
    await app.main();

    if (_group == 'sessions') {
      await run.step('1. Lina confirms 6–7 with everyone', () async {
        await run.signIn(_lina);
        await run.openRoom(_corbeaux);
        await run.read((l) => l.resumeEpisode(6));
        await run.tap(run.key('session-confirm'));
        await run.read((l) => l.sessionHowFar);
        await run.tap(run.key('number-1-7'));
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
        await run.see(run.keyFrom('history-corrections-'));
        await run.read((l) => l.historyCorrectedBy('Lina', '').split(',')[0]);
        await run.signOut();
      });

      await run.step('2b. Noah reads it: 6–7 to catch up', () async {
        await run.signIn(_noah);
        await run.readIn(
          run.keyFrom('home-gap-'),
          (l) => l.episodeNumbers([6, 7]),
        );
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
          await run.stillAbsent(run.keyFrom('home-gap-'));
          await run.openHistory(_corbeaux);
          await run.count(run.keyFrom('history-session-'), 1);
          await run.tap(run.key('history-deleted'));
          await run.read((l) => l.deletedBy('Lina', '').split(',')[0]);
          await run.signOut();
        },
      );
    } else {
      await run.step(
        '4. Lina on Home: both rooms, episode 3 to catch up',
        () async {
          await run.signIn(_lina);
          await run.see(run.key('home-open'));
          await run.read((_) => _corbeaux);
          await run.read((_) => _nousDeux);
          await run.read((l) => l.resumeEpisode(6));
          await run.see(run.keyFrom('home-gap-'));
        },
      );

      await run.step('5. Lina catches up episode 3 alone', () async {
        await run.tap(run.keyFrom('home-gap-'));
        await run.tap(run.key('catch-up-all'));
        await run.tap(run.key('catch-up-confirm'));
        await run.read((l) => l.catchUpUpToDate);
        await run.tap(run.key('catch-up-done'));
        await run.signOut();
      });

      await run.step(
        '5b. Signed in again, Lina has nothing to catch up',
        () async {
          // What she watched alone is hers: Phil's screens do not show it.
          await run.signIn(_lina);
          await run.see(run.key('home-open'));
          await run.read((_) => _nousDeux);
          await run.stillAbsent(run.keyFrom('home-gap-'));
          await run.signOut();
        },
      );

      await run.step('5c. Phil reads Nous deux: nothing changed', () async {
        await run.signIn(_phil);
        await run.openRoom(_nousDeux);
        await run.read((l) => l.resumeEpisode(4));
        await run.tap(run.key('room-history'));
        await run.count(run.keyFrom('history-session-'), 2);
        await run.count(run.keyFrom('history-corrections-'), 0);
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
        await run.open('/my-list');
        await run.see(run.key('list-row-$pancreas'));
        await run.signOut();
      });

      await run.step('7. Phil removes Lina from Nous deux', () async {
        await run.signIn(_phil);
        await run.openRoom(_nousDeux);
        await run.tap(run.key('room-members'));
        await run.tap(
          find.descendant(
            of: find.ancestor(
              of: find.text('Lina'),
              matching: find.byType(ListTile),
            ),
            matching: run.keyFrom('member-remove-'),
          ),
        );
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
/// the helper of `first_evening_test.dart`, which watches for leaks.
class _Run {
  _Run(this.tester);

  final WidgetTester tester;
  final List<String> passed = [];

  static const _limit = Duration(seconds: 20);

  AppLocalizations get _labels =>
      AppLocalizations.of(tester.element(find.byType(Scaffold).first));

  Finder key(String key) => find.byKey(ValueKey(key));

  /// By the start of a key that ends with an ID.
  Finder keyFrom(String start) => find.byWidgetPredicate(
    (widget) => switch (widget.key) {
      ValueKey<String>(:final value) => value.startsWith(start),
      _ => false,
    },
    description: 'key $start…',
  );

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

  /// The row of a person on the correction page.
  Finder person(String name) =>
      find.ancestor(of: find.text(name), matching: keyFrom('correct-person-'));

  Future<void> step(String name, Future<void> Function() body) async {
    try {
      await body();
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(
        TestFailure('Real journeys, step $name: $error\nOn screen: $_screen'),
        stack,
      );
    }
    passed.add(name);
  }

  List<String> get _screen => [
    for (final element in find.byType(RichText).evaluate())
      (element.widget as RichText).text.toPlainText(),
  ];

  Future<void> _until(bool Function() done, String what) async {
    final end = DateTime.now().add(_limit);
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('nothing after $_limit: $what');
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> see(Finder finder) =>
      _until(() => finder.evaluate().isNotEmpty, '$finder');

  Future<void> gone(Finder finder) =>
      _until(() => finder.evaluate().isEmpty, '$finder gone');

  Future<void> count(Finder finder, int count) =>
      _until(() => finder.evaluate().length == count, '$count × $finder');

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
      _until(() {
        final wanted = words(_labels).toLowerCase();
        return find
            .descendant(of: scope, matching: find.byType(RichText))
            .evaluate()
            .any(
              (e) => (e.widget as RichText).text
                  .toPlainText()
                  .toLowerCase()
                  .contains(wanted),
            );
      }, '${words(_labels)} in $scope');

  /// Waits for words of the app, whatever their capitals.
  Future<void> read(String Function(AppLocalizations) words) => _until(() {
    final wanted = words(_labels).toLowerCase();
    return _screen.any((text) => text.toLowerCase().contains(wanted));
  }, words(_labels));

  Future<void> tap(Finder finder) async {
    await _until(
      () =>
          finder.evaluate().isNotEmpty &&
          switch (finder.evaluate().first.widget) {
            final ButtonStyleButton button => button.enabled,
            final IconButton button => button.onPressed != null,
            _ => true,
          },
      '$finder, enabled',
    );
    await tester.ensureVisible(finder.first);
    // The page may still be moving to its place.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(finder.first);
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> press(String Function(AppLocalizations) words) =>
      tap(find.widgetWithText(FilledButton, words(_labels)));

  Future<void> type(Finder field, String text) async {
    await see(field);
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// A page by its address, as a link opened from outside.
  Future<void> open(String address) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(
        MethodCall('pushRouteInformation', {'location': address}),
      ),
      (_) {},
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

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

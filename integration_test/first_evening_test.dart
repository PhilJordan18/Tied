import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_store.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/l10n/episode_format.dart';
import 'package:tied/main.dart' as app;

/// #79: a first complete evening for two, in the real app on a disposable
/// Supabase stack. Run it with `tool/first_evening.sh`, which starts the stack,
/// fills it (#74) and gives the values below.
///
/// One app, two people in turn, as on a shared phone. Search is not driven: it
/// needs a TMDB token. The titles are opened by their address.
///
/// The script launches it three times on the same device storage. The first launch
/// is the evening; the second opens on the session of A, the third on that of B.

/// `tool/first_evening_codes.py`, beside the stack.
const _helper = String.fromEnvironment('EVENING_HELPER');

/// The IDs of three titles: a series, then two others.
const _titles = String.fromEnvironment('EVENING_TITLES');

typedef _Person = ({String email, String name});

const _Person _a = (email: 'zoe@example.test', name: 'Zoé');
const _Person _b = (email: 'basile@example.test', name: 'Basile');
const _room = 'Notre soirée';

/// A room of A alone: B must never see it.
const _roomOfA = 'Chez Zoé';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('a first complete evening for two', (tester) async {
    final evening = _Evening(tester);
    final [series, second, third] = _titles.split(',');
    final launch = (await evening.ask('/launch'))['launch'] as int;
    // The language is part of the setting, whatever the device says.
    await (await openInterfaceLanguageStore()).write(AppLanguage.en);
    await app.main();

    /// The app has just been opened, by someone whose session was kept.
    Future<void> resume(_Person me, _Person other) async {
      // The app opens on Home: the room of the two comes first, at episode 4.
      await evening.see(evening.key('home-open'));
      expect(Supabase.instance.client.auth.currentUser?.email, me.email);
      await evening.read((_) => _room);
      await evening.read((labels) => labels.resumeEpisode(4));
      await evening.openRoom(_room);
      await evening.read((labels) => labels.resumeEpisode(4));
      await evening.order([third, second]);
      await evening.tap(evening.key('room-history'));
      await evening.see(evening.keyFrom('history-session-'));
      expect(evening.keyFrom('history-session-'), findsOneWidget);
      await evening.read((labels) => labels.episodeNumbers([1, 2, 3]));
      await evening.read(
        (labels) => labels.listOf([other.name, labels.sessionYou]),
      );
    }

    if (launch == 1) {
      late String link;
      await evening.step('1. A creates a room and invites', () async {
        await evening.signIn(_a);
        await evening.createRoom(_roomOfA);
        await evening.createRoom(_room);
        link = await evening.createLink();
        await evening.signOut(_a);
      });

      await evening.step('2. B, who has no account, asks to join', () async {
        await evening.open(link);
        await evening.tap(evening.key('invite-action'));
        await evening.signIn(_b);
        await evening.type(evening.key('name-field'), _b.name);
        await evening.tap(evening.key('name-save'));
        await evening.tap(evening.key('invite-ask'));
        await evening.see(evening.key('wait-refresh'));
        await evening.signOut(_b);
      });

      await evening.step('3. A accepts B, both propose', () async {
        await evening.signIn(_a);
        await evening.openRoom(_room);
        await evening.tap(evening.keyFrom('request-accept-'));
        await evening.gone(evening.keyFrom('request-accept-'));
        await evening.propose(second);
        await evening.propose(series);
        await evening.openRoom(_room);
        await evening.order([second, series]);
      });

      await evening.step('4. They reorder the playlist', () async {
        await evening.move(series, 'first');
        await evening.order([series, second]);
        await evening.signOut(_a);

        await evening.signIn(_b);
        await evening.openRoom(_room);
        await evening.order([series, second]);
        await evening.propose(third);
        await evening.openRoom(_room);
        await evening.order([series, second, third]);
        await evening.move(third, 'up');
        await evening.order([series, third, second]);
        await evening.signOut(_b);
      });

      await evening.step('5. A confirms episodes 1 to 3 with B', () async {
        await evening.signIn(_a);
        await evening.openRoom(_room);
        await evening.order([series, third, second]);
        await evening.tap(evening.key('current-start'));
        await evening.tap(evening.key('session-confirm'));
        await evening.read((labels) => labels.sessionHowFar);
        await evening.tap(find.text('3'));
        await evening.press((labels) => labels.sessionContinue);
        // Everyone is checked for a first session.
        await evening.read((labels) => labels.sessionPeopleCount(2));
        await evening.press((labels) => labels.sessionConfirm);
        await evening.read((labels) => labels.sessionSaved);
        await evening.press((labels) => labels.sessionDone);
        await evening.read((labels) => labels.resumeEpisode(4));
      });
    } else if (launch == 2) {
      await evening.step('6. A reopens the app and resumes at 4', () async {
        await resume(_a, _b);
        await evening.signOut(_a);
        await evening.signIn(_b);
        await evening.see(evening.key('home-open'));
      });
    } else {
      await evening.step('6. B reopens the app and resumes at 4', () async {
        await resume(_b, _a);
        await evening.signOut(_b);
      });
    }
    binding.reportData = {
      'evening': [...evening.passed, 'launch $launch passed'],
    };
  }, timeout: const Timeout(Duration(minutes: 8)));
}

/// What the two people do, in the words of the app.
class _Evening {
  _Evening(this.tester) {
    tester.binding.addPersistentFrameCallback((_) => _look());
  }

  final WidgetTester tester;

  /// The names of the steps that ended.
  final List<String> passed = [];

  /// Texts of the person who left, looked for on every frame drawn.
  List<String> _private = const [];
  String? _leak;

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

  Future<void> step(String name, Future<void> Function() body) async {
    try {
      await body();
      _noLeak();
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(
        TestFailure('First evening, step $name: $error\nOn screen: $_screen'),
        stack,
      );
    }
    passed.add(name);
  }

  List<String> get _screen => [
    for (final element in find.byType(RichText).evaluate())
      (element.widget as RichText).text.toPlainText(),
  ];

  /// Not part of what a failure prints: a code may be there.
  List<String> get _fields => [
    for (final element in find.byType(EditableText).evaluate())
      (element.widget as EditableText).controller.text,
  ];

  void _look() {
    // The page of the person who leaves is theirs until it is gone.
    if (_private.isEmpty || _leak != null || _leaving) return;
    for (final text in [..._screen, ..._fields]) {
      for (final private in _private) {
        if (text.toLowerCase().contains(private.toLowerCase())) {
          _leak = private;
        }
      }
    }
  }

  bool get _leaving => key('auth-sign-out').evaluate().isNotEmpty;

  void _noLeak() {
    if (_leak case final leak?) {
      fail('the previous person is still there: $leak');
    }
  }

  Future<void> _until(bool Function() done, String what) async {
    final end = DateTime.now().add(_limit);
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('nothing after $_limit: $what');
      await tester.pump(const Duration(milliseconds: 50));
      _noLeak();
    }
  }

  Future<void> see(Finder finder) =>
      _until(() => finder.evaluate().isNotEmpty, '$finder');

  Future<void> gone(Finder finder) =>
      _until(() => finder.evaluate().isEmpty, '$finder gone');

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

  Future<Map<String, Object?>> ask(String path) async {
    final answer = await http.get(Uri.parse('$_helper$path'));
    if (answer.statusCode != 200) fail('$path: HTTP ${answer.statusCode}');
    return jsonDecode(answer.body) as Map<String, Object?>;
  }

  Future<void> signIn(_Person person) async {
    await type(key('auth-email'), person.email);
    await tap(key('auth-request'));
    await see(key('auth-code'));
    final answer = await ask('/code?to=${person.email}');
    await type(key('auth-code'), answer['code']! as String);
    await tap(key('auth-verify'));
    await gone(key('auth-code'));
  }

  /// Signs out. From the first frame of the sign-in page on, nothing of [person] may
  /// be there: neither the name, nor the rooms, nor the address typed. What the two
  /// share is then no longer looked for; the rest is, while the other is there.
  Future<void> signOut(_Person person) async {
    await open('/me');
    await see(key('auth-sign-out'));
    final alone = [person.email, if (person == _a) _roomOfA];
    _private = [...alone, person.name, _room];
    await tap(key('auth-sign-out'));
    await see(key('auth-email'));
    await tester.pump(const Duration(seconds: 1));
    _noLeak();
    _private = alone;
  }

  Future<void> createRoom(String name) async {
    await open('/rooms');
    // Its button has a key only once there is a room.
    await tap(find.text(_labels.roomCreate));
    await type(key('room-name-field'), name);
    await tap(key('room-create'));
    await see(key('link-create'));
  }

  /// Creates the link and copies it. Returns its path, with the token.
  Future<String> createLink() async {
    await tap(key('link-create'));
    await see(key('link-copy'));
    String? copied;
    // Taken on its way to the clipboard: a browser would ask to read it back.
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await tap(key('link-copy'));
    await _until(() => copied != null, 'the link copied');
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    final link = Uri.parse(copied!);
    expect(link.path, '/invite');
    expect(link.fragment, isNotEmpty);
    return '${link.path}#${link.fragment}';
  }

  Future<void> openRoom(String name) async {
    await open('/rooms');
    await tap(
      find.ancestor(of: find.text(name), matching: keyFrom('room-card-')),
    );
  }

  Future<void> propose(String title) async {
    await open('/titles/$title');
    await tap(key('propose-to-room'));
    await tap(
      find.ancestor(
        of: find.text(_room.toUpperCase()),
        matching: keyFrom('propose-room-'),
      ),
    );
    await gone(keyFrom('propose-room-'));
    await read((labels) => labels.playlistProposedIn(_room));
  }

  /// Waits for the titles that wait, from first to last.
  Future<void> order(List<String> titles) {
    List<String> shown() {
      final rows = [
        for (final title in _titles.split(','))
          if (key('playlist-options-$title').evaluate().isNotEmpty)
            (title, tester.getTopLeft(key('playlist-options-$title')).dy),
      ]..sort((one, other) => one.$2.compareTo(other.$2));
      return [for (final (title, _) in rows) title];
    }

    return _until(
      () => shown().join(',') == titles.join(','),
      'the order $titles',
    );
  }

  Future<void> move(String title, String move) async {
    await tap(key('playlist-options-$title'));
    await tap(key('playlist-$move'));
  }
}

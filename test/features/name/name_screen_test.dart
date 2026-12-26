import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/features/auth/sign_in_layout.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../../support/touch.dart';

const _room = '/rooms/${Fx.nousDeux}';
const _nameFromRoom = '/name?from=%2Frooms%2F${Fx.nousDeux}';

final _field = find.byKey(const ValueKey('name-field'));
final _save = find.byKey(const ValueKey('name-save'));

String _typed(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

/// Opens [location] as a person who just signed in.
Future<MemorySessionGate> _open(
  WidgetTester tester,
  FakeProfiles profiles, {
  String location = _room,
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  final session = MemorySessionGate();
  await pumpApp(
    tester,
    language: language,
    location: location,
    session: session,
    profiles: profiles,
    size: size,
    textScale: textScale,
  );
  session.signIn(Fx.phil);
  await tester.pumpAndSettle();
  return session;
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('a first sign-in asks for the name, then opens the page asked '
      'for; it is not asked again', (tester) async {
    final profiles = FakeProfiles();
    final spoken = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        spoken.add(((message! as Map)['data'] as Map?)?['message']);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: _room,
      auth: FixtureAuthClient(memberIdOf: (_) => Fx.phil),
      profiles: profiles,
    );
    await signInOnScreen(tester);
    expect(location(tester), _nameFromRoom);
    expect(find.text('TON NOM'), findsOneWidget);
    expect(_typed(tester), isEmpty, reason: 'never taken from the address');

    await tester.enterText(_field, '  Noah ');
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(profiles.written, ['Noah']);
    expect(spoken, contains('Nom enregistré'));
    expect(location(tester), _room);

    await tester.tap(nav('discover'));
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
  });

  testWidgets('the invitation survives sign-in and the name page', (
    tester,
  ) async {
    await _open(tester, FakeProfiles(), location: '/invite#k1');
    // Public: it stays on screen, then the name is asked at once.
    expect(location(tester), '/name?from=%2Finvite#k1');
    await tester.enterText(_field, 'Noah');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(location(tester), '/invite#k1');
  });

  testWidgets('sign-in waits for the answer, 2 seconds at most; a later one '
      'moves nobody before their next navigation', (tester) async {
    final profiles = FakeProfiles()..hold = Completer();
    final session = MemorySessionGate();
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: _room,
      session: session,
      profiles: profiles,
    );
    session.signIn(Fx.phil);
    await tester.pump(const Duration(milliseconds: 1900));
    expect(location(tester), startsWith('/sign-in'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(location(tester), _room);

    profiles.hold!.complete();
    await tester.pumpAndSettle();
    expect(location(tester), _room, reason: 'nobody is interrupted');
    await tester.tap(nav('discover'));
    await tester.pumpAndSettle();
    expect(location(tester), '/name?from=%2Fdiscover');
  });

  testWidgets('a failed check never shows the page', (tester) async {
    await _open(
      tester,
      FakeProfiles()..failure = const DataFailure(FailureKind.offline),
    );
    expect(location(tester), _room);
    await tester.tap(nav('discover'));
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
  });

  testWidgets('the field takes the focus back once its error is drawn', (
    tester,
  ) async {
    await _open(tester, FakeProfiles());
    final focus = tester.widget<TextField>(_field).focusNode!..unfocus();
    await tester.pump();
    bool? drawn;
    focus.addListener(() {
      if (focus.hasFocus) {
        drawn ??= find.text('Écris ton nom.').evaluate().isNotEmpty;
      }
    });
    await tester.tap(_save);
    await tester.pumpAndSettle();
    // Earlier, the web engine takes the focus away again.
    expect(drawn, isTrue);
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('sent from the button with the keyboard, after a '
      'failure the field has the focus', (tester) async {
    final profiles = FakeProfiles();
    await _open(tester, profiles);
    await tester.enterText(_field, 'Phil');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    Finder focused() => find.ancestor(
      of: find.byElementPredicate(
        (e) => e == FocusManager.instance.primaryFocus?.context,
      ),
      matching: _save,
    );
    expect(focused(), findsOneWidget);
    profiles
      ..failure = const DataFailure(FailureKind.offline)
      ..hold = Completer();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    // While it waits the button is disabled: it cannot keep the focus.
    await tester.pump();
    await tester.pump();
    expect(focused(), findsNothing);
    profiles.hold!.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isTrue);
  });

  testWidgets('on the profile, a screen reader finds the button apart from the '
      'field', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/me/name',
      session: MemorySessionGate(Fx.phil),
      profiles: FakeProfiles('Phil'),
    );
    expect(touchProblems(tester), isEmpty);
    final button = tester.getRect(_save).center;
    expect(
      [
        for (final area in touchAreas(tester))
          if (area.rect.contains(button)) area.label,
      ],
      [l10nOf(AppLanguage.fr).nameSave],
    );
  });

  testWidgets('nothing visible, or too much, is said under the field and not '
      'sent', (tester) async {
    final profiles = FakeProfiles();
    await _open(tester, profiles);
    for (final (typed, error) in [
      ('', 'Écris ton nom.'),
      (' \u200B\u3164 ', 'Écris ton nom.'),
      ('a' * 81, '80 caractères au maximum.'),
    ]) {
      await tester.enterText(_field, typed);
      await tester.pump();
      expect(find.text(error), findsNothing);
      await tester.tap(_save);
      await tester.pumpAndSettle();
      expect(find.text(error), findsOneWidget);
      expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isTrue);
    }
    expect(profiles.written, isEmpty);
    await tester.enterText(_field, '🎬' * 80);
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(profiles.written, hasLength(1));
  });

  testWidgets('a failure keeps the name typed, and trying again saves it', (
    tester,
  ) async {
    final profiles = FakeProfiles();
    await _open(tester, profiles);
    profiles.failure = const DataFailure(FailureKind.offline);
    await tester.enterText(_field, 'Noah');
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(find.text('Pas encore enregistré'), findsOneWidget);
    expect(_typed(tester), 'Noah');
    expect(location(tester), _nameFromRoom);
    profiles.failure = null;
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(location(tester), _room);
  });

  testWidgets('an expired session offers to sign in again, not to try again', (
    tester,
  ) async {
    final profiles = FakeProfiles();
    await _open(tester, profiles);
    profiles.failure = const DataFailure(FailureKind.authExpired);
    await tester.enterText(_field, 'Noah');
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(find.text('Se reconnecter'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
  });

  testWidgets('while the name is on its way, nothing else can be pressed', (
    tester,
  ) async {
    final profiles = FakeProfiles();
    await _open(tester, profiles);
    profiles.hold = Completer();
    await tester.enterText(_field, 'Noah');
    await tester.tap(_save);
    await tester.pump();
    expect(find.text('Enregistrement…'), findsOneWidget);
    final signOut = find.byKey(const ValueKey('name-sign-out'));
    expect(tester.widget<TextButton>(signOut).enabled, isFalse);
    expect(tester.widget<FilledButton>(_save).enabled, isFalse);
    profiles.failure = const DataFailure(FailureKind.server);
    profiles.hold!.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(signOut).enabled, isTrue);
  });

  testWidgets('on a computer, the keyboard alone is enough', (tester) async {
    await _open(tester, FakeProfiles());
    expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isTrue);
    await tester.enterText(_field, 'Noah');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(location(tester), _room);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('with less motion, the ribbon is there at once and the page is '
      'left at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _open(tester, FakeProfiles());
    KnotPose pose() =>
        tester.widget<SignInLayout>(find.byType(SignInLayout)).knot.value;
    expect(pose().vertical, closeTo(0.2, 0.001));
    await tester.enterText(_field, 'Philippe');
    expect(pose().tip, 'P');
    expect(pose().vertical, closeTo(0.3, 0.001));
    await tester.tap(_save);
    await tester.pump();
    expect(pose().rings, isEmpty);
    await tester.pumpAndSettle();
    expect(location(tester), _room);
  });

  testWidgets('signing out leads to sign-in and keeps the page asked for', (
    tester,
  ) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: _room,
      auth: FixtureAuthClient(memberIdOf: (_) => Fx.phil),
      profiles: FakeProfiles(),
    );
    await signInOnScreen(tester);
    await tester.tap(find.byKey(const ValueKey('name-sign-out')));
    await tester.pumpAndSettle();
    expect(location(tester), '/sign-in?from=%2Frooms%2F${Fx.nousDeux}');
  });

  testWidgets('Android back leaves the app; a link does not enter without a '
      'name', (tester) async {
    await _open(tester, FakeProfiles());
    var left = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') left = true;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.binding.handlePushRoute('/discover');
    await tester.pumpAndSettle();
    expect(location(tester), '/name?from=%2Fdiscover');
    await tester.enterText(_field, 'Noah');
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(location(tester), '/discover', reason: 'never the name page again');
    expect(left, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final (size, scale) in [
    (const Size(320, 640), 1.0),
    (const Size(320, 640), 2.0),
    (const Size(1280, 800), 1.0),
  ]) {
    for (final language in AppLanguage.values) {
      testWidgets('fits ${size.width.toInt()} px at ${scale}x, '
          '${language.code}, with an error', (tester) async {
        final profiles = FakeProfiles();
        await _open(
          tester,
          profiles,
          language: language,
          size: size,
          textScale: scale,
        );
        profiles.failure = const DataFailure(FailureKind.offline);
        await tester.enterText(_field, 'Noah');
        await tester.ensureVisible(_save);
        await tester.tap(_save);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      });
    }
  }

  group('on the profile', () {
    testWidgets('the name is the title, and changing it shows at once', (
      tester,
    ) async {
      final profiles = FakeProfiles('Phil');
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: '/me',
        session: MemorySessionGate(Fx.phil),
        profiles: profiles,
      );
      expect(heading(tester), 'Phil');
      await tester.tap(find.byKey(const ValueKey('profile-name')));
      await tester.pumpAndSettle();
      expect(location(tester), '/me/name');
      expect(_typed(tester), 'Phil');
      await tester.enterText(_field, 'Philippe');
      await tester.tap(find.text('Enregistrer'));
      await tester.pumpAndSettle();
      expect(location(tester), '/me');
      expect(heading(tester), 'Philippe');
      expect(profiles.written, ['Philippe']);
    });

    testWidgets('a name that arrives late fills the field only when it is '
        'empty', (tester) async {
      final profiles = FakeProfiles('Phil')..hold = Completer();
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: '/me/name',
        session: MemorySessionGate(Fx.phil),
        profiles: profiles,
      );
      expect(_typed(tester), isEmpty);
      await tester.enterText(_field, 'Ph');
      profiles.hold!.complete();
      await tester.pumpAndSettle();
      expect(_typed(tester), 'Ph');
    });

    for (final path in ['/me', '/me/name']) {
      testWidgets('$path: a long name fits at 320 px and 2x', (tester) async {
        await pumpApp(
          tester,
          language: AppLanguage.fr,
          location: path,
          size: const Size(320, 640),
          textScale: 2,
          session: MemorySessionGate(Fx.phil),
          profiles: FakeProfiles('Bartholomé-Maximilien ' * 3),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}

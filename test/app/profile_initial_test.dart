import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';
import 'support.dart';

final Finder _icon = find.descendant(
  of: nav('profile'),
  matching: find.byIcon(Icons.person_outline),
);
final Finder _letter = find.byKey(const ValueKey('nav-profile-initial'));

/// What the profile button draws: a letter, or null for the icon.
String? _drawn(WidgetTester tester) {
  final letters = tester.widgetList<Text>(_letter);
  expect(_icon.evaluate().length + letters.length, 1);
  return letters.firstOrNull?.data;
}

void main() {
  setUpAll(loadTiedFonts);

  Future<void> pump(
    WidgetTester tester,
    FakeProfiles profiles, {
    SessionGate? session,
    Size size = const Size(390, 844),
    double textScale = 1,
    AppLanguage language = AppLanguage.fr,
    AppearanceMode? stored,
    bool settle = true,
  }) => pumpApp(
    tester,
    language: language,
    location: '/rooms',
    session: session ?? MemorySessionGate('a'),
    profiles: profiles,
    size: size,
    textScale: textScale,
    stored: stored,
    settle: settle,
  );

  testWidgets('the icon until the name arrives, then the letter', (
    tester,
  ) async {
    final profiles = FakeProfiles('noah')..hold = Completer();
    await pump(tester, profiles, settle: false);
    await tester.pump();
    expect(_drawn(tester), isNull);
    final before = tester.getRect(nav('profile'));

    profiles.hold!.complete();
    await tester.pumpAndSettle();
    expect(_drawn(tester), 'N');
    expect(tester.getRect(nav('profile')), before);
  });

  testWidgets('the icon stays when the name cannot be read, and the letter '
      'comes once it is', (tester) async {
    final profiles = FakeProfiles('Noah')
      ..failure = const DataFailure(FailureKind.offline);
    final session = MemorySessionGate('a');
    await pump(tester, profiles, session: session);
    expect(_drawn(tester), isNull);

    // The profile asks again when it opens.
    profiles.failure = null;
    await tester.tap(nav('profile'));
    await tester.pumpAndSettle();
    expect(_drawn(tester), 'N');
  });

  testWidgets('the icon for a person without a name', (tester) async {
    await pump(tester, FakeProfiles());
    expect(_drawn(tester), isNull);
  });

  testWidgets('the letter follows a change of name', (tester) async {
    await pump(tester, FakeProfiles('Noah'));
    GoRouter.of(tester.element(nav('profile'))).go('/me/name');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'élise');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_drawn(tester), 'É');
  });

  testWidgets('another person: never the letter of the previous one, from '
      'the first frame', (tester) async {
    final profiles = FakeProfiles('Anna');
    final session = MemorySessionGate('a');
    await pump(tester, profiles, session: session);
    expect(_drawn(tester), 'A');

    // Straight from one account to the other, the shell still on screen.
    profiles
      ..name = 'Ben'
      ..hold = Completer();
    session.signIn('b');
    await tester.pump();
    expect(find.byType(AdaptiveShell), findsOneWidget);
    expect(_drawn(tester), isNull);
    profiles.hold!.complete();
    await tester.pumpAndSettle();
    expect(_drawn(tester), 'B');

    session.signOut();
    await tester.pump();
    expect(find.text('B'), findsNothing);
  });

  testWidgets('a wide emoji stays inside the disc', (tester) async {
    await pump(tester, FakeProfiles('👨‍👩‍👧‍👦 Noah'));
    expect(_drawn(tester), '👨‍👩‍👧‍👦');
    final disc = tester.getRect(find.byKey(const ValueKey('nav-profile-ring')));
    final letter = tester.getRect(_letter);
    expect(disc.intersect(letter), letter);
  });

  for (final (language, label) in [
    (AppLanguage.fr, 'Profil et réglages'),
    (AppLanguage.en, 'Profile and settings'),
  ]) {
    for (final width in [390.0, 900.0, 1280.0]) {
      testWidgets('the same words are heard with a letter, ${language.name} '
          'at $width', (tester) async {
        final semantics = tester.ensureSemantics();
        await pump(
          tester,
          FakeProfiles('Noah'),
          language: language,
          size: Size(width, 844),
        );
        expect(_drawn(tester), 'N');
        expect(semanticsOf(tester, 'profile').label, label);
        semantics.dispose();
      });
    }
  }

  testWidgets('the letter keeps its size with text at 200 %, at 320', (
    tester,
  ) async {
    await pump(tester, FakeProfiles('Noah'));
    final normal = tester.getSize(_letter);
    await pump(
      tester,
      FakeProfiles('Noah'),
      size: const Size(320, 640),
      textScale: 2,
    );
    expect(tester.getSize(_letter), normal);
    expect(tester.takeException(), isNull);
  });

  for (final mode in AppearanceMode.values) {
    testWidgets('the letter can be read on the disc, ${mode.name}', (
      tester,
    ) async {
      await pump(tester, FakeProfiles('Noah'), stored: mode);
      final letter = tester.widget<Text>(_letter).style!.color!;
      final fill = TiedTheme.of(tester.element(_letter)).palette.avatarFill;
      expect(contrast(letter, fill), greaterThanOrEqualTo(4.5));
    });
  }
}

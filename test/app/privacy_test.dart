import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_links.dart';
import 'package:tied/app/screens/placeholder_screen.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/privacy/privacy_screen.dart';
import 'package:tied/session/name_gate.dart';
import 'package:tied/session/session_gate.dart';

import '../support/fonts.dart';
import '../support/l10n.dart';
import 'support.dart';

final _link = find.byKey(const ValueKey('auth-privacy'));
final _row = find.byKey(const ValueKey('profile-privacy'));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTiedFonts);

  test('the page is public, and never the page to come back to', () {
    for (final signedIn in [true, false]) {
      for (final name in NameState.values) {
        expect(
          appRedirect(
            Uri.parse('/privacy?from=%2Finvite#k1'),
            signedIn: signedIn,
            name: name,
          ),
          isNull,
        );
      }
    }
    expect(safeFrom('/privacy'), isNull);
    expect(safeFrom('/privacy/'), isNull);
    expect(
      appRedirect(
        Uri.parse('/sign-in?from=%2Fprivacy'),
        signedIn: true,
        name: NameState.present,
      ),
      '/',
    );
  });

  test('the way out keeps what was asked for, and nothing hostile', () {
    String out(String at, {bool signedIn = false, NameState? name}) =>
        privacyWayOut(
          Uri.parse(at),
          signedIn: signedIn,
          name: name ?? NameState.present,
        );
    expect(out('/privacy'), '/sign-in?from=%2F');
    expect(out('/privacy?from=%2Finvite#k1'), '/sign-in?from=%2Finvite#k1');
    expect(
      out('/privacy?from=https%3A%2F%2Fevil.example'),
      '/sign-in?from=%2F',
    );
    expect(
      out('/privacy?from=%2Finvite#k1', signedIn: true, name: NameState.absent),
      '/name?from=%2Finvite#k1',
    );
    expect(out('/privacy?from=%2Frooms', signedIn: true), '/me');
  });

  testWidgets('from an invitation: sign-in, the page, back, then the '
      'invitation once signed in', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/sign-in?from=%2Finvite#k1',
      auth: FixtureAuthClient(memberIdOf: (_) => Fx.phil),
    );
    await _tap(tester, _link);
    expect(location(tester), '/privacy?from=%2Finvite#k1');
    expect(heading(tester), 'Tes données');
    expect(bar, findsNothing, reason: 'the whole window');

    await _tap(tester, find.bySemanticsLabel('Retour à la connexion'));
    expect(location(tester), '/sign-in?from=%2Finvite#k1');
    await signInOnScreen(tester);
    expect(location(tester), '/invite#k1');
  });

  testWidgets('the link is on the address step only', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      session: MemorySessionGate(),
    );
    expect(_link, findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('auth-email')),
      'noah@example.com',
    );
    await _tap(tester, find.byKey(const ValueKey('auth-request')));
    expect(find.byKey(const ValueKey('auth-code')), findsOneWidget);
    expect(_link, findsNothing);
  });

  testWidgets('from the profile, and back to it', (tester) async {
    await pumpApp(tester, language: AppLanguage.en, location: '/me');
    await _tap(tester, _row);
    expect(location(tester), '/privacy');
    expect(heading(tester), 'Your data');
    await _tap(tester, find.bySemanticsLabel('Back to Profile'));
    expect(location(tester), '/me');
  });

  testWidgets('without a name yet, back leads to the name page, still on the '
      'way to the invitation', (tester) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/privacy?from=%2Finvite#k1',
      session: MemorySessionGate(Fx.phil),
      profiles: FakeProfiles(),
    );
    expect(heading(tester), 'Tes données');
    // The answer came after the page: its control still names the profile.
    await _tap(tester, find.byType(BackLink));
    expect(location(tester), '/name?from=%2Finvite#k1');
  });

  for (final (who, session, parent) in [
    ('signed in', Fx.phil, '/me'),
    ('signed out', null, '/sign-in?from=%2Frooms'),
  ]) {
    testWidgets('$who, Android back leaves the page as its own control does', (
      tester,
    ) async {
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: '/privacy?from=%2Frooms',
        session: MemorySessionGate(session),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(location(tester), parent);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  for (final language in AppLanguage.values) {
    testWidgets('the whole approved text, with no address (${language.name})', (
      tester,
    ) async {
      final labels = l10nOf(language);
      await pumpApp(tester, language: language, location: '/privacy');
      for (final text in [
        labels.privacyIntro,
        labels.privacyKeep,
        labels.privacySeeName,
        labels.privacySeeDatabase,
        labels.privacyServiceAccount,
        labels.privacyServiceEmail,
        labels.privacyServiceSite,
        labels.privacyServiceTitles,
        labels.privacyServiceFonts,
        labels.privacyIpAddress,
        labels.privacyCopies,
        labels.privacyLeave,
        labels.privacyLeaveLimits,
        labels.privacyQuestion,
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
        expect(text, isNot(contains('@')));
      }
    });

    for (final scale in [1.0, 2.0, 3.1]) {
      testWidgets('320 wide, text x$scale, ${language.name}: no overflow, on '
          'the page and where its links are', (tester) async {
        for (final (path, session) in [
          ('/privacy', null),
          ('/sign-in', null),
          ('/me', Fx.phil),
        ]) {
          await pumpApp(
            tester,
            language: language,
            location: path,
            size: const Size(320, 640),
            textScale: scale,
            session: MemorySessionGate(session),
          );
          expect(tester.takeException(), isNull, reason: path);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  }

  testWidgets('a wide window: one centred column, scrolled by the keyboard', (
    tester,
  ) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/privacy',
      size: const Size(1280, 400),
    );
    final text = tester.getRect(find.text(l10nOf(AppLanguage.fr).privacyKeep));
    expect(text.left, (1280 - PrivacyScreen.textWidth) / 2);
    expect(text.width, lessThanOrEqualTo(PrivacyScreen.textWidth));
    expect(rail, findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text(l10nOf(AppLanguage.fr).privacyKeep)).top,
      lessThan(text.top),
    );
  });
}

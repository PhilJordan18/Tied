import 'package:flutter/rendering.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/auth_client.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/auth/sign_in_flow.dart';
import 'package:tied/features/auth/sign_in_screen.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';

final _emailField = find.byKey(const ValueKey('auth-email'));
final _codeField = find.byKey(const ValueKey('auth-code'));
final _request = find.byKey(const ValueKey('auth-request'));
final _verify = find.byKey(const ValueKey('auth-verify'));
final _resend = find.byKey(const ValueKey('auth-resend'));
final _change = find.byKey(const ValueKey('auth-change-address'));

Future<FixtureAuthClient> _pump(
  WidgetTester tester, {
  AppLanguage language = AppLanguage.en,
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  setWindow(tester, size, textScale: textScale);
  final client = FixtureAuthClient();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authClientProvider.overrideWithValue(client)],
      child: MaterialApp(
        locale: language.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: TiedApp.localizationsDelegates,
        theme: tiedTheme(AppearanceMode.noirEtBlanc),
        home: const Scaffold(body: SafeArea(child: SignInScreen())),
      ),
    ),
  );
  await tester.pump();
  return client;
}

bool _enabled(WidgetTester tester, Finder button) =>
    tester.widget<ButtonStyleButton>(button).enabled;

Future<void> _toCodeStep(WidgetTester tester) async {
  await tester.enterText(_emailField, 'noah@example.com');
  await tester.ensureVisible(_request);
  await tester.tap(_request);
  await tester.pump();
}

void main() {
  setUpAll(loadTiedFonts);

  for (final language in AppLanguage.values) {
    final labels = l10nOf(language);

    testWidgets('address, then code, then signed in (${language.name})', (
      tester,
    ) async {
      final client = await _pump(tester, language: language);
      expect(find.text(labels.authTitle.toUpperCase()), findsOneWidget);
      expect(find.bySemanticsLabel(labels.authTitle), findsOneWidget);
      expect(find.text(labels.authEmailLabel), findsOneWidget);
      // The field itself carries the name, once, followed by its example.
      final named = find.bySemanticsLabel(
        RegExp('^${RegExp.escape(labels.authEmailLabel)}'),
      );
      expect(named, findsOneWidget);
      expect(
        tester
            .getSemantics(named)
            .getSemanticsData()
            .flagsCollection
            .isTextField,
        isTrue,
      );

      await _toCodeStep(tester);
      expect(client.requests, ['noah@example.com']);
      expect(client.lastLanguageCode, language.code);
      expect(find.text(labels.authCodeTitle.toUpperCase()), findsOneWidget);
      expect(
        find.text(labels.authCodeIntro('noah@example.com')),
        findsOneWidget,
      );
      expect(_enabled(tester, _verify), isFalse, reason: 'no code yet');
      expect(
        tester
            .getSemantics(find.bySemanticsLabel(labels.authCodeLabel))
            .getSemanticsData()
            .flagsCollection
            .isTextField,
        isTrue,
      );

      await tester.enterText(_codeField, FixtureAuthClient.acceptedCode);
      await tester.pump();
      expect(_enabled(tester, _verify), isTrue);
      await tester.tap(_verify);
      await tester.pump();
      expect(client.currentMemberId, isNotNull);
      expect(find.text(labels.authVerifying), findsOneWidget);
    });

    testWidgets('every failure has its own sentence, never an exception '
        'text (${language.name})', (tester) async {
      final client = await _pump(tester, language: language);
      final sentences = {
        AuthFailureKind.invalidEmail: labels.authErrorInvalidEmail,
        AuthFailureKind.wrongOrExpiredCode: labels.authErrorWrongCode,
        AuthFailureKind.tooManyRequests: labels.authErrorTooManyRequests,
        AuthFailureKind.unreachable: labels.authErrorUnreachable,
        AuthFailureKind.unexpected: labels.authErrorUnexpected,
      };
      expect(sentences.keys, AuthFailureKind.values);
      expect(sentences.values.toSet(), hasLength(sentences.length));

      // On the address step.
      await tester.enterText(_emailField, 'noah');
      await tester.tap(_request);
      await tester.pump();
      expect(find.text(labels.authErrorInvalidEmail), findsOneWidget);
      expect(client.requests, isEmpty);

      for (final kind in [
        AuthFailureKind.tooManyRequests,
        AuthFailureKind.unreachable,
        AuthFailureKind.unexpected,
      ]) {
        client.failure = AuthFailure(kind, StateError('SocketException: x'));
        await tester.enterText(_emailField, 'noah@example.com');
        await tester.tap(_request);
        await tester.pump();
        expect(find.text(sentences[kind]!), findsOneWidget);
        expect(find.textContaining('Exception'), findsNothing);
        expect(find.textContaining('AuthFailure'), findsNothing);
      }

      // On the code step.
      client.failure = null;
      await tester.tap(_request);
      await tester.pump();
      await tester.enterText(_codeField, '00000000');
      await tester.pump();
      await tester.tap(_verify);
      await tester.pump();
      expect(find.text(labels.authErrorWrongCode), findsOneWidget);
      expect(client.currentMemberId, isNull);
      // The error is announced: it sits in a live region under the field.
      expect(
        find.ancestor(
          of: find.text(labels.authErrorWrongCode),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.liveRegion == true,
          ),
        ),
        findsWidgets,
      );
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('no overflow at 320 wide, text ×$scale, on both steps '
          '(${language.name})', (tester) async {
        final client = await _pump(
          tester,
          language: language,
          size: const Size(320, 640),
          textScale: scale,
        );
        client.failure = const AuthFailure(AuthFailureKind.unreachable);
        await _toCodeStep(tester);
        expect(tester.takeException(), isNull);
        client.failure = null;
        await tester.ensureVisible(_request);
        await tester.tap(_request);
        await tester.pump();
        expect(_codeField, findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.enterText(_codeField, '00000000');
        await tester.pump();
        await tester.ensureVisible(_verify);
        await tester.tap(_verify);
        await tester.pump();
        expect(find.text(labels.authErrorWrongCode), findsOneWidget);
        await tester.ensureVisible(_change);
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('resend counts down, says so, then sends one more code', (
    tester,
  ) async {
    final labels = l10nOf(AppLanguage.en);
    final client = await _pump(tester);
    await _toCodeStep(tester);
    expect(_enabled(tester, _resend), isFalse);
    expect(find.text(labels.authResendIn(60)), findsOneWidget);
    expect(
      find.bySemanticsLabel(labels.authResendInSpoken(60)),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 59));
    expect(find.text(labels.authResendIn(1)), findsOneWidget);
    expect(
      find.bySemanticsLabel('Resend the code in 1 second'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(labels.authResend), findsOneWidget);
    expect(_enabled(tester, _resend), isTrue);

    await tester.tap(_resend);
    await tester.pump();
    expect(client.requests, hasLength(2));
    expect(_enabled(tester, _resend), isFalse);
  });

  testWidgets('"use another address" returns to the address, kept as typed', (
    tester,
  ) async {
    final client = await _pump(tester);
    await _toCodeStep(tester);
    await tester.enterText(_codeField, '1234');
    await tester.tap(_change);
    await tester.pump();
    expect(_codeField, findsNothing);
    expect(find.text('noah@example.com'), findsOneWidget);

    // The next code step starts empty; the same address inside the delay
    // gets no second e-mail.
    await tester.tap(_request);
    await tester.pump();
    expect(client.requests, hasLength(1));
    expect(tester.widget<TextField>(_codeField).controller!.text, isEmpty);
  });

  testWidgets('a pasted code with spaces is accepted; letters are not typed', (
    tester,
  ) async {
    final client = await _pump(tester);
    await _toCodeStep(tester);
    await tester.enterText(_codeField, '1234 5678');
    await tester.pump();
    expect(_enabled(tester, _verify), isTrue);
    await tester.enterText(_codeField, '12ab34');
    await tester.pump();
    expect(tester.widget<TextField>(_codeField).controller!.text, '1234');
    expect(_enabled(tester, _verify), isFalse);
    await tester.enterText(_codeField, '1234 5678');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(client.currentMemberId, isNotNull);
  });

  testWidgets('the fields announce what they are, for autofill and the '
      'keyboard', (tester) async {
    await _pump(tester);
    final email = tester.widget<TextField>(_emailField);
    expect(email.autofillHints, [AutofillHints.email]);
    expect(email.keyboardType, TextInputType.emailAddress);
    await _toCodeStep(tester);
    final code = tester.widget<TextField>(_codeField);
    expect(code.autofillHints, [AutofillHints.oneTimeCode]);
    expect(code.keyboardType, TextInputType.number);
  });

  testWidgets('keyboard only: type, Enter, type, Enter; Tab reaches every '
      'control', (tester) async {
    final client = await _pump(tester);
    // The address field has focus from the start.
    tester.testTextInput.enterText('noah@example.com');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(_codeField, findsOneWidget);

    final reached = <Key>{};
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null) continue;
      for (final finder in [_codeField, _change]) {
        if (find
            .descendant(of: finder, matching: find.byWidget(context.widget))
            .evaluate()
            .isNotEmpty) {
          reached.add((finder.evaluate().single.widget.key)!);
        }
      }
    }
    expect(reached, contains(const ValueKey('auth-change-address')));
    expect(
      FocusManager.instance.highlightMode,
      FocusHighlightMode.traditional,
      reason: 'the focus ring is drawn in this mode',
    );

    await tester.tap(_codeField);
    tester.testTextInput.enterText(FixtureAuthClient.acceptedCode);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(client.currentMemberId, isNotNull);
  });

  testWidgets('after a refused code the field still has the focus: the '
      'person corrects it without leaving the keyboard', (tester) async {
    final client = await _pump(tester);
    tester.testTextInput.enterText('noah@example.com');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();

    client.failure = const AuthFailure(AuthFailureKind.wrongOrExpiredCode);
    tester.testTextInput.enterText('00000000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(client.currentMemberId, isNull);
    expect(tester.testTextInput.isVisible, isTrue, reason: 'keyboard open');

    client.failure = null;
    tester.testTextInput.enterText(FixtureAuthClient.acceptedCode);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(client.currentMemberId, isNotNull);
  });

  testWidgets('while a request waits for its answer, more taps and Enter '
      'send nothing more', (tester) async {
    final client = await _pump(tester);
    final answer = Completer<void>();
    client.wait = answer.future;

    await tester.enterText(_emailField, 'noah@example.com');
    await tester.tap(_request);
    await tester.pump();
    await tester.tap(_request, warnIfMissed: false);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(client.requests, hasLength(1));

    answer.complete();
    await tester.pump();
    expect(_codeField, findsOneWidget);

    final check = Completer<void>();
    client.wait = check.future;
    await tester.enterText(_codeField, FixtureAuthClient.acceptedCode);
    await tester.pump();
    await tester.tap(_verify);
    await tester.pump();
    await tester.tap(_verify, warnIfMissed: false);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(client.verifications, 1);
    expect(client.requests, hasLength(1), reason: 'and no resend');
    check.complete();
    await tester.pump();
    expect(resendDelay.inSeconds, 60);
  });

  for (final language in AppLanguage.values) {
    final labels = l10nOf(language);

    testWidgets('two panes on a wide window, form first on a phone '
        '(${language.name})', (tester) async {
      final promise = find.text(labels.authPromise.toUpperCase());
      final example = find.text(labels.authExampleRoom(10));

      await _pump(tester, language: language, size: const Size(1280, 720));
      expect(tester.getRect(promise).right, lessThan(640));
      expect(tester.getRect(example).right, lessThan(640));
      expect(tester.getRect(_emailField).left, greaterThan(640));

      await _pump(tester, language: language);
      expect(promise, findsNothing);
      expect(
        tester.getRect(example).top,
        greaterThan(tester.getRect(_request).bottom),
      );
    });

    // Landscape phone, small window, and the width where two panes begin.
    for (final size in const [Size(844, 390), Size(840, 320), Size(600, 320)]) {
      testWidgets('every control is reachable at $size (${language.name})', (
        tester,
      ) async {
        await _pump(tester, language: language, size: size);
        await _toCodeStep(tester);
        await tester.ensureVisible(_change);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_change.hitTestable(), findsOneWidget);
      });
    }
  }

  for (final (name, features) in const [
    ('animations off', FakeAccessibilityFeatures(disableAnimations: true)),
    ('reduced motion (iOS)', FakeAccessibilityFeatures(reduceMotion: true)),
  ]) {
    testWidgets('the example is drawn at once: $name', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = features;
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await _pump(tester);
      await tester.pump();
      final opacities = tester.widgetList<Opacity>(find.byType(Opacity));
      expect(opacities, isNotEmpty);
      expect(opacities.every((widget) => widget.opacity == 1), isTrue);
    });
  }

  for (final language in AppLanguage.values) {
    for (final (size, scale) in const [
      (Size(840, 700), 1.0),
      (Size(1260, 800), 1.5),
      (Size(1680, 1000), 2.0),
    ]) {
      testWidgets('no word of the promise is cut at $size, text ×$scale '
          '(${language.name})', (tester) async {
        await _pump(tester, language: language, size: size, textScale: scale);
        final promise = l10nOf(language).authPromise.toUpperCase();
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(promise),
            matching: find.byType(RichText),
          ),
        );
        for (final word in RegExp(r'\S+').allMatches(promise)) {
          final lines = paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: word.start, extentOffset: word.end),
              )
              .map((box) => box.top)
              .toSet();
          expect(lines, hasLength(1), reason: word[0]);
        }
      });
    }
  }

  testWidgets('the focus survives going from two panes to one', (tester) async {
    await _pump(tester, size: const Size(1280, 720));
    await _toCodeStep(tester);
    await tester.enterText(_codeField, '1234');
    final before = FocusManager.instance.primaryFocus;
    setWindow(tester, const Size(390, 844));
    await tester.pumpAndSettle();
    expect(find.text('1234'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, same(before));
  });
}

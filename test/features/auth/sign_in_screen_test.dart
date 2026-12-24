import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/data/auth_client.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/auth/sign_in_flow.dart';
import 'package:tied/features/auth/sign_in_motion.dart';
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
  AppearanceMode mode = AppearanceMode.noirEtBlanc,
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
        theme: tiedTheme(mode),
        home: Scaffold(body: SignInScreen(onPrivacy: () {})),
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
      // The field itself carries the name, once.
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
      final sentTo = labels.authCodeLabel('noah@example.com');
      expect(find.text(sentTo), findsOneWidget);
      expect(_enabled(tester, _verify), isFalse, reason: 'no code yet');
      expect(
        tester
            .getSemantics(
              find.bySemanticsLabel(labels.authCodeSpoken('noah@example.com')),
            )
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
      expect(find.text(labels.authSignedIn), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
    });

    testWidgets('every failure has its own sentence, never an exception '
        'text (${language.name})', (tester) async {
      final client = await _pump(tester, language: language);
      final sentences = {
        AuthFailureKind.invalidEmail: labels.authErrorInvalidEmail,
        AuthFailureKind.noAccess: labels.authErrorNoAccess,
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
        AuthFailureKind.noAccess,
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

    for (final mode in AppearanceMode.values) {
      testWidgets('an address without access: the whole sentence fits at 320 '
          'wide, text ×2, and the address can be corrected '
          '(${language.name}, ${mode.name})', (tester) async {
        final client = await _pump(
          tester,
          language: language,
          size: const Size(320, 640),
          textScale: 2,
          mode: mode,
        );
        client.failure = const AuthFailure(AuthFailureKind.noAccess);
        await _toCodeStep(tester);
        final sentence = find.text(labels.authErrorNoAccess);
        await tester.ensureVisible(sentence);
        await tester.pump();
        final paragraph = tester.renderObject<RenderParagraph>(sentence);
        expect(paragraph.didExceedMaxLines, isFalse);
        final box = tester.getRect(sentence);
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
        expect(find.text('noah@example.com'), findsOneWidget);
        expect(tester.takeException(), isNull);

        client.failure = null;
        await tester.enterText(_emailField, 'noa@example.com');
        await tester.ensureVisible(_request);
        await tester.tap(_request);
        await tester.pump();
        expect(_codeField, findsOneWidget);
      });
    }

    testWidgets('a blocked account: the whole sentence shows on the code step '
        'at 320 wide, text ×2, and the address can be changed '
        '(${language.name})', (tester) async {
      final client = await _pump(
        tester,
        language: language,
        size: const Size(320, 640),
        textScale: 2,
      );
      await _toCodeStep(tester);
      client.failure = const AuthFailure(AuthFailureKind.noAccess);
      await tester.enterText(_codeField, FixtureAuthClient.acceptedCode);
      await tester.pump();
      await tester.ensureVisible(_verify);
      await tester.tap(_verify);
      await tester.pump();
      final sentence = find.text(labels.authErrorNoAccess);
      expect(find.text(labels.authErrorWrongCode), findsNothing);
      await tester.ensureVisible(sentence);
      await tester.pump();
      final paragraph = tester.renderObject<RenderParagraph>(sentence);
      expect(paragraph.didExceedMaxLines, isFalse);
      final box = tester.getRect(sentence);
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(_change);
      await tester.tap(_change);
      await tester.pump();
      expect(_emailField, findsOneWidget);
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
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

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
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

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

    testWidgets('the knot is beside the form on a wide window, above it on a '
        'phone (${language.name})', (tester) async {
      final knot = find.byType(TiedKnot);

      await _pump(tester, language: language, size: const Size(1280, 720));
      expect(tester.getRect(knot), const Rect.fromLTWH(0, 0, 640, 720));
      expect(tester.getRect(_emailField).left, greaterThan(640));

      await _pump(tester, language: language);
      expect(tester.getRect(knot).width, 390);
      expect(
        tester.getRect(knot).bottom,
        lessThan(tester.getRect(_emailField).top),
      );
    });

    testWidgets('a title stays on one line, however large the text '
        '(${language.name})', (tester) async {
      await _pump(
        tester,
        language: language,
        size: const Size(320, 640),
        textScale: 2,
      );
      final title = tester.getRect(find.text(labels.authTitle.toUpperCase()));
      expect(title.left, greaterThanOrEqualTo(0));
      expect(title.right, lessThanOrEqualTo(320));
    });

    testWidgets('what the button says while it works is read out and never cut '
        'in a word (${language.name})', (tester) async {
      final client = await _pump(
        tester,
        language: language,
        size: const Size(320, 640),
        textScale: 2,
      );
      Future<void> said(String label) async {
        final text = tester.renderObject<RenderParagraph>(find.text(label));
        final words = label.split(' ');
        expect(
          text.size.height /
              text.getFullHeightForCaret(const TextPosition(offset: 0)),
          lessThan(words.length + 0.5),
          reason: label,
        );
        expect(
          tester.getSemantics(find.text(label)).flagsCollection.isLiveRegion,
          isTrue,
        );
      }

      var answer = Completer<void>();
      client.wait = answer.future;
      await _toCodeStep(tester);
      await said(labels.authRequestingCode);
      answer.complete();
      await tester.pump();
      answer = Completer<void>();
      client.wait = answer.future;
      await tester.enterText(_codeField, FixtureAuthClient.acceptedCode);
      await tester.pump();
      await tester.ensureVisible(_verify);
      await tester.tap(_verify);
      await tester.pump();
      await said(labels.authVerifying);
      answer.complete();
      await tester.pump();
      await tester.pump();
      await said(labels.authSignedIn);
      expect(tester.takeException(), isNull);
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

  testWidgets('with the keyboard open on a phone, the field and its button '
      'stay in view', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    addTearDown(tester.view.reset);
    await _pump(tester);
    await _toCodeStep(tester);
    await tester.pumpAndSettle();
    expect(tester.getRect(_codeField).top, greaterThan(59));
    expect(tester.getRect(_verify).bottom, lessThan(844 - 336));
  });

  testWidgets(
    'on a phone the keyboard waits for a tap, then opens for the '
    'code',
    (tester) async {
      await _pump(tester);
      expect(tester.testTextInput.isVisible, isFalse);
      await _toCodeStep(tester);
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tap(_change);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue, reason: 'back to correct');
      final address = tester.widget<TextField>(_emailField);
      expect(address.controller!.text, 'noah@example.com');
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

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

  group('motion', () {
    KnotPose pose(WidgetTester tester) =>
        tester.widget<TiedKnot>(find.byType(TiedKnot)).pose.value;
    double opacity(WidgetTester tester, Finder of) => tester
        .widget<FadeTransition>(
          find.ancestor(of: of, matching: find.byType(FadeTransition)).first,
        )
        .opacity
        .value;
    const frame = Duration(milliseconds: 100);

    testWidgets('the knot ties itself, one ribbon after the other, with the '
        'form following early; then nothing runs', (tester) async {
      await _pump(tester);
      expect(pose(tester).vertical, 0);
      await tester.pump(const Duration(milliseconds: 500));
      expect(pose(tester).vertical, greaterThan(0));
      expect(pose(tester).horizontal, 0, reason: 'starts 560 ms later');
      expect(
        opacity(tester, find.text('SIGN IN')),
        greaterThan(opacity(tester, _request)),
      );
      await tester.pump(frame * 5);
      expect(pose(tester).horizontal, greaterThan(0));
      expect(opacity(tester, _request), greaterThan(0.9));

      await tester.pump(frame * 26);
      expect(pose(tester).rings, hasLength(1), reason: 'the knot locks');
      await tester.pump(const Duration(milliseconds: 1350));
      final rest = pose(tester);
      expect((rest.vertical, rest.horizontal, rest.scale), (1, 1, 1));
      expect(rest.rings, isEmpty);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('the form takes text and taps while it arrives', (
      tester,
    ) async {
      final client = await _pump(tester);
      expect(opacity(tester, _request), 0);
      expect(find.bySemanticsLabel('Sign in'), findsOneWidget);
      await _toCodeStep(tester);
      expect(client.requests, hasLength(1));
    });

    testWidgets(
      'a resize, the keyboard, another theme or language replays nothing',
      (tester) async {
        await _pump(tester, size: const Size(1280, 720));
        await tester.pumpAndSettle();
        setWindow(tester, const Size(390, 844));
        tester.view.viewInsets = const FakeViewPadding(bottom: 336);
        await tester.pump();
        await tester.pump(frame);
        expect((pose(tester).vertical, pose(tester).horizontal), (1, 1));
        expect(opacity(tester, _request), 1);

        final page = tester.state(find.byType(SignInScreen));
        await _pump(
          tester,
          language: AppLanguage.fr,
          mode: AppearanceMode.foret,
        );
        await tester.pump(frame);
        expect(tester.state(find.byType(SignInScreen)), same(page));
        expect(find.text('CONNEXION'), findsOneWidget);
        expect((pose(tester).vertical, pose(tester).horizontal), (1, 1));
        expect(opacity(tester, _request), 1);
      },
    );

    testWidgets('a light runs while a code is checked; a refusal shakes the '
        'knot, an accepted code locks it', (tester) async {
      final client = await _pump(tester);
      await tester.pumpAndSettle();
      await _toCodeStep(tester);
      await tester.pumpAndSettle();
      expect(pose(tester).glintStrength, 0);

      await tester.enterText(_codeField, '00000000');
      await tester.pump();
      await tester.pump(frame);
      expect(pose(tester).rings, hasLength(1), reason: 'a digit');
      final check = Completer<void>();
      client.wait = check.future;
      await tester.pump(frame * 3);
      await tester.tap(_verify);
      await tester.pump();
      await tester.pump();
      await tester.pump(frame * 4);
      expect(pose(tester).glintStrength, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      client.wait = null;
      check.complete();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(pose(tester).shift, isNot(0));
      expect(pose(tester).rings, isEmpty);
      await tester.pumpAndSettle();
      expect(pose(tester).shift, closeTo(0, 0.001));
      expect(pose(tester).glintStrength, 0);

      await tester.enterText(_codeField, FixtureAuthClient.acceptedCode);
      await tester.pumpAndSettle();
      await tester.tap(_verify);
      await tester.pump();
      await tester.pump();
      await tester.pump(frame * 3);
      expect(pose(tester).rings, hasLength(2));
      expect(pose(tester).scale, lessThan(1));
      await tester.pumpAndSettle();
      expect(pose(tester).scale, closeTo(1, 0.001));
    });

    // Android and the web set the first; "Reduce Motion" on iOS, the second.
    for (final less in const [
      FakeAccessibilityFeatures(disableAnimations: true),
      FakeAccessibilityFeatures(reduceMotion: true),
    ]) {
      testWidgets('nothing moves with $less', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = less;
        final client = await _pump(tester);
        void still() {
          final now = pose(tester);
          expect((now.vertical, now.horizontal, now.scale), (1, 1, 1));
          expect((now.shift, now.glintStrength), (0, 0));
          expect(now.rings, isEmpty);
        }

        still();
        expect(opacity(tester, _request), 1);
        expect(signedInPause(), Duration.zero);
        await _toCodeStep(tester);
        await tester.enterText(_codeField, '00000000');
        final check = Completer<void>();
        client.wait = check.future;
        await tester.pump();
        await tester.tap(_verify);
        await tester.pump();
        await tester.pump(frame);
        still();
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Checking…'), findsOneWidget);
        client.wait = null;
        check.complete();
        await tester.pump();
        await tester.pump(frame);
        still();
      });
    }

    testWidgets('asked for less motion half-way, the page is finished at '
        'once', (tester) async {
      await _pump(tester);
      await tester.pump(frame * 3);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      await tester.pump();
      expect(pose(tester).horizontal, 1);
      expect(opacity(tester, _request), 1);
    });
  });
}

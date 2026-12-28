import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import 'support.dart';

/// A key kept down presses one control, once, in the whole app (#228), and
/// submits a field once (#232).

Future<bool> _repeat(WidgetTester tester, LogicalKeyboardKey key) async {
  final handled = await tester.sendKeyRepeatEvent(key);
  await tester.pumpAndSettle();
  return handled;
}

Future<void> _open(WidgetTester tester, String path) => pumpApp(
  tester,
  language: AppLanguage.fr,
  location: path,
  size: const Size(390, 1000),
  session: MemorySessionGate(Fx.phil),
);

FocusNode? get _focus => FocusManager.instance.primaryFocus;

void main() {
  testWidgets('no shortcut that presses a control takes repeats; the others '
      'are those of Flutter', (tester) async {
    final own = TiedApp.shortcuts;
    final flutter = WidgetsApp.defaultShortcuts;
    expect(own, hasLength(flutter.length));
    var pressing = 0;
    for (final MapEntry(:key, :value) in own.entries) {
      if (TiedApp.activates(value)) {
        pressing++;
        expect((key as SingleActivator).includeRepeats, isFalse);
      } else {
        expect(flutter[key], same(value));
      }
    }
    expect(pressing, greaterThanOrEqualTo(3));
  }, variant: TargetPlatformVariant.all());

  test('Space on the web presses, or else scrolls: it counts', () {
    const scroll = ScrollIntent(direction: AxisDirection.down);
    expect(
      TiedApp.activates(
        const PrioritizedIntents(orderedIntents: [ActivateIntent(), scroll]),
      ),
      isTrue,
    );
    expect(TiedApp.activates(scroll), isFalse);
    expect(TiedApp.activates(const ButtonActivateIntent()), isTrue);
  });

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  ]) {
    testWidgets('${key.keyLabel} held presses a button once', (tester) async {
      await _open(tester, AppPaths.appearance);
      var presses = 0;
      final button = FocusNode();
      addTearDown(button.dispose);
      showDialog<void>(
        context: tester.element(find.byType(Scaffold).last),
        builder: (_) => Center(
          child: FilledButton(
            focusNode: button,
            onPressed: () => presses++,
            child: const Text('x'),
          ),
        ),
      ).ignore();
      await tester.pumpAndSettle();
      button.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(key);
      for (var i = 0; i < 3; i++) {
        await _repeat(tester, key);
      }
      await tester.sendKeyUpEvent(key);
      expect(presses, 1);
      await tester.sendKeyEvent(key);
      expect(presses, 2, reason: 'pressed again');
    });
  }

  testWidgets('Tab and the arrows still repeat', (tester) async {
    await _open(tester, AppPaths.profile);
    for (final key in [LogicalKeyboardKey.tab, LogicalKeyboardKey.arrowDown]) {
      await tester.sendKeyDownEvent(key);
      await tester.pump();
      final seen = {_focus};
      for (var i = 0; i < 2; i++) {
        await _repeat(tester, key);
        seen.add(_focus);
      }
      await tester.sendKeyUpEvent(key);
      expect(seen, hasLength(3), reason: key.keyLabel);
    }
  });

  testWidgets('in a field, Backspace repeats and a held Space is left to be '
      'typed', (tester) async {
    await _open(tester, AppPaths.discover);
    final field = find.byType(EditableText);
    await tester.showKeyboard(field);
    await tester.enterText(field, 'abcd');
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.backspace);
    await _repeat(tester, LogicalKeyboardKey.backspace);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.backspace);
    expect(tester.widget<EditableText>(field).controller.text, 'ab');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    expect(await _repeat(tester, LogicalKeyboardKey.space), isFalse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
  });

  // Handled, the engine does not give the key to the field. That the web
  // engine obeys can only be seen in a browser.
  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ]) {
    testWidgets('${key.keyLabel}: a press goes to the field, its repeats do '
        'not', (tester) async {
      await _open(tester, AppPaths.discover);
      await tester.showKeyboard(find.byType(EditableText));
      for (var press = 0; press < 2; press++) {
        expect(await tester.sendKeyDownEvent(key), isFalse);
        expect(await _repeat(tester, key), isTrue);
        expect(await _repeat(tester, key), isTrue);
        expect(await tester.sendKeyUpEvent(key), isFalse);
      }
    });
  }

  testWidgets('Enter kept down after it accepted the word of an input method: '
      'its repeats do not go to the field', (tester) async {
    await _open(tester, AppPaths.discover);
    // On the web, the repeats keep the name of the first press.
    const physicalKey = PhysicalKeyboardKey.enter;
    const logicalKey = LogicalKeyboardKey.process;
    bool send(KeyEvent event) =>
        HardwareKeyboard.instance.handleKeyEvent(event);
    expect(
      send(
        const KeyDownEvent(
          physicalKey: physicalKey,
          logicalKey: logicalKey,
          timeStamp: Duration.zero,
        ),
      ),
      isFalse,
    );
    expect(
      send(
        const KeyRepeatEvent(
          physicalKey: physicalKey,
          logicalKey: logicalKey,
          timeStamp: Duration.zero,
        ),
      ),
      isTrue,
    );
    send(
      const KeyUpEvent(
        physicalKey: physicalKey,
        logicalKey: logicalKey,
        timeStamp: Duration.zero,
      ),
    );
  });

  testWidgets('an app that is gone holds no key', (tester) async {
    await _open(tester, AppPaths.discover);
    await tester.pumpWidget(const SizedBox());
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter), isFalse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
  });
}

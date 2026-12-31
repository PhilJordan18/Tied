import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/l10n/app_localizations.dart';

/// What the driven tests do in the app, in its own words. Shared by
/// `first_evening_test.dart` (#79) and `real_journeys_test.dart` (#11).
class Driver {
  Driver(this.tester);

  final WidgetTester tester;

  static const _limit = Duration(seconds: 20);

  AppLocalizations get labels =>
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

  /// The texts on screen: what a failure prints. Never the fields, where a
  /// code may be.
  List<String> get screen => [
    for (final element in find.byType(RichText).evaluate())
      (element.widget as RichText).text.toPlainText(),
  ];

  /// Called after every frame of a wait. A test that watches the screen
  /// fails from here.
  void onWait() {}

  Future<void> until(bool Function() done, String what) async {
    final end = DateTime.now().add(_limit);
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('nothing after $_limit: $what');
      await tester.pump(const Duration(milliseconds: 50));
      onWait();
    }
  }

  Future<void> see(Finder finder) =>
      until(() => finder.evaluate().isNotEmpty, '$finder');

  Future<void> gone(Finder finder) =>
      until(() => finder.evaluate().isEmpty, '$finder gone');

  /// Waits for words of the app, whatever their capitals.
  Future<void> read(String Function(AppLocalizations) words) => until(() {
    final wanted = words(labels).toLowerCase();
    return screen.any((text) => text.toLowerCase().contains(wanted));
  }, words(labels));

  Future<void> tap(Finder finder) async {
    await until(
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
      tap(find.widgetWithText(FilledButton, words(labels)));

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
}

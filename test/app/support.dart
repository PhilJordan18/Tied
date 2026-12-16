import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/app/app_language.dart';
import 'package:tied/app/screens/placeholder_screen.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/appearance_mode_provider.dart';
import 'package:tied/theme/appearance_store.dart';

/// Pumps the root widget the way `main()` will: a `ProviderScope` with the
/// appearance store. The language is always given by the test, so nothing
/// depends on the machine that runs it.
Future<MemoryAppearanceStore> pumpApp(
  WidgetTester tester, {
  required AppLanguage? language,
  Size size = const Size(390, 844),
  double textScale = 1,
  String location = '/',
  AppearanceMode? stored,
}) async {
  setWindow(tester, size, textScale: textScale);
  final store = MemoryAppearanceStore(stored);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appearanceStoreProvider.overrideWithValue(store)],
      child: TiedApp(language: language, initialLocation: location),
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

void setWindow(WidgetTester tester, Size size, {double textScale = 1}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
}

Finder nav(String id) => find.byKey(ValueKey('nav-$id'));
final Finder bar = find.byKey(const ValueKey('shell-bar'));
final Finder rail = find.byKey(const ValueKey('shell-rail'));

/// The location the router is at, as the browser would show it.
String location(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(AdaptiveShell)))
        .routerDelegate
        .currentConfiguration
        .uri
        .toString();

/// The title of the page on screen.
String heading(WidgetTester tester) =>
    tester.widget<PageHeading>(find.byType(PageHeading)).title;

SemanticsData semanticsOf(WidgetTester tester, String id) => tester
    .getSemantics(
      find.ancestor(of: nav(id), matching: find.byType(Semantics)).first,
    )
    .getSemanticsData();

bool isSelected(WidgetTester tester, String id) =>
    semanticsOf(tester, id).flagsCollection.isSelected.toBoolOrNull() ?? false;

String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

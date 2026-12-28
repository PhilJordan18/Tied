import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/resumes_repository.dart';
import 'package:tied/features/home/home_screen.dart';
import 'package:tied/features/my_list/my_list_screen.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/app/screens/placeholder_screen.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/auth_client.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/config/public_address.dart';
import 'package:tied/data/fixtures/fixture_controls.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/profile_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/features/language/interface_language_provider.dart';
import 'package:tied/features/language/interface_language_store.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/appearance_mode_provider.dart';
import 'package:tied/theme/appearance_store.dart';

/// Pumps the root widget the way `main()` does: a `ProviderScope` with the
/// appearance store and the language store. The language is always given by
/// the test as the saved choice, so nothing depends on the machine that runs
/// it; null means nothing is saved and the device is followed.
Future<MemoryAppearanceStore> pumpApp(
  WidgetTester tester, {
  required AppLanguage? language,
  Size size = const Size(390, 844),
  double textScale = 1,
  String location = '/',
  AppearanceMode? stored,
  SessionGate? session,
  DataSource? dataSource,
  AuthClient? auth,
  FixtureControls? controls,
  ProfileRepository? profiles,
  ResumesRepository? resumes,
  String publicAddress = 'https://tied.example',
  List<Override> overrides = const [],
  bool settle = true,
  // Null is what the build shows.
  List<AppDestination>? destinations = shownDestinations,
}) async {
  setWindow(tester, size, textScale: textScale);
  final store = MemoryAppearanceStore(stored);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appearanceStoreProvider.overrideWithValue(store),
        interfaceLanguageStoreProvider.overrideWithValue(
          MemoryInterfaceLanguageStore(language),
        ),
        if (session != null) sessionGateProvider.overrideWithValue(session),
        // The real one needs the SDK started, which no widget test does.
        if (auth != null || dataSource == DataSource.supabase)
          authClientProvider.overrideWithValue(auth ?? FixtureAuthClient()),
        if (dataSource != null)
          dataSourceProvider.overrideWithValue(dataSource),
        // The real one needs the SDK started, which no widget test does.
        if (profiles != null || dataSource == DataSource.supabase)
          profileRepositoryProvider.overrideWithValue(
            profiles ?? FakeProfiles('Phil'),
          ),
        // Nothing to resume unless a test says otherwise (#213).
        if (resumes != null || dataSource == DataSource.supabase)
          resumesRepositoryProvider.overrideWithValue(
            resumes ?? const NoResumes(),
          ),
        if (controls != null)
          fixtureControlsProvider.overrideWithValue(controls),
        publicAddressProvider.overrideWithValue(
          parsePublicAddress(publicAddress),
        ),
        ...overrides,
      ],
      child: TiedApp(initialLocation: location, destinations: destinations),
    ),
  );
  settle ? await tester.pumpAndSettle() : await tester.pump();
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

/// The profile of a person on a server the test controls.
class FakeProfiles implements ProfileRepository {
  FakeProfiles([this.name]);

  String? name;

  /// Thrown instead of the next answers.
  Object? failure;

  /// Holds every answer until it completes.
  Completer<void>? hold;
  final List<String> written = [];

  Future<T> _answer<T>(T Function() compute) async {
    await hold?.future;
    if (failure != null) throw failure!;
    return compute();
  }

  @override
  Future<String?> displayName() => _answer(() => name);

  @override
  Future<String> setDisplayName(String value) {
    written.add(value);
    return _answer(() => name = value);
  }
}

/// The location the router is at, as the browser would show it.
String location(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Navigator).first))
        .routerDelegate
        .currentConfiguration
        .uri
        .toString();

/// The title of the page on screen. Home has none that is always there: the
/// name of its tab.
String heading(WidgetTester tester) {
  final list = find.byType(MyListScreen).evaluate();
  if (list.isNotEmpty) return AppLocalizations.of(list.single).shellMyList;
  final home = find.byType(HomeScreen).evaluate();
  return home.isEmpty
      ? tester.widget<PageHeading>(find.byType(PageHeading)).title
      : AppLocalizations.of(home.single).shellHome;
}

SemanticsData semanticsOf(WidgetTester tester, String id) => tester
    .getSemantics(
      find.ancestor(of: nav(id), matching: find.byType(Semantics)).first,
    )
    .getSemanticsData();

bool isSelected(WidgetTester tester, String id) =>
    semanticsOf(tester, id).flagsCollection.isSelected.toBoolOrNull() ?? false;

String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

/// Goes through the sign-in page as a person does: an address, then the
/// code the in-memory client accepts.
Future<void> signInOnScreen(
  WidgetTester tester, {
  String email = 'noah@example.com',
}) async {
  await tester.enterText(find.byKey(const ValueKey('auth-email')), email);
  await tester.tap(find.byKey(const ValueKey('auth-request')));
  await tester.pump();
  await tester.enterText(
    find.byKey(const ValueKey('auth-code')),
    FixtureAuthClient.acceptedCode,
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('auth-verify')));
  await tester.pumpAndSettle();
}

/// `list_resumes()` with nothing in it: cards show no title.
class NoResumes implements ResumesRepository {
  const NoResumes();

  @override
  Future<List<Resume>> resumes() async => const [];

  @override
  Future<bool> everWatched() async => false;
}

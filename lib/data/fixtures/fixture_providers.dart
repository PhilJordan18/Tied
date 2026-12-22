import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/session_start.dart';
import 'fixture_controls.dart';
import 'fixture_store.dart';

/// Off unless a test overrides this provider.
final fixtureControlsProvider = Provider<FixtureControls>(
  (ref) => const FixtureControls(),
);

/// One store per `ProviderScope`: the fixture repositories share its state.
final fixtureStoreProvider = Provider<FixtureStore>(
  (ref) => FixtureStore(
    controls: ref.watch(fixtureControlsProvider),
    // Starting signed out replays a first sign-in, name page included (#15).
    viewerName: startSignedOutFromEnvironment() ? null : 'Phil',
  ),
);

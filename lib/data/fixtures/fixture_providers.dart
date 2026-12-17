import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fixture_controls.dart';
import 'fixture_store.dart';

/// Off unless a test overrides this provider.
final fixtureControlsProvider = Provider<FixtureControls>(
  (ref) => const FixtureControls(),
);

/// One store per `ProviderScope`: the fixture repositories share its state.
final fixtureStoreProvider = Provider<FixtureStore>(
  (ref) => FixtureStore(controls: ref.watch(fixtureControlsProvider)),
);

import 'package:flutter_test/flutter_test.dart';

import '../support/confirm_numbers.dart';

import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_controls.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/repository_providers.dart';

import 'support.dart';

/// The delay and the injected failure exist for tests of loading and error
/// states. They are reachable by a provider override only.
void main() {
  test('off by default: no delay, no failure', () async {
    final container = containerOn(DataSource.fixtures);
    final controls = container.read(fixtureControlsProvider);
    expect(controls.delay, Duration.zero);
    expect(controls.failure, isNull);
    expect(
      await container.read(catalogRepositoryProvider).titles(),
      isNotEmpty,
    );
  });

  test('a delay holds every answer back for that long', () async {
    const delay = Duration(milliseconds: 120);
    final container = containerOn(
      DataSource.fixtures,
      overrides: [
        fixtureControlsProvider.overrideWithValue(
          const FixtureControls(delay: delay),
        ),
      ],
    );
    final watch = Stopwatch()..start();
    var answered = false;
    final answer = container
        .read(roomsRepositoryProvider)
        .rooms(Fx.phil)
        .then((_) => answered = true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(answered, isFalse);
    await answer;
    expect(answered, isTrue);
    expect(watch.elapsed, greaterThanOrEqualTo(delay));
  });

  test('an injected failure is thrown by reads and writes, and a failed '
      'write records nothing', () async {
    final failure = StateError('injected');
    final fails = throwsA(
      isA<DataFailure>().having((error) => error.cause, 'cause', same(failure)),
    );
    final container = containerOn(
      DataSource.fixtures,
      overrides: [
        fixtureControlsProvider.overrideWithValue(
          FixtureControls(failure: failure),
        ),
      ],
    );
    await expectLater(
      container.read(catalogRepositoryProvider).titles(),
      fails,
    );
    await expectLater(
      container
          .read(sessionsRepositoryProvider)
          .confirmNumbers(
            roomId: Fx.lesCorbeaux,
            titleId: Fx.haikyu,
            episodes: {6},
            attendeeIds: {Fx.lina},
            idempotencyKey: 'k',
          ),
      fails,
    );
    expect(container.read(fixtureStoreProvider).sessions, hasLength(1));
  });
}

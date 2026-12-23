import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_controls.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/retry.dart';

import 'support.dart';

const _retried = {FailureKind.offline, FailureKind.timeout, FailureKind.server};

/// `testWidgets` for its simulated clock only: `tester.pump` moves the time.
void main() {
  late int calls;
  Object? outcome;

  setUp(() {
    calls = 0;
    outcome = null;
  });

  /// Starts an operation and keeps what it ends with in [outcome].
  void start(Future<String> Function() attempt, {required bool idempotent}) {
    withRetry(() {
      calls++;
      return attempt();
    }, idempotent: idempotent).then<void>(
      (value) => outcome = value,
      onError: (Object error) => outcome = error,
    );
  }

  Matcher failsAs(FailureKind kind) =>
      isA<DataFailure>().having((failure) => failure.kind, 'kind', kind);

  const ms = Duration(milliseconds: 1);

  for (final kind in FailureKind.values) {
    testWidgets('a write without a key is called once on ${kind.name}', (
      tester,
    ) async {
      start(() async => throw DataFailure(kind), idempotent: false);
      await tester.pump(operationBudget);
      expect(calls, 1);
      expect(outcome, failsAs(kind));
    });

    final expected = _retried.contains(kind) ? 3 : 1;
    testWidgets('a read is called $expected time(s) on ${kind.name}', (
      tester,
    ) async {
      start(() async => throw DataFailure(kind), idempotent: true);
      await tester.pump();
      expect(calls, 1);
      await tester.pump(const Duration(milliseconds: 499));
      expect(calls, 1);
      await tester.pump(ms);
      expect(calls, expected == 1 ? 1 : 2);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(calls, expected == 1 ? 1 : 2);
      await tester.pump(ms);
      expect(calls, expected);
      expect(outcome, failsAs(kind));
      await tester.pump(operationBudget);
      expect(calls, expected, reason: 'nothing runs after the answer');
    });
  }

  testWidgets('a retry that succeeds gives the answer', (tester) async {
    start(
      () async => calls == 1 ? throw http.ClientException('down') : 'answer',
      idempotent: true,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(outcome, 'answer');
    expect(calls, 2);
    await tester.pump(operationBudget);
  });

  for (final idempotent in [true, false]) {
    testWidgets('an operation that never answers fails at 8 seconds '
        '(idempotent: $idempotent)', (tester) async {
      start(() => Completer<String>().future, idempotent: idempotent);
      await tester.pump(operationBudget - ms);
      expect(outcome, isNull);
      await tester.pump(ms);
      expect(outcome, failsAs(FailureKind.timeout));
      expect(calls, 1);
    });
  }

  testWidgets('the 8 seconds include the retries, and no attempt starts '
      'after them', (tester) async {
    // Each attempt fails after 3.6 s: the second pause would end at 9.7 s.
    start(
      () => Future.delayed(
        const Duration(milliseconds: 3600),
        () => throw http.ClientException('down'),
      ),
      idempotent: true,
    );
    await tester.pump(const Duration(milliseconds: 3600));
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, 2);
    await tester.pump(const Duration(milliseconds: 3600));
    expect(outcome, isNull);
    await tester.pump(const Duration(milliseconds: 300));
    // The reason already known is more useful than "too long".
    expect(outcome, failsAs(FailureKind.offline));
    await tester.pump(operationBudget);
    expect(calls, 2);
  });

  /// #33: a search the person replaced makes no further call.
  testWidgets('no longer wanted during the pause: one call, and the error '
      'is a DataFailure', (tester) async {
    var wanted = true;
    withRetry(
      () {
        calls++;
        throw const DataFailure(FailureKind.server);
      },
      idempotent: true,
      stillWanted: () => wanted,
    ).then<void>((_) {}, onError: (Object error) => outcome = error);
    await tester.pump();
    expect(calls, 1);
    wanted = false;
    await tester.pump(operationBudget);
    expect(calls, 1);
    expect(outcome, failsAs(FailureKind.server));
  });

  testWidgets('still wanted: the same attempts as without the check', (
    tester,
  ) async {
    withRetry(
      () {
        calls++;
        throw const DataFailure(FailureKind.server);
      },
      idempotent: true,
      stillWanted: () => true,
    ).then<void>((_) {}, onError: (Object error) => outcome = error);
    await tester.pump(operationBudget);
    expect(calls, 3);
    expect(outcome, failsAs(FailureKind.server));
  });

  testWidgets('worked example: a transport error through a fixture '
      'repository reaches the caller typed, after the retries', (tester) async {
    final container = containerOn(
      DataSource.fixtures,
      overrides: [
        fixtureControlsProvider.overrideWithValue(
          FixtureControls(failure: http.ClientException('down')),
        ),
      ],
    );
    final rooms = container.read(roomsRepositoryProvider);
    start(
      () async => '${(await rooms.rooms(Fx.phil)).length}',
      idempotent: true,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 2));
    expect(outcome, failsAs(FailureKind.offline));
    expect(calls, 3);
    await tester.pump(operationBudget);
  });
}

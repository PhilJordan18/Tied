import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/auth_client.dart';
import 'package:tied/data/fixtures/fixture_auth_client.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/auth/sign_in_flow.dart';
import 'package:tied/session/auth_session_gate.dart';

import '../../data/support.dart';

void main() {
  late FixtureAuthClient client;
  late ProviderContainer container;

  setUp(() {
    client = FixtureAuthClient();
    container = ProviderContainer.test(
      overrides: [authClientProvider.overrideWithValue(client)],
    );
    // Keeps the auto-disposed flow alive for the test.
    container.listen(signInProvider, (_, _) {});
  });

  SignInState state() => container.read(signInProvider);
  SignInNotifier flow() => container.read(signInProvider.notifier);

  test(
    'the code of an address signs in, and the language is passed on',
    () async {
      expect(state().email, isNull);
      await flow().requestCode('  noah@example.com ', languageCode: 'fr');
      expect(state().email, 'noah@example.com');
      expect(state().failure, isNull);
      expect(client.requests, ['noah@example.com']);
      expect(client.lastLanguageCode, 'fr');

      final changes = <String?>[];
      client.memberChanges.listen(changes.add);
      await flow().verify('1234 5678');
      expect(client.currentMemberId, isNotNull);
      expect(changes, [client.currentMemberId]);
      // Busy until the router leaves the page.
      expect(state().busy, isTrue);
      expect(state().failure, isNull);
    },
  );

  for (final address in [
    '',
    'noah',
    'noah@',
    '@example.com',
    'a b@c.d',
    'a@b',
  ]) {
    test('"$address" is refused without asking the server', () async {
      await flow().requestCode(address, languageCode: 'en');
      expect(state().failure, AuthFailureKind.invalidEmail);
      expect(state().email, isNull);
      expect(client.requests, isEmpty);
    });
  }

  for (final kind in [
    AuthFailureKind.noAccess,
    AuthFailureKind.tooManyRequests,
    AuthFailureKind.unreachable,
    AuthFailureKind.unexpected,
  ]) {
    test('a refused request stays on the address step: ${kind.name}, and is '
        'sent once', () async {
      client.failure = AuthFailure(kind);
      await flow().requestCode('noah@example.com', languageCode: 'en');
      expect(state().failure, kind);
      expect(state().email, isNull);
      expect(state().busy, isFalse);
      expect(client.requests, hasLength(1), reason: 'never retried');
    });

    test(
      'a failed verification stays on the code step: ${kind.name}',
      () async {
        await flow().requestCode('noah@example.com', languageCode: 'en');
        client.failure = AuthFailure(kind);
        await flow().verify(FixtureAuthClient.acceptedCode);
        expect(state().failure, kind);
        expect(state().email, 'noah@example.com');
        expect(state().busy, isFalse);
        expect(client.currentMemberId, isNull);
      },
    );
  }

  test('a wrong code signs nobody in and can be corrected', () async {
    await flow().requestCode('noah@example.com', languageCode: 'en');
    await flow().verify('00000000');
    expect(state().failure, AuthFailureKind.wrongOrExpiredCode);
    expect(client.currentMemberId, isNull);
    await flow().verify(FixtureAuthClient.acceptedCode);
    expect(client.currentMemberId, isNotNull);
  });

  test('an error that is not an AuthFailure is "unexpected"', () async {
    final container = ProviderContainer.test(
      overrides: [authClientProvider.overrideWithValue(_Broken())],
    );
    container.listen(signInProvider, (_, _) {});
    await container
        .read(signInProvider.notifier)
        .requestCode('noah@example.com', languageCode: 'en');
    expect(container.read(signInProvider).failure, AuthFailureKind.unexpected);
  });

  test('what is not 6 to 10 digits is not sent as a code', () async {
    expect(normalizedCode('12345678'), '12345678');
    expect(normalizedCode(' 1234 5678\n'), '12345678');
    expect(normalizedCode('123456'), '123456');
    expect(normalizedCode('1234567890'), '1234567890');
    expect(normalizedCode('12345'), isNull);
    expect(normalizedCode('12345678901'), isNull);
    expect(normalizedCode('1234567a'), isNull);
    expect(normalizedCode(''), isNull);

    await flow().requestCode('noah@example.com', languageCode: 'en');
    await flow().verify('123');
    expect(state().busy, isFalse);
    expect(state().failure, isNull);
  });

  testWidgets('resend is off for the delay, then sends one more code', (
    tester,
  ) async {
    await flow().requestCode('noah@example.com', languageCode: 'en');
    expect(state().resendIn, resendDelay.inSeconds);

    await flow().resend(languageCode: 'en');
    expect(client.requests, hasLength(1), reason: 'too early');

    await tester.pump(const Duration(seconds: 59));
    expect(state().resendIn, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(state().resendIn, 0);
    await tester.pump(const Duration(seconds: 5));
    expect(state().resendIn, 0);

    await flow().resend(languageCode: 'en');
    expect(client.requests, ['noah@example.com', 'noah@example.com']);
    expect(state().resendIn, resendDelay.inSeconds);
    container.dispose();
  });

  testWidgets('a refused resend keeps the code step', (tester) async {
    await flow().requestCode('noah@example.com', languageCode: 'en');
    await tester.pump(resendDelay);
    client.failure = const AuthFailure(AuthFailureKind.tooManyRequests);
    await flow().resend(languageCode: 'en');
    expect(state().email, 'noah@example.com');
    expect(state().failure, AuthFailureKind.tooManyRequests);
    container.dispose();
  });

  test(
    'while a request waits for its answer, a second call sends nothing',
    () async {
      final answer = Completer<void>();
      client.wait = answer.future;
      final first = flow().requestCode('noah@example.com', languageCode: 'en');
      await flow().requestCode('noah@example.com', languageCode: 'en');
      await flow().requestCode('lea@example.com', languageCode: 'en');
      expect(client.requests, ['noah@example.com']);
      answer.complete();
      await first;

      final check = Completer<void>();
      client.wait = check.future;
      final verifying = flow().verify(FixtureAuthClient.acceptedCode);
      await flow().verify(FixtureAuthClient.acceptedCode);
      await flow().resend(languageCode: 'en');
      flow().changeAddress();
      expect(client.verifications, 1);
      expect(client.requests, hasLength(1));
      expect(state().email, 'noah@example.com');
      check.complete();
      await verifying;
      container.dispose();
    },
  );

  testWidgets('"use another address" returns to the first step, but does '
      'not buy a second e-mail to the same address', (tester) async {
    await flow().requestCode('noah@example.com', languageCode: 'en');
    flow().changeAddress();
    expect(state().email, isNull);

    // The same address again, inside the delay: back to the code step with
    // the delay still running, and no new e-mail.
    await tester.pump(const Duration(seconds: 3));
    await flow().requestCode(' noah@example.com ', languageCode: 'en');
    expect(state().email, 'noah@example.com');
    expect(state().resendIn, resendDelay.inSeconds - 3);
    expect(client.requests, ['noah@example.com']);

    // Another address is a first request: it is sent.
    flow().changeAddress();
    await flow().requestCode('lea@example.com', languageCode: 'en');
    expect(client.requests, ['noah@example.com', 'lea@example.com']);

    // Once the delay has passed, the same address may ask again.
    flow().changeAddress();
    await tester.pump(resendDelay);
    await flow().requestCode('lea@example.com', languageCode: 'en');
    expect(client.requests, hasLength(3));
    container.dispose();
  });

  test('sign-out empties the gate and tells the listeners', () async {
    final client = FixtureAuthClient(signedInAs: 'member-a');
    final changes = <String?>[];
    client.memberChanges.listen(changes.add);
    await client.signOut();
    await client.signOut();
    expect(client.currentMemberId, isNull);
    expect(changes, [null]);
  });

  test('the single switch: fixtures give the in-memory client, with the '
      'sample viewer signed in and every address signing in as them', () async {
    final client = containerOn(DataSource.fixtures).read(authClientProvider);
    expect(client, isA<FixtureAuthClient>());
    expect(client.currentMemberId, Fx.phil);
    await client.signOut();
    await client.verifyCode(
      'anyone@example.com',
      FixtureAuthClient.acceptedCode,
    );
    expect(client.currentMemberId, Fx.phil);
  });

  test('the gate follows the client: sign-in, expiry, and no notice for the '
      'same member twice', () async {
    final client = FixtureAuthClient(signedInAs: 'a');
    final gate = AuthSessionGate(client);
    var notices = 0;
    gate.addListener(() => notices++);
    expect(gate.currentMemberId, 'a');

    client.expire();
    await pumpEventQueue();
    expect(gate.currentMemberId, isNull);
    expect(notices, 1);

    await client.verifyCode('b@example.com', FixtureAuthClient.acceptedCode);
    await pumpEventQueue();
    expect(gate.currentMemberId, 'fixture-member:b@example.com');
    expect(notices, 2);

    gate.dispose();
    client.expire();
    await pumpEventQueue();
    expect(notices, 2);
  });

  testWidgets('a sign-in waits for the pause before it is told; the end of a '
      'session never waits, even during it', (tester) async {
    const pause = Duration(milliseconds: 750);
    final client = FixtureAuthClient();
    final gate = AuthSessionGate(client, arrivalPause: () => pause);
    final told = <String?>[];
    gate.addListener(() => told.add(gate.currentMemberId));

    await client.verifyCode('a@example.com', FixtureAuthClient.acceptedCode);
    await tester.pump(pause - const Duration(milliseconds: 1));
    expect(told, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(told, ['fixture-member:a@example.com']);
    client.expire();
    await tester.pump();
    expect(told.last, isNull);

    // Over before the pause is: told and ended, so the page is left.
    told.clear();
    await client.verifyCode('b@example.com', FixtureAuthClient.acceptedCode);
    await tester.pump();
    client.expire();
    await tester.pump();
    expect(told, ['fixture-member:b@example.com', null]);
    await tester.pump(pause);
    expect(told, hasLength(2));

    // Closed during the pause: no timer is left.
    await client.verifyCode('c@example.com', FixtureAuthClient.acceptedCode);
    await tester.pump();
    gate.dispose();
    expect(told, hasLength(2));
  });
}

class _Broken implements AuthClient {
  @override
  String? get currentMemberId => null;

  @override
  Stream<String?> get memberChanges => const Stream.empty();

  @override
  Future<void> requestCode(String email, {required String languageCode}) =>
      throw StateError('boom');

  @override
  Future<void> verifyCode(String email, String code) =>
      throw StateError('boom');

  @override
  Future<void> keepLanguage(String languageCode) => throw StateError('boom');

  @override
  Future<void> signOut() async {}
}

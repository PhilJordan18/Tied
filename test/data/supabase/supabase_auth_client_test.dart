import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/auth_client.dart';
import 'package:tied/data/supabase/supabase_auth_client.dart';

import 'support.dart';

class _Memory extends GotrueAsyncStorage {
  final _items = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => _items[key];
  @override
  Future<void> removeItem({required String key}) async => _items.remove(key);
  @override
  Future<void> setItem({required String key, required String value}) async =>
      _items[key] = value;
}

/// The real SDK client over a made-up server.
SupabaseAuthClient _client(
  FutureOr<http.Response> Function(http.Request) server,
) {
  final auth = GoTrueClient(
    url: '$origin/auth/v1',
    httpClient: MockClient((request) async => server(request)),
    autoRefreshToken: false,
    asyncStorage: _Memory(),
  );
  addTearDown(auth.dispose);
  return SupabaseAuthClient(auth);
}

Future<AuthFailureKind> _kindOf(Future<void> call) async {
  try {
    await call;
  } on AuthFailure catch (failure) {
    return failure.kind;
  }
  fail('no failure');
}

void main() {
  test('asking for a code creates the account if needed, carries the '
      'language, and names no return address', () async {
    late http.Request sent;
    final client = _client((request) {
      sent = request;
      return json(200, {});
    });
    await client.requestCode('noah@example.com', languageCode: 'fr');

    expect(sent.url.path, '/auth/v1/otp');
    expect(sent.url.queryParameters, isNot(contains('redirect_to')));
    final body = jsonDecode(sent.body) as Map<String, dynamic>;
    expect(body['email'], 'noah@example.com');
    expect(body['create_user'], isTrue);
    expect(body['data'], {'language': 'fr'});
    expect(client.currentMemberId, isNull);
  });

  test('a right code signs the member in and says so once', () async {
    late http.Request sent;
    final client = _client((request) {
      sent = request;
      return json(200, sessionJson('member-a'));
    });
    final changes = <String?>[];
    client.memberChanges.listen(changes.add);

    await client.verifyCode('noah@example.com', '12345678');
    await pumpEventQueue();

    expect(sent.url.path, '/auth/v1/verify');
    final body = jsonDecode(sent.body) as Map<String, dynamic>;
    expect(body['type'], 'email');
    expect(body['token'], '12345678');
    expect(client.currentMemberId, 'member-a');
    expect(changes, ['member-a']);
  });

  group('what a refusal means for the person', () {
    final cases =
        <(String, http.Response Function(), bool verifying, AuthFailureKind)>[
          (
            'too many e-mails',
            () => refusal(429, 'over_email_send_rate_limit'),
            false,
            AuthFailureKind.tooManyRequests,
          ),
          (
            'too many requests',
            () => refusal(429, 'over_request_rate_limit'),
            true,
            AuthFailureKind.tooManyRequests,
          ),
          (
            'an address the server refuses',
            () => refusal(400, 'email_address_invalid'),
            false,
            AuthFailureKind.invalidEmail,
          ),
          (
            'a malformed address',
            () => refusal(400, 'validation_failed'),
            false,
            AuthFailureKind.invalidEmail,
          ),
          (
            'a wrong or expired code',
            () => refusal(403, 'otp_expired'),
            true,
            AuthFailureKind.wrongOrExpiredCode,
          ),
          (
            'a blocked account, whatever the code',
            () => refusal(403, 'user_banned'),
            true,
            AuthFailureKind.noAccess,
          ),
          (
            'a server error',
            () => refusal(503, 'unexpected_failure'),
            false,
            AuthFailureKind.unreachable,
          ),
          (
            'a server error while checking',
            () => refusal(500, 'unexpected_failure'),
            true,
            AuthFailureKind.unreachable,
          ),
          (
            'sign-ups closed',
            () => refusal(422, 'signup_disabled'),
            false,
            AuthFailureKind.noAccess,
          ),
          (
            'sign-ups closed, while checking',
            () => refusal(422, 'signup_disabled'),
            true,
            AuthFailureKind.unexpected,
          ),
          (
            'an unknown refusal while checking',
            () => refusal(400, 'something_new'),
            true,
            AuthFailureKind.unexpected,
          ),
        ];
    for (final (name, answer, verifying, kind) in cases) {
      test('$name → ${kind.name}', () async {
        final client = _client((_) => answer());
        final call = verifying
            ? client.verifyCode('noah@example.com', '12345678')
            : client.requestCode('noah@example.com', languageCode: 'en');
        expect(await _kindOf(call), kind);
        expect(client.currentMemberId, isNull);
      });
    }

    test('no network → unreachable', () async {
      final client = _client((_) => throw http.ClientException('offline'));
      expect(
        await _kindOf(client.requestCode('a@example.com', languageCode: 'en')),
        AuthFailureKind.unreachable,
      );
      expect(
        await _kindOf(client.verifyCode('a@example.com', '12345678')),
        AuthFailureKind.unreachable,
      );
    });

    test('an answer without a session → unexpected', () async {
      final client = _client((_) => json(200, {}));
      expect(
        await _kindOf(client.verifyCode('a@example.com', '12345678')),
        AuthFailureKind.unexpected,
      );
    });

    testWidgets('a server that never answers → unreachable after the limit', (
      tester,
    ) async {
      final client = _client((_) => Completer<http.Response>().future);
      AuthFailureKind? kind;
      unawaited(
        _kindOf(client.requestCode('a@example.com', languageCode: 'en'))
            .then((value) => kind = value),
      );
      await tester.pump(
        SupabaseAuthClient.timeout - const Duration(seconds: 1),
      );
      expect(kind, isNull);
      await tester.pump(const Duration(seconds: 1));
      expect(kind, AuthFailureKind.unreachable);
    });

    test('anything else that is thrown is unexpected; a timeout is '
        'unreachable', () {
      expect(
        authFailureKind(StateError('x'), verifying: false),
        AuthFailureKind.unexpected,
      );
      expect(
        authFailureKind(TimeoutException('x'), verifying: true),
        AuthFailureKind.unreachable,
      );
    });
  });

  group('sign-out', () {
    Future<SupabaseAuthClient> signedIn(
      FutureOr<http.Response> Function(http.Request) onLogout,
    ) async {
      final client = _client(
        (request) => request.url.path.endsWith('/logout')
            ? onLogout(request)
            : json(200, sessionJson('member-a')),
      );
      await client.verifyCode('noah@example.com', '12345678');
      expect(client.currentMemberId, 'member-a');
      return client;
    }

    test('ends this device only, and tells the server', () async {
      late http.Request sent;
      final client = await signedIn((request) {
        sent = request;
        return http.Response('', 204);
      });
      final changes = <String?>[];
      client.memberChanges.listen(changes.add);
      await client.signOut();
      await pumpEventQueue();

      expect(sent.url.queryParameters['scope'], 'local');
      expect(client.currentMemberId, isNull);
      // A new listener first hears the current member. The sign-out may be
      // said twice (by the SDK, then by the client); the gate ignores repeats.
      expect(changes.first, 'member-a');
      expect(changes.skip(1), everyElement(isNull));
      expect(changes.length, greaterThan(1));
    });

    for (final (name, answer) in <(String, http.Response Function())>[
      ('offline', () => throw http.ClientException('offline')),
      ('a server error', () => refusal(500, 'unexpected_failure')),
      ('a session the server no longer knows', () => refusal(403, 'bad_jwt')),
    ]) {
      test('signs out on the device even with $name', () async {
        final client = await signedIn((_) => answer());
        await client.signOut();
        expect(client.currentMemberId, isNull);
      });
    }

    testWidgets('never hangs on a server that does not answer', (tester) async {
      late SupabaseAuthClient client;
      await tester.runAsync(() async {
        client = await signedIn((_) => Completer<http.Response>().future);
      });
      var done = false;
      unawaited(client.signOut().then((_) => done = true));
      await tester.pump();
      expect(client.currentMemberId, isNull, reason: 'at once on the device');
      await tester.pump(SupabaseAuthClient.timeout);
      expect(done, isTrue);
    });
  });
}

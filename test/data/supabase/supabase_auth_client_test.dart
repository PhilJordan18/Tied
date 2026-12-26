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

  group('the language kept with the account (#129)', () {
    late List<http.Request> sent;
    late Object? onAccount;

    /// What the server does with an update; it accepts it by default.
    late FutureOr<http.Response> Function(String language) onUpdate;
    late bool refreshRefused;

    http.Response accept(Object? language) {
      onAccount = language;
      return json(
        200,
        sessionJson('member-a', language: language)['user']!
            as Map<String, Object?>,
      );
    }

    setUp(() {
      sent = [];
      onUpdate = accept;
      refreshRefused = false;
    });

    Future<SupabaseAuthClient> signedIn(
      Object? language, {
      Duration expiresIn = const Duration(hours: 1),
    }) async {
      onAccount = language;
      final client = _client((request) async {
        sent.add(request);
        return switch (request.url.path) {
          '/auth/v1/verify' => json(
            200,
            sessionJson('member-a', language: language, expiresIn: expiresIn),
          ),
          '/auth/v1/token' when refreshRefused => refusal(
            400,
            'refresh_token_not_found',
          ),
          '/auth/v1/token' => json(
            200,
            sessionJson('member-a', language: onAccount),
          ),
          '/auth/v1/user' => await onUpdate(
            ((jsonDecode(request.body) as Map)['data'] as Map)['language']
                as String,
          ),
          final path => fail('not expected: $path'),
        };
      });
      await client.verifyCode('noah@example.com', '12345678');
      sent.clear();
      return client;
    }

    List<String> paths() => [
      for (final request in sent) '${request.method} ${request.url.path}',
    ];
    const update = 'PUT /auth/v1/user';
    const refresh = 'POST /auth/v1/token';

    for (final before in ['fr', null, 'de', 42]) {
      test('$before on the account: one request, with the language and '
          'nothing else', () async {
        final client = await signedIn(before);
        await client.keepLanguage('en');
        expect(paths(), [update]);
        expect(jsonDecode(sent.single.body), {
          'data': {'language': 'en'},
        });
        expect(client.currentMemberId, 'member-a');

        await client.keepLanguage('en');
        expect(sent, hasLength(1), reason: 'the account has it now');
      });
    }

    test('the same language: no request', () async {
      final client = await signedIn('en');
      await client.keepLanguage('en');
      expect(sent, isEmpty);
    });

    test('nobody signed in: no request', () async {
      final client = _client((_) => fail('nothing is asked'));
      await client.keepLanguage('en');
    });

    test('an expired session is refreshed first, then one update with the '
        'new token', () async {
      final client = await signedIn(
        'fr',
        expiresIn: const Duration(minutes: -5),
      );
      await client.keepLanguage('en');
      expect(paths(), [refresh, update]);
      final token = sent.last.headers['Authorization']!.split('.')[1];
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(token))),
      ) as Map;
      expect(
        claims['exp'],
        greaterThan(DateTime.now().millisecondsSinceEpoch ~/ 1000),
      );
    });

    test('the refresh brings what another device chose: compared after '
        'it', () async {
      final client = await signedIn(
        'fr',
        expiresIn: const Duration(minutes: -5),
      );
      onAccount = 'en';
      await client.keepLanguage('en');
      expect(paths(), [refresh]);
    });

    test('a refused refresh ends the session and sends no update; after the '
        'next sign-in, one update is sent', () async {
      final client = await signedIn(
        'fr',
        expiresIn: const Duration(minutes: -5),
      );
      refreshRefused = true;
      await client.keepLanguage('en');
      expect(paths(), [refresh]);
      expect(client.currentMemberId, isNull);

      refreshRefused = false;
      await client.verifyCode('noah@example.com', '12345678');
      sent.clear();
      await client.keepLanguage('en');
      expect(paths().where((path) => path == update), hasLength(1));
      expect(onAccount, 'en');
    });

    test('changed twice quickly: one request at a time, and the last choice '
        'stays', () async {
      final client = await signedIn('fr');
      final first = Completer<void>();
      onUpdate = (language) async {
        if (language == 'en') await first.future;
        return accept(language);
      };
      final run = client.keepLanguage('en');
      await pumpEventQueue();
      await client.keepLanguage('fr');
      await pumpEventQueue();
      expect(paths(), [update]);
      first.complete();
      await run;
      expect(paths(), [update, update]);
      expect(onAccount, 'fr');
    });

    for (final (name, answer) in <(String, http.Response Function())>[
      ('offline', () => throw http.ClientException('offline')),
      ('a server error', () => refusal(500, 'unexpected_failure')),
      ('a blocked account', () => refusal(403, 'user_banned')),
    ]) {
      test('$name: nothing is thrown, the person stays signed in, and the '
          'next comparison asks again', () async {
        final client = await signedIn('fr');
        onUpdate = (_) => answer();
        await client.keepLanguage('en');
        expect(paths(), [update]);
        expect(client.currentMemberId, 'member-a');

        // The first update may have reached the server all the same.
        onUpdate = accept;
        await client.keepLanguage('fr');
        expect(paths(), [update, update]);
        expect(onAccount, 'fr');
      });
    }

    testWidgets('a server that does not answer does not block the next '
        'choice', (tester) async {
      late SupabaseAuthClient client;
      await tester.runAsync(() async => client = await signedIn('fr'));
      onUpdate = (_) => Completer<http.Response>().future;
      var done = false;
      unawaited(client.keepLanguage('en').then((_) => done = true));
      await tester.pump(SupabaseAuthClient.timeout);
      await tester.pump();
      expect(done, isTrue);
      onUpdate = accept;
      await client.keepLanguage('en');
      expect(onAccount, 'en');
    });
  });
}

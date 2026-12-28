import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/config/supabase_config.dart';
import 'package:tied/data/supabase/supabase_auth_client.dart';
import 'package:tied/data/supabase/supabase_start.dart';
import 'package:tied/session/auth_session_gate.dart';

import 'fake_secure_store.dart';
import 'support.dart';

const _config = SupabaseConfig(
  url: origin,
  publishableKey: 'sb_publishable_example',
);

/// Starts the real SDK on a made-up server and device storage, and returns
/// the gate the app would have.
Future<AuthSessionGate> _start({
  Map<String, Object?>? stored,
  required FutureOr<http.Response> Function(http.Request) server,
  List<http.Request>? requests,
}) async {
  SharedPreferences.setMockInitialValues({
    if (stored != null) storageKey: jsonEncode(stored),
  });
  _secureStore = FakeSecureStore();
  await startSupabase(
    _config,
    authOptions: _inBrowser
        ? tiedAuthOptions.copyWith(
            localStorage: SharedPreferencesLocalStorage(
              persistSessionKey: storageKey,
            ),
          )
        : tiedAuthOptions,
    httpClient: MockClient((request) async {
      requests?.add(request);
      return server(request);
    }),
  );
  addTearDown(Supabase.instance.dispose);
  final gate = AuthSessionGate(
    SupabaseAuthClient(Supabase.instance.client.auth),
  );
  addTearDown(gate.dispose);
  return gate;
}

/// True: the storage of the SDK, as in a browser. False: the secure store.
bool _inBrowser = false;
late FakeSecureStore _secureStore;

Future<String?> _kept() async =>
    _secureStore.disk[storageKey] ??
    (await SharedPreferences.getInstance()).getString(storageKey);

http.Response _offline(http.Request _) => throw http.ClientException('offline');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the SDK is told never to take a session from an address', () {
    expect(tiedAuthOptions.detectSessionInUri, isFalse);
  });

  for (final inBrowser in [false, true]) {
    group(inBrowser ? 'storage of the SDK:' : 'secure store:', () {
      setUp(() => _inBrowser = inBrowser);
      tearDown(() => _inBrowser = false);
      _deviceTests();
    });
  }

  test('on a phone, a sign-in leaves no token in the preferences', () async {
    await _start(server: (_) => json(200, sessionJson('member-a')));
    final auth = SupabaseAuthClient(Supabase.instance.client.auth);
    await auth.verifyCode('noah@example.com', '12345678');
    await pumpEventQueue();
    expect(_secureStore.disk[storageKey], contains('refresh-member-a'));
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getKeys(), {'$storageKey-mark'});
    expect(
      preferences.getString('$storageKey-mark'),
      isNot(contains('refresh')),
    );
  });

  test('a configuration that is not ready never starts the SDK', () {
    expect(
      startSupabase(const SupabaseConfig(url: '', publishableKey: '')),
      throwsArgumentError,
    );
  });

  // Real time, with short delays: the SDK does not run under the simulated
  // clock of `testWidgets`.
  test('a device that is slow to give the session delays the start by the '
      'limit at most; the session reaches the gate afterwards', () async {
    expect(startLimit, const Duration(seconds: 5));
    final watch = Stopwatch()..start();
    await startSupabase(
      _config,
      limit: const Duration(milliseconds: 50),
      authOptions: tiedAuthOptions.copyWith(
        localStorage: _SlowStorage(jsonEncode(sessionJson('member-a'))),
      ),
      httpClient: MockClient((request) async => _offline(request)),
    );
    expect(watch.elapsed, lessThan(_SlowStorage.delay));
    addTearDown(Supabase.instance.dispose);

    final gate = AuthSessionGate(
      SupabaseAuthClient(Supabase.instance.client.auth),
    );
    addTearDown(gate.dispose);
    expect(gate.currentMemberId, isNull);
    await Future<void>.delayed(_SlowStorage.delay);
    await pumpEventQueue();
    expect(gate.currentMemberId, 'member-a');
  });

  group('links', () {
    final listened = <String>[];
    void probe() {
      listened.clear();
      for (final name in const [
        'com.llfbandit.app_links/messages',
        'com.llfbandit.app_links/events',
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(name), (call) async {
              listened.add('$name ${call.method}');
              return null;
            });
      }
    }

    test('the SDK starts no link listener of its own, so a token in a link '
        'cannot reach it', () async {
      probe();
      final requests = <http.Request>[];
      final gate = await _start(server: _offline, requests: requests);
      await pumpEventQueue();
      expect(listened, isEmpty);
      expect(gate.currentMemberId, isNull);
      expect(requests, isEmpty);
      expect(await _kept(), isNull);
    });

    test(
      'the probe is real: with detection left on, the SDK does listen',
      () async {
        probe();
        SharedPreferences.setMockInitialValues({});
        await Supabase.initialize(
          url: origin,
          publishableKey: _config.publishableKey,
          httpClient: MockClient((request) async => _offline(request)),
          debug: false,
        );
        addTearDown(Supabase.instance.dispose);
        await pumpEventQueue();
        expect(listened, isNotEmpty);
      },
    );
  });
}

void _deviceTests() {
  test('no session on the device: nobody is signed in, and the server is '
      'not asked', () async {
    final requests = <http.Request>[];
    final gate = await _start(server: _offline, requests: requests);
    await pumpEventQueue();
    expect(gate.currentMemberId, isNull);
    expect(requests, isEmpty);
  });

  test('a session on the device, offline: the app opens signed in, without '
      'waiting for the network', () async {
    final gate = await _start(
      stored: sessionJson('member-a'),
      server: (_) => Completer<http.Response>().future,
    );
    expect(gate.currentMemberId, 'member-a', reason: 'known before runApp');
  });

  test('a session to renew and no network is not a sign-out', () async {
    final gate = await _start(
      stored: sessionJson('member-a', expiresIn: const Duration(hours: -1)),
      server: _offline,
    );
    expect(gate.currentMemberId, 'member-a');
    await pumpEventQueue();
    expect(gate.currentMemberId, 'member-a');
    expect(await _kept(), isNotNull, reason: 'kept for the next start');
  });

  test('a session to renew and a server error is not a sign-out', () async {
    final gate = await _start(
      stored: sessionJson('member-a', expiresIn: const Duration(hours: -1)),
      server: (_) => refusal(503, 'unexpected_failure'),
    );
    await pumpEventQueue();
    expect(gate.currentMemberId, 'member-a');
    expect(await _kept(), isNotNull);
  });

  test('a session the server refuses to renew empties the gate and the '
      'device', () async {
    final gate = await _start(
      stored: sessionJson('member-a', expiresIn: const Duration(hours: -1)),
      server: (_) => refusal(400, 'refresh_token_not_found'),
    );
    var notices = 0;
    gate.addListener(() => notices++);
    expect(gate.currentMemberId, 'member-a');
    await pumpEventQueue();
    expect(gate.currentMemberId, isNull);
    expect(notices, 1);
    expect(await _kept(), isNull);
  });

  test('sign-out with no network leaves nothing on the device', () async {
    final gate = await _start(
      stored: sessionJson('member-a'),
      server: _offline,
    );
    // Let the SDK finish re-reading the stored session: a sign-out in that
    // first instant races with it (see Limits in the PR).
    await pumpEventQueue();
    expect(await _kept(), isNotNull);
    await SupabaseAuthClient(Supabase.instance.client.auth).signOut();
    await pumpEventQueue();
    expect(gate.currentMemberId, isNull);
    expect(await _kept(), isNull);
  });

  test('a renewed session keeps the member, with no notice', () async {
    final gate = await _start(
      stored: sessionJson('member-a', expiresIn: const Duration(hours: -1)),
      server: (_) => json(200, sessionJson('member-a')),
    );
    var notices = 0;
    gate.addListener(() => notices++);
    await pumpEventQueue();
    expect(gate.currentMemberId, 'member-a');
    expect(notices, 0, reason: 'A → A keeps every page');
  });
}

class _SlowStorage extends LocalStorage {
  _SlowStorage(this._session);

  static const delay = Duration(milliseconds: 400);
  final String _session;

  @override
  Future<void> initialize() => Future<void>.delayed(delay);
  @override
  Future<String?> accessToken() async => _session;
  @override
  Future<bool> hasAccessToken() async => true;
  @override
  Future<void> persistSession(String persistSessionString) async {}
  @override
  Future<void> removePersistedSession() async {}
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tied/data/supabase/secure_session_storage.dart';

import 'fake_secure_store.dart';
import 'support.dart';

/// A session of [member] after [refreshes] exchanges of its token.
String _session(String member, [int refreshes = 0]) => jsonEncode({
  'access_token': 'access-$member-$refreshes',
  'refresh_token': 'refresh-$member-$refreshes',
  'user': {'id': member},
});

const _oldCopyLife = Duration(milliseconds: 60);

/// A start of the app.
Future<SecureSessionStorage> _start({
  Duration readLimit = const Duration(seconds: 4),
  Duration oldCopyLife = _oldCopyLife,
}) async {
  final storage = SecureSessionStorage(
    storageKey,
    readLimit: readLimit,
    oldCopyLife: oldCopyLife,
  );
  await storage.initialize();
  return storage;
}

Future<SharedPreferences> get _preferences => SharedPreferences.getInstance();
Future<String?> _plain() async => (await _preferences).getString(storageKey);

/// No token, whole or in part, in any value of the preferences.
Future<void> _expectNoTokenInPreferences() async {
  final preferences = await _preferences;
  for (final key in preferences.getKeys()) {
    final value = '${preferences.get(key)}';
    expect(value, isNot(contains('refresh-')), reason: key);
    expect(value, isNot(contains('access_token')), reason: key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeSecureStore store;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = FakeSecureStore();
  });

  void oldCopy(String session) =>
      SharedPreferences.setMockInitialValues({storageKey: session});

  test('a new sign-in survives a restart, with no token in the '
      'preferences', () async {
    final first = await _start();
    expect(await first.hasAccessToken(), isFalse);
    await first.persistSession(_session('a'));
    await _expectNoTokenInPreferences();
    store.kill();
    final next = await _start();
    expect(await next.hasAccessToken(), isTrue);
    expect(await next.accessToken(), _session('a'));
  });

  test('a refreshed session is the one found at the next start', () async {
    final first = await _start();
    await first.persistSession(_session('a'));
    await first.persistSession(_session('a', 1));
    store.kill();
    expect(await (await _start()).accessToken(), _session('a', 1));
  });

  test('a refresh the disk did not get leaves the person signed in', () async {
    final first = await _start();
    await first.persistSession(_session('a'));
    store.flushes = false;
    await first.persistSession(_session('a', 1));
    store.kill();
    expect(await (await _start()).accessToken(), _session('a'));
  });

  test('the store may erase itself only when a write failed', () async {
    final first = await _start();
    await first.persistSession(_session('a'));
    store.damaged = true;
    final next = await _start();
    expect(await next.accessToken(), isNull);
    await pumpEventQueue();
    expect(store.disk, isNotEmpty, reason: 'nothing erased by a read');
    await next.persistSession(_session('b'));
    store.kill();
    expect(await (await _start()).accessToken(), _session('b'));
  });

  test('the app is killed before the store has erased: signed out, and '
      'neither a refused read nor a sign-in brings anything back', () async {
    final first = await _start();
    await first.persistSession(_session('a'));
    store.late = Completer();
    unawaited(first.removePersistedSession());
    await pumpEventQueue();
    // The app is killed here.
    store
      ..late = null
      ..refuses = {'read', 'write'};
    final refused = await _start();
    expect(await refused.hasAccessToken(), isFalse);
    await refused.persistSession(_session('b'));
    expect(store.disk.values.single, contains('refresh-a'));
    store.refuses = {};
    expect(await (await _start()).hasAccessToken(), isFalse);
    await pumpEventQueue();
    expect(store.disk, isEmpty);
  });

  group('a session from before the update', () {
    test('is used at once and moved; the old copy goes at the next '
        'start', () async {
      oldCopy(_session('a'));
      final first = await _start();
      expect(await first.accessToken(), _session('a'));
      await pumpEventQueue();
      expect(store.disk, isNotEmpty);
      expect(await _plain(), _session('a'), reason: 'not proved on disk yet');
      store.kill();
      final next = await _start();
      expect(await next.accessToken(), _session('a'));
      await pumpEventQueue();
      await _expectNoTokenInPreferences();
    });

    test('is not lost when the app is killed before the disk is '
        'written', () async {
      oldCopy(_session('a'));
      store.flushes = false;
      await _start();
      await pumpEventQueue();
      store
        ..kill()
        ..flushes = true;
      expect(await (await _start()).accessToken(), _session('a'));
      await pumpEventQueue();
      store.kill();
      expect(await (await _start()).accessToken(), _session('a'));
    });

    test('its old copy goes without a restart', () async {
      oldCopy(_session('a'));
      await _start();
      await Future<void>.delayed(_oldCopyLife * 3);
      await _expectNoTokenInPreferences();
      store.kill();
      expect(await (await _start()).accessToken(), _session('a'));
    });

    test('its old copy follows a refresh: a token already exchanged is never '
        'used, even killed before the disk is written', () async {
      oldCopy(_session('a'));
      store.flushes = false;
      final first = await _start();
      await first.persistSession(_session('a', 1));
      expect(await _plain(), _session('a', 1));
      store
        ..kill()
        ..flushes = true;
      final next = await _start();
      expect(await next.accessToken(), _session('a', 1));
      await Future<void>.delayed(_oldCopyLife * 3);
      await _expectNoTokenInPreferences();
      store.kill();
      expect(await (await _start()).accessToken(), _session('a', 1));
    });

    test('the same when the store has the older one, refuses, or is '
        'silent', () async {
      for (final trouble in ['refuses', 'silent']) {
        oldCopy(_session('a'));
        final first = await _start();
        await pumpEventQueue();
        expect(store.disk.values.single, contains('refresh-a-0'));
        if (trouble == 'silent') store.late = Completer();
        if (trouble == 'refuses') store.refuses = {'write'};
        final write = first.persistSession(_session('a', 1));
        await pumpEventQueue();
        final next = await _start();
        expect(await next.accessToken(), _session('a', 1), reason: trouble);
        store.refuses = {};
        store.late?.complete();
        store.late = null;
        await write;
        await next.removePersistedSession();
      }
    });

    test('a refresh just before its old copy goes gives it a whole new '
        'delay', () async {
      oldCopy(_session('a'));
      const life = Duration(milliseconds: 300);
      final first = await _start(oldCopyLife: life);
      await Future<void>.delayed(life * (2 / 3));
      store.flushes = false;
      await first.persistSession(_session('a', 1));
      await Future<void>.delayed(life * (2 / 3));
      store.kill();
      expect(await (await _start()).accessToken(), _session('a', 1));
    });

    test('its old copy stays while the store has an older session', () async {
      oldCopy(_session('a'));
      final first = await _start();
      await pumpEventQueue();
      store.refuses = {'write'};
      await first.persistSession(_session('a', 1));
      await Future<void>.delayed(_oldCopyLife * 3);
      expect(await _plain(), _session('a', 1));
    });

    test('is given up when someone else signs in', () async {
      oldCopy(_session('a'));
      final first = await _start();
      await first.persistSession(_session('b'));
      await _expectNoTokenInPreferences();
      expect(await (await _start()).accessToken(), _session('b'));
    });

    test('is given up when it cannot be read and someone signs in: no new '
        'token in plain text', () async {
      oldCopy('not a session');
      final first = await _start();
      await pumpEventQueue();
      store.refuses = {'write'};
      await first.persistSession(_session('b'));
      await _expectNoTokenInPreferences();
    });

    test('a store that refuses: still signed in, and moved later', () async {
      oldCopy(_session('a'));
      store.refuses = {'read', 'write', 'delete'};
      expect(await (await _start()).accessToken(), _session('a'));
      await Future<void>.delayed(_oldCopyLife * 3);
      expect(await _plain(), _session('a'));
      store.refuses = {};
      expect(await (await _start()).accessToken(), _session('a'));
      await pumpEventQueue();
      store.kill();
      await _start();
      await pumpEventQueue();
      await _expectNoTokenInPreferences();
    });
  });

  test('the Keychain outlives the app: a new installation does not take its '
      'session, and erases it', () async {
    await (await _start()).persistSession(_session('a'));
    SharedPreferences.setMockInitialValues({});
    final reinstalled = await _start();
    expect(await reinstalled.hasAccessToken(), isFalse);
    await pumpEventQueue();
    expect(store.disk, isEmpty);
  });

  test('a phone not unlocked yet hides the preferences and refuses to read: '
      'nothing is erased', () async {
    await (await _start()).persistSession(_session('a'));
    SharedPreferences.setMockInitialValues({});
    store.refuses = {'read'};
    await _start();
    await pumpEventQueue();
    expect(store.disk, isNotEmpty);
  });

  test('a store that refuses to read: signed out for this start, nothing '
      'erased, signed in at the next', () async {
    await (await _start()).persistSession(_session('a'));
    store
      ..refuses = {'read'}
      ..calls.clear();
    final refused = await _start();
    expect(await refused.accessToken(), isNull);
    await pumpEventQueue();
    expect(store.calls, ['read'], reason: 'no loop');
    store.refuses = {};
    expect(await (await _start()).accessToken(), _session('a'));
  });

  test('a store that never answers holds the start for the limit at most, and '
      'its late answer changes nothing', () async {
    await (await _start()).persistSession(_session('a'));
    store.late = Completer();
    final slow = await _start(readLimit: const Duration(milliseconds: 20));
    expect(await slow.accessToken(), isNull);
    store.late!.complete();
    await pumpEventQueue();
    expect(await slow.accessToken(), isNull);
    expect(await (await _start()).accessToken(), _session('a'));
  });

  test('a new sign-in the store refuses is kept in memory only, after two '
      'tries', () async {
    final first = await _start();
    await pumpEventQueue();
    store
      ..refuses = {'write'}
      ..calls.clear();
    await first.persistSession(_session('a'));
    expect(store.calls, ['write', 'write']);
    expect(await first.accessToken(), _session('a'));
    expect((await _preferences).getKeys(), isEmpty);
    expect(await (await _start()).hasAccessToken(), isFalse);
  });

  group('sign-out', () {
    test('empties both places', () async {
      oldCopy(_session('a'));
      final first = await _start();
      await first.removePersistedSession();
      expect(await first.hasAccessToken(), isFalse);
      expect((await _preferences).getKeys(), isEmpty);
      expect(store.disk, isEmpty);
    });

    test('holds when the store refuses to erase', () async {
      final first = await _start();
      await first.persistSession(_session('a'));
      store.refuses = {'delete'};
      await first.removePersistedSession();
      store
        ..kill()
        ..refuses = {};
      expect(await (await _start()).hasAccessToken(), isFalse);
      await pumpEventQueue();
      expect(store.disk, isEmpty);
    });

    test('the store refuses or is silent, B signs in over A and is not '
        'written: B never opens the account of A', () async {
      for (final trouble in ['refuses', 'silent']) {
        await (await _start()).persistSession(_session('a'));
        if (trouble == 'silent') store.late = Completer();
        if (trouble == 'refuses') store.refuses = {'read', 'write'};
        final second = await _start(
          readLimit: const Duration(milliseconds: 20),
        );
        expect(await second.hasAccessToken(), isFalse);
        final write = second.persistSession(_session('b'));
        await pumpEventQueue();
        // The app is killed here.
        final late = store.late;
        store
          ..late = null
          ..refuses = {};
        expect(await (await _start()).hasAccessToken(), isFalse);
        late?.complete();
        await write;
      }
    });

    test('one the SDK did not announce: B does not take the place of '
        'A', () async {
      final first = await _start();
      await first.persistSession(_session('a'));
      store.refuses = {'write'};
      await first.persistSession(_session('b'));
      store.refuses = {};
      expect(await (await _start()).hasAccessToken(), isFalse);
    });

    test('A signs out and the erase is refused, B signs in and the app is '
        'killed before the disk is written: B never opens the account of '
        'A', () async {
      final first = await _start();
      await first.persistSession(_session('a'));
      store.refuses = {'delete'};
      await first.removePersistedSession();
      store.flushes = false;
      await first.persistSession(_session('b'));
      store
        ..kill()
        ..flushes = true
        ..refuses = {};
      expect(store.disk.values.single, contains('refresh-a'));
      final next = await _start();
      expect(await next.hasAccessToken(), isFalse);
      await pumpEventQueue();
      expect(store.disk, isEmpty);
    });

    test('does not wait for a store that is silent', () async {
      final first = await _start();
      await first.persistSession(_session('a'));
      store.late = Completer();
      final write = first.persistSession(_session('a', 1));
      await pumpEventQueue();
      final out = first.removePersistedSession();
      await pumpEventQueue();
      expect((await _preferences).getKeys(), isEmpty);
      store.late!.complete();
      await Future.wait([write, out]);
    });

    test('a write that finishes after it brings nothing back', () async {
      final first = await _start();
      await pumpEventQueue();
      store.late = Completer();
      final write = first.persistSession(_session('a'));
      await pumpEventQueue();
      expect(store.calls.last, 'write', reason: 'under way');
      final out = first.removePersistedSession();
      store.late!.complete();
      await Future.wait([write, out]);
      expect((await _preferences).getKeys(), isEmpty);
      expect(store.disk, isEmpty);
    });

    test('a refused write that finishes after it puts no old copy '
        'back', () async {
      oldCopy(_session('a'));
      final first = await _start();
      await pumpEventQueue();
      store
        ..refuses = {'write'}
        ..late = Completer();
      final write = first.persistSession(_session('a', 1));
      await pumpEventQueue();
      final out = first.removePersistedSession();
      store.late!.complete();
      await Future.wait([write, out]);
      expect((await _preferences).getKeys(), isEmpty);
    });

    test('a late write of A does not replace the session of B', () async {
      final first = await _start();
      await pumpEventQueue();
      store.late = Completer();
      final all = [
        first.persistSession(_session('a')),
        first.removePersistedSession(),
        first.persistSession(_session('b')),
        first.persistSession(_session('b', 1)),
      ];
      await pumpEventQueue();
      store.late!.complete();
      await Future.wait(all);
      store.kill();
      expect(await (await _start()).accessToken(), _session('b', 1));
    });
  });
}

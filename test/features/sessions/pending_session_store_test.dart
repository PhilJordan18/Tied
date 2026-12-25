import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tied/features/sessions/pending_session_store.dart';

PendingSession _evening({
  String room = 'r1',
  String key = 'k1',
  Set<String> episodes = const {'e6', 'e7'},
}) => PendingSession(
  roomId: room,
  roomName: 'Les Corbeaux',
  workId: 'w1',
  cycleId: null,
  resumeOrdinal: 6,
  episodeIds: episodes,
  episodeNumbers: const [6, 7],
  film: false,
  attendeeMembershipIds: const {'m1', 'm2'},
  key: key,
  createdAt: DateTime.utc(2026, 12, 25, 21),
);

void main() {
  Future<DevicePendingSessionStore> device([
    Map<String, Object> values = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(values);
    return DevicePendingSessionStore(await SharedPreferences.getInstance());
  }

  test('kept across a restart, with its key and content', () async {
    await (await device()).write('me', _evening());
    // A new store over the same device storage: the app opened again.
    final again = DevicePendingSessionStore(
      await SharedPreferences.getInstance(),
    );
    final read = again.read('me')['r1']!;
    expect(read.key, 'k1');
    expect(read.roomName, 'Les Corbeaux');
    expect(read.sameContent(_evening()), isTrue);
    expect(read.createdAt, DateTime.utc(2026, 12, 25, 21));
    expect(read.episodeNumbers, [6, 7]);
    expect(read.film, isFalse);
  });

  test('one per room: a second evening replaces the first', () async {
    final store = await device();
    await store.write('me', _evening());
    await store.write('me', _evening(key: 'k2'));
    await store.write('me', _evening(room: 'r2'));
    expect(store.read('me').keys, unorderedEquals(['r1', 'r2']));
    expect(store.read('me')['r1']!.key, 'k2');
  });

  test(
    'another account on the device sees nothing; clear is per member',
    () async {
      final store = await device();
      await store.write('me', _evening());
      expect(store.read('other'), isEmpty);
      await store.write('other', _evening(key: 'k9'));
      await store.clear('other');
      expect(store.read('me')['r1']!.key, 'k1');
      expect(store.read('other'), isEmpty);
    },
  );

  test('removed once answered; the last one leaves no key behind', () async {
    final store = await device();
    await store.write('me', _evening());
    await store.remove('me', 'r1');
    expect(store.read('me'), isEmpty);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getKeys(), isEmpty);
  });

  test('a damaged entry is dropped, never sent half', () async {
    final store = await device({
      DevicePendingSessionStore.keyOf('me'):
          '{"r1":{"room_id":"r1","key":""},"r2":"x"}',
    });
    expect(store.read('me'), isEmpty);
    final garbage = await device({DevicePendingSessionStore.keyOf('me'): '['});
    expect(garbage.read('me'), isEmpty);
  });

  test('same content means same room, work, cycle, episodes and people', () {
    expect(_evening().sameContent(_evening(key: 'other')), isTrue);
    expect(_evening().sameContent(_evening(episodes: {'e6'})), isFalse);
    expect(_evening().sameContent(_evening(room: 'r2')), isFalse);
  });

  test('the memory store behaves the same', () async {
    final store = MemoryPendingSessionStore();
    await store.write('me', _evening());
    final read = store.read('me')..clear();
    expect(read, isEmpty);
    expect(store.read('me'), hasLength(1), reason: 'a copy is returned');
    await store.remove('me', 'r1');
    expect(store.read('me'), isEmpty);
  });
}

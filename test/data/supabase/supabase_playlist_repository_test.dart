import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/supabase/supabase_playlist_repository.dart';

import 'support.dart';

const _room = '3f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
const _work = '7a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const _entry = '11111111-2222-4333-8444-555555555555';

(SupabasePlaylistRepository, List<http.Request>) _on(
  http.Response Function() answer,
) {
  final sent = <http.Request>[];
  final client = SupabaseClient(
    origin,
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      sent.add(request);
      final response = answer();
      return http.Response.bytes(
        response.bodyBytes,
        response.statusCode,
        headers: response.headers,
        request: request,
      );
    }),
  );
  addTearDown(client.dispose);
  return (SupabasePlaylistRepository(client), sent);
}

http.Response _ok(Object? body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response _refusal(String code, String message) =>
    json(code == '42501' ? 403 : 400, {'code': code, 'message': message});

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((failure) => failure.kind, 'kind', kind));

Matcher _refused(PlaylistRefusal refusal) => throwsA(
  isA<PlaylistRefused>().having((error) => error.refusal, 'refusal', refusal),
);

const _proposed = {
  'entry_id': _entry,
  'position': 3,
  'created_at': '2026-12-24T20:00:00Z',
  'already_proposed': false,
};

void main() {
  test('reads the list in the order of the server', () async {
    Map<String, Object?> row(String id, String name, {required bool mine}) => {
      'entry_id': id,
      'work_id': _work,
      'proposer_display_name': name,
      'created_at': '2026-12-24T20:00:00Z',
      'proposed_by_me': mine,
      'can_withdraw': mine,
      'can_stop': false,
      'state': 'ready',
    };
    final (playlists, sent) = _on(
      () => _ok([
        row('b', 'Lina', mine: false),
        {...row('a', 'Zoé', mine: true), 'can_stop': true, 'state': 'finished'},
      ]),
    );
    final list = await playlists.playlist(_room);
    expect(
      [
        for (final e in list)
          (e.id, e.workId, e.proposerName, e.mine, e.canWithdraw),
      ],
      [('b', _work, 'Lina', false, false), ('a', _work, 'Zoé', true, true)],
    );
    expect(
      [for (final e in list) (e.canStop, e.state)],
      [(false, TitleState.toWatch), (true, TitleState.finished)],
    );
    expect(sent.single.url.path, '/rest/v1/rpc/list_playlist');
    expect(jsonDecode(sent.single.body), {'p_room_id': _room});
  });

  for (final (state, read) in [
    ('watching', TitleState.toWatch),
    ('up_to_date', TitleState.upToDate),
    ('finished', TitleState.finished),
    ('paused', TitleState.unknown),
  ]) {
    test('reads the title in progress: $state', () async {
      final (playlists, sent) = _on(
        () => _ok([
          {
            'entry_id': _entry,
            'work_id': _work,
            'proposer_display_name': 'Lina',
            'started_at': '2026-12-24T20:00:00Z',
            'cycle_id': state == 'watching' ? null : _work,
            'resume_ordinal': state == 'watching' ? 10 : null,
            'state': state,
          },
        ]),
      );
      final current = (await playlists.current(_room))!;
      expect(
        (current.id, current.workId, current.state, current.resume),
        (_entry, _work, read, state == 'watching' ? 10 : null),
      );
      expect(current.cycleId, state == 'watching' ? null : _work);
      expect(sent.single.url.path, '/rest/v1/rpc/get_current_title');
      expect(jsonDecode(sent.single.body), {'p_room_id': _room});
    });
  }

  test('no title in progress', () async {
    final (playlists, _) = _on(() => _ok(const []));
    expect(await playlists.current(_room), isNull);
  });

  test('a title in progress that is not the agreed one is a failure', () async {
    final (playlists, _) = _on(
      () => _ok([
        {'entry_id': _entry, 'state': 'watching'},
      ]),
    );
    await expectLater(playlists.current(_room), _fails(FailureKind.unexpected));
  });

  test('starting is tried again: it was already started', () async {
    var calls = 0;
    final (playlists, sent) = _on(
      () => ++calls == 1
          ? json(503, {'message': 'down'})
          : _ok([
              {
                'entry_id': _entry,
                'started_at': '2026-12-24T20:00:00Z',
                'already_started': true,
              },
            ]),
    );
    await playlists.start(_room, _entry);
    expect(sent, hasLength(2));
    expect(sent.last.url.path, '/rest/v1/rpc/start_title');
    expect(jsonDecode(sent.last.body), {
      'p_room_id': _room,
      'p_entry_id': _entry,
    });
  });

  for (final after in [_work, null]) {
    test('moving always says after which title ($after)', () async {
      final (playlists, sent) = _on(() => http.Response('', 204));
      await playlists.move(_room, _entry, afterId: after);
      expect(sent.single.url.path, '/rest/v1/rpc/move_title');
      expect(jsonDecode(sent.single.body), {
        'p_room_id': _room,
        'p_entry_id': _entry,
        'p_after_entry_id': after,
      });
    });
  }

  for (final (code, message, refusal) in [
    ('23514', 'playlist_changed', PlaylistRefusal.changed),
    ('22023', 'proposal_unavailable', PlaylistRefusal.unavailable),
    ('23514', 'room_archived', PlaylistRefusal.unavailable),
  ]) {
    test('move: $message is said once', () async {
      final (playlists, sent) = _on(() => _refusal(code, message));
      await expectLater(
        playlists.move(_room, _entry, afterId: null),
        _refused(refusal),
      );
      expect(sent, hasLength(1));
    });
  }

  for (final (inProgress, stopped) in [(true, true), (false, false)]) {
    test('stopping sends what the page showed ($inProgress)', () async {
      final (playlists, sent) = _on(() => _ok(stopped));
      expect(
        await playlists.stop(_room, _entry, inProgress: inProgress),
        stopped,
      );
      expect(sent.single.url.path, '/rest/v1/rpc/stop_title');
      expect(jsonDecode(sent.single.body), {
        'p_room_id': _room,
        'p_entry_id': _entry,
        'p_in_progress': inProgress,
      });
    });
  }

  for (final (code, message) in [
    ('22023', 'proposal_unavailable'),
    ('23514', 'title_in_progress'),
    ('23514', 'title_already_finished'),
    ('23514', 'title_not_started'),
    ('23514', 'room_archived'),
  ]) {
    test('start or stop: $message is said once', () async {
      final (playlists, sent) = _on(() => _refusal(code, message));
      final refused = _refused(PlaylistRefusal.unavailable);
      await expectLater(playlists.start(_room, _entry), refused);
      await expectLater(
        playlists.stop(_room, _entry, inProgress: true),
        refused,
      );
      expect(sent, hasLength(2));
    });
  }

  test('a row that is not the agreed one is a failure', () async {
    final (playlists, _) = _on(
      () => _ok([
        {'entry_id': _entry, 'work_id': _work},
      ]),
    );
    await expectLater(
      playlists.playlist(_room),
      _fails(FailureKind.unexpected),
    );
  });

  test('proposing is tried again: it finds its own entry', () async {
    var calls = 0;
    final (playlists, sent) = _on(
      () => ++calls == 1
          ? json(503, {'message': 'down'})
          : _ok([
              {..._proposed, 'position': null, 'already_proposed': true},
            ]),
    );
    await playlists.propose(_room, _work);
    expect(sent, hasLength(2));
    for (final request in sent) {
      expect(request.url.path, '/rest/v1/rpc/propose_title');
      expect(jsonDecode(request.body), {
        'p_room_id': _room,
        'p_work_id': _work,
      });
    }
  });

  for (final left in [true, false]) {
    test('withdrawing is done, also when it had left ($left)', () async {
      final (playlists, sent) = _on(() => _ok(left));
      await playlists.withdraw(_room, _entry);
      expect(sent.single.url.path, '/rest/v1/rpc/withdraw_title');
      expect(jsonDecode(sent.single.body), {
        'p_room_id': _room,
        'p_entry_id': _entry,
      });
    });
  }

  for (final (code, message, refusal) in [
    ('23505', 'title_already_proposed', PlaylistRefusal.alreadyProposed),
    ('22023', 'display_name_required', PlaylistRefusal.displayNameRequired),
    ('23514', 'room_archived', PlaylistRefusal.unavailable),
    ('22023', 'work_unavailable', PlaylistRefusal.unavailable),
  ]) {
    test('propose: $message is said once', () async {
      final (playlists, sent) = _on(() => _refusal(code, message));
      await expectLater(playlists.propose(_room, _work), _refused(refusal));
      expect(sent, hasLength(1));
    });
  }

  for (final (code, message, refusal) in [
    ('42501', 'proposal_not_yours', PlaylistRefusal.notWithdrawable),
    ('23514', 'title_already_started', PlaylistRefusal.notWithdrawable),
    ('23514', 'room_archived', PlaylistRefusal.unavailable),
  ]) {
    test('withdraw: $message is said once', () async {
      final (playlists, sent) = _on(() => _refusal(code, message));
      await expectLater(playlists.withdraw(_room, _entry), _refused(refusal));
      expect(sent, hasLength(1));
    });
  }

  group('freeze (#44)', () {
    const freeze = '99999999-8888-4777-8666-555555555555';
    const other = '22222222-3333-4444-8555-666666666666';

    test('hidden until the server part is there', () {
      final (playlists, _) = _on(() => _ok(null));
      expect(playlists.canFreeze, isFalse);
    });

    test('a sequence in force: its entries, who and when', () async {
      final (playlists, sent) = _on(
        () => _ok([
          {
            'freeze_id': freeze,
            'frozen_entry_ids': [_entry, other],
            'frozen_by_name': 'Phil',
            'frozen_at': '2027-01-01T20:00:00Z',
            'unfrozen_by_name': null,
            'unfrozen_at': null,
          },
        ]),
      );
      final state = await playlists.freezeState(_room);
      expect(state.frozen!.id, freeze);
      expect(state.frozen!.entries, [_entry, other]);
      expect(state.frozen!.byName, 'Phil');
      expect(state.frozen!.at, DateTime.utc(2027, 1, 1, 20));
      expect(state.unfrozen, isNull);
      expect(sent.single.url.path, '/rest/v1/rpc/get_playlist_freeze');
      expect(jsonDecode(sent.single.body), {'p_room_id': _room});
    });

    test('ended by someone: who unfroze, and no sequence', () async {
      final (playlists, _) = _on(
        () => _ok([
          {
            'freeze_id': freeze,
            'frozen_entry_ids': <String>[],
            'frozen_by_name': 'Phil',
            'frozen_at': '2027-01-01T20:00:00Z',
            'unfrozen_by_name': 'Lina',
            'unfrozen_at': '2027-01-02T20:00:00Z',
          },
        ]),
      );
      final state = await playlists.freezeState(_room);
      expect(state.frozen, isNull);
      expect(state.unfrozen, (
        byName: 'Lina',
        at: DateTime.utc(2027, 1, 2, 20),
      ));
    });

    test('no row: never frozen, or ended by itself', () async {
      final (playlists, _) = _on(() => _ok([]));
      final state = await playlists.freezeState(_room);
      expect(state.frozen, isNull);
      expect(state.unfrozen, isNull);
    });

    test(
      'freeze sends what the page showed; unfreeze names the freeze',
      () async {
        final (playlists, sent) = _on(() => _ok(true));
        await playlists.freeze(_room, base: [_entry, other]);
        await playlists.unfreeze(_room, freeze);
        expect(
          [for (final one in sent) one.url.path],
          ['/rest/v1/rpc/freeze_playlist', '/rest/v1/rpc/unfreeze_playlist'],
        );
        expect(jsonDecode(sent.first.body), {
          'p_room_id': _room,
          'p_base': [_entry, other],
        });
        expect(jsonDecode(sent.last.body), {
          'p_room_id': _room,
          'p_freeze_id': freeze,
        });
      },
    );

    for (final (code, message, refusal) in [
      ('23514', 'playlist_changed', PlaylistRefusal.changed),
      ('23514', 'playlist_frozen', PlaylistRefusal.changed),
      ('22023', 'invalid_playlist_order', PlaylistRefusal.unavailable),
      ('23514', 'room_archived', PlaylistRefusal.unavailable),
    ]) {
      test('freeze: $message is said once', () async {
        final (playlists, sent) = _on(() => _refusal(code, message));
        await expectLater(
          playlists.freeze(_room, base: [_entry]),
          _refused(refusal),
        );
        expect(sent, hasLength(1));
      });
    }

    test('unfreeze: a newer freeze is playlist_changed', () async {
      final (playlists, _) = _on(() => _refusal('23514', 'playlist_changed'));
      await expectLater(
        playlists.unfreeze(_room, freeze),
        _refused(PlaylistRefusal.changed),
      );
    });

    test('stopping a frozen title that is not yours', () async {
      final (playlists, _) = _on(() => _refusal('42501', 'proposal_not_yours'));
      await expectLater(
        playlists.stop(_room, _entry, inProgress: false),
        _refused(PlaylistRefusal.notWithdrawable),
      );
    });
  });

  test('reorders where the server can', () {
    final (playlists, _) = _on(() => _ok(null));
    expect(playlists.canReorder, isTrue);
  });

  test('groups: one read, the entry and its number only', () async {
    const other = '22222222-3333-4444-8555-666666666666';
    final (playlists, sent) = _on(
      () => _ok([
        {'entry_id': _entry, 'group_number': 1},
        {'entry_id': other, 'group_number': 2},
      ]),
    );
    expect(await playlists.groups(_room), {_entry: 1, other: 2});
    expect(sent.single.url.path, '/rest/v1/rpc/list_playlist_groups');
    expect(jsonDecode(sent.single.body), {'p_room_id': _room});
  });

  test('reorder sends the order it started from and the new one', () async {
    const other = '22222222-3333-4444-8555-666666666666';
    final (playlists, sent) = _on(() => http.Response('', 204));
    await playlists.reorder(
      _room,
      base: [_entry, other],
      order: [other, _entry],
    );
    expect(sent.single.url.path, '/rest/v1/rpc/reorder_playlist');
    expect(jsonDecode(sent.single.body), {
      'p_room_id': _room,
      'p_base': [_entry, other],
      'p_order': [other, _entry],
    });
  });

  for (final (code, message, refusal) in [
    ('23514', 'playlist_changed', PlaylistRefusal.changed),
    ('22023', 'invalid_playlist_order', PlaylistRefusal.unavailable),
    ('23514', 'room_archived', PlaylistRefusal.unavailable),
  ]) {
    test('reorder: $message is said once', () async {
      final (playlists, sent) = _on(() => _refusal(code, message));
      await expectLater(
        playlists.reorder(_room, base: [_entry], order: [_entry]),
        _refused(refusal),
      );
      expect(sent, hasLength(1));
    });
  }

  test('a room that is closed to the person is not found', () async {
    final (playlists, _) = _on(() => _refusal('42501', 'room_unavailable'));
    await expectLater(playlists.playlist(_room), _fails(FailureKind.notFound));
    await expectLater(
      playlists.propose(_room, _work),
      _fails(FailureKind.notFound),
    );
  });

  test('where a work is proposed: one read, granted columns only', () async {
    final (playlists, sent) = _on(
      () => _ok([
        {'room_id': _room, 'proposer_display_name_snapshot': 'Lina'},
      ]),
    );
    expect(await playlists.proposedIn(_work), {_room: 'Lina'});
    expect(sent.single.url.path, '/rest/v1/playlist_entries');
    expect(sent.single.url.queryParameters, {
      'select': 'room_id,proposer_display_name_snapshot',
      'work_id': 'eq.$_work',
    });
  });

  test('an id that is not one is refused before anything is sent', () async {
    final (playlists, sent) = _on(() => _ok(const []));
    for (final call in [
      () => playlists.playlist('nope'),
      () => playlists.propose(_room, 'nope'),
      () => playlists.withdraw(_room, 'nope'),
      () => playlists.proposedIn('nope'),
      () => playlists.current('nope'),
      () => playlists.start(_room, 'nope'),
      () => playlists.move(_room, 'nope', afterId: null),
      () => playlists.move(_room, _entry, afterId: 'nope'),
      () => playlists.stop(_room, 'nope', inProgress: true),
    ]) {
      await expectLater(call(), _fails(FailureKind.notFound));
    }
    expect(sent, isEmpty);
  });
}

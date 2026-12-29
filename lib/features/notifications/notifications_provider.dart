import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/notifications_repository.dart';
import '../../data/repository_providers.dart';

class NotificationsState {
  const NotificationsState({this.rows, this.failure, this.reading = false});

  /// The last answer; null until there is one.
  final List<RoomNotification>? rows;

  /// Of the last reading, until the next one ends.
  final DataFailure? failure;
  final bool reading;

  Set<String> get unread => {
    for (final row in rows ?? const <RoomNotification>[])
      if (!row.read) row.id,
  };
}

/// The notifications of the signed-in person (#62), for the bell and for the
/// page: read when someone signs in and when the app comes back to the front.
final notificationsProvider =
    NotifierProvider.autoDispose<Notifications, NotificationsState>(
      Notifications.new,
    );

class Notifications extends Notifier<NotificationsState> {
  /// Changes when an answer still on its way no longer counts.
  int _turn = 0;

  /// What the server marked as read. An answer asked for before that still
  /// says "unread".
  final _accepted = <String>{};

  /// What it is being asked to mark.
  final _asked = <String>{};

  @override
  NotificationsState build() {
    final session = ref.watch(sessionGateProvider);
    final member = session.currentMemberId;
    void onSession() {
      if (session.currentMemberId != member) ref.invalidateSelf();
    }

    session.addListener(onSession);
    ref.onDispose(() => session.removeListener(onSession));
    if (member == null) return const NotificationsState();
    final lifecycle = AppLifecycleListener(onResume: read);
    ref.onDispose(lifecycle.dispose);
    scheduleMicrotask(read);
    return const NotificationsState(reading: true);
  }

  Future<void> read() async {
    if (!ref.mounted) return;
    final turn = ++_turn;
    state = NotificationsState(
      rows: state.rows,
      failure: state.failure,
      reading: true,
    );
    List<RoomNotification>? rows;
    DataFailure? failure;
    try {
      rows = await ref.read(notificationsRepositoryProvider).list();
    } on Object catch (error) {
      failure = failureFrom(error);
    }
    if (!ref.mounted || turn != _turn) return;
    state = NotificationsState(
      rows: _marked(rows) ?? state.rows,
      failure: failure,
    );
  }

  /// Marks what was on screen. When that fails nothing is said: the rows stay
  /// unread, and the next visit marks them.
  Future<void> markRead(Set<String> ids) async {
    final asked = ids.difference(_asked);
    if (!ref.mounted || asked.isEmpty) return;
    _asked.addAll(asked);
    try {
      await ref.read(notificationsRepositoryProvider).markRead(asked);
    } on Object {
      return;
    } finally {
      _asked.removeAll(asked);
    }
    if (!ref.mounted) return;
    _accepted.addAll(asked);
    state = NotificationsState(
      rows: _marked(state.rows),
      failure: state.failure,
      reading: state.reading,
    );
  }

  List<RoomNotification>? _marked(List<RoomNotification>? rows) => rows == null
      ? null
      : [
          for (final row in rows)
            (
              id: row.id,
              kind: row.kind,
              roomName: row.roomName,
              roomId: row.roomId,
              at: row.at,
              read: row.read || _accepted.contains(row.id),
            ),
        ];
}

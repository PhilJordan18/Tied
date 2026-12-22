import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/profile_repository.dart';
import '../data/repository_providers.dart';
import 'session_gate.dart';

/// Whether the signed-in person has a display name, as far as Tied knows.
enum NameState {
  /// Nobody is signed in, or the server has not answered: nothing is asked.
  unknown,

  /// Someone just signed in: the sign-in page waits a little for the answer.
  awaited,

  /// The server answered that there is no name.
  absent,
  present,
}

/// The display name of the signed-in person (#15), for the router and the
/// profile.
///
/// An [NameState.absent] that comes too late is kept without telling anyone:
/// the person is already on a page, and is asked at their next navigation.
///
/// Create it before the router: both follow the session, and this one must
/// know first that someone signed in.
class NameGate extends ChangeNotifier {
  NameGate(this._session, this._profiles) : _member = _session.currentMemberId {
    _session.addListener(_onSession);
    unawaited(load());
  }

  /// The longest the sign-in page waits for the name.
  static const Duration patience = Duration(seconds: 2);

  final SessionGate _session;
  final ProfileRepository _profiles;

  String? _member;
  NameState _state = NameState.unknown;
  String? _name;
  Timer? _patience;

  /// Changes when an answer still on its way no longer counts.
  int _turn = 0;

  NameState get state => _state;

  /// Null unless [state] is [NameState.present].
  String? get name => _name;

  void _onSession() {
    final member = _session.currentMemberId;
    if (member == _member) return;
    _member = member;
    _name = null;
    _state = NameState.unknown;
    _patience?.cancel();
    _turn++;
    if (member == null) return;
    _state = NameState.awaited;
    _patience = Timer(patience, _stopWaiting);
    unawaited(load());
  }

  /// Asks the server for the name. A failure leaves things as they are.
  Future<void> load() async {
    if (_member == null) return;
    final turn = ++_turn;
    final String? name;
    try {
      name = await _profiles.displayName();
    } on Object {
      if (turn == _turn) _stopWaiting();
      return;
    }
    if (turn != _turn) return;
    final late = _state != NameState.awaited;
    _set(name);
    if (name != null || !late) notifyListeners();
  }

  /// Saves [name], or throws a `DataFailure`. [onSaved] runs once the server
  /// has it and before the router is told, which may leave the page.
  Future<void> save(String name, {Future<void> Function()? onSaved}) async {
    final member = _member;
    final saved = await _profiles.setDisplayName(name);
    if (member != _member) return;
    _turn++;
    await onSaved?.call();
    if (member == null || member != _member) return;
    _set(saved);
    notifyListeners();
  }

  void _set(String? name) {
    _patience?.cancel();
    _name = name;
    _state = name == null ? NameState.absent : NameState.present;
  }

  void _stopWaiting() {
    _patience?.cancel();
    if (_state != NameState.awaited) return;
    _state = NameState.unknown;
    notifyListeners();
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _patience?.cancel();
    _member = null;
    _turn++;
    super.dispose();
  }
}

final nameGateProvider = Provider<NameGate>((ref) {
  final gate = NameGate(
    ref.watch(sessionGateProvider),
    ref.watch(profileRepositoryProvider),
  );
  ref.onDispose(gate.dispose);
  return gate;
});

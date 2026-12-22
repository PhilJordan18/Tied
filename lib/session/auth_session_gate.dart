import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/auth_client.dart';
import 'session_gate.dart';

/// The session gate of the app (#14): who the auth client says is signed in.
class AuthSessionGate extends ChangeNotifier implements SessionGate {
  AuthSessionGate(AuthClient client, {this.arrivalPause = _none})
    : _memberId = client.currentMemberId {
    _changes = client.memberChanges.listen(_onChange);
  }

  static Duration _none() => Duration.zero;

  /// How long a sign-in waits before it is told, so that the sign-in page can
  /// show it. The end of a session never waits.
  final Duration Function() arrivalPause;

  late final StreamSubscription<String?> _changes;
  String? _memberId;

  /// Runs while the arrival of [_arriving] waits.
  Timer? _pause;
  String? _arriving;

  @override
  String? get currentMemberId => _memberId;

  void _onChange(String? memberId) {
    if (memberId == (_arriving ?? _memberId)) return;
    // Told first, even when it is over: the page that waits must be left.
    _arrive();
    if (_memberId == null) {
      final pause = arrivalPause();
      if (pause > Duration.zero) {
        _arriving = memberId;
        _pause = Timer(pause, _arrive);
        return;
      }
    }
    _set(memberId);
  }

  void _arrive() {
    _pause?.cancel();
    final memberId = _arriving;
    _arriving = null;
    if (memberId != null) _set(memberId);
  }

  void _set(String? memberId) {
    if (memberId == _memberId) return;
    _memberId = memberId;
    notifyListeners();
  }

  @override
  void dispose() {
    _pause?.cancel();
    unawaited(_changes.cancel());
    super.dispose();
  }
}

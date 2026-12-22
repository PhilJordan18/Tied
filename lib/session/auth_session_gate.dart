import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/auth_client.dart';
import 'session_gate.dart';

/// The session gate of the app (#14): who the auth client says is signed in.
class AuthSessionGate extends ChangeNotifier implements SessionGate {
  AuthSessionGate(AuthClient client) : _memberId = client.currentMemberId {
    _changes = client.memberChanges.listen(_set);
  }

  late final StreamSubscription<String?> _changes;
  String? _memberId;

  @override
  String? get currentMemberId => _memberId;

  void _set(String? memberId) {
    if (memberId == _memberId) return;
    _memberId = memberId;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }
}

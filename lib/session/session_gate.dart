import 'package:flutter/foundation.dart';

/// Who is signed in on this device. Listenable: the router re-evaluates its
/// redirect when it changes. #14 supplies the real implementation, with its
/// own sign-in and sign-out operations.
abstract interface class SessionGate implements Listenable {
  /// The id of the signed-in member, or null when nobody is signed in.
  String? get currentMemberId;
}

/// A session kept in memory, for sample data and for tests.
class MemorySessionGate extends ChangeNotifier implements SessionGate {
  MemorySessionGate([this._memberId]);

  String? _memberId;

  @override
  String? get currentMemberId => _memberId;

  void signIn(String memberId) => _set(memberId);

  void signOut() => _set(null);

  void _set(String? memberId) {
    if (memberId == _memberId) return;
    _memberId = memberId;
    notifyListeners();
  }
}

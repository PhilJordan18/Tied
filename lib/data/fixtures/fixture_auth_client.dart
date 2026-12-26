import 'dart:async';

import '../auth_client.dart';

/// Sign-in without a server: any address is accepted and [acceptedCode] is
/// the code of every address. Also the fake of the tests, which set
/// [failure] to exercise the error states.
class FixtureAuthClient implements AuthClient {
  FixtureAuthClient({String? signedInAs, this.memberIdOf = _perAddress})
    : _memberId = signedInAs;

  /// The member an address signs in as.
  final String Function(String email) memberIdOf;

  static String _perAddress(String email) => 'fixture-member:$email';

  static const String acceptedCode = '12345678';

  /// Thrown by the next calls of [requestCode] and [verifyCode] when not
  /// null.
  AuthFailure? failure;

  /// When set, every request waits for it before it answers.
  Future<void>? wait;

  /// The addresses a code was requested for, in order.
  final List<String> requests = [];

  /// How many codes were sent for checking.
  int verifications = 0;

  /// The language given with the last request.
  String? lastLanguageCode;

  /// The languages given to [keepLanguage] while signed in, in order.
  final List<String> keptLanguages = [];

  final StreamController<String?> _changes = StreamController.broadcast();
  String? _memberId;

  @override
  String? get currentMemberId => _memberId;

  @override
  Stream<String?> get memberChanges => _changes.stream;

  @override
  Future<void> requestCode(String email, {required String languageCode}) async {
    requests.add(email);
    lastLanguageCode = languageCode;
    if (wait case final wait?) await wait;
    if (failure case final failure?) throw failure;
  }

  @override
  Future<void> verifyCode(String email, String code) async {
    verifications++;
    if (wait case final wait?) await wait;
    if (failure case final failure?) throw failure;
    if (code != acceptedCode) {
      throw const AuthFailure(AuthFailureKind.wrongOrExpiredCode);
    }
    _set(memberIdOf(email));
  }

  @override
  Future<void> keepLanguage(String languageCode) async {
    if (_memberId == null) return;
    keptLanguages.add(languageCode);
    if (wait case final wait?) await wait;
    // The SDK announces an update of the account with the same member.
    _changes.add(_memberId);
  }

  @override
  Future<void> signOut() async => _set(null);

  /// What the server does when it ends a session: nobody is signed in any
  /// more, without the person asking.
  void expire() => _set(null);

  void _set(String? memberId) {
    if (memberId == _memberId) return;
    _memberId = memberId;
    _changes.add(memberId);
  }
}

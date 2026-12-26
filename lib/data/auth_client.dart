/// Sign-in by a one-time code sent by e-mail (#13, #14). Signing up and
/// signing in are one operation: verifying the code of a new address
/// creates the account, so nothing here says whether an address is known,
/// except [AuthFailureKind.noAccess] while the server is closed to new ones.
abstract interface class AuthClient {
  /// The id of the signed-in member, or null when nobody is signed in.
  String? get currentMemberId;

  /// Emits [currentMemberId] each time it changes: sign-in, sign-out, a
  /// session the server ended.
  Stream<String?> get memberChanges;

  /// Asks for a code to be sent to [email]. [languageCode] is the interface
  /// language of the person, kept for the e-mail templates (#129).
  ///
  /// Sends an e-mail: never call it again automatically after a failure.
  Future<void> requestCode(String email, {required String languageCode});

  /// Signs in with the [code] received at [email].
  Future<void> verifyCode(String email, String code);

  /// Keeps [languageCode], the interface language, with the account of the
  /// signed-in member, for the next e-mails (#129). Does nothing when nobody is
  /// signed in or when the account already has it. Sends no e-mail and never
  /// throws: after a failure, the next opening of the app tries again.
  Future<void> keepLanguage(String languageCode);

  Future<void> signOut();
}

/// What a person can be told when a sign-in operation fails.
enum AuthFailureKind {
  invalidEmail,

  /// Sign-up is closed and the address has no confirmed account (#175), or the
  /// account is blocked (#18).
  noAccess,

  /// One kind for both: the server does not tell them apart reliably.
  wrongOrExpiredCode,
  tooManyRequests,
  unreachable,
  unexpected,
}

class AuthFailure implements Exception {
  const AuthFailure(this.kind, [this.cause]);

  final AuthFailureKind kind;

  /// The original error, for the developer. Never shown, never logged with
  /// an address or a code.
  final Object? cause;
}

import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth_client.dart';

/// Sign-in through Supabase Auth with a one-time e-mail code (#14). The only
/// file that looks at the SDK's auth errors.
class SupabaseAuthClient implements AuthClient {
  SupabaseAuthClient(this._auth);

  final GoTrueClient _auth;

  /// Sign-outs the SDK could not announce itself.
  final _signedOut = StreamController<String?>.broadcast();

  /// A request that has not answered by then is reported as unreachable.
  static const Duration timeout = Duration(seconds: 8);

  @override
  String? get currentMemberId => _auth.currentSession?.user.id;

  @override
  Stream<String?> get memberChanges {
    late final StreamController<String?> changes;
    late final List<StreamSubscription<String?>> sources;
    changes = StreamController<String?>(
      onListen: () => sources = [
        _auth.onAuthStateChange
            .map((state) => state.session?.user.id)
            // A failed refresh arrives as a stream error; the session is
            // unchanged.
            .handleError((Object _) {})
            .listen(changes.add),
        _signedOut.stream.listen(changes.add),
      ],
      onCancel: () => Future.wait([for (final s in sources) s.cancel()]),
    );
    return changes.stream;
  }

  @override
  Future<void> requestCode(String email, {required String languageCode}) =>
      _guarded(
        () => _auth.signInWithOtp(
          email: email,
          shouldCreateUser: true,
          // Kept with the account for the e-mail templates (#129).
          data: {'language': languageCode},
        ),
      );

  @override
  Future<void> verifyCode(String email, String code) => _guarded(() async {
    final response = await _auth.verifyOTP(
      email: email,
      token: code,
      type: OtpType.email,
    );
    if (response.session == null) {
      throw const AuthFailure(AuthFailureKind.unexpected);
    }
  }, verifying: true);

  /// The last language asked for.
  String? _language;
  bool _keepingLanguage = false;

  /// An update that failed may have reached the server all the same.
  bool _languageUnsure = false;

  @override
  Future<void> keepLanguage(String languageCode) async {
    _language = languageCode;
    // One request at a time: the one under way compares again afterwards.
    if (_keepingLanguage) return;
    _keepingLanguage = true;
    String? compared;
    while (compared != _language) {
      try {
        // An update does not refresh an expired token: it would be refused.
        if (_auth.currentSession?.isExpired ?? false) {
          await _auth.refreshSession().timeout(timeout);
        }
      } on Object {
        // The update is not tried without a valid token.
        break;
      }
      compared = _language;
      final user = _auth.currentSession?.user;
      if (user == null ||
          !_languageUnsure && user.userMetadata?['language'] == compared) {
        continue;
      }
      _languageUnsure = true;
      try {
        await _auth
            .updateUser(UserAttributes(data: {'language': compared}))
            .timeout(timeout);
        _languageUnsure = false;
      } on Object {
        // Nothing to show: the interface has its language already.
      }
    }
    _keepingLanguage = false;
  }

  @override
  Future<void> signOut() async {
    try {
      await _auth.signOut().timeout(timeout);
    } on Object {
      // The SDK drops the session on the device before it tells the server,
      // so the person is signed out here even when the server was not told.
    }
    // The SDK announces its sign-outs itself, unless clearing the device
    // failed part-way; saying it again is harmless, the gate ignores repeats.
    if (_auth.currentSession == null) _signedOut.add(null);
  }

  Future<void> _guarded(
    Future<void> Function() call, {
    bool verifying = false,
  }) async {
    try {
      await call().timeout(timeout);
    } on AuthFailure {
      rethrow;
    } on Object catch (error) {
      throw AuthFailure(authFailureKind(error, verifying: verifying), error);
    }
  }
}

/// What [error], thrown by the SDK, means for the person. [verifying] is
/// true when a code was being checked.
AuthFailureKind authFailureKind(Object error, {required bool verifying}) {
  if (error is TimeoutException || error is AuthRetryableFetchException) {
    return AuthFailureKind.unreachable;
  }
  if (error is! AuthException) return AuthFailureKind.unexpected;
  final code = error.code;
  if (error.statusCode == '429' ||
      code == 'over_email_send_rate_limit' ||
      code == 'over_request_rate_limit') {
    return AuthFailureKind.tooManyRequests;
  }
  // Answered with a 403 like a wrong code, and even for the right one (#18).
  if (code == 'user_banned') return AuthFailureKind.noAccess;
  if (verifying) {
    // The server answers "expired" for a wrong code too.
    return code == 'otp_expired' ||
            error.statusCode == '401' ||
            error.statusCode == '403'
        ? AuthFailureKind.wrongOrExpiredCode
        : AuthFailureKind.unexpected;
  }
  if (code == 'signup_disabled') return AuthFailureKind.noAccess;
  return code == 'email_address_invalid' || code == 'validation_failed'
      ? AuthFailureKind.invalidEmail
      : AuthFailureKind.unexpected;
}

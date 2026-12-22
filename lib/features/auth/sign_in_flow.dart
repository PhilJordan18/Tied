import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/auth_client.dart';
import '../../data/repository_providers.dart';

/// How long "resend" stays off after a code was requested. The server has
/// its own delay and answers "too many requests" if this one is shorter.
const Duration resendDelay = Duration(seconds: 60);

final RegExp _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
final RegExp _code = RegExp(r'^\d{6,10}$');

/// [input] without its spaces, or null when it cannot be a code. The length
/// is the server's setting (8 today), so a range is accepted.
String? normalizedCode(String input) {
  final code = input.replaceAll(RegExp(r'\s'), '');
  return _code.hasMatch(code) ? code : null;
}

class SignInState {
  const SignInState({
    this.email,
    this.busy = false,
    this.verifying = false,
    this.signedIn = false,
    this.failure,
    this.resendIn = 0,
  });

  /// The address a code was sent to; null on the address step.
  final String? email;

  /// A request is in flight, or sign-in succeeded and the page is leaving.
  final bool busy;

  /// The request in flight is the check of a code, not a new code.
  final bool verifying;

  /// The code was accepted: the page only waits to be left.
  final bool signedIn;
  final AuthFailureKind? failure;

  /// Seconds before a new code may be requested.
  final int resendIn;
}

final signInProvider =
    NotifierProvider.autoDispose<SignInNotifier, SignInState>(
      SignInNotifier.new,
    );

class SignInNotifier extends Notifier<SignInState> {
  Timer? _timer;

  /// The address of the last code sent; its delay is `state.resendIn`.
  String? _sentTo;

  @override
  SignInState build() {
    ref.onDispose(() => _timer?.cancel());
    return const SignInState();
  }

  AuthClient get _client => ref.read(authClientProvider);

  /// Sends a code to [email] and moves to the code step.
  Future<void> requestCode(String email, {required String languageCode}) async {
    // Each request sends an e-mail: none while one is in flight.
    if (state.busy) return;
    final address = email.trim();
    if (!_email.hasMatch(address)) {
      state = SignInState(
        failure: AuthFailureKind.invalidEmail,
        resendIn: state.resendIn,
      );
      return;
    }
    // Nor while the delay of the last code to this address runs, even after
    // "use another address": that code is still the one to type.
    if (state.resendIn > 0 && address == _sentTo) {
      state = SignInState(email: address, resendIn: state.resendIn);
      return;
    }
    final before = state;
    state = SignInState(email: before.email, busy: true);
    try {
      await _client.requestCode(address, languageCode: languageCode);
    } on Object catch (error) {
      state = SignInState(
        email: before.email,
        resendIn: before.resendIn,
        failure: _kind(error),
      );
      return;
    }
    _sentTo = address;
    state = SignInState(email: address, resendIn: resendDelay.inSeconds);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final left = state.resendIn - 1;
      if (left <= 0) timer.cancel();
      state = SignInState(
        email: state.email,
        busy: state.busy,
        verifying: state.verifying,
        signedIn: state.signedIn,
        failure: state.failure,
        resendIn: left < 0 ? 0 : left,
      );
    });
  }

  /// Sends a new code to the same address, once the delay has passed.
  Future<void> resend({required String languageCode}) async {
    final email = state.email;
    if (email == null || state.resendIn > 0) return;
    await requestCode(email, languageCode: languageCode);
  }

  /// Signs in with [input]. On success the state stays busy: the session
  /// gate changes and the router leaves the page.
  Future<void> verify(String input) async {
    final email = state.email;
    final code = normalizedCode(input);
    if (state.busy || email == null || code == null) return;
    final resendIn = state.resendIn;
    state = SignInState(
      email: email,
      busy: true,
      verifying: true,
      resendIn: resendIn,
    );
    try {
      await _client.verifyCode(email, code);
    } on Object catch (error) {
      // The countdown kept running while the request was in flight.
      state = SignInState(
        email: email,
        resendIn: state.resendIn,
        failure: _kind(error),
      );
      return;
    }
    // The router may have left the page already.
    if (!ref.mounted) return;
    state = SignInState(
      email: email,
      busy: true,
      signedIn: true,
      resendIn: state.resendIn,
    );
  }

  /// Back to the address step. The delay of the last code keeps running.
  void changeAddress() {
    if (state.busy) return;
    state = SignInState(resendIn: state.resendIn);
  }

  AuthFailureKind _kind(Object error) =>
      error is AuthFailure ? error.kind : AuthFailureKind.unexpected;
}

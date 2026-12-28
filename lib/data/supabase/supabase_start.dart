import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/supabase_config.dart';
import 'secure_session_storage.dart';

/// Sign-in is a code typed in the app (#13): no session ever arrives through
/// an address, so the SDK never reads one from the page address or from an
/// incoming link, and starts no link listener of its own (the links of the
/// app are the router's, #9).
const FlutterAuthClientOptions tiedAuthOptions = FlutterAuthClientOptions(
  detectSessionInUri: false,
);

/// The longest the first frame waits for the SDK.
const Duration startLimit = Duration(seconds: 5);

/// Starts the SDK before the first frame, so the session kept on the device
/// is known when the router first asks who is signed in.
///
/// Reading that session needs no network; only its refresh does, and the SDK
/// refreshes in the background. [limit] bounds the wait all the same: past
/// it the app starts with what the device gave so far.
///
/// On a phone the session is in the secure store (#128); in a browser, where
/// the SDK keeps it.
///
/// [config] must be `ready`: its check refuses any key that is not public.
Future<void> startSupabase(
  SupabaseConfig config, {
  Duration limit = startLimit,
  FlutterAuthClientOptions authOptions = tiedAuthOptions,
  http.Client? httpClient,
}) async {
  if (config.state != SupabaseConfigState.ready) {
    throw ArgumentError.value(config.state, 'config');
  }
  try {
    await Supabase.initialize(
      url: config.url,
      publishableKey: config.publishableKey,
      authOptions: kIsWeb || authOptions.localStorage != null
          ? authOptions
          : authOptions.copyWith(
              localStorage: SecureSessionStorage(_sessionKey(config.url)),
            ),
      httpClient: httpClient,
      debug: false,
    ).timeout(limit);
  } on TimeoutException {
    // The client exists from the first instant of the call; the session, if
    // any, reaches the gate when the device answers.
  }
}

/// The name the SDK gives to the session it keeps: the one of an app from
/// before #128 is found there.
String _sessionKey(String url) =>
    'sb-${Uri.parse(url).host.split('.').first}-auth-token';

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/supabase_config.dart';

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
      authOptions: authOptions,
      httpClient: httpClient,
      debug: false,
    ).timeout(limit);
  } on TimeoutException {
    // The client exists from the first instant of the call; the session, if
    // any, reaches the gate when the device answers.
  }
}

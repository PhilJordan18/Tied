import 'dart:async';

import 'package:http/http.dart' as http;

import '../config/supabase_config.dart';

Future<String> probeSupabase(
  SupabaseConfig config,
  http.Client client, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  switch (config.state) {
    case SupabaseConfigState.absent:
      return 'Supabase probe skipped (no configuration).';
    case SupabaseConfigState.incomplete:
      return 'Supabase probe skipped (both build-time variables are required).';
    case SupabaseConfigState.invalid:
      return 'Supabase probe skipped (invalid project URL or public key).';
    case SupabaseConfigState.ready:
      break;
  }
  final origin = Uri.parse(config.url).origin;
  final request = http.Request('GET', Uri.parse('$origin/auth/v1/settings'))
    ..followRedirects = false
    ..headers['apikey'] = config.publishableKey;

  try {
    final response = await client.send(request).timeout(timeout);
    await response.stream.listen(null).cancel().timeout(timeout);
    return 'Supabase probe $origin: HTTP ${response.statusCode}';
  } on TimeoutException {
    return 'Supabase probe $origin: timed out';
  } on Exception {
    return 'Supabase probe $origin: request failed';
  }
}

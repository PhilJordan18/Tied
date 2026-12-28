import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'app/tied_app.dart';
import 'config/data_source.dart';
import 'config/supabase_config.dart';
import 'data/repository_providers.dart';
import 'data/retry.dart';
import 'data/supabase/supabase_start.dart';
import 'features/sessions/pending_session_store.dart';
import 'features/sessions/pending_sessions.dart';
import 'features/auth/sign_in_motion.dart';
import 'features/language/interface_language_provider.dart';
import 'features/language/interface_language_store.dart';
import 'services/supabase_probe.dart';
import 'session/auth_session_gate.dart';
import 'session/session_boundary.dart';
import 'theme/appearance_mode_provider.dart';
import 'theme/appearance_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Web addresses are plain paths (`/rooms`). What follows a `#` is kept: the
  // token of an invitation is there.
  setUrlStrategy(PathUrlStrategy(BrowserPlatformLocation(), true));
  // Decision record 0004: a missing or wrong TIED_DATA_SOURCE stops start-up.
  // There is no fallback to fixtures, so the app is never shown instead.
  final DataSource dataSource;
  try {
    dataSource = dataSourceFromEnvironment();
  } on DataSourceConfigurationError catch (error) {
    runApp(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(error.message),
          ),
        ),
      ),
    );
    rethrow;
  }
  // Read before the first frame, so the saved mode and the saved language
  // are there from the start.
  final appearanceStore = await openAppearanceStore();
  final languageStore = await openInterfaceLanguageStore();
  final pendingStore = await openPendingSessionStore();
  const config = SupabaseConfig.fromEnvironment;
  // #14: the session kept on the device is read before the first frame, so
  // the router never takes a signed-in person for a signed-out one.
  if (dataSource == DataSource.supabase) await startSupabase(config);
  final auth = createAuthClient(dataSource);
  final session = AuthSessionGate(auth, arrivalPause: signedInPause);
  runApp(
    // Everything below is rebuilt from nothing when the signed-in member
    // ends or changes; the session itself lives above.
    SessionBoundary(
      session: session,
      builder: ({required restarted}) => ProviderScope(
        retry: noProviderRetry,
        overrides: [
          appearanceStoreProvider.overrideWithValue(appearanceStore),
          dataSourceProvider.overrideWithValue(dataSource),
          interfaceLanguageStoreProvider.overrideWithValue(languageStore),
          pendingSessionStoreProvider.overrideWithValue(pendingStore),
          authClientProvider.overrideWithValue(auth),
          sessionGateProvider.overrideWithValue(session),
        ],
        child: TiedApp(restarted: restarted),
      ),
    ),
  );
  if (kDebugMode && config.state != SupabaseConfigState.absent) {
    unawaited(_reportSupabaseConnectivity(config));
  }
}

Future<void> _reportSupabaseConnectivity(SupabaseConfig config) async {
  final client = http.Client();
  try {
    debugPrint(await probeSupabase(config, client));
  } finally {
    client.close();
  }
}

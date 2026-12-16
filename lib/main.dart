import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'app/tied_app.dart';
import 'config/supabase_config.dart';
import 'features/language/interface_language_provider.dart';
import 'features/language/interface_language_store.dart';
import 'services/supabase_probe.dart';
import 'theme/appearance_mode_provider.dart';
import 'theme/appearance_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Web addresses are plain paths (`/rooms`), not hash fragments.
  usePathUrlStrategy();
  // Read before the first frame, so the saved mode and the saved language
  // are there from the start.
  final appearanceStore = await openAppearanceStore();
  final languageStore = await openInterfaceLanguageStore();
  runApp(
    ProviderScope(
      overrides: [
        appearanceStoreProvider.overrideWithValue(appearanceStore),
        interfaceLanguageStoreProvider.overrideWithValue(languageStore),
      ],
      child: const TiedApp(),
    ),
  );
  const config = SupabaseConfig.fromEnvironment;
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

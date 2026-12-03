import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'theme/appearance_mode_provider.dart';
import 'theme/appearance_store.dart';
import 'theme/preview/theme_preview_app.dart';

/// Entry point of the theme preview (#5), not of the app:
/// `flutter run -t lib/main_theme_preview.dart`.
///
/// The stored mode is read before `runApp`, so the first frame is already in
/// the saved mode. The shell (#4) does the same in `lib/main.dart`.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await openAppearanceStore();
  runApp(
    ProviderScope(
      overrides: [appearanceStoreProvider.overrideWithValue(store)],
      child: const ThemePreviewApp(),
    ),
  );
}

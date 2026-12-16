import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/appearance_mode_provider.dart';
import '../theme/tied_theme.dart';
import 'app_language.dart';
import 'app_router.dart';
import 'app_routes.dart';
import 'shell_labels.dart';

/// The root widget: the router, the theme of the chosen appearance mode and
/// the interface language.
///
/// It expects a `ProviderScope` above it, with `appearanceStoreProvider`
/// overridden by the store opened before `runApp`.
class TiedApp extends ConsumerStatefulWidget {
  const TiedApp({
    super.key,
    this.language,
    this.initialLocation = AppPaths.home,
  });

  /// The interface language. Null follows the device: this is the only
  /// place that reads it.
  final AppLanguage? language;
  final String initialLocation;

  @override
  ConsumerState<TiedApp> createState() => _TiedAppState();
}

class _TiedAppState extends ConsumerState<TiedApp> with WidgetsBindingObserver {
  late final GoRouter _router = createAppRouter(
    initialLocation: widget.initialLocation,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final language =
        widget.language ??
        AppLanguage.fromLocales(
          WidgetsBinding.instance.platformDispatcher.locales,
        );
    return MaterialApp.router(
      title: ShellLabels.of(language).appName,
      // The banner would sit on the avatar, at the top right.
      debugShowCheckedModeBanner: false,
      routerConfig: _router,
      theme: tiedTheme(ref.watch(appearanceModeProvider)),
      // Modes do not blend: a mode is applied at once.
      themeAnimationDuration: Duration.zero,
      builder: (context, child) =>
          AppLanguageScope(language: language, child: child!),
    );
  }
}

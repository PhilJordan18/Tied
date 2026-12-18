import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/repository_providers.dart';
import '../features/language/app_language.dart';
import '../features/language/interface_language_provider.dart';
import '../l10n/app_localizations.dart';
import '../theme/appearance_mode_provider.dart';
import '../theme/tied_theme.dart';
import 'app_router.dart';
import 'app_routes.dart';

/// The root widget: the router, the theme of the chosen appearance mode and
/// the interface language.
///
/// It expects a `ProviderScope` above it, with `appearanceStoreProvider` and
/// `interfaceLanguageStoreProvider` overridden by the stores opened before
/// `runApp`.
class TiedApp extends ConsumerStatefulWidget {
  const TiedApp({super.key, this.initialLocation = AppPaths.home});

  final String initialLocation;

  /// Listed by hand: the list generated with `AppLocalizations` refers to
  /// deprecated delegates (decision 0002).
  static const List<LocalizationsDelegate<Object?>> localizationsDelegates = [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  @override
  ConsumerState<TiedApp> createState() => _TiedAppState();
}

class _TiedAppState extends ConsumerState<TiedApp> {
  late final GoRouter _router = createAppRouter(
    initialLocation: widget.initialLocation,
    session: ref.read(sessionGateProvider),
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appName,
      // The banner would sit on the avatar, at the top right.
      debugShowCheckedModeBanner: false,
      routerConfig: _router,
      // The language the person chose; null follows the device.
      locale: ref.watch(interfaceLanguageProvider)?.locale,
      supportedLocales: AppLanguage.supportedLocales,
      // One rule for the device and for a chosen language: French for
      // French, English for anything else.
      localeListResolutionCallback: (locales, supported) =>
          AppLanguage.fromLocales(locales).locale,
      localizationsDelegates: TiedApp.localizationsDelegates,
      theme: tiedTheme(ref.watch(appearanceModeProvider)),
      // Modes do not blend: a mode is applied at once.
      themeAnimationDuration: Duration.zero,
    );
  }
}

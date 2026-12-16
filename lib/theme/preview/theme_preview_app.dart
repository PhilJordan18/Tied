import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/appearance/appearance_labels.dart';
import '../../features/appearance/appearance_screen.dart';
import '../appearance_mode_provider.dart';
import '../tied_focus_ring.dart';
import '../tied_theme.dart';
import '../tied_tokens.dart';
import 'reference_labels.dart';
import 'reference_screen.dart';

/// A small app that shows the appearance selector and the reference screen.
/// It makes #5 replayable before the shell (#4) exists and is removed once
/// the shell hosts the selector. It is not the app's entry point.
///
/// It must sit under a `ProviderScope` whose `appearanceStoreProvider` is the
/// opened device store, so that the first frame is in the saved mode.
class ThemePreviewApp extends ConsumerStatefulWidget {
  const ThemePreviewApp({super.key, this.language});

  /// Forces the language. Null follows the device: French when the device
  /// language is French, English otherwise.
  final AppearanceLanguage? language;

  @override
  ConsumerState<ThemePreviewApp> createState() => _ThemePreviewAppState();
}

class _ThemePreviewAppState extends ConsumerState<ThemePreviewApp> {
  late AppearanceLanguage _language =
      widget.language ??
      (PlatformDispatcher.instance.locale.languageCode == 'fr'
          ? AppearanceLanguage.fr
          : AppearanceLanguage.en);

  void _toggleLanguage() => setState(
    () => _language = _language == AppearanceLanguage.fr
        ? AppearanceLanguage.en
        : AppearanceLanguage.fr,
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tied · theme preview',
      debugShowCheckedModeBanner: false,
      theme: tiedTheme(ref.watch(appearanceModeProvider)),
      // A mode is applied at once: no blend between two modes.
      themeAnimationDuration: Duration.zero,
      home: _SelectorPage(language: _language, onToggle: _toggleLanguage),
    );
  }
}

// The preview's own controls. They are not part of the product.
String _otherLanguage(AppearanceLanguage language) =>
    language == AppearanceLanguage.fr ? 'English' : 'Français';
String _openReference(AppearanceLanguage language) =>
    language == AppearanceLanguage.fr
    ? 'Écran de référence'
    : 'Reference screen';
String _back(AppearanceLanguage language) => language == AppearanceLanguage.fr
    ? 'Retour au sélecteur'
    : 'Back to the selector';

class _SelectorPage extends StatelessWidget {
  const _SelectorPage({required this.language, required this.onToggle});

  final AppearanceLanguage language;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _Phone(child: AppearanceScreen(language: language)),
      bottomNavigationBar: _Bar(
        children: [
          TiedFocusRing(
            child: OutlinedButton(
              onPressed: onToggle,
              child: Text(_otherLanguage(language)),
            ),
          ),
          TiedFocusRing(
            child: FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _ReferencePage(language: language),
                ),
              ),
              child: Text(_openReference(language)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReferencePage extends StatelessWidget {
  const _ReferencePage({required this.language});

  final AppearanceLanguage language;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _Phone(
        child: ReferenceScreen(
          labels: language == AppearanceLanguage.fr
              ? ReferenceLabels.fr
              : ReferenceLabels.en,
        ),
      ),
      bottomNavigationBar: _Bar(
        children: [
          TiedFocusRing(
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(_back(language)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Keeps the content at phone width on a wide window.
class _Phone extends StatelessWidget {
  const _Phone({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: child,
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(TiedSpacing.md),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: TiedSpacing.md,
          runSpacing: TiedSpacing.md,
          children: children,
        ),
      ),
    );
  }
}

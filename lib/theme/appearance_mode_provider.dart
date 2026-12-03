import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'appearance_mode.dart';
import 'appearance_store.dart';

/// The store of the chosen mode. The root `ProviderScope` overrides it with
/// the result of `openAppearanceStore()`; without an override the choice
/// lasts for the session only.
final appearanceStoreProvider = Provider<AppearanceStore>(
  (ref) => MemoryAppearanceStore(),
);

/// The appearance mode in use.
final appearanceModeProvider =
    NotifierProvider<AppearanceModeNotifier, AppearanceMode>(
      AppearanceModeNotifier.new,
    );

class AppearanceModeNotifier extends Notifier<AppearanceMode> {
  @override
  AppearanceMode build() {
    try {
      return ref.watch(appearanceStoreProvider).read() ??
          AppearanceMode.fallback;
    } on Object {
      return AppearanceMode.fallback;
    }
  }

  /// Applies [mode] at once, then saves it. A failed save keeps the mode for
  /// the session: the next launch falls back to what was stored before.
  Future<void> select(AppearanceMode mode) async {
    state = mode;
    try {
      await ref.read(appearanceStoreProvider).write(mode);
    } on Object {
      // Nothing to show: the choice is applied, only its persistence failed.
    }
  }
}

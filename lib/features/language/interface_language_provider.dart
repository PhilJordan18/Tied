import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_language.dart';
import 'interface_language_store.dart';

/// The store of the chosen language. The root `ProviderScope` overrides it
/// with the result of `openInterfaceLanguageStore()`; without an override
/// the choice lasts for the session only.
final interfaceLanguageStoreProvider = Provider<InterfaceLanguageStore>(
  (ref) => MemoryInterfaceLanguageStore(),
);

/// The interface language the person chose, or null to follow the device.
final interfaceLanguageProvider =
    NotifierProvider<InterfaceLanguageNotifier, AppLanguage?>(
      InterfaceLanguageNotifier.new,
    );

class InterfaceLanguageNotifier extends Notifier<AppLanguage?> {
  @override
  AppLanguage? build() {
    try {
      return ref.watch(interfaceLanguageStoreProvider).read();
    } on Object {
      return null;
    }
  }

  /// Applies [language] at once, then saves it; null follows the device. A
  /// failed save keeps the choice for the session.
  Future<void> select(AppLanguage? language) async {
    state = language;
    try {
      await ref.read(interfaceLanguageStoreProvider).write(language);
    } on Object {
      // Nothing to show: the choice is applied, only its persistence failed.
    }
  }
}

import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_provider.dart';
import 'package:tied/features/language/interface_language_store.dart';
import 'package:tied/theme/appearance_store.dart';

class _FailingStore implements InterfaceLanguageStore {
  @override
  AppLanguage? read() => throw StateError('unreadable');

  @override
  Future<void> write(AppLanguage? language) => throw StateError('read-only');
}

void main() {
  group('device rule', () {
    test('French for a device in French, whatever the country', () {
      expect(
        AppLanguage.fromLocales(const [Locale('fr', 'CA')]),
        AppLanguage.fr,
      );
      expect(
        AppLanguage.fromLocales(const [Locale('fr', 'FR')]),
        AppLanguage.fr,
      );
      expect(AppLanguage.fromLocales(const [Locale('fr')]), AppLanguage.fr);
    });

    test('English for any other language, and when nothing is known', () {
      expect(
        AppLanguage.fromLocales(const [Locale('en', 'CA')]),
        AppLanguage.en,
      );
      expect(
        AppLanguage.fromLocales(const [Locale('es', 'MX')]),
        AppLanguage.en,
      );
      expect(AppLanguage.fromLocales(const []), AppLanguage.en);
      expect(AppLanguage.fromLocales(null), AppLanguage.en);
    });

    test('the country never decides: a French country is not French', () {
      expect(
        AppLanguage.fromLocales(const [Locale('en', 'FR')]),
        AppLanguage.en,
      );
      expect(
        AppLanguage.fromLocales(const [Locale('de', 'CA')]),
        AppLanguage.en,
      );
    });

    test('only the first device language counts', () {
      expect(
        AppLanguage.fromLocales(const [Locale('de'), Locale('fr')]),
        AppLanguage.en,
      );
    });
  });

  group('device store', () {
    Future<DeviceInterfaceLanguageStore> open(
      Map<String, Object> stored,
    ) async {
      SharedPreferences.setMockInitialValues(stored);
      return DeviceInterfaceLanguageStore(
        await SharedPreferences.getInstance(),
      );
    }

    test('nothing stored reads as "follow the device"', () async {
      expect((await open({})).read(), isNull);
    });

    test('a stored language is read back', () async {
      const key = DeviceInterfaceLanguageStore.key;
      expect((await open({key: 'fr'})).read(), AppLanguage.fr);
      expect((await open({key: 'en'})).read(), AppLanguage.en);
    });

    test('an unknown value or another type reads as nothing', () async {
      const key = DeviceInterfaceLanguageStore.key;
      expect((await open({key: 'de'})).read(), isNull);
      expect((await open({key: ''})).read(), isNull);
      expect((await open({key: 3})).read(), isNull);
    });

    test('the choice is written under its own key and nothing else is '
        'touched', () async {
      final store = await open({DeviceAppearanceStore.key: 'cacao'});
      final preferences = await SharedPreferences.getInstance();

      await store.write(AppLanguage.en);
      expect(preferences.getKeys(), {
        DeviceAppearanceStore.key,
        DeviceInterfaceLanguageStore.key,
      });
      expect(preferences.getString(DeviceInterfaceLanguageStore.key), 'en');
      expect(preferences.getString(DeviceAppearanceStore.key), 'cacao');

      // Back to the device: the key goes away, the rest stays.
      await store.write(null);
      expect(preferences.getKeys(), {DeviceAppearanceStore.key});
      expect(store.read(), isNull);
    });

    test('openInterfaceLanguageStore gives the device store', () async {
      SharedPreferences.setMockInitialValues({
        DeviceInterfaceLanguageStore.key: 'fr',
      });
      final store = await openInterfaceLanguageStore();
      expect(store.read(), AppLanguage.fr);
    });
  });

  group('provider', () {
    ProviderContainer container(InterfaceLanguageStore store) {
      final container = ProviderContainer(
        overrides: [interfaceLanguageStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('starts from what is stored', () {
      expect(
        container(MemoryInterfaceLanguageStore())
            .read(interfaceLanguageProvider),
        isNull,
      );
      expect(
        container(MemoryInterfaceLanguageStore(AppLanguage.fr))
            .read(interfaceLanguageProvider),
        AppLanguage.fr,
      );
    });

    test('a choice is applied at once and saved; null follows the device '
        'again', () async {
      final store = MemoryInterfaceLanguageStore();
      final c = container(store);
      await c.read(interfaceLanguageProvider.notifier).select(AppLanguage.en);
      expect(c.read(interfaceLanguageProvider), AppLanguage.en);
      expect(store.read(), AppLanguage.en);

      await c.read(interfaceLanguageProvider.notifier).select(null);
      expect(c.read(interfaceLanguageProvider), isNull);
      expect(store.read(), isNull);
    });

    test('a store that fails does not break the app: the device is followed, '
        'and a choice lasts for the session', () async {
      final c = container(_FailingStore());
      expect(c.read(interfaceLanguageProvider), isNull);
      await c.read(interfaceLanguageProvider.notifier).select(AppLanguage.fr);
      expect(c.read(interfaceLanguageProvider), AppLanguage.fr);
    });
  });
}

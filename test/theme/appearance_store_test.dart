import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/appearance_mode_provider.dart';
import 'package:tied/theme/appearance_store.dart';

class _FailingStore implements AppearanceStore {
  @override
  AppearanceMode? read() => throw StateError('storage unavailable');

  @override
  Future<void> write(AppearanceMode mode) =>
      Future.error(StateError('storage unavailable'));
}

ProviderContainer _container(AppearanceStore store) => ProviderContainer.test(
  overrides: [appearanceStoreProvider.overrideWithValue(store)],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('stable identifiers', () {
    test('each mode is stored under its own id, which is not its index', () {
      expect(AppearanceMode.values.map((m) => m.id), [
        'noirEtBlanc',
        'minuit',
        'amethyste',
        'foret',
        'encre',
        'cacao',
        'or',
      ]);
      for (final mode in AppearanceMode.values) {
        expect(AppearanceMode.fromId(mode.id), mode);
      }
    });

    test('an unknown, empty or missing id names no mode', () {
      expect(AppearanceMode.fromId('sepia'), isNull);
      expect(AppearanceMode.fromId(''), isNull);
      expect(AppearanceMode.fromId(null), isNull);
      expect(AppearanceMode.fromId('5'), isNull);
    });
  });

  group('device store', () {
    test('first launch: nothing stored, the app is in Noir et blanc', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await openAppearanceStore();
      expect(store, isA<DeviceAppearanceStore>());
      expect(store.read(), isNull);
      expect(
        _container(store).read(appearanceModeProvider),
        AppearanceMode.noirEtBlanc,
      );
    });

    test('a chosen mode is written as its id and read back', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await openAppearanceStore();
      await _container(store)
          .read(appearanceModeProvider.notifier)
          .select(AppearanceMode.cacao);

      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString(DeviceAppearanceStore.key), 'cacao');

      final reopened = await openAppearanceStore();
      expect(reopened.read(), AppearanceMode.cacao);
      expect(
        _container(reopened).read(appearanceModeProvider),
        AppearanceMode.cacao,
      );
    });

    test('an unknown stored value falls back to Noir et blanc', () async {
      SharedPreferences.setMockInitialValues({
        DeviceAppearanceStore.key: 'sepia',
      });
      final store = await openAppearanceStore();
      expect(store.read(), isNull);
      expect(
        _container(store).read(appearanceModeProvider),
        AppearanceMode.noirEtBlanc,
      );
    });

    test(
      'a stored value of another type falls back to Noir et blanc',
      () async {
        SharedPreferences.setMockInitialValues({DeviceAppearanceStore.key: 5});
        final store = await openAppearanceStore();
        expect(store.read(), isNull);
        expect(
          _container(store).read(appearanceModeProvider),
          AppearanceMode.noirEtBlanc,
        );
      },
    );

    test('Noir et blanc can be chosen again after another mode', () async {
      SharedPreferences.setMockInitialValues({
        DeviceAppearanceStore.key: 'cacao',
      });
      final store = await openAppearanceStore();
      final container = _container(store);
      expect(container.read(appearanceModeProvider), AppearanceMode.cacao);
      await container
          .read(appearanceModeProvider.notifier)
          .select(AppearanceMode.noirEtBlanc);
      expect((await openAppearanceStore()).read(), AppearanceMode.noirEtBlanc);
    });
  });

  group('mode state', () {
    test('choosing a mode applies it before the save completes', () {
      final container = _container(MemoryAppearanceStore());
      final seen = <AppearanceMode>[];
      container.listen(appearanceModeProvider, (_, next) => seen.add(next));
      container.read(appearanceModeProvider.notifier).select(AppearanceMode.or);
      expect(container.read(appearanceModeProvider), AppearanceMode.or);
      expect(seen, [AppearanceMode.or]);
    });

    test('a storage that fails never blocks: default at start, choice kept for the session', () async {
      final container = _container(_FailingStore());
      expect(
        container.read(appearanceModeProvider),
        AppearanceMode.noirEtBlanc,
      );
      await container
          .read(appearanceModeProvider.notifier)
          .select(AppearanceMode.minuit);
      expect(container.read(appearanceModeProvider), AppearanceMode.minuit);
    });

    test('without an override the choice lasts for the session', () async {
      final container = ProviderContainer.test();
      expect(
        container.read(appearanceModeProvider),
        AppearanceMode.noirEtBlanc,
      );
      await container
          .read(appearanceModeProvider.notifier)
          .select(AppearanceMode.foret);
      expect(container.read(appearanceModeProvider), AppearanceMode.foret);
    });
  });
}

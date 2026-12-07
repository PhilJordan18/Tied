import 'package:shared_preferences/shared_preferences.dart';

import 'appearance_mode.dart';

/// Where the chosen appearance mode is kept between launches.
///
/// [read] is synchronous on purpose: the app reads the mode before its first
/// frame, so it never shows the default mode first.
abstract interface class AppearanceStore {
  /// The stored mode, or null when nothing readable is stored.
  AppearanceMode? read();

  Future<void> write(AppearanceMode mode);
}

/// Keeps the mode for the life of the process only. Used in tests, and when
/// the device storage cannot be opened.
class MemoryAppearanceStore implements AppearanceStore {
  MemoryAppearanceStore([this._mode]);

  AppearanceMode? _mode;

  @override
  AppearanceMode? read() => _mode;

  @override
  Future<void> write(AppearanceMode mode) async => _mode = mode;
}

/// Keeps the mode on the device: one key holding the mode's stable id.
/// On the web this is the browser's local storage, so the choice is per
/// browser and is lost when site data is cleared.
class DeviceAppearanceStore implements AppearanceStore {
  DeviceAppearanceStore(this._preferences);

  static const String key = 'tied.appearance_mode';

  final SharedPreferences _preferences;

  @override
  AppearanceMode? read() {
    try {
      return AppearanceMode.fromId(_preferences.getString(key));
    } on Object {
      // A value of another type under the key: treated as unreadable.
      return null;
    }
  }

  @override
  Future<void> write(AppearanceMode mode) async {
    await _preferences.setString(key, mode.id);
  }
}

/// Opens the device store. Call it before `runApp` and give the result to
/// `appearanceStoreProvider`. It needs no network and never throws: if the
/// device storage fails, the app starts in the default mode and keeps the
/// choice for the session only.
Future<AppearanceStore> openAppearanceStore() async {
  try {
    return DeviceAppearanceStore(await SharedPreferences.getInstance());
  } on Object {
    return MemoryAppearanceStore();
  }
}

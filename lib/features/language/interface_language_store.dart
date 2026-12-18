import 'package:shared_preferences/shared_preferences.dart';

import 'app_language.dart';

/// Where the chosen interface language is kept between launches. Nothing
/// stored means "follow the device".
///
/// [read] is synchronous on purpose: the app reads the language before its
/// first frame, so it never shows the device language first.
abstract interface class InterfaceLanguageStore {
  /// The stored language, or null when nothing readable is stored.
  AppLanguage? read();

  /// Saves [language]; null goes back to following the device.
  Future<void> write(AppLanguage? language);
}

/// Keeps the choice for the life of the process only. Used in tests, and
/// when the device storage cannot be opened.
class MemoryInterfaceLanguageStore implements InterfaceLanguageStore {
  MemoryInterfaceLanguageStore([this._language]);

  AppLanguage? _language;

  @override
  AppLanguage? read() => _language;

  @override
  Future<void> write(AppLanguage? language) async => _language = language;
}

/// Keeps the choice on the device, under one key of its own. On the web
/// this is the browser's local storage. Nothing else is read or written
/// here: not the country, not the audio or subtitle language.
class DeviceInterfaceLanguageStore implements InterfaceLanguageStore {
  DeviceInterfaceLanguageStore(this._preferences);

  static const String key = 'tied.interface_language';

  final SharedPreferences _preferences;

  @override
  AppLanguage? read() {
    try {
      return AppLanguage.fromCode(_preferences.getString(key));
    } on Object {
      // A value of another type under the key: treated as unreadable.
      return null;
    }
  }

  @override
  Future<void> write(AppLanguage? language) async {
    if (language == null) {
      await _preferences.remove(key);
    } else {
      await _preferences.setString(key, language.code);
    }
  }
}

/// Opens the device store. Call it before `runApp` and give the result to
/// `interfaceLanguageStoreProvider`. It never throws: if the device storage
/// fails, the app follows the device and keeps a choice for the session.
Future<InterfaceLanguageStore> openInterfaceLanguageStore() async {
  try {
    return DeviceInterfaceLanguageStore(await SharedPreferences.getInstance());
  } on Object {
    return MemoryInterfaceLanguageStore();
  }
}

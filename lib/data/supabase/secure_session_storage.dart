import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Keeps the session in the Keychain or behind the Android Keystore (#128).
///
/// The preferences hold a mark, a random value new at each sign-in, and the
/// store holds the same mark beside the session. A session whose mark is not
/// the one of the preferences is never used: it belongs to an earlier
/// installation (the Keychain outlives the app) or to a sign-out the store
/// refused.
///
/// Nothing here throws: the SDK would not start.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage(
    this._key, {
    this.readLimit = const Duration(seconds: 4),
    this.oldCopyLife = const Duration(seconds: 10),
  });

  /// Where the SDK keeps the session by default, in plain text: the old copy
  /// of an app from before #128. Also the name used in the secure store.
  final String _key;
  String get _markKey => '$_key-mark';

  /// The longest a start waits for the store. Shorter than the limit of the
  /// start itself, so that a late session never arrives in an open app.
  final Duration readLimit;

  /// How long the old copy stays once moved: Android answers before its disk
  /// is written, a fraction of a second later.
  final Duration oldCopyLife;

  /// `resetOnError` is on by default: a read that fails would erase all.
  static const _store = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    aOptions: AndroidOptions(resetOnError: false),
  );

  SharedPreferences? _preferences;
  String? _session;

  /// Null when nobody is signed in.
  String? _mark;

  Timer? _oldCopyEnd;

  /// The store does one thing at a time, in the order asked for. Never cut
  /// short: a call that ended out of its turn could replace a newer one.
  Future<void> _queue = Future.value();

  @override
  Future<void> initialize() async {
    try {
      final preferences = _preferences = await SharedPreferences.getInstance();
      final mark = preferences.getString(_markKey);
      final old = preferences.getString(_key);
      if (old != null) {
        // It follows each refresh: the store has nothing newer.
        _session = old;
        unawaited(_move(old, _mark = mark ?? _newMark()));
        return;
      }
      if (mark == null) return unawaited(_eraseLeftover());
      final kept = await _read().timeout(readLimit, onTimeout: () => null);
      if (kept == null) return;
      if (kept.mark != mark) return unawaited(_eraseLeftover());
      _mark = mark;
      _session = kept.session;
    } on Object {
      // Signed out for this start; the next one reads again.
    }
  }

  @override
  Future<bool> hasAccessToken() async => _session != null;

  @override
  Future<String?> accessToken() async => _session;

  @override
  Future<void> persistSession(String persistSessionString) {
    final before = _session;
    final session = _session = persistSessionString;
    if (_mark == null || _member(before) != _member(session)) {
      // A sign-in. What an earlier person left is given up at once, not in the
      // queue: this write may be refused, or never get its turn.
      _mark = _newMark();
      unawaited(_forget(_markKey));
      unawaited(_forget(_key));
    } else if (_preferences?.getString(_key) case final old?
        when _token(old) != _token(session)) {
      // The token of the old copy has been exchanged: never use it again.
      unawaited(
        _preferences?.setString(_key, session).catchError((_) => false),
      );
    }
    return _write(session, _mark!);
  }

  @override
  Future<void> removePersistedSession() {
    _session = null;
    _mark = null;
    // Not in the queue: this is what signs out, even if the store is silent.
    return Future.wait([
      _forget(_markKey),
      _forget(_key),
      _inTurn(() => _store.delete(key: _key)),
    ]);
  }

  Future<void> _write(String session, String mark) => _inTurn(() async {
    final preferences = _preferences;
    if (preferences == null || _mark != mark) return;
    final value = '$mark $session';
    try {
      await _store.write(key: _key, value: value);
    } on Object {
      // What the store holds is older than this: it may be erased. Refused
      // again, the session stays in memory, never in plain text.
      await _store.write(
        key: _key,
        value: value,
        aOptions: const AndroidOptions(),
      );
    }
    if (_mark != mark) return;
    await preferences.setString(_markKey, mark);
    if (preferences.containsKey(_key)) {
      // Counted from the last write: an earlier timer would be too soon for it.
      _oldCopyEnd?.cancel();
      _oldCopyEnd = Timer(oldCopyLife, () => unawaited(_dropOldCopy(mark)));
    }
  });

  /// The old copy goes at once if an earlier start has moved it already.
  Future<void> _move(String old, String mark) async {
    await _dropOldCopy(mark);
    if (_preferences?.getString(_key) == old) await _write(old, mark);
  }

  /// Only when the store gives the same session back.
  Future<void> _dropOldCopy(String mark) => _inTurn(() async {
    final kept = _parse(await _store.read(key: _key));
    final old = _preferences?.getString(_key);
    if (kept == null || old == null || _mark != mark) return;
    if (kept.mark == mark && _token(kept.session) == _token(old)) {
      await _preferences?.remove(_key);
    }
  });

  /// Reads first: a phone not unlocked since it started hides the preferences
  /// too, and refuses to read. Nothing is erased then.
  Future<void> _eraseLeftover() => _inTurn(() async {
    if (await _store.read(key: _key) != null) await _store.delete(key: _key);
  });

  Future<({String mark, String session})?> _read() async {
    ({String mark, String session})? kept;
    await _inTurn(() async => kept = _parse(await _store.read(key: _key)));
    return kept;
  }

  Future<void> _inTurn(Future<void> Function() call) =>
      _queue = _queue.then((_) => call()).catchError((Object _) {});

  Future<void> _forget(String key) async {
    try {
      await _preferences?.remove(key);
    } on Object {
      // The other places are emptied all the same.
    }
  }

  static ({String mark, String session})? _parse(String? value) {
    final space = value?.indexOf(' ') ?? -1;
    if (value == null || space < 0) return null;
    return (
      mark: value.substring(0, space),
      session: value.substring(space + 1),
    );
  }

  static Object? _token(String? session) => _field(session, 'refresh_token');
  static Object? _member(String? session) => switch (_field(session, 'user')) {
    {'id': final id} => id,
    _ => null,
  };

  static Object? _field(String? session, String name) {
    try {
      return (jsonDecode(session!) as Map<String, Object?>)[name];
    } on Object {
      return null;
    }
  }

  static String _newMark() {
    final random = Random.secure();
    return base64Url.encode([for (var i = 0; i < 16; i++) random.nextInt(256)]);
  }
}

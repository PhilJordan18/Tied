import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The secure store of a made-up phone, behind the package's own channel.
class FakeSecureStore {
  FakeSecureStore() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, _answer);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null),
    );
  }

  static const _channel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  /// What a new start of the app finds.
  final disk = <String, String>{};
  var _memory = <String, String>{};

  /// False: Android answered, and the disk is not written yet.
  bool flushes = true;

  /// The calls that fail, by name.
  Set<String> refuses = {};

  /// A damaged key: everything fails until a call may reset the store.
  bool damaged = false;

  /// Calls wait for it before they do anything.
  Completer<void>? late;

  final calls = <String>[];

  void put(String key, String value) => disk[key] = _memory[key] = value;

  /// The app is killed: what was not on the disk is lost.
  void kill() => _memory = {...disk};

  Future<Object?> _answer(MethodCall call) async {
    final arguments = call.arguments as Map<Object?, Object?>;
    final options = arguments['options']! as Map<Object?, Object?>;
    calls.add(call.method);
    await late?.future;
    if (damaged && options['resetOnError'] == 'true') {
      damaged = false;
      _memory.clear();
      disk.clear();
    }
    if (damaged || refuses.contains(call.method)) {
      throw PlatformException(code: 'refused');
    }
    final key = arguments['key']! as String;
    switch (call.method) {
      case 'read':
        return _memory[key];
      case 'write':
        _memory[key] = arguments['value']! as String;
      case 'delete':
        _memory.remove(key);
    }
    if (flushes) {
      disk
        ..clear()
        ..addAll(_memory);
    }
    return null;
  }
}

import 'package:integration_test/integration_test_driver.dart';

/// Used by `tool/first_evening.sh`, which waits for these lines: what the app prints
/// itself does not reach `flutter drive` on iOS.
Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    for (final line in data?['evening'] as List? ?? const []) {
      // ignore: avoid_print
      print('First evening: $line');
    }
  },
);

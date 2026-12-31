import 'package:integration_test/integration_test_driver.dart';

/// Used by `tool/real_journeys.sh`, which waits for these lines.
Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    for (final line in data?['journeys'] as List? ?? const []) {
      // ignore: avoid_print
      print('Real journeys: $line');
    }
  },
);

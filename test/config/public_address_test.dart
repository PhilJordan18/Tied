import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/public_address.dart';

void main() {
  test('an https origin, or plain http on this machine', () {
    for (final address in [
      'https://tied.example',
      'https://tied.example/',
      'http://localhost:8084',
      'http://127.0.0.1:8084',
    ]) {
      expect(parsePublicAddress(address), Uri.parse(address), reason: address);
    }
  });

  test('anything else gives no address, never a guess', () {
    for (final address in [
      '',
      'tied.example',
      'http://tied.example',
      'https://tied.example/app',
      'https://tied.example?x=1',
      'https://tied.example#x',
      'https://someone@tied.example',
      'javascript:alert(1)',
    ]) {
      expect(parsePublicAddress(address), isNull, reason: address);
    }
  });
}

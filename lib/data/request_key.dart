import 'dart:convert';
import 'dart:math';

/// A key for one thing sent: the server records it once, however many times
/// it arrives.
String newRequestKey() {
  final random = Random.secure();
  return base64Url.encode([for (var i = 0; i < 18; i++) random.nextInt(256)]);
}

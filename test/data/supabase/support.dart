import 'dart:convert';

import 'package:http/http.dart' as http;

/// A made-up address: nothing in these tests leaves the machine.
const origin = 'https://tied.example';

/// Where the SDK keeps the session of [origin] on the device.
const storageKey = 'sb-tied-auth-token';

String _part(Map<String, Object?> json) =>
    base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

/// What the auth server returns for a signed-in member. The access token is
/// not signed: the device only reads its expiry.
Map<String, Object?> sessionJson(
  String memberId, {
  Duration expiresIn = const Duration(hours: 1),
  Object? language,
}) {
  final expiry = DateTime.now().add(expiresIn).millisecondsSinceEpoch ~/ 1000;
  final token =
      '${_part({'alg': 'HS256', 'typ': 'JWT'})}.'
      '${_part({'exp': expiry, 'sub': memberId})}.c2ln';
  return {
    'access_token': token,
    'token_type': 'bearer',
    'expires_in': expiresIn.inSeconds,
    'refresh_token': 'refresh-$memberId',
    'user': {
      'id': memberId,
      'aud': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
      'user_metadata': {'language': ?language},
    },
  };
}

http.Response json(int status, Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

/// The answer of the auth server to a refusal.
http.Response refusal(int status, String code) =>
    json(status, {'error_code': code, 'msg': code});

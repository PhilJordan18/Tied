import 'dart:convert';

enum SupabaseConfigState { absent, incomplete, invalid, ready }

class SupabaseConfig {
  const SupabaseConfig({required this.url, required this.publishableKey});

  static const fromEnvironment = SupabaseConfig(
    url: String.fromEnvironment('SUPABASE_URL'),
    publishableKey: String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
  );

  final String url;
  final String publishableKey;

  SupabaseConfigState get state {
    if (url.isEmpty && publishableKey.isEmpty) {
      return SupabaseConfigState.absent;
    }
    if (url.isEmpty || publishableKey.isEmpty) {
      return SupabaseConfigState.incomplete;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        !_allowsScheme(uri) ||
        !_isPublicKey(publishableKey)) {
      return SupabaseConfigState.invalid;
    }
    return SupabaseConfigState.ready;
  }

  bool _allowsScheme(Uri uri) {
    return uri.scheme == 'https' ||
        (uri.scheme == 'http' &&
            const {
              '127.0.0.1',
              'localhost',
              '::1',
              '10.0.2.2',
            }.contains(uri.host));
  }

  bool _isPublicKey(String key) {
    if (RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(key)) {
      return true;
    }
    final segments = key.split('.');
    final validSegment = RegExp(r'^[A-Za-z0-9_-]+$');
    if (segments.length != 3 ||
        segments.any((segment) => !validSegment.hasMatch(segment))) {
      return false;
    }
    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(segments[1]))),
      );
      return payload is Map<String, dynamic> && payload['role'] == 'anon';
    } on FormatException {
      return false;
    }
  }
}

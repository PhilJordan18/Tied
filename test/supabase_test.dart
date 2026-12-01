import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tied/config/supabase_config.dart';
import 'package:tied/services/supabase_probe.dart';

void main() {
  const origin = 'http://127.0.0.1:54321';
  const key = 'sb_publishable_example';
  const config = SupabaseConfig(url: origin, publishableKey: key);

  test('classifies missing and incomplete configuration', () {
    expect(
      const SupabaseConfig(url: '', publishableKey: '').state,
      SupabaseConfigState.absent,
    );
    expect(
      const SupabaseConfig(url: origin, publishableKey: '').state,
      SupabaseConfigState.incomplete,
    );
  });

  test('rejects unsafe URLs and accepts local and hosted origins', () {
    for (final url in [
      'not a URL',
      'http://example.com',
      'https://user@example.com',
      'https://example.com/path',
      'https://example.com/?key=value',
      'https://example.com/#fragment',
    ]) {
      expect(
        SupabaseConfig(url: url, publishableKey: key).state,
        SupabaseConfigState.invalid,
      );
    }
    expect(config.state, SupabaseConfigState.ready);
    expect(
      const SupabaseConfig(
        url: 'https://example.com',
        publishableKey: key,
      ).state,
      SupabaseConfigState.ready,
    );
  });

  test('accepts only public key formats', () {
    String jwt(String role) {
      final payload = base64Url.encode(utf8.encode(jsonEncode({'role': role})));
      return 'header.${payload.replaceAll('=', '')}.signature';
    }

    expect(
      SupabaseConfig(url: origin, publishableKey: jwt('anon')).state,
      SupabaseConfigState.ready,
    );
    for (final invalid in [
      'sb_secret_example',
      jwt('service_role'),
      'invalid',
    ]) {
      expect(
        SupabaseConfig(url: origin, publishableKey: invalid).state,
        SupabaseConfigState.invalid,
      );
    }
  });

  for (final status in [200, 401, 302]) {
    test('reports HTTP $status without returning response contents', () async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url, Uri.parse('$origin/auth/v1/settings'));
        expect(request.headers['apikey'], key);
        expect(request.followRedirects, isFalse);
        return http.Response('response contents', status);
      });
      addTearDown(client.close);
      expect(
        await probeSupabase(config, client),
        'Supabase probe $origin: HTTP $status',
      );
    });
  }

  test('reports a timeout', () async {
    final pending = Completer<http.Response>();
    final client = MockClient((_) => pending.future);
    addTearDown(client.close);
    expect(
      await probeSupabase(config, client, timeout: Duration.zero),
      'Supabase probe $origin: timed out',
    );
    pending.complete(http.Response('', 200));
  });

  test('does not disclose transport exception details', () async {
    final client = MockClient((_) async {
      throw http.ClientException('Connection refused: $key');
    });
    addTearDown(client.close);
    expect(
      await probeSupabase(config, client),
      'Supabase probe $origin: request failed',
    );
  });

  test('does not send a request for an invalid key', () async {
    final client = MockClient(
      (_) async => throw StateError('Unexpected request'),
    );
    addTearDown(client.close);
    expect(
      await probeSupabase(
        const SupabaseConfig(url: origin, publishableKey: 'sb_secret_example'),
        client,
      ),
      'Supabase probe skipped (invalid project URL or public key).',
    );
  });
}

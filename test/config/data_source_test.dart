import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/config/supabase_config.dart';

/// Decision record 0004: the rule for `TIED_DATA_SOURCE`, one row per case.
void main() {
  const debug = true;
  const release = false; // every non-debug build, profile included

  DataSource resolve(String value, bool debugBuild, SupabaseConfigState state) {
    return resolveDataSource(
      rawValue: value,
      debugBuild: debugBuild,
      supabaseState: state,
    );
  }

  Matcher refuses(String part) => throwsA(
    isA<DataSourceConfigurationError>().having(
      (error) => error.message,
      'message',
      contains(part),
    ),
  );

  group('absent', () {
    test('a debug build or a test uses fixtures, whatever Supabase is', () {
      for (final state in SupabaseConfigState.values) {
        expect(resolve('', debug, state), DataSource.fixtures);
      }
    });

    test('any other build stops, whatever Supabase is', () {
      for (final state in SupabaseConfigState.values) {
        expect(
          () => resolve('', release, state),
          refuses('TIED_DATA_SOURCE is not set'),
        );
      }
    });
  });

  test('fixtures is accepted in every build, whatever Supabase is', () {
    for (final debugBuild in [debug, release]) {
      for (final state in SupabaseConfigState.values) {
        expect(resolve('fixtures', debugBuild, state), DataSource.fixtures);
      }
    }
  });

  group('supabase', () {
    test('is accepted in every build with a ready configuration', () {
      for (final debugBuild in [debug, release]) {
        expect(
          resolve('supabase', debugBuild, SupabaseConfigState.ready),
          DataSource.supabase,
        );
      }
    });

    test('stops in every build when the configuration is absent, incomplete '
        'or invalid, and names its state', () {
      for (final debugBuild in [debug, release]) {
        for (final state in [
          SupabaseConfigState.absent,
          SupabaseConfigState.incomplete,
          SupabaseConfigState.invalid,
        ]) {
          expect(
            () => resolve('supabase', debugBuild, state),
            refuses('the Supabase configuration is ${state.name}'),
          );
        }
      }
    });
  });

  test('an unknown value stops in every build and is named: no fallback', () {
    for (final value in ['nope', 'Fixtures', ' fixtures', 'SUPABASE', 'true']) {
      for (final debugBuild in [debug, release]) {
        for (final state in SupabaseConfigState.values) {
          expect(
            () => resolve(value, debugBuild, state),
            refuses('"$value", which is not a known value'),
          );
        }
      }
    }
  });

  test('the message says how to pass the value', () {
    expect(
      () => resolve('', release, SupabaseConfigState.absent),
      refuses('--dart-define=TIED_DATA_SOURCE=<value>'),
    );
    expect(
      const DataSourceConfigurationError('x').toString(),
      'DataSourceConfigurationError: x',
    );
  });

  // The value really comes from the build. Run the three ways:
  //   flutter test test/config
  //   flutter test --dart-define=TIED_DATA_SOURCE=supabase test/config
  //   flutter test --dart-define=TIED_DATA_SOURCE=nope test/config
  test('the value of this run is read from the build', () {
    const raw = String.fromEnvironment(dataSourceVariable);
    const supabase = SupabaseConfig.fromEnvironment;
    switch (raw) {
      case '' || 'fixtures':
        expect(dataSourceFromEnvironment(), DataSource.fixtures);
      case 'supabase' when supabase.state == SupabaseConfigState.ready:
        expect(dataSourceFromEnvironment(), DataSource.supabase);
      default:
        expect(
          dataSourceFromEnvironment,
          throwsA(isA<DataSourceConfigurationError>()),
        );
    }
  });
}

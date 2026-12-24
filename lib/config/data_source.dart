import 'package:flutter/foundation.dart';

import 'supabase_config.dart';

/// Where the repositories of `lib/data/` take their data from.
enum DataSource { fixtures, supabase }

/// The name of the build-time value, as in decision record 0004.
const dataSourceVariable = 'TIED_DATA_SOURCE';

/// `TIED_DATA_SOURCE` is absent, unknown, or asks for Supabase without a
/// usable Supabase configuration. Start-up must stop: there is no fallback.
class DataSourceConfigurationError implements Exception {
  const DataSourceConfigurationError(this.message);

  final String message;

  @override
  String toString() => 'DataSourceConfigurationError: $message';
}

const _howToPass =
    'Pass it with --dart-define=$dataSourceVariable=<value> or in the file '
    'given to --dart-define-from-file. Accepted values: fixtures, supabase.';

/// The rule of decision record 0004, as a pure function.
///
/// [debugBuild] is true for a debug build and for tests. Every other build
/// (release, and profile too) needs an explicit value.
DataSource resolveDataSource({
  required String rawValue,
  required bool debugBuild,
  required SupabaseConfigState supabaseState,
}) {
  switch (rawValue) {
    case '':
      if (debugBuild) return DataSource.fixtures;
      throw const DataSourceConfigurationError(
        '$dataSourceVariable is not set. Only a debug build may leave it '
        'out. $_howToPass',
      );
    case 'fixtures':
      return DataSource.fixtures;
    case 'supabase':
      if (supabaseState == SupabaseConfigState.ready) {
        return DataSource.supabase;
      }
      throw DataSourceConfigurationError(
        '$dataSourceVariable is "supabase" but the Supabase configuration '
        'is ${supabaseState.name}. Set SUPABASE_URL and '
        'SUPABASE_PUBLISHABLE_KEY (see config/supabase.example.json).',
      );
    default:
      throw DataSourceConfigurationError(
        '$dataSourceVariable is "$rawValue", which is not a known value. '
        '$_howToPass',
      );
  }
}

/// False in a release build that does not ask for the fixtures. A constant,
/// so that the compiler leaves the sample data out of the published app;
/// `tool/ci/web_publication.py` checks that it did.
const fixturesInBuild =
    !kReleaseMode || String.fromEnvironment(dataSourceVariable) == 'fixtures';

/// What stands in for a fixture where [fixturesInBuild] is false. Not
/// reached: such a build is on Supabase, or does not start.
Never noFixtures() => throw const DataSourceConfigurationError(
  'This build contains no fixtures.',
);

/// The data source of this build. The only place that reads the value.
DataSource dataSourceFromEnvironment() => resolveDataSource(
  rawValue: const String.fromEnvironment(dataSourceVariable),
  debugBuild: kDebugMode,
  supabaseState: SupabaseConfig.fromEnvironment.state,
);

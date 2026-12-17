import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:tied/config/data_source.dart';
import 'package:tied/data/repository_providers.dart';

/// A container on the given data source, whatever the build says.
ProviderContainer containerOn(
  DataSource source, {
  List<Override> overrides = const [],
}) {
  return ProviderContainer.test(
    overrides: [dataSourceProvider.overrideWithValue(source), ...overrides],
  );
}

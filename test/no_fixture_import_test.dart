import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Acceptance criterion of #7: no screen imports a fixture.
///
/// Wider than screens: no file under `lib/` imports or exports anything of
/// `lib/data/fixtures/`, except the fixtures themselves and the one file
/// that maps the data source to the implementations.
const fixturesFolder = 'lib/data/fixtures/';
const selectionFile = 'lib/data/repository_providers.dart';

final _directive = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

/// The files of `lib/data/fixtures/` that the file at [path] (relative to
/// the repository root, with `/`) imports or exports.
List<String> fixtureImports(String path, String source) {
  final found = <String>[];
  for (final match in _directive.allMatches(source)) {
    final uri = match.group(1)!;
    final String target;
    if (uri.startsWith('package:tied/')) {
      target = 'lib/${uri.substring('package:tied/'.length)}';
    } else if (uri.contains(':')) {
      continue; // dart: or another package
    } else {
      target = Uri.parse(path).resolve(uri).path;
    }
    if (target.startsWith(fixturesFolder)) found.add(target);
  }
  return found;
}

bool mayImportFixtures(String path) =>
    path.startsWith(fixturesFolder) || path == selectionFile;

void main() {
  test('the check finds a fixture import however it is written', () {
    const fixture = 'lib/data/fixtures/fixture_data.dart';
    expect(
      fixtureImports(
        'lib/features/home/home_screen.dart',
        "import '../../data/fixtures/fixture_data.dart';",
      ),
      [fixture],
    );
    expect(
      fixtureImports(
        'lib/app/tied_app.dart',
        "import 'package:tied/data/fixtures/fixture_data.dart' as fx;",
      ),
      [fixture],
    );
    expect(
      fixtureImports(
        'lib/data/catalog_repository.dart',
        "export 'fixtures/fixture_data.dart' show Fx;",
      ),
      [fixture],
    );
    expect(
      fixtureImports(
        'lib/features/home/home_screen.dart',
        "import '../../data/repository_providers.dart';\n"
            "import 'package:flutter_riverpod/flutter_riverpod.dart';\n"
            "import 'dart:async';\n"
            "// import '../../data/fixtures/fixture_data.dart';\n"
            "import 'fixtures_help.dart';",
      ),
      isEmpty,
    );
  });

  test('only the fixtures and the selection file may import them', () {
    expect(mayImportFixtures('lib/data/fixtures/fixture_store.dart'), isTrue);
    expect(mayImportFixtures(selectionFile), isTrue);
    expect(mayImportFixtures('lib/data/catalog_repository.dart'), isFalse);
    expect(mayImportFixtures('lib/main.dart'), isFalse);
    expect(mayImportFixtures('lib/new_folder/anything.dart'), isFalse);
  });

  test('no file under lib/ imports a fixture, except the fixtures and '
      '$selectionFile', () {
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();
    expect(files.length, greaterThan(20), reason: 'lib/ was not read');
    final offences = <String>[];
    var selectionImports = 0;
    for (final file in files) {
      final path = file.path.replaceAll(r'\', '/');
      final imports = fixtureImports(path, file.readAsStringSync());
      if (path == selectionFile) selectionImports = imports.length;
      if (!mayImportFixtures(path)) {
        offences.addAll(imports.map((target) => '$path imports $target'));
      }
    }
    expect(offences, isEmpty, reason: offences.join('\n'));
    expect(selectionImports, greaterThan(0), reason: 'the check sees nothing');
  });
}

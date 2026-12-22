import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Acceptance criterion of #5: no hard-coded colours or text styles in
/// screens. Screens live in `lib/features/` and the shell in `lib/app/` (#4); colours and text styles come
/// from `Theme.of(context)` or `TiedTheme.of(context)`. Adjusting a themed
/// style with `copyWith` is allowed.
final Map<String, RegExp> forbidden = {
  'a colour literal (Color(…), Color.fromARGB(…), Color.fromRGBO(…))': RegExp(
    r'\bColor(\.from(ARGB|RGBO))?\s*\(',
  ),
  'a Material palette colour (Colors.…)': RegExp(r'\bColors\.'),
  'a Cupertino palette colour (CupertinoColors.…)': RegExp(
    r'\bCupertinoColors\.',
  ),
  'a hex colour (0xAARRGGBB or "#RRGGBB")': RegExp(
    r'''0x[0-9A-Fa-f]{6,8}\b|['"]#[0-9A-Fa-f]{6,8}['"]''',
  ),
  'a text style built in place (TextStyle(…))': RegExp(r'\bTextStyle\s*\('),
  'a font family named in place': RegExp(r'\bfontFamily\s*:'),
};

/// The offences found in [source], as "line: rule".
List<String> offences(String source) {
  final found = <String>[];
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final code = lines[i].replaceFirst(RegExp(r'\s*//.*$'), '');
    for (final rule in forbidden.entries) {
      if (rule.value.hasMatch(code)) found.add('${i + 1}: ${rule.key}');
    }
  }
  return found;
}

void main() {
  test('the check finds what it must find', () {
    expect(offences('color: Color(0xFF112233),'), hasLength(2));
    expect(offences('color: Colors.red,'), hasLength(1));
    expect(offences("style: TextStyle(fontSize: 12),"), hasLength(1));
    expect(offences("fontFamily: 'Arial',"), hasLength(1));
    expect(
      offences('final c = const Color.fromARGB(255, 0, 0, 0);'),
      hasLength(1),
    );
    expect(offences('color: scheme.primary, // not Colors.red'), isEmpty);
    expect(
      offences('style: theme.textTheme.bodySmall?.copyWith(height: 1),'),
      isEmpty,
    );
    expect(
      offences('final ColorScheme scheme = Theme.of(context).colorScheme;'),
      isEmpty,
    );
  });

  test('no screen under lib/features/ or lib/app/ hard-codes a colour or a '
      'text style', () {
    final files = [
      for (final directory in ['lib/features', 'lib/app', 'lib/components'])
        ...Directory(directory)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')),
    ];
    expect(
      files.where((f) => f.path.startsWith('lib/features')),
      isNotEmpty,
      reason: 'lib/features/ holds the screens',
    );
    expect(
      files.where((f) => f.path.startsWith('lib/app')),
      isNotEmpty,
      reason: 'lib/app/ holds the shell (#4)',
    );

    final found = <String>[
      for (final file in files)
        for (final offence in offences(file.readAsStringSync()))
          '${file.path}:$offence',
    ];
    expect(
      found,
      isEmpty,
      reason:
          'Take colours and text styles from the theme:\n${found.join('\n')}',
    );
  });
}

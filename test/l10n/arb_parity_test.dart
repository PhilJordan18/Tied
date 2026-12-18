import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Acceptance criterion of #8: a key missing in either language fails.
///
/// `flutter gen-l10n` reports a key that French lacks, and CI fails on that
/// report (`tool/ci/check_l10n.py`). It says nothing of a key that only
/// French has, of placeholders that differ, or of an empty text: this test
/// covers those, in both directions, and runs with `flutter test`.

/// The names used between braces in [message], ICU keywords left out.
Set<String> placeholdersOf(String message) {
  const keywords = {'plural', 'select', 'selectordinal'};
  final names = <String>{};
  // A name is what follows an opening brace, up to a comma or the closing
  // brace: `{count}` or `{count, plural, …}`.
  for (final match in RegExp(
    r'\{\s*([A-Za-z_]\w*)\s*[,}]',
  ).allMatches(message)) {
    final name = match.group(1)!;
    if (!keywords.contains(name)) names.add(name);
  }
  return names;
}

/// What is wrong between the template [en] and its translation [fr], as
/// sentences that name the key. Empty when the two agree.
List<String> arbProblems(Map<String, Object?> en, Map<String, Object?> fr) {
  bool isMessage(String key) => !key.startsWith('@');
  final problems = <String>[];
  final enKeys = en.keys.where(isMessage).toSet();
  final frKeys = fr.keys.where(isMessage).toSet();
  for (final key in enKeys.difference(frKeys)) {
    problems.add('"$key" is missing in French');
  }
  for (final key in frKeys.difference(enKeys)) {
    problems.add('"$key" is missing in English');
  }
  for (final key in enKeys.intersection(frKeys)) {
    final english = en[key];
    final french = fr[key];
    if (english is! String || english.isEmpty) {
      problems.add('"$key" is empty in English');
      continue;
    }
    if (french is! String || french.isEmpty) {
      problems.add('"$key" is empty in French');
      continue;
    }
    final inEnglish = placeholdersOf(english);
    final inFrench = placeholdersOf(french);
    if (inEnglish.difference(inFrench).isNotEmpty ||
        inFrench.difference(inEnglish).isNotEmpty) {
      problems.add(
        '"$key" does not use the same placeholders: '
        'English $inEnglish, French $inFrench',
      );
    }
    final declared =
        ((en['@$key'] as Map<String, Object?>?)?['placeholders']
                as Map<String, Object?>?)
            ?.keys
            .toSet() ??
        const <String>{};
    if (inEnglish.difference(declared).isNotEmpty ||
        declared.difference(inEnglish).isNotEmpty) {
      problems.add(
        '"$key" declares $declared in the template but uses $inEnglish',
      );
    }
  }
  return problems..sort();
}

/// French typography required by docs/design/notes.md: the typographic
/// apostrophe, and a narrow no-break space before ? ! : ;.
List<String> frenchTypographyProblems(Map<String, Object?> fr) {
  final problems = <String>[];
  for (final entry in fr.entries) {
    final value = entry.value;
    if (entry.key.startsWith('@') || value is! String) continue;
    // ICU syntax quotes with a straight apostrophe; none is used here.
    if (value.contains("'")) {
      problems.add('"${entry.key}" has a straight apostrophe');
    }
    if (RegExp(r'[^ \s][?!;]|[^ \s·]:|[  ][?!:;]').hasMatch(value)) {
      problems.add(
        '"${entry.key}" needs a narrow no-break space before ? ! : ;',
      );
    }
  }
  return problems..sort();
}

Map<String, Object?> _read(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;

void main() {
  group('the check finds what it must find', () {
    const en = <String, Object?>{
      '@@locale': 'en',
      'hello': 'Hello {name}',
      '@hello': {
        'placeholders': {
          'name': {'type': 'String'},
        },
      },
      'count': '{n, plural, one{1 item} other{{n} items}}',
      '@count': {
        'placeholders': {
          'n': {'type': 'int'},
        },
      },
    };
    const fr = <String, Object?>{
      '@@locale': 'fr',
      'hello': 'Bonjour {name}',
      'count': '{n, plural, one{1 objet} other{{n} objets}}',
    };

    test('two files that agree', () {
      expect(arbProblems(en, fr), isEmpty);
    });

    test('a key missing in French', () {
      expect(arbProblems(en, {...fr}..remove('hello')), [
        '"hello" is missing in French',
      ]);
    });

    test('a key missing in English', () {
      expect(arbProblems(en, {...fr, 'only': 'Seulement'}), [
        '"only" is missing in English',
      ]);
    });

    test('a placeholder renamed or dropped in one language', () {
      expect(
        arbProblems(en, {...fr, 'hello': 'Bonjour {nom}'}).single,
        contains('"hello" does not use the same placeholders'),
      );
      expect(
        arbProblems(en, {...fr, 'hello': 'Bonjour'}).single,
        contains('"hello" does not use the same placeholders'),
      );
    });

    test('an empty translation', () {
      expect(arbProblems(en, {...fr, 'hello': ''}), [
        '"hello" is empty in French',
      ]);
    });

    test('a placeholder used but not declared in the template', () {
      expect(
        arbProblems({...en}..remove('@hello'), fr).single,
        contains('"hello" declares {} in the template but uses {name}'),
      );
    });

    test('French typography', () {
      expect(
        frenchTypographyProblems(const {
          'a': "Aller à l'accueil",
          'b': 'Vraiment ?',
          'c': 'Actuellement: français',
          'd': 'Reprise · épisode 10',
          'e': 'Actuellement : français',
          'f': 'Aller à l’accueil',
        }),
        [
          '"a" has a straight apostrophe',
          '"b" needs a narrow no-break space before ? ! : ;',
          '"c" needs a narrow no-break space before ? ! : ;',
        ],
      );
    });
  });

  test('app_en.arb and app_fr.arb have the same keys and placeholders', () {
    final problems = arbProblems(
      _read('lib/l10n/app_en.arb'),
      _read('lib/l10n/app_fr.arb'),
    );
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('app_fr.arb follows French typography', () {
    final problems = frenchTypographyProblems(_read('lib/l10n/app_fr.arb'));
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}

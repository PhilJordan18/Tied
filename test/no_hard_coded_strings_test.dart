import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Acceptance criterion of #8: no hard-coded user-visible string in `lib/`.
/// Interface text lives in `lib/l10n/app_en.arb` and `app_fr.arb`.
///
/// This reads the source as text, so it is a heuristic. A string literal is
/// reported when it is given to a text widget or to a label, or when it
/// looks like words rather than like an identifier:
///
/// - the first argument of `Text(…)`, or the value of `label:`, `tooltip:`,
///   `semanticsLabel:`, `hintText:` and the like, when it holds a letter;
/// - two words separated by a space, a word that starts with a capital
///   letter, or any letter or sign outside ASCII.
///
/// It does not see: a text built from pieces that each look like an
/// identifier; a single lower-case word or a single letter given to a
/// widget through a variable; a string that spans several source lines
/// with `'''`. Keys, paths, storage ids and regular expressions are not
/// reported because they do not look like words.
///
/// What is reported and is not interface text goes to
/// `test/no_hard_coded_strings_exceptions.txt`, with its reason. An entry
/// names one literal, or with `*` a whole file or folder; the check then
/// sees nothing there, so `*` is kept for sources that draw no screen.

const exceptionsPath = 'test/no_hard_coded_strings_exceptions.txt';

final _literal = RegExp(
  r'''(?<![A-Za-z0-9_])r?('(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*")''',
);
final _textArgument = RegExp(
  r'''(?:\bText\(\s*|\b(?:label|labelText|semanticsLabel|semanticLabel|tooltip|hint|hintText|helperText|errorText|message|title|subtitle|value)\s*:\s*)$''',
);
final _interpolation = RegExp(r'\$\{[^}]*\}|\$\w+');
final _letter = RegExp(r'[A-Za-zÀ-ÿ]');
final _words = RegExp(r'[A-Za-zÀ-ÿ]{2,}\s+[A-Za-zÀ-ÿ]{2,}');
final _capitalised = RegExp(r'^[A-ZÀ-Ý][a-zà-ÿ]');
final _outsideAscii = RegExp(r'[^\x00-\x7f]');

/// The literals of [source] that look like interface text.
List<String> visibleLiterals(String source) {
  final found = <String>[];
  for (final line in source.split('\n')) {
    final code = line.replaceFirst(RegExp(r'\s*//.*$'), '');
    if (RegExp(r'^\s*(import|export|part)\s').hasMatch(code)) continue;
    for (final match in _literal.allMatches(code)) {
      final quoted = match.group(1)!;
      final text = quoted.substring(1, quoted.length - 1);
      final fixed = text.replaceAll(_interpolation, '');
      final givenToText =
          _textArgument.hasMatch(code.substring(0, match.start)) &&
          _letter.hasMatch(fixed);
      final looksLikeWords =
          _words.hasMatch(fixed) ||
          _capitalised.hasMatch(fixed) ||
          _outsideAscii.hasMatch(fixed);
      if (givenToText || looksLikeWords) found.add(text);
    }
  }
  return found;
}

typedef Allowed = ({String path, String literal, String reason});

List<Allowed> readExceptions(String content) => [
  for (final line in content.split('\n'))
    if (line.trim().isNotEmpty && !line.startsWith('#'))
      () {
        final parts = line.split(' | ');
        return (
          path: parts[0].trim(),
          literal: parts.length > 1 ? parts[1] : '',
          reason: parts.length > 2 ? parts.sublist(2).join(' | ').trim() : '',
        );
      }(),
];

/// What is wrong: literals with no exception, exceptions with no reason and
/// exceptions that match nothing. [sources] maps a path to its content.
List<String> problems(Map<String, String> sources, List<Allowed> exceptions) {
  final found = <String>[];
  final used = <Allowed>{};
  for (final source in sources.entries) {
    for (final literal in visibleLiterals(source.value)) {
      // `*` as the literal covers a whole file, or a folder when the path
      // ends with a slash: for sources that hold no interface text at all.
      final allowed = exceptions.where(
        (e) => e.literal == '*'
            ? (e.path.endsWith('/')
                  ? source.key.startsWith(e.path)
                  : source.key == e.path)
            : e.path == source.key && e.literal == literal,
      );
      if (allowed.isEmpty) {
        found.add('${source.key}: hard-coded text "$literal"');
      } else {
        used.addAll(allowed);
      }
    }
  }
  for (final exception in exceptions) {
    if (exception.reason.isEmpty) {
      found.add('exception without a reason: "${exception.literal}"');
    }
    if (!used.contains(exception)) {
      found.add(
        'exception that matches nothing: '
        '${exception.path} | ${exception.literal}',
      );
    }
  }
  return found;
}

void main() {
  group('the check finds what it must find', () {
    test('text given to a widget or to a label', () {
      expect(visibleLiterals("child: Text('ok'),"), ['ok']);
      expect(visibleLiterals('Text("Bonjour")'), ['Bonjour']);
      expect(visibleLiterals("tooltip: 'fermer',"), ['fermer']);
      expect(visibleLiterals("semanticsLabel: 'profil',"), ['profil']);
      expect(visibleLiterals(r"Text('‹ $destination')"), [r'‹ $destination']);
    });

    test('text that looks like words, wherever it is', () {
      expect(visibleLiterals("final a = 'Cet écran arrive bientôt.';"), [
        'Cet écran arrive bientôt.',
      ]);
      expect(visibleLiterals("return 'Home';"), ['Home']);
      expect(visibleLiterals("const x = 'coming soon';"), ['coming soon']);
      expect(visibleLiterals("const x = 'Découvrir';"), ['Découvrir']);
    });

    test('identifiers, paths, keys and comments are left alone', () {
      expect(visibleLiterals("import 'package:tied/Some File.dart';"), isEmpty);
      expect(visibleLiterals("key: const ValueKey('nav-home'),"), isEmpty);
      expect(visibleLiterals("static const path = '/my-list';"), isEmpty);
      expect(
        visibleLiterals("const key = 'tied.interface_language';"),
        isEmpty,
      );
      expect(visibleLiterals("debugLabel: 'nav-\$id',"), isEmpty);
      expect(visibleLiterals("RegExp(r'^[A-Za-z0-9_-]+\$')"), isEmpty);
      expect(visibleLiterals("x = 1; // says 'Hello there'"), isEmpty);
      expect(visibleLiterals(r"Text('$count')"), isEmpty);
      expect(visibleLiterals('Text(labels.shellHome)'), isEmpty);
    });

    test('a planted string is reported with its file', () {
      expect(
        problems({'lib/a.dart': "Text('Salut tout le monde')"}, const []),
        ['lib/a.dart: hard-coded text "Salut tout le monde"'],
      );
    });

    test('an exception needs the same file, a reason and a match', () {
      const source = {'lib/a.dart': "print('Probe timed out');"};
      expect(
        problems(
          source,
          readExceptions('lib/a.dart | Probe timed out | Debug only.'),
        ),
        isEmpty,
      );
      expect(problems(source, readExceptions('lib/a.dart | Probe timed out')), [
        'exception without a reason: "Probe timed out"',
      ]);
      expect(
        problems(
          source,
          readExceptions(
            'lib/a.dart | Probe timed out | Debug only.\n'
            'lib/b.dart | Probe timed out | Elsewhere.',
          ),
        ),
        ['exception that matches nothing: lib/b.dart | Probe timed out'],
      );
      // A whole file, or a folder.
      const data = {'lib/data/fixtures/a.dart': "name: 'Les Corbeaux',"};
      expect(
        problems(data, readExceptions('lib/data/fixtures/ | * | Sample data.')),
        isEmpty,
      );
      expect(
        problems(
          data,
          readExceptions('lib/data/fixtures/a.dart | * | Sample data.'),
        ),
        isEmpty,
      );
      expect(problems(data, readExceptions('lib/data/ | *')), [
        'exception without a reason: "*"',
      ]);
      expect(
        problems(data, readExceptions('lib/other/ | * | Nothing there.')),
        hasLength(2),
      );
    });
  });

  test('no hard-coded interface text in lib/', () {
    final sources = {
      for (final file
          in Directory('lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))
              // Generated from the ARB files: it holds every translation.
              .where((f) => !f.path.contains('lib/l10n/app_localizations')))
        file.path.replaceAll(r'\', '/'): file.readAsStringSync(),
    };
    expect(sources, isNotEmpty);
    final found = problems(
      sources,
      readExceptions(File(exceptionsPath).readAsStringSync()),
    );
    expect(found, isEmpty, reason: found.join('\n'));
  });
}

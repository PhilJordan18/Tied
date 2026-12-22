import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/profile_repository.dart';

void main() {
  test('a name is trimmed and its inner blanks become one space', () {
    expect(cleanDisplayName('  Noah  '), 'Noah');
    expect(cleanDisplayName('Jean\n\t Luc'), 'Jean Luc');
    expect(cleanDisplayName('\u200BNoah\u3000'), 'Noah');
    expect(cleanDisplayName('Zoé 🎬'), 'Zoé 🎬');
    expect(
      cleanDisplayName('👨‍👩‍👧'),
      '👨‍👩‍👧',
      reason: 'its joiners stay',
    );
  });

  test('nothing visible is not a name, as on the server (#73)', () {
    for (final blank in [
      '',
      '   ',
      '\n\r\n',
      '\u00A0',
      '\u200B\u200D',
      '\u2800',
      '\u3164',
      '\uFE0F',
      '\uFFFC',
      '\u{E0001}\u{E0041}',
      '\u{E0100}',
    ]) {
      expect(cleanDisplayName(blank), isNull, reason: '${blank.runes}');
    }
  });
}

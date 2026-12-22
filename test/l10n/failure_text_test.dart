import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/l10n/failure_text.dart';

/// Second acceptance criterion of #76: each error type has its copy.
void main() {
  for (final locale in const [Locale('en'), Locale('fr')]) {
    final labels = lookupAppLocalizations(locale);

    test('$locale: each kind has its own text, without developer words', () {
      final texts = {
        for (final kind in FailureKind.values)
          failureText(labels, DataFailure(kind, 'HTTP 500 at x')),
      };
      expect(texts, hasLength(FailureKind.values.length));
      for (final text in texts) {
        expect(text.trim(), isNotEmpty);
        expect(
          text,
          isNot(matches(RegExp('Exception|Failure|Error|HTTP|null'))),
        );
      }
    });

    test('$locale: an error of another type reads as unexpected', () {
      expect(
        failureText(labels, StateError('secret detail')),
        labels.errorUnexpected,
      );
    });
  }

  test('the two languages differ', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final fr = lookupAppLocalizations(const Locale('fr'));
    for (final kind in FailureKind.values) {
      final failure = DataFailure(kind);
      expect(failureText(en, failure), isNot(failureText(fr, failure)));
    }
  });
}

# Interface text

Every string a person can read or hear comes from `app_en.arb` (the template, American English) and `app_fr.arb`. Decision: [0002](../../docs/decisions/0002-localisation.md).

## Adding a string

1. Add the key to **both** files. In `app_en.arb`, add its `@key` entry with a description for the translator and the type of each placeholder.
2. Run `flutter pub get` (or `flutter gen-l10n`): the Dart code in this folder is generated and is not committed.
3. Read it with `AppLocalizations.of(context)`.

## Rules

- **Keys** start with the feature that owns them (`shell…`, `appearance…`, `language…`). Shared vocabulary from [product.md](../../docs/product.md) starts with `vocab`.
- **Sentence case** in the files. Uppercase is applied when the text is drawn, and the screen-reader label keeps the sentence case.
- **French**: typographic apostrophe (’), and a narrow no-break space (U+202F) before `? ! : ;` and inside « ».
- **Numbers of episodes**: use `episode_format.dart` (`episodeNumbers`, `episodeSpan`, `listOf`) rather than building a range or a list by hand. French writes "6 à 9", English "6–9".
- **Spoken ranges**: "6–9" has no reliable spoken form in English. The first screen that draws a range gives it a `semanticsLabel` from a spoken key ("6 to 9"); none exists yet because no screen draws one.
- **A language is named in itself** ("Français", "English") whatever the interface language.
- The interface language is its own setting. Nothing here reads or writes a country, an audio language or a subtitle language.

## What checks this

| Check | Fails when |
|---|---|
| `test/l10n/arb_parity_test.dart` | a key is in one file only, placeholders differ, a text is empty, French typography is off |
| `test/no_hard_coded_strings_test.dart` | a literal in `lib/` looks like interface text and is not listed, with a reason, in `test/no_hard_coded_strings_exceptions.txt` |
| CI, `flutter gen-l10n` then `tool/ci/check_l10n.py` | French lacks a key of the template |

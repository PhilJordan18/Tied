# 0002 — Localisation: `gen_l10n` and ARB files

**Status:** Proposed in the pull request of [#70](https://github.com/PhilJordan18/Tied/issues/70); Philippe's merge is the acceptance.
**Used first by:** [#8](https://github.com/PhilJordan18/Tied/issues/8).

## Context

Tied is bilingual, French and English, from the first screen. Copy includes counts and ranges (“4 episodes to catch up”, “episodes 6–9”). A missing translation must be caught before a person sees it. The interface language is its own setting: it does not follow the country, the audio language or the subtitle language.

## Options

| Option | Verdict |
|---|---|
| `flutter_localizations` + `gen_l10n` + ARB (SDK tooling, `intl` 0.20.3) | Retained |
| `easy_localization` | Not retained: strings looked up by key at run time, no compile-time check |
| `slang` | Not retained: sound, but a third-party generator where the SDK tool is enough |

## Decision

Use `gen_l10n` with one ARB file per language in `lib/l10n/`: `app_en.arb` is the template, `app_fr.arb` must be complete. Configuration in `l10n.yaml`:

```yaml
arb-dir: lib/l10n
template-arb-file: app_en.arb
output-localization-file: app_localizations.dart
nullable-getter: false
untranslated-messages-file: l10n_untranslated.json
```

with `generate: true` under `flutter:` in `pubspec.yaml`. The interface locale is application state passed to the app widget; no value means “follow the device”.

## What was verified

Common evidence is in the [index](README.md). Specific to localisation:

| Claim | How | Result |
|---|---|---|
| Plurals and ranges in both languages | Widget tests in `en` and `fr` on a plural message and a two-placeholder message | Passed |
| Material's own strings follow the locale | Widget test: `MaterialLocalizations.of(context).cancelButtonLabel` in `fr` | `Annuler` |
| The locale can be forced independently of the device | The tests set it through a provider override | Passed |
| Generated code is produced without a manual step | Deleted the generated files, ran `flutter pub get` | Regenerated in `lib/l10n/` |
| A key missing in French | Added a key to `app_en.arb` only, ran `flutter gen-l10n` | **Exit code 0.** The key is listed in `l10n_untranslated.json` as `{"fr": ["onlyInEnglish"]}`; at run time French would show the English text |

Two findings change how #8 must set this up on Flutter 3.50 with `material_ui`:

1. **Do not use the generated `AppLocalizations.localizationsDelegates`.** It refers to `GlobalMaterialLocalizations` and `GlobalCupertinoLocalizations` from `flutter_localizations`, both deprecated since 3.47 in favour of `material_ui` and `cupertino_ui`. `flutter analyze` reports them and fails. List the delegates by hand: `AppLocalizations.delegate`, `GlobalMaterialLocalizations.delegate` from `package:material_ui/material_ui.dart`, `GlobalCupertinoLocalizations.delegate` from `package:cupertino_ui/cupertino_ui.dart`, `GlobalWidgetsLocalizations.delegate` from `package:flutter_localizations/flutter_localizations.dart`.
2. **Exclude the generated files from analysis** (`lib/l10n/app_localizations*.dart` in `analysis_options.yaml`), since the deprecated references remain inside them. With both points applied, `flutter analyze` reports no issue.

## Consequences

- **#8** adds `flutter_localizations` (SDK), `intl` and `cupertino_ui` as direct dependencies, `l10n.yaml`, `generate: true`, the ARB files, the delegate list and the analysis exclusion.
- **Generation alone does not fail on a missing key.** #8's check must fail when `l10n_untranslated.json` is anything other than `{}`. That is the check [#75](https://github.com/PhilJordan18/Tied/issues/75) will run.
- Generated Dart files and `l10n_untranslated.json` are not committed (`.gitignore`). `flutter pub get` produces them, so analysis and tests work on a fresh clone.
- The synthetic package (`package:flutter_gen`) no longer exists in this SDK; imports are `package:tied/l10n/app_localizations.dart`.
- Wording, vocabulary and the format of ranges belong to #8 and [docs/product.md](../product.md). The messages used in the spike are examples, not copy.

## Still unknown

- Behaviour on iOS and Android, including the device-language default: not run. #8 carries the check.
- Whether a later `gen_l10n` stops emitting the deprecated references; if it does, both findings above can be dropped.
- Date and number formats beyond plurals.

# Decision records

One record per decision. A record states the context, the options, the decision, its consequences, what was verified and how, and what is still unknown. Open decisions are listed in [../decisions.md](../decisions.md).

| # | Decision | Status | Used first by |
|---|---|---|---|
| [0001](0001-routing.md) | Routing: `go_router` | Proposed | [#4](https://github.com/PhilJordan18/Tied/issues/4), [#9](https://github.com/PhilJordan18/Tied/issues/9) |
| [0002](0002-localisation.md) | Localisation: `gen_l10n` and ARB files | Proposed | [#8](https://github.com/PhilJordan18/Tied/issues/8) |
| [0003](0003-state-management.md) | State management: Riverpod 3, hand-written providers | Proposed | [#7](https://github.com/PhilJordan18/Tied/issues/7) |
| [0004](0004-dependency-injection.md) | Dependency injection and build-time values | Proposed | [#7](https://github.com/PhilJordan18/Tied/issues/7), [#71](https://github.com/PhilJordan18/Tied/issues/71) |
| [0005](0005-catalog-source.md) | Catalog source: TMDB, Wikidata complement, MyAnimeList fallback | Decided on [#29](https://github.com/PhilJordan18/Tied/issues/29) | [#32](https://github.com/PhilJordan18/Tied/issues/32), [#33](https://github.com/PhilJordan18/Tied/issues/33), [#34](https://github.com/PhilJordan18/Tied/issues/34) |
| [0006](0006-regional-availability.md) | Regional availability: TMDB watch providers, three states, verified languages only | Decided on [#30](https://github.com/PhilJordan18/Tied/issues/30) | [#35](https://github.com/PhilJordan18/Tied/issues/35), [#72](https://github.com/PhilJordan18/Tied/issues/72) |
| [0007](0007-catalog-model.md) | Catalog model: Tied ids, works and segments, progress per viewing, room cycles | Decided on [#31](https://github.com/PhilJordan18/Tied/issues/31) | [#72](https://github.com/PhilJordan18/Tied/issues/72), [#49](https://github.com/PhilJordan18/Tied/issues/49), [#52](https://github.com/PhilJordan18/Tied/issues/52) |

**Status.** Records 0001 to 0004 are proposed in the pull request of [#70](https://github.com/PhilJordan18/Tied/issues/70). Philippe's merge of that pull request into `dev` is their acceptance. A later change to a record goes through a pull request labelled `contract`.

## Evidence common to the four records

All four were tested together in one throwaway app, on 2026-12-01, by the agent session of #70, on an Intel Mac (macOS 15.7.9, Flutter 3.50.1, Dart 3.14.0). The app is a local commit (`e737e36`, branch `spike/70-scratch`, from `dev` @ `6ead697`) that is never pushed; its location is given in the hand-off note on #70 so the checks can be replayed until the pull request has its verdict.

| Check | Command | Result |
|---|---|---|
| Resolution | `flutter pub add go_router flutter_riverpod 'flutter_localizations:{"sdk":"flutter"}' intl` | `go_router` 18.1.5, `flutter_riverpod` 3.5.0, `riverpod` 3.5.0; `intl` 0.20.3 and `flutter_localizations` become direct; no conflict with `material_ui` 1.12.0 |
| Static analysis | `flutter analyze` | No issues, once the two points of record 0002 are applied |
| Widget and unit tests | `flutter test` | 9 passed |
| Web build | `flutter build web` | Built |
| Web in a browser | Served locally, opened in the desktop app's built-in browser | See record 0001 |

Not run for any record: iOS and Android (simulator, emulator or device). The first card that adds each package carries that check in its own plan. The browser check is evidence for the spike only; it does not close the web line of [#78](https://github.com/PhilJordan18/Tied/issues/78).

## Shared conventions

These let #4, #7, #8 and #71 work in parallel. They are part of the decision.

### Source layout

```
lib/main.dart          Entry point: bootstrap only (configuration, debug probe, runApp)
lib/app/               Root widget, router, shell
lib/config/            Build-time values, parsed and validated; the only place that reads them
lib/services/          Transport-level clients with no business meaning (the Supabase probe, later the client set-up)
lib/data/              Repository interfaces, their fixture and real implementations
lib/l10n/              ARB files and generated localisations
lib/features/<name>/   Screens of a feature and the providers they own
```

`lib/config/supabase_config.dart` and `lib/services/supabase_probe.dart`, created by #71, are in the right place and do not move. Where the theme and shared components live is left to [#5](https://github.com/PhilJordan18/Tied/issues/5) and [#6](https://github.com/PhilJordan18/Tied/issues/6).

### Shared files

| File | Owner | Rule |
|---|---|---|
| `lib/main.dart` | #71 until it is merged, then #4 | Bootstrap only. See below. |
| `lib/app/` | #4 | #7 needs a `ProviderScope` at the root, #8 needs the localisation delegates and the locale on the app widget: they ask on #4 while #4 is in progress. |
| `pubspec.yaml` | No single owner | Each card adds only the lines of the packages it introduces. `pubspec.lock` is never merged by hand: after a rebase, run `flutter pub get` and commit the result. |
| `analysis_options.yaml`, `.gitignore` | No single owner | Same rule: each card adds its own lines. |

Once the owning card is merged, a card that needs a line in a shared file changes it in its own pull request, labelled `contract`, and says so under *Impact*.

### Entry point: from #71 to #4

#71 is the first card to edit `lib/main.dart`: it calls the debug-only Supabase probe from `main()`. When #4 takes the entry point over:

1. `lib/main.dart` keeps `main()` and nothing else. The root widget moves to `lib/app/`.
2. The probe call stays in `main()`, with the same behaviour: debug builds only, only when both Supabase values are present and valid, never blocking or failing start-up.
3. The tests delivered by #71 pass unchanged. If one has to change, #4 says why in its pull request.
4. No code outside `lib/config/` reads a build-time value.

If #4 is merged first, #71 adds its call to the `main()` that #4 left, under the same four points.

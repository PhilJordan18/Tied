# 0004 — Dependency injection and build-time values

**Status:** Proposed in the pull request of [#70](https://github.com/PhilJordan18/Tied/issues/70); Philippe's merge is the acceptance.
**Used first by:** [#7](https://github.com/PhilJordan18/Tied/issues/7); aligned with [#71](https://github.com/PhilJordan18/Tied/issues/71).

## Context

#7 requires “a single switch between fixtures and real sources” and that no screen imports a fixture. #71 already passes two public values to the client at build time. The two must use one mechanism, and a wrong value must not silently show fixture data to someone who believes they are on real data.

## Options

| Option | Verdict |
|---|---|
| Riverpod providers as the only registry | Retained |
| `get_it` 9.3.0 next to Riverpod | Not retained: a second registry to keep in step and to override in tests |
| Constructor injection only, wired by hand in `main()` | Kept for plain classes; not enough alone, since widgets deep in the tree need the repositories |

## Decision

**Injection.** Each repository is an interface in `lib/data/`, exposed by a provider typed by that interface. Screens and feature providers depend on the interface only. The implementation is chosen in one place, from one value, at the root `ProviderScope`. Plain classes receive their collaborators through their constructor.

**Build-time values.** One mechanism, the one #71 uses: Dart compile-time values, passed with `--dart-define-from-file=config/supabase.<env>.json`.

| Value | Meaning | Owner |
|---|---|---|
| `SUPABASE_URL` | Supabase API origin | #71 |
| `SUPABASE_PUBLISHABLE_KEY` | Public key (locally, the public anon equivalent) | #71 |
| `TIED_DATA_SOURCE` | `fixtures` or `supabase`. Whether it may be absent depends on the build: see below. | #7 |
| `TIED_PUBLIC_ADDRESS` | Origin of the web app, the start of an invitation link. Used on phones only; without it no link is created. | #16 |

Rules:

- Values are read with `String.fromEnvironment` in `lib/config/` only, parsed and validated there. The rest of the app receives typed values.
- `TIED_DATA_SOURCE` lives in the same file as the Supabase values. For a one-off, `--dart-define=TIED_DATA_SOURCE=…` also works.
- **No silent fallback.** An unknown `TIED_DATA_SOURCE` stops start-up with a clear error. So does `supabase` with a missing or invalid Supabase value. This is separate from #71's debug probe, which keeps its own rule (skip with a diagnostic).
- Names: a provider's values keep its prefix (`SUPABASE_`); application-level values start with `TIED_`.
- Only public values. A privileged key is never a build-time value of the client.
- **#71 owns the list**: the example file `config/supabase.example.json` and its documentation in the README. #7 introduces `TIED_DATA_SOURCE` in code and adds it to that example file in its own pull request, labelled `contract`, once #71 is merged.

**`TIED_DATA_SOURCE` by context.** A fresh clone must start offline, and a forgotten configuration must never put fixture data in front of real users. Decided by Philippe on 2026-12-01:

| Context | Rule |
|---|---|
| Local development in debug, and tests | Absent means `fixtures`. No file is needed. |
| `release` build, including one made for a local acceptance | An explicit value is required. `fixtures` is allowed, for a deliberate acceptance on fixtures. |
| Distribution or production hosting | `supabase` is required, with a valid Supabase configuration. An absent or unknown value, or `fixtures`, blocks the publication. |

The app cannot tell a local `release` build from a distributed one, so the third line is a check of the publication procedure, not of the app.

The source layout, the ownership of shared files and the hand-over of the entry point from #71 to #4 are in the [index](README.md#shared-conventions).

## What was verified

Common evidence is in the [index](README.md). Specific to injection:

| Claim | How | Result |
|---|---|---|
| One value selects the implementation behind an interface | Unit test: the repository provider under each value of the data-source provider | Passed: fixture class, then remote class |
| A screen never names an implementation | The spike's screens import the interface and the provider only | By inspection |
| The value comes from the build | `flutter test` with no define, with `--dart-define-from-file=<json>` holding the three values, and with `--dart-define=TIED_DATA_SOURCE=supabase` | Passed in the three cases: `fixtures`, `supabase`, `supabase` |
| An unknown value fails | Unit test on the parser | Throws |

**Shown by the spike:** selection of the implementation by one value, the two ways of passing it, the default to `fixtures` when absent (in tests, which run in debug), and the failure on an unknown value.

**Not shown by the spike, to be implemented and tested:**

| Control | Card |
|---|---|
| A `release` build with `TIED_DATA_SOURCE` absent fails instead of using fixtures | [#7](https://github.com/PhilJordan18/Tied/issues/7) |
| `supabase` with a missing or invalid Supabase value stops start-up | #7 |
| The web publication is blocked unless the value is `supabase` and the Supabase configuration is valid | [#77](https://github.com/PhilJordan18/Tied/issues/77) |
| The same control in the distribution preparation for the other targets | [#85](https://github.com/PhilJordan18/Tied/issues/85) |

The spike's parser defaults to `fixtures` in every build mode; it does not implement the `release` rule.

## Consequences

- **#7** defines the interfaces, the fixtures, the data-source value and the root override, and implements and tests the selection rule for debug and `release` builds; it also adds the check that nothing under `lib/features/` imports a fixture.
- **#77** specifies the control that runs before a web publication; **#85** takes it up in the distribution preparation.
- Supabase-backed repositories arrive later as new classes behind the same interfaces; screens do not change.
- **#71** keeps its paths and names as they are.
- The file name `config/supabase.<env>.json` now also carries one application-level value. If more appear, renaming the file is #71's call, through a `contract` pull request.

## Still unknown

- #71's code was not read: its commit (`b7e611a`) exists only in the infrastructure session's local branch. This record is aligned on #71's approved plan and hand-off note. If the code differs from them on paths or names, #71's names win and this record is corrected.
- Start-up errors on iOS and Android (how a failed configuration is shown): not run.

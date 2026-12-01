# 0003 — State management: Riverpod 3, hand-written providers

**Status:** Proposed in the pull request of [#70](https://github.com/PhilJordan18/Tied/issues/70); Philippe's merge is the acceptance. Philippe confirmed “no code generation to start” with his GO (2026-12-01).
**Used first by:** [#7](https://github.com/PhilJordan18/Tied/issues/7).

## Context

Most Tied screens show remote data that is loading, failed, empty or out of date, then confirm a small action (an episode watched, a vote). Screens are built on fixtures first ([#7](https://github.com/PhilJordan18/Tied/issues/7)) and validated on real data later ([#11](https://github.com/PhilJordan18/Tied/issues/11)), without being rewritten. Tests must be able to replace any source.

## Options

| Option | Verdict |
|---|---|
| `flutter_riverpod` 3.5.0 (2026-11-06) | Retained |
| `flutter_bloc` 9.1.2 | Not retained: sound, but an event class and a state class per interaction is more ceremony than these screens need |
| `provider` 6.1.5+1 | Not retained: last release 2025-08; Riverpod is its successor by the same author |
| `setState` and `InheritedWidget` only | Not retained: no answer for caching asynchronous data or replacing a source in a test |

## Decision

Use `flutter_riverpod` 3, with providers written by hand: `Provider`, `FutureProvider`, `StreamProvider`, and `Notifier` / `AsyncNotifier` with their providers. No `riverpod_generator`, no `build_runner`, in the build or in CI.

- Asynchronous data reaches a screen as an `AsyncValue`; the screen handles loading, error and data explicitly, with the shared state components of [#6](https://github.com/PhilJordan18/Tied/issues/6).
- A provider lives next to what it serves: in `lib/features/<name>/` for a feature, in `lib/data/` for repositories.
- The legacy `StateProvider` and `StateNotifierProvider` are not used.

## What was verified

Common evidence is in the [index](README.md). Specific to state:

| Claim | How | Result |
|---|---|---|
| A screen renders asynchronous data through `AsyncValue` | Widget test on a `FutureProvider` read with `.when` | Passed |
| A source can be replaced for one test | `ProviderScope(overrides: [...overrideWithValue(fake)])` | Passed: the screen shows the fake's data |
| Logic is testable without widgets | `ProviderContainer.test()` reading providers | Passed |
| State outside the widget tree can drive the router | `Notifier<bool>` read by the router's redirect; a change triggers re-evaluation | Passed (record 0001) |

## Consequences

- **#7** adds `flutter_riverpod` and asks #4 for the `ProviderScope` at the root.
- **[#76](https://github.com/PhilJordan18/Tied/issues/76)** has one place to turn transport errors into the errors screens see.
- Every feature test uses the same pattern: a `ProviderContainer` or a `ProviderScope` with overrides.
- Hand-written providers cost a few lines each and give no compile-time help for providers with several parameters. **Reconsider code generation** when parameterised providers become common or their boilerplate is raised in review; that is a new record, and it adds a generation step to CI.

## Still unknown

- Behaviour on iOS and Android: not run. #7 carries the check.
- Caching and refresh policy for real data (how long a list stays fresh, what a failed refresh shows): decided with the first real source.
- Offline behaviour.

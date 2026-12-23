# Data access: errors and retries

The convention of [#76](https://github.com/PhilJordan18/Tied/issues/76). Code: `data_errors.dart`, `retry.dart`, `../l10n/failure_text.dart`.

| Who | Does |
|---|---|
| Repository | Wraps each call in `withRetry`, converts what it catches with `failureFrom` or `failureFromStatus`, and lets out nothing but a `DataFailure` |
| Screen | Handles `DataFailure` by its `kind`; never calls `failureFrom`, never shows `toString()` |
| Text | A title that says what happened to the data, then `failureText(labels, error)` for the cause, then the action of the table below |

## Title and action

- **Title**: `loadErrorTitle` for a read. `errorNotSavedTitle` for a write that carries an idempotency key, or that the server answered with an error. Not for a write without a key that ends in `offline` or `timeout`: nobody knows whether it was saved, so reload the data first. The first card with such a write adds the text for the case where that fails too.

| Kind | Action offered |
|---|---|
| `offline`, `timeout`, `server`, `tooManyRequests`, `unexpected` | Try again (`loadErrorRetry`) |
| `authExpired` | Sign in again |
| `notFound` | A way out, for example back to the rooms |
| `refused` | A write: back to what was entered, kept as it was. A read: a way out |

After a failed read, `AsyncStateView` and `failureAction` (`lib/components/state_views.dart`) apply this table; the screen gives the way out. Philippe accepted it on 2026-12-21 as a deviation from the mock-ups, which show "Try again" everywhere.

## Retry rule

- **8 seconds** for the whole operation, retries included. The screen then shows the error.
- `idempotent: true` only for a read, or a write that carries an idempotency key. It is retried at most twice, after 0.5 s and 2 s, and only for `offline`, `timeout` and `server`.
- **Any other write is attempted once.** If it ends in `offline` or `timeout`, it may still have reached the server. `create_invitation` is one: the page reads the newest link again after a failure, and after each creation, copy or share, because a call that was given up can land later and end the link on screen (#16).
- `tooManyRequests`, `authExpired`, `notFound`, `refused` and `unexpected` are never retried automatically.
- Riverpod's own retry of failed providers is off at the root `ProviderScope` (`noProviderRetry`).
- `stillWanted` (optional) is checked after each pause: once it says no, for a search the person replaced (#33), no further attempt is made and the last error is thrown. The attempt already sent is not cancelled, so the caller ignores both the answer and the error of a replaced operation.

## Adding a transport

A package with its own exception types (the Supabase SDK) gets its rows in `failureFrom`, with a test for each. Do not import `dart:io` there: the web build has none.

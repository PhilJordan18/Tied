# 0001 — Routing: `go_router`

**Status:** Proposed in the pull request of [#70](https://github.com/PhilJordan18/Tied/issues/70); Philippe's merge is the acceptance.
**Used first by:** [#4](https://github.com/PhilJordan18/Tied/issues/4) (shell), then [#9](https://github.com/PhilJordan18/Tied/issues/9) (deep links).

## Context

Tied runs on iOS, Android and web. The web target needs a URL per destination and working back, forward and reload. An invitation link must survive sign-in: open the link, sign in, land on the invitation. The shell switches between a bottom bar and a rail, and a tab must keep its place when the person comes back to it.

## Options

| Option | Verdict |
|---|---|
| `go_router` 18.1.5 (2026-11-30, Flutter team, built on `material_ui`) | Retained |
| `auto_route` 11.2.0 | Not retained: requires code generation and `build_runner` in every build and in CI, for no need we have today |
| Router API used directly | Not retained: we would rewrite what `go_router` provides |
| `beamer` 1.7.0 | Not retained: last release 2024-10 |

## Decision

Use `go_router`, with:

- a `StatefulShellRoute.indexedStack` for the shell, one branch per destination;
- path URLs on web (`usePathUrlStrategy()`), not hash URLs;
- one `redirect` for access rules, which keeps the requested location and returns to it after sign-in.

This record does not name the destinations. #4 says Home, Rooms, Library, Search; the design hand-off on [#3](https://github.com/PhilJordan18/Tied/issues/3) says Home, Rooms, Discover, My list, with the profile behind the avatar. #3 and #4 settle the names and paths.

## What was verified

Common evidence is in the [index](README.md). Specific to routing:

| Claim | How | Result |
|---|---|---|
| A nested location is restored from its URL | Widget test starting at `/a/detail/42` | Passed |
| Each branch keeps its stack and widget state across a tab switch | Widget test: open a detail, tap a counter, switch tab and back | Passed: same detail, same counter |
| The redirect can read application state and return to the requested page | Widget test: open `/invite/abc` signed out, sign in | Passed: sign-in shown, then the invitation |
| Reload on web restores a nested path | `flutter build web`, served by a local static server that answers `index.html` for unknown paths, opened at `/a/detail/42` in a browser | Detail 42 shown, URL unchanged |
| Same, without the fallback | Same build served by a plain static server | HTTP 404 |
| The URL follows navigation; browser back works | In the browser: `/invite/abc` → `/sign-in?from=%2Finvite%2Fabc` → sign in → `/invite/abc`; tab switch `/a` → `/b`, back → `/a` | As expected |

## Consequences

- **#4** adds `go_router` and `flutter_web_plugins` (SDK package, needed as a direct dependency for `usePathUrlStrategy()`; the analyzer reports it otherwise). #4 can build the router without Riverpod: the redirect arrives with sign-in.
- **#9** gets the path scheme and the redirect as the single place for “sign in, then come back”. The requested location travels in a `from` query parameter; #9 must restrict it to in-app paths.
- **[#77](https://github.com/PhilJordan18/Tied/issues/77), web hosting:** the host must answer `index.html` for any path that is not a file, and the app must be served from the root of its origin (or built with a matching `--base-href`). Without that rewrite, a reload or a shared link to anything but `/` fails.
- **Invitation links** ([#77](https://github.com/PhilJordan18/Tied/issues/77), decided by Philippe on 2026-12-22): `/invite#<token>`. A browser sends what follows the `#` to no server, so the token is in no host's log. During sign-in and on the name page it stays after the `#` of the page (`/sign-in?from=%2Finvite#<token>`), never in `from`; any other page drops it. On the web this needs `PathUrlStrategy` with `includeHash`, not `usePathUrlStrategy()`. The checks above used the earlier `/invite/<token>`, which is now an unknown address.
- **The person's own request to join** ([#17](https://github.com/PhilJordan18/Tied/issues/17)): `/rooms/requests/<request id>`. The id is looked for among the requests of the person signed in, so it says nothing to anyone else; once the request no longer waits, the page leads to `/rooms`. The invitation token is never part of it.
- When the redirect depends on application state, the router is created once and told to re-evaluate (`refreshListenable`); it is not rebuilt, or the navigation state is lost.

## Back button on Android

Settled by [#138](https://github.com/PhilJordan18/Tied/issues/138), in `lib/app/system_back.dart`:

- A link received while the app is open replaces the page. Back returns to the page that was on screen, once. Any other navigation, or a change of session, forgets it. It is kept in memory only.
- Otherwise back goes to the parent: Rooms for a room, Profile for its pages, Discover for a title, Home for an invitation or an unknown address. From a destination of the bar, back closes the app.
- Since Android 13 the system closes the app without asking unless the app has said that it handles back. The app says so from one place, because the navigator of a hidden tab also sends an answer.
- iOS and web are unchanged.

## Still unknown

- Behaviour on iOS and Android: not run. #4 carries the simulator or emulator check.
- Universal links and app links: #9.

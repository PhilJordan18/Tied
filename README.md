# Tied

**“What are we watching together, and where do we pick up?”**

Tied organises anime watching alone, as a couple, with family or with friends: discovering titles, deciding what to watch next in a shared room, and tracking where each person and each room resumes. The video itself is watched on an external service.

Out of scope: video streaming, Teleparty-style playback sync, and manual import of platform watch histories.

The product is bilingual (French and English). Repository documentation is in English.

## Status

Built so far: sign-in by e-mail code, rooms, invitations and requests to join, title search and title pages, a room's playlist and the title in progress, confirming a session, room history and its corrections, episodes watched alone, catch-up, My list, Home, notifications, leaving and archiving a room. Work in progress and what is left are on the board.

Three limits to know before reading further:

- **Part of it is hidden by default.** Home, My list, the playlist, sessions, room history, catch-up and episodes watched alone appear only in a build made with `TIED_PLAYLIST=true`. The [build for publication](docs/web-hosting.md) refuses that value.
- **Nothing is distributed.** No store, no public site connected to a server. The state of the shared project `tied-dev` is recorded in [#175](https://github.com/PhilJordan18/Tied/issues/175).
- **Most of it has never run on a physical phone.** What was seen, where and by whom is in each pull request; the first checks are in the [validation record](#validation-record).

- Board: [Tied — Produit & développement](https://github.com/users/PhilJordan18/projects/4)
- Milestones: [M1–M4](https://github.com/PhilJordan18/Tied/milestones)
- Cross-cutting acceptance scenario: [#1](https://github.com/PhilJordan18/Tied/issues/1)

## Stack

| | What | More |
|---|---|---|
| App | Flutter for iOS, Android and web (Dart `^3.14.0`), Material 3, seven appearance modes | [docs/design/](docs/design/handoff.md) |
| State and navigation | Riverpod 3, `go_router` | [Records 0001, 0003, 0004](docs/decisions/README.md) |
| Languages | French and English, `gen_l10n` and ARB files | [Record 0002](docs/decisions/0002-localisation.md) |
| Server | Supabase: Postgres with row-level security, writes through transactional functions, sign-in by e-mail code | [docs/contracts/data.md](docs/contracts/data.md) |
| Catalog | TMDB, called only by Edge Functions in TypeScript (Deno) | [docs/catalog/access-layer.md](docs/catalog/access-layer.md) |
| CI | GitHub Actions; each change runs the jobs of the files it touches | [docs/workflow.md](docs/workflow.md) |

## Layout

```
lib/main.dart            Entry point: configuration, then the app
lib/app/                 Root widget, router, navigation shell
lib/features/            Screens, one folder per feature
lib/components/  lib/theme/   Shared components; colours, type and appearance modes
lib/data/                Repository interfaces, with sample-data and Supabase versions
lib/session/  lib/config/  lib/services/   Who is signed in; build-time values; start-up probe
lib/l10n/                French and English texts
test/                    Unit and widget tests, run without a server
integration_test/        Journeys in the real app, on a disposable Supabase
supabase/                Migrations, Edge Functions, database tests, demo data, e-mail template
config/                  Example of the build-time values; the real files are ignored by git
tool/                    Demo data, first evening, CI and publication checks
android/  ios/  web/     Platform projects
docs/                    Product contracts, design, decisions, workflow, procedures
.github/                 Issue forms and pull request template
AGENTS.md                Rules for agents taking work in this repository
CLAUDE.md                Imports AGENTS.md for Claude Code
.agents/  .codex/  .claude/   Skills and sub-agents for Codex and Claude Code
```

## Run and validate

Requires Flutter 3.50.1 (Dart 3.14.0). From the repository root:

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d chrome      # or an iOS simulator / Android emulator id from `flutter devices`
flutter build web
```

`flutter analyze` and `flutter test` are the validation commands for every change today; they run without Supabase. CI runs the same commands on each pull request, without the golden tests; see the CI policy in [docs/workflow.md](docs/workflow.md).

Changes under `supabase/` start the `supabase` CI job, except `supabase/functions/`, which has its own (`functions`, Deno only). The `supabase` job replays the migrations on the disposable stack and runs the database tests of `supabase/tests/`, then the demo data below, with `tool/ci/supabase_replay.sh`, which also runs on a Mac with Docker. The job reads the Supabase CLI version from this file, so the commands below must keep pinning a single version.

### Supabase environments

| Target | Project API URL | Flutter defines file |
|---|---|---|
| Local | `http://127.0.0.1:54321` | `config/supabase.local.json` |
| Disposable test | `http://127.0.0.1:55321` | `config/supabase.test.json` |
| Shared development | HTTPS project URL from the `tied-dev` dashboard | `config/supabase.dev.json` |

Use Docker with Node 20 or newer. Before starting both stacks, check free space
on the host and in Docker Desktop. Images consume several GiB, and running
both stacks and resetting one requires additional space for container data
and volumes. Check host space with `df -h .` and Docker usage with
`docker system df`.

The CLI publishes local and disposable ports on all interfaces (for
example, `0.0.0.0:54321` and `0.0.0.0:55321`). Use a trusted network or
restrict inbound access with the host firewall before starting either stack.
Run `start` and `status` in a private terminal. Their output can contain API
keys, database credentials and connection URLs. Share only sanitized
results, such as container health, port numbers or the probe's HTTP status.

From the repository root:

```bash
docker info
npx --yes supabase@3.4.0 --version
npx --yes supabase@3.4.0 start
npx --yes supabase@3.4.0 status
```

Copy `config/supabase.example.json` to the appropriate ignored file and set
the URL and publishable key (or legacy anon key). Only the public key belongs
in Flutter. Keep the CLI's key values and database URLs out of shared logs.

The same file carries `TIED_DATA_SOURCE`: `fixtures` (in-memory data, no
server) or `supabase`. A debug run or a test may leave it out and gets
`fixtures`. Every other build (`release`, `profile`) must set it, in the file
or with `--dart-define=TIED_DATA_SOURCE=fixtures`: without it, with an unknown
value, or with `supabase` and no valid Supabase values, the app stops at
start-up and shows why. There is no fallback to fixtures. With `supabase`
the rooms, titles, playlists, lists and sessions come from the server. One
action waits for its server part and stays hidden there: freezing a playlist
([#44](https://github.com/PhilJordan18/Tied/issues/44)).

`TIED_PLAYLIST` set to `true` shows Home, My list, the playlist, sessions, room
history, catch-up and episodes watched alone, with either source. Without it the
app does not offer them.

A web build meant for other people is made only by
`python3 tool/ci/web_publication.py config/supabase.<name>.json`, which refuses
fixtures, a local address, and the Supabase and TMDB keys that must stay secret. It publishes nothing: see
[docs/web-hosting.md](docs/web-hosting.md). For the phone apps, see
[docs/distribution.md](docs/distribution.md).

`TIED_PUBLIC_ADDRESS` is where people open Tied in a browser, for example
`https://tied.example`: the start of an invitation link made on a phone.
HTTPS, or plain HTTP on this machine only. Without it a phone creates no link
and says so; the web app uses its own address and ignores the value.

Sign-in is a code sent by e-mail and typed in the app. On the local stack no
e-mail leaves the machine: read the code in the mail catcher at
`http://127.0.0.1:54324` (55324 on the disposable stack). The local e-mail is
`supabase/templates/sign_in_code.html`; the hosted ones are set in the
dashboard. An e-mail asked for just after `start` may still carry the default
link: ask for another code. A new address is confirmed by its code only: a stack started
before this setting (#239) needs a `stop`, without `--no-backup`, then a `start`; its data
stays. With `fixtures` the sample member is signed in from
the start; add `--dart-define=TIED_START_SIGNED_OUT=true` to a debug run to
see the sign-in page, where any address and the code `12345678` are accepted,
then the page that asks for a display name.

The app sends the interface language with the request, and Auth keeps it on the
account as `language` when the account is created. Once the person is signed in, the app
updates it when it opens, at sign-in and when the language is changed: the account has the
language shown, `fr` or `en`. The e-mail is in English when it is
exactly `en`, in French for anything else. The same condition is in the subject, in
`supabase/config.jsonc`. On a hosted project, copy the subject and the text to the
dashboard by hand, for both *Confirm signup* and *Magic link*. To check both languages on
the disposable stack, by hand: `supabase/tests/sign_in_email.py` (the command is at the
top of the file).

```bash
flutter devices
flutter run -d <simulator-id> --dart-define-from-file=config/supabase.local.json
```

Use loopback on the iOS simulator and `10.0.2.2` on the standard Android
emulator. Without defines, the app starts offline. With valid defines, a debug
launch logs the origin and HTTP result for `GET /auth/v1/settings`.
Expect HTTP 200 while local Supabase is running. Run
`npx --yes supabase@3.4.0 stop --project-id tied-local` and relaunch to observe
the connection failure.

### Disposable database reset

Check that `tied-test` and its ports are free before starting. From the
repository root:

```bash
tied_test_dir=$(mktemp -d)
mkdir "$tied_test_dir/supabase"
cp -R supabase/migrations supabase/templates "$tied_test_dir/supabase/"
cp supabase/config.test.jsonc "$tied_test_dir/supabase/config.jsonc"
npx --yes supabase@3.4.0 --workdir "$tied_test_dir" start
npx --yes supabase@3.4.0 --workdir "$tied_test_dir" status
docker ps --filter name=tied-test --format '{{.Names}} {{.Ports}}'
```

Check the temporary path, the project ID `tied-test`, ports 55321/55322,
the matching containers and that there is no linked remote. The reset
discards the disposable database state. It must leave the regular local
stack untouched.

```bash
npx --yes supabase@3.4.0 --workdir "$tied_test_dir" db reset
npx --yes supabase@3.4.0 --workdir "$tied_test_dir" stop --project-id tied-test --no-backup
```

With CLI 3.4.0, bare `db reset` targets the local stack. Apply the same
identity checks before resetting a fresh and disposable `tied-local` stack
(ports 54321/54322). Shared development is read-only for #71. Philippe controls
hosted deployment.

Migration files use UTC `YYYYMMDDHHMMSS_description.sql` with a snake_case
description. The first migration records a baseline without creating objects.

### Demo data

`tool/demo_seed.sh` fills a **local** stack with people, rooms and history
([#74](https://github.com/PhilJordan18/Tied/issues/74)). With the disposable
stack started as above:

```bash
tool/demo_seed.sh tied-test
flutter run -d <simulator-id> --dart-define-from-file=config/supabase.test.json --dart-define=TIED_PLAYLIST=true
```

`config/supabase.test.json` must have `TIED_DATA_SOURCE` set to `supabase`.

| Sign in as | What they see |
|---|---|
| `lina@example.test` | *Les Corbeaux* with Noah and Phil, at step S1 of [#1](https://github.com/PhilJordan18/Tied/issues/1), which she created: Sami asks to join. *Nous deux* with Phil |
| `noah@example.test` | *Les Corbeaux* only |
| `phil@example.test` | Both rooms; he created *Nous deux*, and once watched all of *Haikyu!!* alone |
| `sami@example.test` | A request waiting for an answer |
| `zoe@example.test` | Nothing yet |

There is no password: ask for a code, then read it in the mail catcher
(`http://127.0.0.1:55324`, or 54324 on the regular stack). These accounts exist
only where the command was run, and it can only name a stack of this machine.

The command adds and never deletes; a second run is refused. To start again,
reset the disposable stack as above, then run it again. **On `tied-local`,
`db reset` erases everything you keep there**: the command also accepts
`tied-local`, but prefer the disposable stack.

The data is in `supabase/demo/`, not in `supabase/seed.sql`, which the CLI plays
by itself. `supabase/demo/check.sql` says what it must leave, and CI checks it.
A migration that changes a function used there updates it in the same PR.

### A first complete evening

`tool/first_evening.sh` plays the first evening of two people in the real app
([#79](https://github.com/PhilJordan18/Tied/issues/79)): sign-in by code, room,
invitation, playlist, session of episodes 1 to 3, and the resume point after the app
is opened again. It needs Docker, takes several minutes and is not run by CI.

```bash
tool/first_evening.sh ios
CHROMEDRIVER=<path> CHROME=<path> tool/first_evening.sh web
```

`ios` creates a simulator and deletes it. `web` needs Chromium or Chrome and the
`chromedriver` of the same version; without the two variables, those that the machine
finds are used.

The command starts the disposable stack itself, fills it with the demo data and
removes it, also after a failure. It stops at once if `tied-test` is already there,
and never touches `tied-local`. When a step fails, its name and the words on screen
are printed.

It launches the app three times on the same device storage: what the second and third
launches show comes from the kept session. Search is not driven, since it needs a
TMDB token: titles are opened by their address.

#### Before an iOS release build

`integration_test` is a dev dependency, but Flutter does not leave the plugins of
these out of iOS builds yet
([flutter/flutter#163874](https://github.com/flutter/flutter/issues/163874)). Until it
does, build the release in a throwaway copy without it. The last search stops with an
error if the plugin is in the app: run it on every iOS app that is to be published.

```bash
(
  set -eu
  copy=$(mktemp -d)/tied
  git worktree add --detach "$copy" HEAD
  cd "$copy"
  flutter pub remove integration_test
  flutter build ios --release --no-codesign
  app=build/ios/iphoneos/Runner.app
  # A plugin that is there must be found, or the next search proves nothing.
  grep -rqa SharedPreferencesPlugin "$app"
  if grep -rqa IntegrationTestPlugin "$app"; then
    echo "integration_test is in the app: do not publish it." >&2
    exit 1
  fi
  echo "integration_test is not in $copy/$app"
)
```

This build is not signed and has no values. Remove the copy afterwards with
`git worktree remove --force <copy>`. The Android package has not been checked.

## Validation record

Each line says who ran what, where. A CI runner, a Mac and a physical device are three different kinds of evidence.

| Target | Evidence | By | Environment | SHA |
|---|---|---|---|---|
| Static analysis | `flutter analyze`: no issues | Philippe | Intel Mac, Flutter 3.50.1 | `917f6ab` |
| Unit / widget | `flutter test`: 1 passed | Philippe | Intel Mac, Flutter 3.50.1 | `917f6ab` |
| iOS simulator | App launched on iPhone 16e, iOS 26.3 | Philippe | Intel Mac | `917f6ab` |
| Static analysis | `flutter analyze`: no issues | Agent session (Claude) | macOS 15.7.9 x86_64, Flutter 3.50.1 / Dart 3.14.0 | `917f6ab` |
| Unit / widget | `flutter test`: 1 passed | Agent session (Claude) | same | `917f6ab` |
| Web build | `flutter build web`: built `build/web` (not opened in a browser) | Agent session (Claude) | same | `917f6ab` |
| iOS simulator | Built, launched; a mode chosen in Appearance kept after killing and relaunching; tab change works ([#78](https://github.com/PhilJordan18/Tied/issues/78#issuecomment-7856993126)) | Platform validation session (Claude) | Intel Mac, iPhone 16e, iOS 26.3.1 | `4805fd6`, `dae4014` |
| Web, Chromium engine | Local static server: mode applied at once, kept after reload, focus ring visible with Tab ([#78](https://github.com/PhilJordan18/Tied/issues/78#issuecomment-7825336452)) | Platform validation session (Claude) | Claude desktop built-in browser (Chromium 156) | `4805fd6` |
| Web, Safari | Same journey: pass ([#78](https://github.com/PhilJordan18/Tied/issues/78#issuecomment-7825612203)) | Philippe | Safari 27.2, Intel Mac | `4805fd6` |
| Web, Brave | Mode applied at once; interface in French from the browser language | Philippe | Brave 1.101.66 (Chromium 159) | `4805fd6` |
| Web, Chrome | Not run: Chrome not installed; Philippe decided Safari plus a Chromium-engine browser stand in for it ([#78](https://github.com/PhilJordan18/Tied/issues/78#issuecomment-7825706683)) | — | — | — |
| Android build | `flutter build apk --debug`: pass | Platform validation session (Claude) | Intel Mac, AGP 9.3.1, Gradle 9.5.0, JDK 25 | `dae4014` |
| Android emulator | Home shown and tabs work **with Impeller turned off only** (diagnostic launch flag); with Impeller, the default, no frame: the emulator's graphics emulation fails on this Mac (`Failed to find ColorBuffer`, also without Tied running). Impeller on Android not verified ([#78](https://github.com/PhilJordan18/Tied/issues/78#issuecomment-7856993126)) | Platform validation session (Claude) | Intel Mac, emulator 37.3.10, API 36 x86_64 | `dae4014` |
| Physical iPhone | Release build signed with the project's development team (no paid account bought); launched after the developer profile was trusted on the phone; mode and language kept after closing and reopening ([#78](https://github.com/PhilJordan18/Tied/issues/78#issuecomment-7931361247)) | Session (build, launch); Philippe (journey on the phone) | iPhone 12, iOS 26.5, USB | `dae4014` |
| Supabase local reset, disposable-stack isolation and live probe | Passed: local and disposable resets, local stack untouched by the disposable reset, probe HTTP 200 then `request failed` with the stack stopped; see the [replay of 2026-12-16](https://github.com/PhilJordan18/Tied/issues/71#issuecomment-7761027750) | QA & Integration session (Claude) | Intel Mac, Docker 29.9.2, Supabase CLI 3.4.0, iPhone 16e simulator (iOS 26.3) | `c18e87e` |
| CI runner | Workflow `ci`: runs recorded in [#90](https://github.com/PhilJordan18/Tied/pull/90); the result of a change is its `ci-ok` check | GitHub Actions | `ubuntu-26.04`, `macos-26-arm64` for iOS | see the run |

Not verified yet: Impeller on Android (no real device here), Chrome itself, a reload on a web path (hosted web, [#77](https://github.com/PhilJordan18/Tied/issues/77)), iPad, Android on a device. Details in [#78](https://github.com/PhilJordan18/Tied/issues/78).

## Working on Tied

- [AGENTS.md](AGENTS.md): the short rules to read before taking an issue.
- [docs/product.md](docs/product.md): vocabulary, shared contracts and the acceptance scenario.
- [docs/workflow.md](docs/workflow.md): board statuses, milestones, branches, PRs, tests and CI policy.
- [docs/decisions.md](docs/decisions.md): decisions recorded and decisions still open. Records, source layout and shared-file ownership: [docs/decisions/](docs/decisions/README.md).
- [docs/procedures/](docs/procedures/): plan an issue before approval; validate a change and hand off evidence.
- [docs/specialists.md](docs/specialists.md): briefs for risk-based specialist reviews.

Card branches start from `dev` and card PRs target `dev`. `main` receives one `dev → main` PR at the end of each milestone, after its global acceptance; Philippe is the only one who merges.

A merge and a distribution are two different events. No build connected to a server is published; a trial site without one was put online on 2026-12-24 ([docs/web-hosting.md](docs/web-hosting.md)).

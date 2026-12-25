# Workflow

The [board](https://github.com/users/PhilJordan18/projects/4), its statuses and the milestones are the reference. [AGENTS.md](../AGENTS.md) is the short version of this page.

## Branches and integration

- `main` is the default branch and only moves at the end of a milestone.
- `dev` is the integration branch. Card branches start from `dev` and card PRs target `dev`.
- At the end of each milestone, after the milestone's global acceptance on `dev`, one `dev → main` PR is opened. Same cadence for every milestone.
- Philippe is the only one who merges, after his review.
- Until the first `dev → main` PR, GitHub does not offer the issue templates in *New issue*, does not prefill PRs with the template, and the repository landing page does not show this documentation: these are read from the default branch. Agents read the rules and copy the PR template from `dev`.

## Statuses

| Status | Meaning |
|---|---|
| Written | The card is written; nobody is analysing it. |
| In Analysis | A session holds the card: analysis in progress, then the plan is published and awaits the QA & Integration verdict and Philippe's GO. |
| Ready for Dev | The plan has a `GO QA` verdict and **Philippe's explicit GO**. Development may still be waiting for a dependency. |
| In Progress | One writer on the card's branch. |
| In Review | PR to `dev` open with its acceptance invitation. QA & Integration gives a verdict on the last SHA; Philippe replays the steps and reviews. Ends with Philippe's merge into `dev`. |
| Done | PR merged into `dev` by Philippe; the merge is what moves the card. QA & Integration then verifies the result on `dev` and records it on the issue; a problem found there is reported on the issue. The issue stays open. |
| Closed | End of the milestone: the `dev → main` PR is merged by Philippe and closes the issue. |

The card's status, not the issue's open or closed state, says where the work stands. Moving a card to “In Analysis” is how a session signals it has taken the card. A blocked card carries the label `blocked` and states the reason, the owner of the blocker and the exit condition.

## QA & Integration verdict

- The verdict is posted on the issue: `GO QA` or `À RÉVISER`, with the reason and the corrections requested.
- After `À RÉVISER`, the plan is revised on the issue and gets a new verdict before Philippe's GO.
- A `GO QA` is not the development GO. Only Philippe gives it, in the conversation.
- On a PR, a verdict applies to the last SHA only. A new push needs a new verdict.

## Milestones

- **M1** — Runnable skeleton, initial data contract, catalog risks and design handoff identified.
- **M2** — A first complete evening for two, from invitation to resume.
- **M3** — Groups, advanced playlist, catch-ups, rewatch, ratings and archives.
- **M4** — Verified regional coverage, cross-platform quality and distribution preparation.

Bilingual copy, accessibility and permissions apply from the first feature they concern; they are not deferred to M4.

## Board fields and labels

Fields: Status, Priority (P0–P3), Domain (the eight workstreams), Kind, Platforms, Estimate (relative: 1, 2, 3, 5), Milestone, Assignees.

Labels: `type:*` (epic, feature, spike, decision, design, chore), `area:*`, `contract`, `scenario:haikyu`, `i18n`, `accessibility`, `blocked`.

Issue kinds: an implementation slice has a testable result; an investigation states its question, sources, effort limit and the decision it enables; a decision names its owner and the only issues it blocks.

## Roles on a piece of work

- **One writer per branch.** Only one agent writes on a branch at a time. A second agent reviews, or works on a different branch.
- **One owner per shared contract.** When several slices touch the same contract or migration, an owner is designated on the issue before work starts. Other slices state what they need; the owner makes the change. Contract changes after merge go through a PR labelled `contract`.
- **Specialists according to risk.** Their briefs are in [specialists.md](specialists.md). An independent, focused review is worth it for permissions and data retention; accessibility and native builds get a specialist pass when the change can affect them. A documentation change needs none. The reviewer keeps their own evidence.

## From issue to merge

1. Move the card to “In Analysis”. Read the card, its parent, its dependencies and the decisions that concern it. Publish the plan on the issue: [procedures/plan-an-issue.md](procedures/plan-an-issue.md).
2. Give the link to QA & Integration and wait for its verdict on the issue, then for Philippe's explicit GO in the conversation. The card moves to “Ready for Dev”.
3. Branch from `dev`: `feat|fix|chore|docs|spike/<issue>-<slug>`, one main issue per branch, one writer. The card moves to “In Progress”.
4. Implement within the approved scope. If the scope changes, or for a significant change to a product rule, security, cost or a contract, go back to the issue before continuing.
5. Validate and hand off: [procedures/validate-and-hand-off.md](procedures/validate-and-hand-off.md).
6. Open the PR to `dev` once the agreed local validations pass; Philippe's GO on the plan authorises it. State the tested SHA, commands, results and checks still pending, and end with an acceptance invitation Philippe can replay. Use `Refs #n`. The card moves to “In Review”.
7. QA & Integration gives its verdict on the last SHA. Philippe reviews and merges into `dev`. The card moves to “Done”.
8. With the card in “Done”, QA & Integration verifies the result on `dev` and records it on the issue. The status does not wait for this check; a problem found is reported on the issue.
9. At the end of the milestone, after the global acceptance, the `dev → main` PR carries the `Closes #n` list. Philippe merges it; the cards move to “Closed”. A merge is not a distribution.

When several cards form one indivisible journey, the plan proposes a grouped acceptance on the epic and states what each card verifies locally.

## Tests

Choose tests by actual risk.

- Business rules: aim initially for 80 % of new or changed lines where the measure is reliable, and test invariants directly (the 6–9 gap, idempotent confirmation, one title in progress).
- Permissions: tested server-side as non-member, member, creator and removed member.
- Destructive tests: only in an identified disposable environment.

## CI policy

Two workflows run on GitHub ([#75](https://github.com/PhilJordan18/Tied/issues/75)). They are proportionate to the change: a job runs only if the files it covers changed.

`.github/workflows/ci.yml` runs on every pull request (opened, new commits, reopened, ready for review), whatever its base, and on every push to `dev` and `main`.

| Change | Job | Checks |
|---|---|---|
| Anything | `changes` | Classifies the changed files; checks that the Flutter version of the workflow equals the one in the README |
| Documentation (`docs/`, `*.md`, `.github/`, agent folders) | `docs` | Relative Markdown links, `tool/check_design_docs.py`. Flutter is not installed |
| Dart logic or UI (everything not listed elsewhere, including a file nobody classified) | `dart` | CI script tests, format, `flutter analyze`, localisation, `flutter test --exclude-tags golden`, `flutter build web` |
| Edge Function (`supabase/functions/`) | `functions` | In the folder of each function, with the Deno version of `supabase/functions/.dvmrc`: format, lint, types of `index.ts`, tests. A function without a test fails |
| Migration or RLS (the rest of `supabase/`) | `supabase` | Migration file names, and a test file if a table is created; then, on the disposable local stack `tied-test`, the migrations apply at start and again after `db reset`, and the applied versions equal the files; last, the pgTAP tests of `supabase/tests/*.sql` and, for what needs two connections, `supabase/tests/two_connections.sh` |
| `android/`, or a change in the set of native Android plugins | `android` | `flutter build apk --debug` on Linux. A change in `android/` also starts `dart`: a script test keeps the sign-in session out of phone backups |
| `ios/`, or a change in the set of native iOS plugins | `ios` | `flutter build ios --debug --no-codesign` on macOS |
| The CI itself (`.github/workflows/`, `.github/actions/`, `tool/ci/`) | `docs`, `dart`, `functions`, `supabase`, `android` | Every Linux check |
| Always | `ci-ok` | The single result of the run |

Rules to read a run:

- **`ci-ok` is the result.** It is red if a job failed, was cancelled or timed out, or if `changes` did not succeed. A skipped job is normal: its files did not change.
- **No run is not a green run.** A pull request in conflict with its base has no merge commit, so GitHub starts nothing and `ci-ok` is absent. Resolve the conflict first.
- **Native plugins.** When `pubspec.lock` changes, `dart` compares the plugins that have native code, per platform, by name and version, between the base and the change. A pure-Dart package starts no native build; a new or upgraded native plugin starts the build of its platform.
- **macOS is never a default.** The `ios` job does not run on a CI change, on a new branch or after a forced push. Those cases run every Linux check only.
- **Native build on demand.** Add the label `ci:ios` or `ci:android` to a pull request: `.github/workflows/native-on-demand.yml` builds that platform at once, and the next pushes to the pull request build it again inside `ci.yml` while the label stays. A red on-demand build does not make `ci-ok` red; read it on its own. Any other label starts a run of that workflow in which every job is skipped.
- **Infrastructure or project.** A native job has two phases. *Environment* installs Flutter and describes the runner: a failure there, or a job that never starts, is infrastructure. *Build* is the single build command: a failure there is the project.
- **Missing translation.** `flutter gen-l10n` exits 0 when a key has no translation; `tool/ci/check_l10n.py` reads its report and fails, naming the locale and the key. Before the localisation is set up ([#8](https://github.com/PhilJordan18/Tied/issues/8)) the step says so and passes.
- **Golden tests.** They carry the tag `golden` and are compared on a Mac only, because fonts render differently on Linux. CI runs `flutter test --exclude-tags golden`; contrast tests are not golden tests and run in CI. On a Mac, plain `flutter test` includes the goldens.
- **Edge Functions.** `tool/ci/functions_check.sh` runs without a secret and gives the tests no permission. A test that needs the network fails, unless the function catches the refusal: the proof that nothing is called is in the tests, which inject the upstream call and count it. A green job says nothing about a deployed function.
- **Each push to `dev` or `main` has its own run**, even when merges follow each other closely. On a pull request, a new push replaces the older run.
- **Migrations.** `tool/ci/supabase_replay.sh` follows the disposable-stack commands of the README, with the Supabase CLI version the README pins, and runs the same way on a Mac with Docker. *Environment* describes the runner. In the replay, a failure that shows an SQL error or a test result is the project; any other failure there (an image that cannot be pulled, a container that does not become healthy) is infrastructure, and the job says which: run it again. The stack is local: no secret, no hosted project. The CLI output is kept out of the log because it prints local keys; on failure it is shown with every value that has the shape of a key or a credential replaced. A green job says the migrations replay from an empty database and the tests that exist pass, not that permissions are right: that depends on what the tests assert ([#73](https://github.com/PhilJordan18/Tied/issues/73)).

The workflows use `pull_request` only, a read-only token and no secret, and pin every action to a commit: a pull request from a fork runs the same checks without access to anything. Expensive triggers (macOS runners, native builds) are justified in the workflow file.

## Evidence

Every claim of validation states SHA, environment, command and result, and who ran it. Runner, Mac and physical-device validations are recorded separately.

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

No workflow exists yet ([#75](https://github.com/PhilJordan18/Tied/issues/75)). Workflows will have to trigger on PRs whose base is `dev`. The intended shape is proportionate to the change:

| Change | Checks |
|---|---|
| Documentation only | None that start Flutter |
| Dart logic or UI | Format, `flutter analyze`, `flutter test`, web build |
| Migration or RLS | Local Supabase reset and permission tests |
| Native plugin or platform folder | Android build; iOS build on demand |

Expensive triggers (macOS runners, native builds) must be justified in the workflow file.

## Evidence

Every claim of validation states SHA, environment, command and result, and who ran it. Runner, Mac and physical-device validations are recorded separately.

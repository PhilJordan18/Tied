# Workflow

The [board](https://github.com/users/PhilJordan18/projects/4), its statuses and the milestones are the reference. [AGENTS.md](../AGENTS.md) is the short version of this page.

## Statuses

| Status | Meaning |
|---|---|
| Backlog | Written, not approved. A well-written card stays here until its plan is approved. |
| Prêt | Scope understood, dependencies identified, **plan explicitly approved by Philippe**. |
| En cours | One owner is working on it. |
| En revue | PR open or deliverable under review. |
| À valider | Waiting for human validation or acceptance. |
| Terminé | Criteria met and, for a PR delivery, merged by a human. |

A blocked card carries the label `blocked` and states the reason, the owner of the blocker and the exit condition.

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
- **Specialists according to risk.** An independent, focused review is worth it for permissions and data retention; accessibility and native builds get a specialist pass when the change can affect them. A documentation change needs none. The reviewer keeps their own evidence.

## From issue to merge

1. Plan the issue: [procedures/plan-an-issue.md](procedures/plan-an-issue.md). Wait for Philippe's explicit approval in the conversation.
2. Branch `feat|fix|chore|docs|spike/<issue>-<slug>`, one main issue per branch.
3. Implement within the approved scope. Return to Philippe for a significant change to a product rule, scope, security, cost or a contract.
4. Validate and hand off: [procedures/validate-and-hand-off.md](procedures/validate-and-hand-off.md).
5. Open the PR when Philippe says “deliver”. `Closes` for a card fully delivered, `Refs` for a partial contribution.
6. Philippe merges. A merge is not a distribution.

## Tests

Choose tests by actual risk.

- Business rules: aim initially for 80 % of new or changed lines where the measure is reliable, and test invariants directly (the 6–9 gap, idempotent confirmation, one title in progress).
- Permissions: tested server-side as non-member, member, creator and removed member.
- Destructive tests: only in an identified disposable environment.

## CI policy

No workflow exists yet ([#75](https://github.com/PhilJordan18/Tied/issues/75)). The intended shape is proportionate to the change:

| Change | Checks |
|---|---|
| Documentation only | None that start Flutter |
| Dart logic or UI | Format, `flutter analyze`, `flutter test`, web build |
| Migration or RLS | Local Supabase reset and permission tests |
| Native plugin or platform folder | Android build; iOS build on demand |

Expensive triggers (macOS runners, native builds) must be justified in the workflow file.

## Evidence

Every claim of validation states SHA, environment, command and result, and who ran it. Runner, Mac and physical-device validations are recorded separately.

# AGENTS.md

Read this before taking any issue. Details live in [docs/workflow.md](docs/workflow.md) and [docs/product.md](docs/product.md). The [board](https://github.com/users/PhilJordan18/projects/4), its statuses and the milestones are the reference for what to work on.

The default branch is `main`, which only moves at the end of a milestone. **Read these rules on `dev`** and copy the PR template from `dev`: GitHub does not prefill it for PRs that target `dev`.

## Before writing code

1. Move the card to “In Analysis”. Read the issue, its parent, its dependencies and the decisions that concern it, and the code it touches.
2. Check the issue has one owner and that its dependencies are done or explicitly not needed.
3. Map the contracts it touches (data, permissions, routes, vocabulary).
4. Publish a plan in English on the issue: scope, exclusions, contracts touched, planned local validations. Follow [docs/procedures/plan-an-issue.md](docs/procedures/plan-an-issue.md).
5. Give the link to QA & Integration. Its verdict (`GO QA` or `À RÉVISER`) is posted on the issue; after `À RÉVISER`, revise the plan on the issue and get a new verdict.
6. **Wait for Philippe's explicit GO in the conversation.** A QA verdict, an assignment or a status change is not a GO.

After the GO, make routine decisions yourself. If the scope changes, or for a significant change to a product rule, security, cost or a contract, go back to the issue before continuing.

Philippe's GO on the plan authorises opening the PR to `dev` as soon as the agreed local validations pass.

## Branches and writers

- Card branches start from `dev`: `feat|fix|chore|docs|spike/<issue>-<slug>`, one main issue per branch.
- Card PRs target `dev`. `main` receives one `dev → main` PR at the end of each milestone, after the milestone's global acceptance.
- **Philippe is the only one who merges**, after his review.
- **One agent writes on a branch at a time.** Others read, review or work on their own branch.
- **Shared contract or migration: one named owner at a time** (label `contract`). When several slices touch the same contract, an owner is designated on the issue before work starts; other slices send their needs to that owner instead of editing the contract.
- Specialists (permissions, data retention, accessibility, native build) are brought in according to risk, not by default. A reviewer keeps their own evidence. Briefs: [docs/specialists.md](docs/specialists.md).

## Pull requests

- English commits and PRs, with the issue number.
- Keep the PR to the issue's scope. Use the PR template: result, changes, criteria, evidence with the tested SHA, checks still pending, impact on data / permissions / migrations, limits, acceptance invitation with steps Philippe can replay, linked issues.
- Card PRs use `Refs #n`. The milestone `dev → main` PR carries the `Closes #n` list, so an issue stays open until its work reaches `main`.
- A QA & Integration verdict on a PR applies to the last SHA only.
- Statuses: Written → In Analysis → Ready for Dev → In Progress → In Review → Done (merged into `dev`) → Closed (milestone `dev → main` PR merged). Definitions in [docs/workflow.md](docs/workflow.md).
- If several cards form one indivisible journey, propose in the plan a grouped acceptance on the epic and say what each card verifies locally.

## Validation

```bash
flutter analyze
flutter test
```

- Choose tests by actual risk. For business rules, aim for 80 % of new or changed lines where the measure is reliable, and test invariants directly (for example the 6–9 gap in [#1](https://github.com/PhilJordan18/Tied/issues/1)).
- Report evidence as: SHA, environment, command, result. Keep runner, Mac and physical-device validations separate, and say who ran each.
- Before handing off, follow [docs/procedures/validate-and-hand-off.md](docs/procedures/validate-and-hand-off.md).

## Sensitive operations

- Permissions are enforced server-side. Privileged keys stay server-side; never in the client or the repository.
- Removing a member revokes their access to the room; their own history is preserved.
- Destructive tests run only in an identified disposable environment.
- No purchases, public deployments or production secrets.

## Skills and sub-agents

The procedures and specialist briefs are plain documents; each tool gets thin wrappers that point to them. Edit the documents, not the wrappers.

| | Source | Codex | Claude Code |
|---|---|---|---|
| Skill `plan-issue` | [docs/procedures/plan-an-issue.md](docs/procedures/plan-an-issue.md) | `.agents/skills/plan-issue/` (`$plan-issue`) | `.claude/skills/plan-issue` (`/plan-issue`) |
| Skill `validate-handoff` | [docs/procedures/validate-and-hand-off.md](docs/procedures/validate-and-hand-off.md) | `.agents/skills/validate-handoff/` | `.claude/skills/validate-handoff` |
| Sub-agent `permissions-reviewer` | [docs/specialists.md](docs/specialists.md) | `.codex/agents/permissions-reviewer.toml` | `.claude/agents/permissions-reviewer.md` |
| Sub-agent `a11y-i18n-reviewer` | [docs/specialists.md](docs/specialists.md) | `.codex/agents/a11y-i18n-reviewer.toml` | `.claude/agents/a11y-i18n-reviewer.md` |

Sub-agents review; they do not write on the branch. This is enforced by the tools allowlist on Claude Code and by instruction only on Codex, where a sub-agent inherits the parent session's sandbox. Delegating to one never replaces the QA & Integration verdict or Philippe's GO.

## Resuming a session

Check, in order: the issue, the branch / base / SHA, decisions taken, validations already run, blockers, next action. Then update the board.

## UI before the catalog decision

UI work may use fixtures behind repository interfaces ([#7](https://github.com/PhilJordan18/Tied/issues/7)). It is validated later against real components ([#11](https://github.com/PhilJordan18/Tied/issues/11)).

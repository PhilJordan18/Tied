# AGENTS.md

Read this before taking any issue. Details live in [docs/workflow.md](docs/workflow.md) and [docs/product.md](docs/product.md). The [board](https://github.com/users/PhilJordan18/projects/4), its statuses and the milestones are the reference for what to work on.

## Before writing code

1. Read the issue, its parent, its dependencies and the code it touches.
2. Check the issue has one owner and that its dependencies are done or explicitly not needed.
3. Map the contracts it touches (data, permissions, routes, vocabulary).
4. Publish a plan in English on the issue: scope, slices, risks, validations. Follow [docs/procedures/plan-an-issue.md](docs/procedures/plan-an-issue.md).
5. **Wait for Philippe's explicit approval in the conversation.** An assignment or a status change is not approval.

After approval, make routine decisions yourself. Come back to Philippe for a significant change to a product rule, scope, security, cost or a contract. Delivery (opening the PR for review) waits for Philippe's “deliver” unless he said otherwise.

## Branches and writers

- One main issue per branch: `feat|fix|chore|docs|spike/<issue>-<slug>`.
- **One agent writes on a branch at a time.** Others read, review or work on their own branch.
- **Shared contract or migration: one named owner at a time** (label `contract`). When several slices touch the same contract, an owner is designated on the issue before work starts; other slices send their needs to that owner instead of editing the contract.
- Specialists (permissions, data retention, accessibility, native build) are brought in according to risk, not by default. A reviewer keeps their own evidence.

## Pull requests

- English commits and PRs, with the issue number.
- Keep the PR to the issue's scope. Use the PR template: result, changes, criteria, evidence, impact on data / permissions / migrations, limits, human acceptance steps, linked issues.
- `Closes #n` only for a card fully delivered; `Refs #n` for a partial contribution.
- Philippe merges. “Terminé” requires met criteria and a human merge.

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

## Resuming a session

Check, in order: the issue, the branch / base / SHA, decisions taken, validations already run, blockers, next action. Then update the board.

## UI before the catalog decision

UI work may use fixtures behind repository interfaces ([#7](https://github.com/PhilJordan18/Tied/issues/7)). It is validated later against real components ([#11](https://github.com/PhilJordan18/Tied/issues/11)).

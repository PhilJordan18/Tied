# Procedure: plan an issue before approval

Use when an issue is about to be taken. Output: a plan comment on the issue, in English. No code is written and the card does not move to “Ready for Dev” until QA & Integration has given a `GO QA` verdict and Philippe has given his explicit GO in the conversation. Candidate to become a skill.

## Steps

1. **Take the card.** Move it to “In Analysis” so others see it is held.
2. **Read.** The issue, its parent, every issue under *Dependencies*, the decisions that concern it, [docs/product.md](../product.md), and the code and docs the change will touch.
3. **Check readiness.** One owner on the issue. Each dependency is done, or you state why it is not needed for this slice. Open decisions that block it are listed in [docs/decisions.md](../decisions.md); if one blocks, stop and say so.
4. **Map contracts.** List the shared things the change reads or modifies: data contract and migrations, permissions, routes and deep links, vocabulary, fixtures. If another active slice touches the same contract, name the contract owner or ask Philippe to designate one.
5. **Decide the specialists.** State which risk-based reviews apply (permissions, data retention, accessibility, native build) or that none does, with one line of reason. Briefs: [docs/specialists.md](../specialists.md).
6. **Write the plan** using the template below.
7. **Group if needed.** If several cards form one indivisible journey, propose a grouped acceptance on the epic and state what each card verifies locally.
8. **Post it on the issue and give the link to QA & Integration.** The card stays in “In Analysis”.
9. **Wait for the verdict on the issue.** `GO QA`, or `À RÉVISER` with the corrections requested. After `À RÉVISER`, post a revised plan on the issue and wait for a new verdict.
10. **Wait for Philippe's explicit GO in the conversation.** A `GO QA` alone is not a GO.

## Plan template

```markdown
## Plan for #<issue>

**Scope**: what will be delivered.
**Out of scope**: what is explicitly left out.
**Slices**: ordered, each with a testable result.
**Contracts touched**: … (owner: …)
**Risks**: product rule, permission, concurrency, network, accessibility, translation — only those that can change the result.
**Local validations**: commands and manual checks that must pass before the PR is opened, per platform, and who can run each. What will remain unverified.
**Acceptance**: steps Philippe can replay; grouped acceptance on the epic if the journey is indivisible.
**Specialist review**: which, or none, and why.
**Questions for Philippe**: decisions needed before or during the work.
**Base**: `dev` and the SHA the work will start from.
```

## Done when

The issue carries a `GO QA` verdict and Philippe has given his GO in the conversation. That moves the card to “Ready for Dev” and authorises opening the PR to `dev` once the planned local validations pass. Anything else leaves the card in “In Analysis” with the open points recorded on the issue.

# Procedure: plan an issue before approval

Use when an issue is about to be taken. Output: a plan comment on the issue, in English. No code is written and no status changes to “Prêt” until Philippe approves in the conversation. Candidate to become a skill.

## Steps

1. **Read.** The issue, its parent, every issue under *Dependencies*, [docs/product.md](../product.md), and the code and docs the change will touch.
2. **Check readiness.** One owner on the issue. Each dependency is done, or you state why it is not needed for this slice. Open decisions that block it are listed in [docs/decisions.md](../decisions.md); if one blocks, stop and say so.
3. **Map contracts.** List the shared things the change reads or modifies: data contract and migrations, permissions, routes and deep links, vocabulary, fixtures. If another active slice touches the same contract, name the contract owner or ask Philippe to designate one.
4. **Decide the specialists.** State which risk-based reviews apply (permissions, data retention, accessibility, native build) or that none does, with one line of reason.
5. **Write the plan** using the template below.
6. **Post it on the issue and ask for approval in the conversation.** Leave the card in Backlog.

## Plan template

```markdown
## Plan for #<issue>

**Scope**: what will be delivered; what is explicitly left out.
**Slices**: ordered, each with a testable result.
**Contracts touched**: … (owner: …)
**Risks**: product rule, permission, concurrency, network, accessibility, translation — only those that can change the result.
**Validation**: commands and manual checks, per platform, and who can run each.
**Specialist review**: which, or none, and why.
**Questions for Philippe**: decisions needed before or during the work.
**Base**: branch and SHA the work will start from.
```

## Done when

Philippe has answered in the conversation. Approval moves the card to “Prêt”; anything else leaves it in Backlog with the open points recorded on the issue.

---
name: plan-issue
description: Prepare and publish the plan of a Tied issue before any code is written. Use when taking a card from the board, when asked to plan, analyse or scope an issue, or when a plan received an "À RÉVISER" verdict and must be revised.
---

# Plan an issue

Follow `docs/procedures/plan-an-issue.md` from the repository root, step by step. That file is the source; if it and this file disagree, the procedure wins.

In short:

1. Move the card to "In Analysis".
2. Read the issue, its parent, its dependencies and the decisions that concern it.
3. Map the contracts touched and decide which specialist review applies (`docs/specialists.md`).
4. Write the plan with the template from the procedure, in English, and post it as a comment on the issue.
5. Give the link to QA & Integration. Its verdict is posted on the issue.
6. Stop. Do not write code until the issue carries a `GO QA` verdict and Philippe has given his explicit GO in the conversation.

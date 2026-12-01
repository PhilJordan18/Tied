---
name: validate-handoff
description: Validate a finished or interrupted change on a Tied issue and write its evidence hand-off. Use before opening a pull request to dev, when stopping a session with work in progress, or when asked for evidence, a hand-off note or an acceptance invitation.
---

# Validate and hand off

Follow `docs/procedures/validate-and-hand-off.md` from the repository root, step by step. That file is the source; if it and this file disagree, the procedure wins.

In short:

1. Commit and note branch, base and SHAs.
2. Run the local validations agreed in the plan, at minimum `flutter analyze` and `flutter test`.
3. Mark each acceptance criterion: met, not met, or not verifiable here.
4. Keep runner, Mac and physical-device evidence separate, and say who ran each.
5. Post the hand-off note on the issue using the template from the procedure.
6. Open the PR to `dev` only if Philippe gave his GO on the plan and the agreed validations pass. State the tested SHA and the checks still pending, and end with an acceptance invitation.
7. Tell QA & Integration the head SHA and move the card to "In Review".

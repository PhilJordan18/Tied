# Procedure: validate a change and hand off its evidence

Use when a slice is believed complete, and whenever a session stops with work in progress. Output: an evidence note on the issue (and later in the PR) that lets another session or Philippe resume without re-deriving anything. Candidate to become a skill.

## Steps

1. **Freeze the state.** Commit. Note branch, base branch and both SHAs. Working tree clean, or list what is uncommitted and why.
2. **Run the validations in the approved plan.** At minimum:

   ```bash
   flutter analyze
   flutter test
   ```

   Add what the change requires: migration reset and permission tests, an integration run, a build for a platform the change can affect.
3. **Check each acceptance criterion.** Mark it met with its evidence, not met, or not verifiable here (and who can verify it).
4. **Separate the kinds of evidence.** CI runner, a Mac, a physical device. Say who ran each. Never present a build as a launch, or a simulator as a device.
5. **State the impact.** Data, permissions, migrations, contracts, translations. “None” is a valid answer when checked.
6. **Write the hand-off note** using the template below and post it on the issue.
7. **Update the board.** Status, assignee, `blocked` label with reason, owner and exit condition if applicable.

## Hand-off note template

```markdown
## Hand-off for #<issue>

**Branch / base**: `<branch>` @ `<sha>` from `<base>` @ `<sha>`
**State**: complete | partial (what remains)
**Decisions taken**: … (and which were approved by Philippe)

| Check | Command or action | Environment | By | Result |
|---|---|---|---|---|
| | | | | |

**Acceptance criteria**: met / not met / not verifiable here, one line each.
**Impact**: data, permissions, migrations, contracts, translations.
**Not validated**: platforms or cases still to check, and who can.
**Blockers**: reason, owner, exit condition.
**Next action**: the single next step for whoever resumes.
```

## Done when

Someone who has not seen the session can read the note, check out the SHA and continue or review. The PR is opened only when Philippe says “deliver”.

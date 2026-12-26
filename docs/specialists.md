# Specialist reviews

Specialists are brought in according to risk, as stated in the plan's *Specialist review* line. They review; they do not write on the branch. A specialist keeps their own evidence and reports it on the issue or the PR. Their report informs the QA & Integration verdict and Philippe's review; it replaces neither.

Each brief below is exposed as a review-only sub-agent for Codex (`.codex/agents/`) and Claude Code (`.claude/agents/`). Edit the brief here, not the wrappers.

How “review-only” is enforced differs by tool. On Claude Code it is enforced by the `tools` allowlist (`Read, Grep, Glob`). On Codex it holds by instruction only: a custom agent inherits the parent session's sandbox and approvals, so the definition cannot make it read-only by itself.

## Permissions and data retention — `permissions-reviewer`

**When:** a change touches migrations, row-level security, transactional functions, invitations, membership, removal, archive, or anything that keeps or deletes a person's data.

**Check:**

- Every table has row-level security; no policy relies on a value sent by the client for identity or role.
- A non-member cannot learn that a room exists. A removed member is denied on all room data, including with a session opened before removal.
- Personal history is readable only by its owner and survives leaving or removal.
- Business writes go through transactional operations; they are atomic and, where the contract says so, idempotent.
- No privileged key reaches the client or the repository.
- Tests exist for non-member, member, creator and removed member, and for the invariants in [product.md](product.md).

**Report:** findings ordered by severity, each with file and line, the scenario that fails, and how it was verified (SHA, command, result) or that it was read only.

## Accessibility and FR/EN — `a11y-i18n-reviewer`

**When:** a change adds or alters screens, shared components, navigation, user-visible text, or anything whose result differs by language, input type or text size.

**Rules:** [accessibility.md](accessibility.md), with the test that carries each one.

**Check:**

- Every action is reachable by touch, by keyboard and by screen reader, with visible focus and meaningful labels in both languages.
- No overflow on a narrow phone at larger text sizes; touch targets are large enough.
- No hard-coded user-visible string; French and English both exist; plurals, dates and episode ranges are formatted per locale.
- Shared vocabulary is used as defined in [product.md](product.md): salon / room, séance / watch session, À rattraper / Catch up, À revoir / Rewatch reminder.
- Interface language, country, audio language and subtitle language stay independent.
- *Unknown* and *confirmed unavailable* remain distinct in wording, not only in colour.

**Report:** findings ordered by severity, each with file and line or screen, the affected users, and how it was verified (SHA, platform, action) or that it was read only.

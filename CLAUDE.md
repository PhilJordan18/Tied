# CLAUDE.md

@AGENTS.md

## Claude Code specifics

The rules above are the whole protocol; `AGENTS.md` is the single source and this file only imports it. Do not add rules here.

- Skills: `/plan-issue` before any plan, `/validate-handoff` before any hand-off or PR. They live in `.claude/skills/` as links to `.agents/skills/`.
- Sub-agents: `permissions-reviewer` and `a11y-i18n-reviewer` in `.claude/agents/`, read-only by their `tools` allowlist. Use them when the plan's *Specialist review* line calls for one.
- A sub-agent or another session never gives the GO. Only Philippe does, in the conversation.

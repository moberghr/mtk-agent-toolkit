---
description: Claude Code's own settings and environment variables that bound tool output, subagents, compaction and thinking, with defaults as read from its docs
globs: ["**/*"]
alwaysApply: false
---

# Claude Code Token Knobs

> Settings and environment variables owned by Claude Code, not MTK. MTK's own knobs are in
> `.claude/references/env-knobs.md`. These can change between Claude Code releases: re-read the
> docs before relying on a value. MTK has measured none of these and recommends no preset.

Read 2026-12-08 from https://code.claude.com/docs/en/env-vars and
https://code.claude.com/docs/en/settings-reference.

| Knob | Where set | Default | Effect |
|---|---|---|---|
| `CLAUDE_CODE_FILE_READ_MAX_OUTPUT_TOKENS` | env | 25,000 tokens | Cap on what one file read returns; lower saves context, higher shows more of a large file |
| `BASH_MAX_OUTPUT_LENGTH` | env | 30,000 chars (max 150,000) | Cap on one Bash result; ignored when `bashOutputMaxChars` is set |
| `bashOutputMaxChars` | settings | unset (the env var applies) | Same cap, 4,000 to 128,000; overflow is saved to a file with a preview |
| `MAX_MCP_OUTPUT_TOKENS` | env | 25,000 tokens (warns above 10,000) | Cap on one MCP tool result |
| `CLAUDE_CODE_SUBAGENT_MODEL` | env | unset | Model for subagents that have none assigned; a model passed at spawn or set in the agent definition wins |
| `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` | env (`1`) | unset | Makes the model above override those too; cheaper subagents, less per-agent control |
| `CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS` | env | at least 20 | Cap on subagents running at once |
| `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` | env | 3 | How deep subagents may spawn subagents |
| `CLAUDE_CODE_AUTO_COMPACT_WINDOW` | env (tokens, at least 100,000) | unset | Window size auto-compaction works against; wins over the settings key |
| `autoCompactWindow` | settings | unset | Same, from settings |
| `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` | env (1 to 100) | unset | Percentage of the window at which auto-compaction triggers; earlier compaction trades detail for headroom |
| `MAX_THINKING_TOKENS` | env (at least 1,024) | unset | Fixed thinking budget; more reasoning costs more tokens |
| `effortLevel` | settings (`low`, `medium`, `high`, `xhigh`) | unset | Reasoning effort; higher costs more tokens and time |
| `CLAUDE_CODE_EFFORT_LEVEL` | env (same values plus `max`) | unset | Same, from env |
| `ENABLE_TOOL_SEARCH` | env | unset (same as `true`) | `true` defers MCP tool definitions until needed; `auto` or `auto:N` defers past a threshold; `false` loads all up front, which costs context every turn |

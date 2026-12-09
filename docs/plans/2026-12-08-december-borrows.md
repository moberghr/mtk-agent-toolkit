# Plan — December borrows — 2026-12-08

Spec: `docs/specs/2026-12-08-december-borrows.md` (sidecar `.json` beside it). Rigor HIGH
(6 batches). One implementer subagent per batch, Sonnet, run one after another in the shared
tree (every batch edits `.claude/manifest.json`). Reviewers on Sonnet, at most 2 rounds.

## Shared files (ordered by the dependency chain B1 → B6)

`.claude/manifest.json` (B1–B5), `.claude/references/env-knobs.md` (B1, B3, B5),
`scripts/review-receipt.sh` (already changed for #154; B1 adds the resolver source line only).

## Batches

### B1 — Portability base: eol=lf and Python resolver (R2, R3)
Files: `.gitattributes`, `scripts/validate-toolkit.sh`, `tests/hooks/test-validate-toolkit-guards.sh`,
`hooks/lib/python-resolve.sh`, `hooks/lib/hook-io.sh`, `scripts/review-receipt.sh`,
`tests/hooks/test-python-resolve.sh`, `.claude/references/env-knobs.md`, `.claude/manifest.json`.
Accept: SC3, SC4, SC1. Boundary: nothing changes on macOS/Linux; the resolver test is written first and fails.

### B2 — Windows CI job, smoke test, guard crash test (R1, R4)
Files: `.github/workflows/validate.yml`, `tests/hooks/test-windows-smoke.sh`,
`tests/hooks/test-guard-crash.sh`, `.claude/manifest.json`.
Accept: SC2, SC5. Boundary: guards are read, never changed; surprises are reported, not fixed.

### B3 — Failure-loop critic (R5)
Files: `hooks/failure-critic.sh`, `hooks/hooks.json`, `hooks/lib/hook_registry.py`,
`hooks/evidence-ledger.sh`, `tests/hooks/test-failure-critic.sh`, `tests/hooks/test-hooks-wiring.sh`,
`tests/hooks/test-mtk-doctor-liveness.sh`, `.claude/rules/hooks-and-scripts.md`,
`.claude/references/env-knobs.md`, `.claude/manifest.json`.
Accept: SC6. Boundary: advisory, bash only, no process added to a successful Bash call; never
delete an entry from the wiring test's cut list.

### B4 — Doctor security checks (R6)
Files: `scripts/mtk-doctor.sh`, `tests/hooks/test-mtk-doctor-security.sh`, `.claude/manifest.json`.
Accept: SC7. Boundary: WARN only; no secret value in any output.

### B5 — Review rules and token-knobs reference (R7, R8, R9) — mechanical
Files: `.claude/agents/compliance-reviewer.md`, `.claude/references/implement-review-lanes.md`,
`.claude/references/review-finding-schema.md`, `.claude/references/claude-code-token-knobs.md`,
`.claude/references/env-knobs.md`, `.claude/manifest.json`.
Accept: SC8, SC9.

### B6 — Changelog, coverage docs, full verification (inline)
Files: `CHANGELOG.md`, and `README.md` / `docs/agent-routing-guide.md` only where
`validate-toolkit.sh` requires the new hook or reference to be named. Accept: SC10.

## Facts sheet for B3 and B5 (official Claude Code docs, read 2026-12-08)

Pages: code.claude.com/docs/en/hooks.md, settings-reference.md, env-vars.md, mcp.md.

- `PostToolUseFailure`: "Runs when a tool that started executing fails". Payload: `session_id`,
  `transcript_path`, `cwd`, `permission_mode`, `hook_event_name`, `tool_name`, `tool_input`,
  `tool_use_id`, `error`, `is_interrupt` (optional), `duration_ms` (optional). Matcher: tool name.
  `if` is evaluated. Output: `{"hookSpecificOutput":{"hookEventName":"PostToolUseFailure","additionalContext":"…"}}`.
  For Bash, `error` starts with `Exit code N`, then stdout and stderr interleaved; long text is
  middle-truncated; a bare message with no exit line is possible. Cancelling does not fire it.
  `PostToolUse` hooks from managed settings also run after some failed calls.
- Knobs: `CLAUDE_CODE_FILE_READ_MAX_OUTPUT_TOKENS` (env, default 25,000 tokens);
  `BASH_MAX_OUTPUT_LENGTH` (env, default 30,000 chars, max 150,000) and settings key
  `bashOutputMaxChars` (4,000–128,000, overflow saved to a file with a preview; when set, the env
  var is ignored); `MAX_MCP_OUTPUT_TOKENS` (env, default 25,000, warning above 10,000);
  `CLAUDE_CODE_SUBAGENT_MODEL` (env, default model for subagents with none assigned; a model
  passed at spawn or in the agent definition wins) and `CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1`;
  `CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS` (env, default "at least 20");
  `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` (env, default 3); `CLAUDE_CODE_AUTO_COMPACT_WINDOW`
  (env, token count ≥ 100,000) and settings key `autoCompactWindow` (env wins);
  `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` (env, 1–100); `MAX_THINKING_TOKENS` (env, fixed budget, not
  below 1,024); `effortLevel` (settings: low/medium/high/xhigh) and `CLAUDE_CODE_EFFORT_LEVEL`
  (env, also `max`); `ENABLE_TOOL_SEARCH` (env; unset/`true` defers MCP tools, `auto`, `auto:N`,
  `false` loads all up front).
- Settings for B4: `permissions.defaultMode: "bypassPermissions"` (from v2.1.257 honoured only in
  `~/.claude/settings.json`); `skipDangerousModePermissionPrompt` (boolean);
  `enableAllProjectMcpServers` (boolean), `enabledMcpjsonServers` (array). `.mcp.json`: under
  `mcpServers`, stdio = `command`, `args`, `env`; remote = `type` (`http`/`sse`/`ws`), `url`,
  `headers`; `${VAR}` and `${VAR:-default}` expand in all of those.

## After Phase 3

Spec-drift check; verification; Stage 1 `compliance-reviewer` + `silent-failure-hunter`, Stage 2
`test-reviewer` + `context-miner`; fixes; no commit or push without the engineer's yes.

## Manual checks for the PR

- The Windows job's first run: smoke step green, and the summary table of the full suite.
- One real session: a failing Bash command fires `PostToolUseFailure` and the second failure
  shows the hint.

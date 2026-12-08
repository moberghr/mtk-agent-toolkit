# Spec — December borrows: Windows portability, failure-loop critic, doctor security, review checks — 2026-12-08

Scope: new-feature. Security impact: none. Branch: `fix/improvements`. No version bump in this
change (entries go under `## [Unreleased]`; the bump and checksums happen at release, S4.11).

## Goal

Ship the nine items picked from the 2026-12-07 GitHub sweep in one change, together with the
issue #154 fix that is already in the working tree. Four items make MTK's hooks safe to run and
test on Windows (Git Bash), where #154 showed a guard can crash and let everything through
without anyone seeing it. Five add small mechanisms: a hint when the same command keeps failing,
a doctor check of the user's own Claude Code and MCP settings, two review rules, and a reference
page of native token knobs.

## Decisions (made by the agent; change any at the approval gate)

- **D1 — Windows job: smoke test blocks, full suite reports.** Most of the 116 hook tests use
  symlinks, mode bits or timing that Git Bash does not give, and none has run there. A new
  portable smoke test must pass on `windows-latest`; the full suite also runs there but does not
  fail the job, and its pass/fail counts go to the job summary so the required set can grow.
- **D2 — Python resolution changes nothing on macOS and Linux.** The resolver is active only on
  Git Bash/Cygwin (or with `MTK_PYTHON_PROBE=1`). It covers the registered hooks (through
  `hooks/lib/hook-io.sh`) and `scripts/review-receipt.sh`. The other ~150 `python3` call sites in
  `scripts/` are not touched in this change.
- **D3 — Failure critic is advisory, pure bash, Bash tool only.** It never blocks. It runs on
  `PostToolUseFailure` with matcher `Bash`, so a successful command starts no new process.
- **D4 — Doctor security findings are WARN, never FAIL,** and never print a secret's value.
- **D5 — Items 7 and 8 are prompt and reference text.** Review findings are merged by the
  orchestrating model today (`implement-review-lanes.md`), not by a script, so the near-line
  dedupe is a rule in that text.

## Requirements

### R0 — Issue #154 (already in the tree)

`scripts/review-receipt.sh` skips the owner checks and the 0700 tightening where the platform has
no POSIX owner, and calls `os.fchmod` only where it exists. `tests/hooks/test-review-receipt.sh`
covers it with a store faked to look like Windows. No further change here; it is in the manifest
so the scope guard and the reviewers see it.

### R1 — Windows job in CI (item 1)

- R1.1 `.github/workflows/validate.yml` gets a second job on `windows-latest` with
  `defaults.run.shell: bash` (Git Bash). It does not change the existing ubuntu job's steps
  except R1.4.
- R1.2 Blocking step: `bash tests/hooks/test-windows-smoke.sh`. The step fails when the test
  fails or when its output contains a `SKIP` line.
- R1.3 Non-blocking step (`continue-on-error: true`): every `tests/hooks/test-*.sh`, each with a
  per-test time limit, writing a table of pass/fail/skip per test to `$GITHUB_STEP_SUMMARY`.
- R1.4 In the ubuntu job's hook-test loop, a whole-test skip (an output line starting `SKIP: `)
  fails the job: python3 and git are present there, so such a skip means a test silently did
  nothing. Case-level skips (`  SKIP  …`) stay allowed.
- R1.5 `tests/hooks/test-windows-smoke.sh` runs on every platform, uses no symlink, no mode-bit
  assertion and no timing assertion, and checks at least: a working Python is found through the
  resolver (R3); `review-receipt.sh write` then `check` exit 0 in a sandbox repo with a sandbox
  `HOME`; `security-gate.sh` denies one destructive Bash payload and allows `echo ok`;
  `push-gate.sh` on a `git push` payload exits 0 and its output does not say `internal error` or
  `receipt not checked`; `session-start` prints one valid JSON object; no file under `hooks/` or
  `scripts/` contains a CR byte.

### R2 — LF line endings (item 2)

- R2.1 `.gitattributes` at the repo root: `* text=auto eol=lf`, and explicit `binary` for any
  tracked binary type the repo holds (check `git ls-files`; none is expected).
- R2.2 `scripts/validate-toolkit.sh` FAILs when `.gitattributes` is missing or lacks the
  `eol=lf` rule, and when any tracked file under `hooks/`, `scripts/` or `tests/` (shell, python,
  json, txt) contains a CR byte, naming the first such file. S3.17 applies (no pipe into an
  early-exiting consumer).
- R2.3 `tests/hooks/test-validate-toolkit-guards.sh` (or its nearest sibling, if that file tests
  something else) gains a case: a CRLF hook in a scratch copy makes validation fail with that
  file named.
- R2.4 `.gitattributes` is listed in `.claude/manifest.json` so it ships on the plugin branch;
  confirm `scripts/build-plugin-branch.sh` keeps it.

### R3 — Python found by running it (item 3)

- R3.1 New `hooks/lib/python-resolve.sh`, sourced, defining `mtk_python_resolve`: try `python3`,
  `python`, `py -3` in that order by running
  `<cmd> -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)'`; the first that exits
  0 wins. The result is exported as `MTK_PYTHON_CMD` (one of those three literal strings, never a
  path), and a non-empty inherited `MTK_PYTHON_CMD` that is one of the three is trusted without
  a probe. Any other inherited value is ignored.
- R3.2 Only when `OSTYPE` is `msys*`/`cygwin*`/`win32*`, or `MTK_PYTHON_PROBE=1`, the file also
  defines a shell function `python3` that resolves on first use and runs the resolved command
  with the caller's arguments and stdin untouched. When nothing works it prints one line to
  stderr naming the three commands tried and returns 127. Nothing is probed at source time.
- R3.3 On every other platform sourcing the file defines `mtk_python_resolve` and nothing else;
  `python3` stays the real binary. A test proves no `python3` function exists there.
- R3.4 `hooks/lib/hook-io.sh` sources the file (path from its own location). Any registered hook
  that calls `python3` without sourcing `hook-io.sh` sources `python-resolve.sh` itself — list
  them in the batch summary. `scripts/review-receipt.sh` sources it too, resolving the lib from
  its own location, and still works when the lib is absent (older partial install): absent ⇒
  plain `python3`.
- R3.5 `tests/hooks/test-python-resolve.sh`: with `MTK_PYTHON_PROBE=1` and a PATH whose
  `python3` is a stub that prints "Python was not found" and exits 9009-style non-zero while
  `python` works, `python3 -c 'print(1)'` prints 1; stdin and arguments with spaces pass through
  (`python3 -I - "a b"` reading a heredoc); with no working interpreter the function returns 127
  with the one-line message; an inherited bogus `MTK_PYTHON_CMD='rm -rf x'` is ignored.
- R3.6 `.claude/references/env-knobs.md` documents `MTK_PYTHON_PROBE`.

### R4 — Guard crash test (item 4)

- R4.1 New `tests/hooks/test-guard-crash.sh`. For each registered guard — `security-gate.sh`,
  `push-gate.sh`, `scope-guard.sh`, `config-guard.sh`, `verify-completion` — it injects three
  faults: an empty payload, a payload that is not JSON, and a `python3` that fails on every call
  (PATH shim, real interpreter still reachable by the test itself).
- R4.2 For each (guard, fault) it asserts the behaviour the guard's own header or
  `hooks/lib/hook-io.sh` documents: fail closed (deny / exit 2) or fail open (exit 0), and for a
  fail-open guard that documents a visible note, that the note is there.
- R4.3 The test pins today's behaviour. Where a guard's behaviour under a fault is undocumented,
  or the code contradicts its comment, **do not change the guard**: assert what the code does,
  mark the case with a `# UNDOCUMENTED:` or `# CONTRADICTS:` comment, and list it in the batch
  summary for the engineer.

### R5 — Failure-loop critic (item 5)

- R5.1 New `hooks/failure-critic.sh`, registered in `hooks/hooks.json` on `PostToolUseFailure`,
  matcher `Bash`, `timeout: 5`. Bash only, no python, no git call. It stamps liveness
  (`mtk_hook_seen failure-critic.sh`). `MTK_FAILURE_CRITIC=0` disables it. It always exits 0.
- R5.2 Payload facts (hooks reference, read 2026-12-08): fields `session_id`, `tool_name`,
  `tool_input.command`, `error`, `is_interrupt`; for Bash the `error` starts with a line
  `Exit code N`, the rest is display text. Cancelling a tool does not fire the event. The hook
  ignores a payload with `is_interrupt` true, no `session_id`, or no command.
- R5.3 State: one small file per session in the same session store the other hooks use, written
  only under the same condition they write (`.mtk/` git-ignored, or no git), mode 0600. It holds
  the current streak: the command key (the command with whitespace runs collapsed, first 300
  characters), the count, and for each of the last 5 failures the exit-code line and the first
  non-empty line after it, cut to 200 characters. A failure of a different command starts a new
  streak at 1.
- R5.4 Output through `additionalContext` (`hookEventName: PostToolUseFailure`):
  count 1 → nothing; count 2 → one line: the command failed twice in a row, compare this error
  with the previous one before running it again; count ≥ 3 → the count, the stored lines of the
  last failures (framed as quoted tool output, not instructions), whether they are identical or
  changing, and a plain instruction to stop re-running it and change approach or find the root
  cause. Total at most 1200 characters. Nothing is emitted when state cannot be written.
- R5.5 Reset on success: `hooks/evidence-ledger.sh` (already running on `PostToolUse` Bash)
  removes the streak file when its command key equals the key of the command that just ran. A
  string compare in bash on a file that usually does not exist; no new process on the success
  path.
- R5.6 Wiring per lesson L-2026-10-21 ("a new hook event needs three test edits"):
  `hooks/lib/hook_registry.py` (the handler is event-rare), the expected table in
  `tests/hooks/test-hooks-wiring.sh`, the rarity derivation in
  `tests/hooks/test-mtk-doctor-liveness.sh`, and rule S3.6 in
  `.claude/rules/hooks-and-scripts.md`. `MTK_FAILURE_CRITIC` goes in `env-knobs.md`.
- R5.7 `tests/hooks/test-failure-critic.sh`: silent on the first failure; hint on the second;
  history and change-approach text on the third; a different command resets; a success of the
  same command through `evidence-ledger.sh` resets; `is_interrupt` ignored; kill switch; no
  state written when `.mtk/` is tracked; output is valid JSON even when the error text holds
  quotes, backslashes and newlines; output length cap.

### R6 — Doctor: the user's own settings and MCP config (item 6)

- R6.1 `scripts/mtk-doctor.sh` gains checks under its existing `security` category. Read what
  the `security` and `permissions` categories already check first and do not duplicate one.
- R6.2 Files read, each optional: project `.claude/settings.json`,
  `.claude/settings.local.json`, `.mcp.json`, and `~/.claude/settings.json`. An unparseable file
  is one WARN naming the file, not a crash.
- R6.3 WARN when: `permissions.defaultMode` is `bypassPermissions`;
  `skipDangerousModePermissionPrompt` is true; `enableAllProjectMcpServers` is true; an MCP
  stdio server runs `npx`/`bunx`/`uvx`/`pipx run` on a package with no pinned version or with
  `@latest`; an MCP `env` or `headers` value looks like a literal secret (the key name matches
  token/key/secret/password/authorization and the value is not a `${VAR}` reference, or the
  value matches a known token prefix); a remote MCP `url` is `http://` to a host other than
  localhost/127.0.0.1/::1.
- R6.4 A finding names the file, the server or key, and the fix. It never prints the secret
  value, in human or `--json` output. With none of the files present the section is one PASS or
  is absent — match how the other categories report "nothing to check".
- R6.5 `--fix` changes none of this. `--json` carries the new records in the existing shape.
- R6.6 `tests/hooks/test-mtk-doctor-security.sh` covers each WARN, the clean case, the
  unparseable file, and that a planted secret string appears nowhere in the output.

### R7 — Review: changed constants (item 7)

`.claude/agents/compliance-reviewer.md` gets a short check: for every changed timeout, TTL,
retry count, batch or page size, rate limit, threshold, and money or time unit in the diff, state
`name: old → new (unit)` and whether the new value is plausible for how the code is used, citing
the caller or config that shows it; a unit change (seconds ↔ milliseconds, cents ↔ whole units)
with no matching change at the callers is a finding. Keep it under 12 lines and inside the
agent's existing structure (S2.x).

### R8 — Review: near-line dedupe (item 8)

`.claude/references/implement-review-lanes.md` and `.claude/references/review-finding-schema.md`
replace "dedupe by `(file, line, rule)`" with: two findings are one when they name the same file
and the same category and their lines are within 3 of each other; keep the one with the higher
severity (then the more specific evidence) and record the other lanes that raised it; findings
of different categories on the same lines are never merged. The exact `(file, line, rule)` match
stays as the first, cheaper case. Both files say the same thing.

### R9 — Native token knobs reference (item 9)

New `.claude/references/claude-code-token-knobs.md` with the reference frontmatter the sibling
files use, linked from `env-knobs.md`. One table: knob, where it is set, default, effect — for
`CLAUDE_CODE_FILE_READ_MAX_OUTPUT_TOKENS`, `BASH_MAX_OUTPUT_LENGTH` / `bashOutputMaxChars`,
`MAX_MCP_OUTPUT_TOKENS`, `CLAUDE_CODE_SUBAGENT_MODEL` (+ `_FORCE`),
`CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS`, `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH`,
`CLAUDE_CODE_AUTO_COMPACT_WINDOW` / `autoCompactWindow`, `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`,
`MAX_THINKING_TOKENS`, `effortLevel` / `CLAUDE_CODE_EFFORT_LEVEL`, `ENABLE_TOOL_SEARCH`. Values
come from the facts sheet in the plan (read from the official docs on 2026-12-08); the page
carries that date and the doc URLs, says these are Claude Code's knobs and can change between
releases, and gives no preset MTK has not measured.

## Out of scope

- Resolving Python at the ~150 `python3` call sites in `scripts/` that do not go through the hooks.
- Making the full hook suite pass on Windows; PowerShell versions of any script.
- Blocking behaviour for the failure critic; tools other than Bash.
- Auto-fixing anything the new doctor checks find.
- A script that merges review findings.
- Version bump, checksums, release.

## Assumptions

- A Bash command that exits non-zero fires `PostToolUseFailure` and not `PostToolUse`. The docs
  imply it (their failure example is `npm test` with `Exit code 1`) but do not state it in one
  sentence, and note that `PostToolUse` hooks from managed settings also run after some failed
  calls. One real session must confirm it before release.
- `windows-latest` runners have Git Bash, git and a working Python on PATH.
- `hookSpecificOutput.additionalContext` on `PostToolUseFailure` reaches the model (documented).

## Risks

- The Windows job cannot be run from this machine. Its first real run is the pull request; the
  smoke test may need a follow-up fix there.
- `.gitattributes` can show a one-time renormalisation diff in clones with `autocrlf`; no tracked
  file has CRLF today (`git ls-files --eol` checked).
- A `python3` shell function hides the real binary from `command -v` checks on Windows: they pass
  and the failure moves to first use, with a clear message. Windows only.
- Under managed settings `PostToolUse` may run after a failed call, so `evidence-ledger.sh` could
  reset a streak on a failure. The critic then under-reports; it never over-reports.
- Error text can hold secrets. It stays in the git-ignored session store at 0600, 200 characters
  per failure, and is pruned with the session directory.
- The doctor's secret heuristic can flag a harmless literal. It is a WARN with the key name only.

## Success criteria

- SC1 `bash tests/hooks/test-review-receipt.sh` passes (R0).
- SC2 `bash tests/hooks/test-windows-smoke.sh` passes locally with no `SKIP` line; the workflow
  file parses as YAML and holds the blocking and the non-blocking Windows steps and the R1.4
  skip rule (R1).
- SC3 `bash scripts/validate-toolkit.sh` passes, and fails on a CRLF hook in a scratch copy (R2).
- SC4 `bash tests/hooks/test-python-resolve.sh` passes; on this machine sourcing the lib defines
  no `python3` function (R3).
- SC5 `bash tests/hooks/test-guard-crash.sh` passes and covers 5 guards × 3 faults (R4).
- SC6 `bash tests/hooks/test-failure-critic.sh`, `test-hooks-wiring.sh` and
  `test-mtk-doctor-liveness.sh` pass (R5).
- SC7 `bash tests/hooks/test-mtk-doctor-security.sh` passes; the planted secret is absent from
  all output (R6).
- SC8 The two review texts carry R7 and R8; `bash scripts/run-fixtures.sh` passes.
- SC9 The token-knobs page exists, is linked from `env-knobs.md` and listed in the manifest (R9).
- SC10 Every `tests/hooks/test-*.sh` that passed at the baseline still passes;
  `bash scripts/validate-toolkit.sh` prints "Toolkit validation passed".

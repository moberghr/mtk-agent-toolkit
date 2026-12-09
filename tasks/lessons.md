# Lessons Learned

> This file captures patterns and mistakes discovered during AI-assisted development.
> It is read at the start of every `/mtk` workflow.
> Commit this file — it is institutional memory for the team.
>
> **Structured mirror (v7.5.0+):** every lesson here is also stored in
> `.mtk/learnings.jsonl` (gitignored, machine-readable) for 5-layer retrieval
> at the start of specs and fixes. New lessons added via `correction-capture`
> or `promote-lesson` flow through `scripts/learnings.sh add` and write to
> both stores. Manual edits to this markdown file remain canonical for the
> team; the JSON store is rebuildable. See
> `.claude/references/learnings-schema.md`.

## 2026-04-23 — marketplace.json is a third version file the validator checks

**What happened:** After bumping `manifest.json` and `plugin.json` to 7.1.0, `validate-toolkit.sh` still failed with "Version mismatch: manifest=7.1.0 marketplace=7.0.0". The `.claude-plugin/marketplace.json` is a third file that must stay in sync.

**Rule:** When bumping version, update all three: `manifest.json`, `plugin.json`, AND `marketplace.json`. The spec change manifest must list all three.

**Why:** The validator checks all three version fields. Omitting one from the spec/plan means the bump is incomplete.

**Applies to:** Any version bump task — add `marketplace.json` to the change manifest alongside manifest.json and plugin.json.

---

## 2026-04-23 — Hook test assertions inside subshells lose their counters

**What happened:** The first version of `test-context-estimator.sh` used `(...)` subshells to isolate `source "$HOOK_IO"`. Assertions inside those subshells incremented local `pass`/`fail` counters that were never seen by the parent, producing "4/4 passed" despite 7 assertions running.

**Rule:** Hook benchmark tests must use exit-1-on-failure patterns (like existing tests), not accumulating counters. Any counter-based approach requires writing counts to a temp file and reading them back in the parent.

**Why:** Bash subshells don't propagate variable changes to the parent. Sourcing hook-io inside a subshell correctly isolates namespace but silently loses counters.

**Applies to:** Any new test in `tests/hooks/` that needs to source `hook-io.sh` and assert results.

---

## 2026-04-11 — TaskCompleted hook blocks task completion

**What happened:** The `TaskCompleted` prompt hook in `settings.json` prevents tasks from being marked `completed`. The hook fires on the event and its evaluation interferes with the state transition. Tasks stayed stuck at `in_progress` despite repeated `TaskUpdate(completed)` calls. `deleted` worked because no hook fires on deletion.

**Rule:** Do not use prompt hooks on `TaskCompleted` events — they block completion state transitions. Use the `Stop` hook for verification reminders instead, which fires on agent response completion without interfering with task state.

**Why:** Prompt hooks on state-change events can interfere with the state change itself. The `TaskCompleted` hook was designed to be informational but it silently prevents tasks from reaching `completed` status.

**Applies to:** Any settings.json configuration that uses hooks on TaskCompleted events.

## 2026-05-19 — Quoted heredoc in $(...) still tokenizes backticks

**What happened:** `$(python3 - <<'PY' ... PY)` with backticks inside the PY heredoc body caused bash on macOS to fail with "unexpected EOF while looking for matching `". Even though `<<'PY'` (quoted delimiter) should suppress expansion, the tokenizer inside `$(...)` still trips on raw backticks in the body.

**Rule:** Avoid literal backticks inside any heredoc nested in `$(...)`. Use `BT = chr(96)` in Python or write the script to a temp file with `cat > "$f" <<'PY'` and `python3 "$f"` instead of inlining.

**Why:** Triggers a confusing failure that looks like a heredoc-termination bug but is actually `$(...)` tokenization. Cost ~15 minutes of debugging.

**Applies to:** Any bash script that embeds Python or shell snippets containing backticks via heredoc within command substitution.

## Idempotency guards on JSON trails must match structurally, not by grep
- **What happened:** `spec-archive.sh` used `grep -q "\"slug\":\"$SLUG\""` to detect already-archived slugs. `$SLUG` is a regex to grep, so a slug with a metachar (e.g. `a.b`) could falsely match a different slug (`aXb`) and silently drop the archive — caught in compliance review.
- **Rule:** When checking "did I already process X?" against a JSON/JSONL trail, match with `jq -e --arg s "$X" 'select(.field == $s)'`, not `grep`. If grep is unavoidable, use `grep -F`.
- **Why it matters:** Silent NO-OP on a divergent match breaks the audit trail the feature exists to guarantee — a data-integrity failure, not a cosmetic one.
- **When it applies:** Any idempotency/dedup guard that scans a structured log keyed by a user-supplied identifier.

## Linter guard packs are ERE (grep -Ei), not PCRE — and reject empty alternation
- **What happened:** Writing `core/docdrift.txt`, I used PCRE-isms (`(?i)`, negative lookahead `(?!…)`) copied from `slopwatch.txt`, and an empty alternation branch `\]\((|#|todo)\)`. `pre-commit-linters.sh` matches with `grep -qEi`, so `(?i)`/lookahead are silently inert (case is already handled by `-i`) and the empty branch makes grep abort with "empty (sub)expression". Caught by the pack's own test.
- **Rule:** Author pack regexes as POSIX ERE. No `(?i)`/`(?!…)`. Never write an empty alternation branch — use `([x]?|a|b)` to express "optional/empty or alternatives". Always ship a `tests/hooks/test-*-pack.sh` with a positive match per rule **and** a clean negative control (e.g. `\bpan\b` must not match "Japan").
- **Why it matters:** A pattern that silently never matches is worse than no rule — it gives false confidence the smell is guarded.
- **When it applies:** Any new or edited `hooks/linter-patterns/**/*.txt` rule.

## Hard-coded sed line ranges in usage()/help silently truncate when you add lines
- **What happened:** `workflow-artifact.sh`'s `usage()` did `sed -n '4,18p'`. Adding the `remediation` subcommand's comment lines pushed `abandon` to line 21, so `--help` silently dropped it. I bumped to `4,20p` and *still* clipped `abandon` (line 21) — caught in architecture review.
- **Rule:** When a header/help block is rendered by a hard-coded line range, re-count after adding lines — or better, render to a sentinel (`sed -n '/^# Subcommands:/,/^$/p'`) so it never regresses.
- **Why it matters:** Truncated help hides real capabilities from users with no error.
- **When it applies:** Any script whose `usage()` slices its own header by absolute line numbers.

## A lesson recorded only in tasks/lessons.md doesn't stop the mistake from recurring — it needs to live in the enforced rule text too
- **What happened:** The 2026-04-23 lesson "marketplace.json is a third version file the validator checks" was already documented in this file. During the v7.17.0 release batch, the version bump was still done as a two-file operation (manifest.json + plugin.json) — `marketplace.json` was missed again and only caught because `validate-toolkit.sh` failed. The lesson existed but wasn't consulted at spec-writing time, because `CLAUDE.md` C0.1 and `.claude/rules/toolkit-structure.md` S1.4 — the rule text actually read during spec/plan drafting — still only described a two-file sync.
- **Rule:** When a `tasks/lessons.md` entry documents a gap in a Critical Rule or a numbered rule (Cx.x/S1.x/etc.), don't stop at the lesson — also fix the rule text itself. The lesson describes an incident; the rule is what future work actually reads and enforces.
- **Why it matters:** `tasks/lessons.md` is read as background context, but the rule text is what's cited and load-bearing at spec time. A lesson that never updates the rule it's about will recur indefinitely — this is the second time this exact mistake shipped.
- **When it applies:** Any lesson whose root cause is "a documented rule was incomplete," not just "an agent forgot a step." Check whether the referenced rule (CLAUDE.md, `.claude/rules/*.md`) needs a companion fix before closing the lesson.

## bash -c child shells do not inherit pipefail — verification engines report piped failures as success
- **What happened:** `verify-commands.sh` ran commands via `bash -c "$command"` under a parent `set -euo pipefail`. The child shell starts fresh: `false | tee /dev/null` exited 0 and was reported `verified` — the exact stamp the script exists to guarantee. Caught by silent-failure-hunter with a reproduced fixture.
- **Rule:** When executing user/config-supplied command strings in a child shell whose exit code you interpret, invoke `bash -o pipefail -c "$cmd"`. Parent-shell `set -o pipefail` never propagates.
- **Why it matters:** Piping through `tee`/`grep`/`tail` is a common build/test pattern; without child pipefail every such command is un-verifiable, silently.
- **When it applies:** Any script that runs assembled command strings and records verified/failed status (verify-commands.sh, future CI wrappers, eval executors).

## Skill prose that delegates verification to a script must define the engine-absent and engine-failed branches
- **What happened:** Three findings in one review wave were the same class: bootstrap's command verification had no branch for `verify-commands.sh` missing (exit 127 → agents improvise silence); converge read weak-claims JSON without checking `verify-claims.sh`'s exit code (engine crash indistinguishable from "zero findings", could read a stale file); `--update-guidelines` hashed curl error pages into the provenance pin (no `-f`, no SHA validation).
- **Rule:** Every skill step that calls a verification/provenance engine must state explicitly: (1) what happens when the engine is absent (annotate as unverified + report, never silent), (2) what happens when it exits non-zero (abort loudly; never proceed to interpret possibly-stale output), (3) network fetches feeding pins use `curl -fsSL`, validate formats (`^[0-9a-f]{40}$`), and write only after all inputs succeeded.
- **Why it matters:** A verification layer whose own failure reads as "all clear" is worse than no verification — it converts engine bugs into false confidence, defeating the feature's purpose.
- **When it applies:** Any SKILL.md step invoking verify-claims.sh / verify-commands.sh / audit-drift-check.sh or fetching pinned external content.

## Run prior-work-check before trusting a "borrow"/feature backlog — capability often already ships
- **What happened:** A competitive-analysis backlog (docs/competitive-analysis-2026-07.md) listed 5 P0 items to "borrow" from other plugins into MTK. Dogfooding it through `/mtk implement` and doing the Phase-0 recon revealed 3 of the 5 already existed: `scope-guard.sh` already parsed the spec manifest (only gap: advisory, never blocked), `verify-completion` already enforced completion evidence, and `verify-commands.sh` already ran named commands. Only the poison-floor lint was a genuine gap. The backlog had been written without auditing `hooks/`, so it recommended re-building existing capability.
- **Rule:** Before starting implementation from any externally-derived backlog (competitive analysis, "borrow" list, ticket import), run `prior-work-check` against `hooks/`, `scripts/`, and existing skills/agents. Re-scope each item to enhance-existing vs build-new *before* writing the spec, not after. An idea sourced from outside the repo has not been reconciled with the repo.
- **Why it matters:** Building a parallel implementation of an existing hook is pure waste and a drift/duplication risk (two guards, two behaviours). The single genuine gap gets diluted by four redundant items.
- **When it applies:** Any implement/batch-fix run whose task list came from outside the codebase — especially research/borrow backlogs where the author did not read the current source first.

## Global `replace_all` on a counter token rewrites the helper's own definition into infinite recursion
- **What happened:** Refactoring `run-benchmarks.sh` to add per-section tallies, I wrote `_tally_pass() { PASS=$((PASS + 1)); CUR_PASS=... }`, then ran a global replace of `PASS=$((PASS + 1))` → `_tally_pass` to convert the ~10 call sites. The replace also matched the body of the definition I had just written, producing `_tally_pass() { _tally_pass; ... }` — unbounded recursion. It was invisible in the diff summary and only caught because the harness echoed the modified file back.
- **Rule:** When a global find/replace maps token X → helper `f`, and `f`'s own body contains X, write the definition with a *different* spelling first (e.g. `PASS=$(( PASS + 1 ))` with inner spaces), or exclude the definition line, or do the replace before adding the definition. After any `replace_all`, re-read the definition site specifically.
- **Why it matters:** Self-referential rewrites produce a script that passes `bash -n` (syntax is valid) and only fails at runtime, potentially as a hang rather than an error. Any "extract this into a helper" refactor done by global replace has this shape.
- **When it applies:** Every `Edit(replace_all: true)` where the replacement introduces a call to a function whose body contains the searched token — counters, loggers, accumulators, wrappers.

## A mutating `gh`/`git` command piped to `tail` turns an interactive prompt into a silent 3-minute timeout
- **What happened:** `gh pr merge 272 --squash 2>&1 | tail -5` ran to the full Bash-tool timeout and returned `(No output)`. The merge itself had already succeeded (the PR showed `MERGED` seconds later) — `gh` then blocked on its post-merge `Delete the branch?` prompt waiting on stdin, and `tail` buffers until EOF, so the prompt text never surfaced. Diagnosed as a permission denial at first, because the only visible signals were a long stall and an empty result.
- **Rule:** For any *mutating* `gh`/`git` invocation: (1) pass the flags that remove the prompt — `gh pr merge` needs `--delete-branch` or `--no-delete-branch` on top of `--squash`; (2) redirect stdin with `< /dev/null` so a surviving prompt fails fast instead of blocking; (3) do **not** pipe it through `tail`/`head` — buffering hides the prompt and the error. Reserve pipe-to-`tail` for read-only chatty commands. Prompt-proof the environment too: `GH_PROMPT_DISABLED=1`, `GIT_TERMINAL_PROMPT=0`, `GH_PAGER=cat`, `GIT_PAGER=cat` (the pager is the same hang class — `gh pr view` / `git log` block in `less` whenever a TTY is detected).
- **Why it matters:** The failure presents as the *tool layer* misbehaving (hang, then denial) rather than the command waiting for input, so the real cause is invisible and debugging goes to hooks and permissions. Worse, the mutation already landed — retrying a merge/push that "timed out" risks acting on state that already changed. Windows shells (Git Bash/ConPTY) misreport TTY status more often, so `gh`'s own non-interactive detection cannot be relied on.
- **When it applies:** Every agent-issued `gh pr merge` / `gh pr create` / `gh release create` / `git push` / `git rebase`, and any command whose output is piped while it might still ask a question.

## A benchmark whose assertion cannot fail is worse than a missing benchmark
- **What happened:** `run-benchmarks.sh` had `VAL_OUT=$(bash scripts/validate-toolkit.sh 2>&1 || true)` followed by `VAL_EXIT=$?`. The `|| true` lives *inside* the command substitution, so the assignment always succeeds and `$?` is always 0 — the assertion `validate-toolkit passes (exit 0)` had never been capable of failing. Found while making benchmark numbers publishable; publishing it would have published a guaranteed-green result as evidence.
- **Rule:** `VAR=$(cmd)` sets `$?` from the *assignment*, and `|| true` inside the substitution pins it to 0. To capture a real exit code: `rc=0; OUT=$(cmd) || rc=$?`. Audit every `X=$?` that follows a command substitution.
- **Why it matters:** A vacuous assertion is a false negative generator that also reads as coverage. It is strictly worse than no test, because it suppresses the instinct to add a real one.
- **When it applies:** Any bash test harness, CI gate, or verification script that captures both output and exit status from one command.

## A gate that flakes on innocent files is a gate people learn to skip
- **What happened:** `.claude/settings.json` hook commands were re-anchored on `${CLAUDE_PLUGIN_ROOT}` — a variable that only resolves in a plugin's `hooks/hooks.json` — breaking all 13 hooks at once. `validate-toolkit.sh` has a deterministic `check_hook_anchor` guard for exactly this (added after the same breakage in `aafae79`), but its S3.1 scan ran `head -15 "$script" | grep -q` under `set -o pipefail`: when grep matched and exited, head took SIGPIPE (141) and pipefail reported a *spurious* S3.1 violation on a random file each run. The validator was crying wolf, and the real regression sat unnoticed in the working tree.
- **Rule:** Never pipe a producer into an early-exiting consumer (`grep -q`, `grep -m1`, `head -1`) under `pipefail` — the consumer's success becomes the producer's SIGPIPE becomes a false failure. Reshape as `grep -q pattern <(head -N file)` (process substitution discards the producer's status) or use a consumer that reads to EOF (`grep -c`). And when a validation gate reports a failure that looks impossible, re-run it twice before believing it: a *moving* accusation is a race in the gate, not N broken files.
- **Why it matters:** The repo's C0.8 makes this validator the gate for every change. A gate with a false-positive race erodes exactly the habit it exists to build — the second occurrence of the anchor breakage landed in a tree where the gate was already distrusted noise.
- **When it applies:** Any `set -euo pipefail` script piping into `grep -q`/`head`; any CI or pre-commit gate whose failures are nondeterministic or name a different culprit per run.

## 2026-08-19 — A gate's exit code must never travel through a pipe

**What happened:** `bash scripts/validate-toolkit.sh 2>&1 | tail -2 && git commit …` committed on a RED validator: the pipeline's exit code is tail's (0), so the `&&` chain sailed past the failure. The validator had actually failed (a reference frontmatter error) and the commit landed anyway — caught only because the error text happened to scroll by.

**Rule:** When a command's exit code gates the next step, never pipe its output. Run it bare with output to a temp file (`cmd > /tmp/out 2>&1; rc=$?`), then display the tail separately. `set -o pipefail` in scripts helps but does not exist in interactive one-liners.

**Why:** A pipeline's status is the last command's. `| tail`/`| head` on a gate silently converts every failure into success — the same family as the S3.17 SIGPIPE class, from the opposite direction (there the pipe fabricates failure; here it fabricates success).

**Applies to:** Any `validate && commit`, `test && push` chain — in scripts, CI steps, and especially ad-hoc terminal one-liners.

## 2026-09-09 — Editing the security gate: the live hook reads your command text, not your intent

**What happened:** While widening `security-gate.sh`'s read-only exemptions, two consecutive Bash calls were denied by the very hook under edit. A probe script and a heredoc-fed python edit both carried the gate's trigger strings (a recursive delete on a broad path, a force push to main) as literal text inside the command, and the PreToolUse hook judges the command text. Each denial cost a full re-plan turn.

**Rule:** When a change touches `hooks/security-gate.sh` or a test that asserts on its trigger strings, write the edit or probe script to the scratchpad with the Write tool and execute it by path; build trigger literals at runtime (`"rm -$(printf 'rf') /"`) as `test-security-gate-falsepos.sh` already does; keep commit messages and PR bodies free of the literals (`git commit -F`, `gh pr create --body-file`).

**Why:** The gate cannot tell a mention from an execution when the mention sits in a non-read-only segment (`gate "…"`, a heredoc body). That is by design — the fix for false positives is narrower exemptions, not a gate that trusts context it cannot see.

**Applies to:** Any hook whose deny patterns you must reproduce verbatim in code, tests, docs, or commit text.

## 2026-09-21 — Same-wave implementers share one working tree: a gate failure may be another batch's transient

**What happened:** Three W0 implementers ran concurrently in one checkout. One saw `validate-toolkit.sh` fail on a stray fixture another batch had just created and deleted seconds later; another saw a colleague's half-edited files inside its own evidence tree.

**Rule:** When a batch gate fails on a file the batch did not touch, re-run once before treating it as a regression, and confirm with `git stash` if still unclear. Never schedule two batches that touch one file in the same wave.

**Why:** Without per-batch worktrees, verification evidence is computed on a tree that includes other in-flight edits; the plan's file-disjointness guarantee is what keeps that harmless.

**Applies to:** `subagent-implementation` with `MTK_BATCH_WAVE_MAX > 1`.

## 2026-09-21 — validate-handoff sees git renames as R, not D — do not declare rename sources as delete entries

**What happened:** Declaring the five `git mv` source paths as `action: delete` in the sidecar made four of them report as "declared but NOT touched": git `-M` classified them as renames, and only the one below the similarity threshold appeared as a deletion.

**Rule:** For a `git mv`, declare only the destination (`create`) in `change_manifest` and record the rename in its `purpose`; add a `delete` entry only for a source that `git diff --name-status -M` itself reports as `D`.

**Why:** The drift tool's "touched" set is what git reports; declaring paths git does not list turns an accurate rename into a false drift finding.

**Applies to:** Any spec whose plan renames files.

## 2026-09-21 — The approval seal binds the spec markdown — post-approval notes belong in the sidecar, not the spec body

**What happened:** Two clarifying notes appended to the spec `.md` after the gate flipped `verify-seal` to STALE; the run reverted them and kept the notes in the sidecar's `implement.drift_notes`.

**Rule:** After Phase 2.5, treat `docs/specs/<slug>.md` and the plan as read-only. Record drift notes, waivers and review outcomes under the sidecar's `implement.*` fields, which the seal does not bind. Re-seal only on an engineer re-approval.

**Why:** The seal exists so a post-approval edit cannot keep the approval; a note that changes bytes is indistinguishable from a moved goalpost.

**Applies to:** Every `implement` run after `plan_trust_gate` has sealed.

## 2026-09-21 — Never round-trip .claude/manifest.json through json.dump

**What happened:** The manifest mixes literal and `\u`-escaped non-ASCII across entries and has no trailing newline; a `json.load`/`json.dump` edit rewrote ~40 unrelated lines and added a newline, hiding the real change and colliding with concurrent batches' edits.

**Rule:** Edit the manifest as text (Edit tool or `sed` on the specific keys). If python is unavoidable, restore each untouched line's original bytes from `git show HEAD:.claude/manifest.json` and strip the trailing newline; verify with `git diff` showing only the intended keys.

**Why:** A diff that touches 40 lines to change 4 defeats review and makes the concurrent-edit race in a shared tree far more likely.

**Applies to:** Any batch that adds, renames or re-describes manifest entries.

## 2026-09-21 — When a later batch renames what an earlier batch documents, the earlier batch writes the post-rename names

**What happened:** B4 authored `AGENTS.md`'s routing tables a full wave before B5 renamed the two skills they list; nothing later re-touched `AGENTS.md`, so carrying the then-current names would have shipped two dead references. The plan-gap reviewer caught it before the gate.

**Rule:** When batch N documents identifiers that batch N+k renames, state in batch N's acceptance that it writes the post-rename identifiers (or reorder so the documenting batch runs last), and make the stale-reference success criterion match bare mentions, not only paths.

**Why:** Wave order is a dependency graph over files, not over the names inside them; a doc authored early is silently invalidated by a rename it does not depend on.

**Applies to:** `planning-and-task-breakdown` for any change that renames skills, files or commands referenced by hand-written docs.

## 2026-09-23 — Run a spec's scoring threshold against the repo's real data before sealing

**What happened:** `scripts/lesson-score.sh` implemented the approved formula exactly and passed every fixture test, but on this repo's own `.mtk/learnings.jsonl` it flagged 24 of 32 lessons `due` — all brand-new (a one-off lesson starts at 0.30, below the 0.40 line) — and turned `lesson-refresh` into newest-first triage. Only the Stage 1 reviewer running it on real data caught it; it cost a spec amendment and a re-seal.

**Rule:** When a spec introduces a score, threshold or ranking, compute it over the repo's real inputs during plan-gap review and state the resulting distribution (how many items it flags) in the spec before the approval gate.

**Why:** Fixtures are built to match the formula, so they cannot show that the formula itself is wrong for the data it will actually see.

**Applies to:** `spec-driven-development` and plan-gap review for any change that adds a score, threshold, ranking or classifier.

## 2026-09-23 — `>>file 2>/dev/null` does not silence a failed open; wrap it in braces

**What happened:** In `hooks/fact-force-guard.sh`, `printf … >>"$f" 2>/dev/null || exit 0` both leaked `Permission denied` (redirections apply left to right, so the `>>` open error prints before stderr is redirected) and, worse, exited before the advisory/deny — an unwritable `TMPDIR` silently disabled the guard, including `MTK_FACT_FORCE_ENFORCE=1`.

**Rule:** Write best-effort hook state as `{ printf '%s\n' "$x" >>"$f"; } 2>/dev/null || <handle>`, and never let a failed state write skip the guard's own advisory or deny — emit first, degrade the one-time-deny to advisory if the mark cannot be recorded.

**Why:** A guard that turns itself off when its scratch file is unwritable fails open in exactly the sandboxed environments where nobody is watching.

**Applies to:** Any hook or script appending to a state or log file under `set -euo pipefail`.

## 2026-09-23 — Doc-writing subagents describe planned MTK artifacts as existing

**What happened:** The research-note implementer wrote that MTK "already has" a .claude/harnesses record in both `docs/ecc-harness-adapters-2026-09.md` and a reference line in the migration plan. The file is only planned in WS7 and does not exist; the subagent read the plan's future-tense design as current state.

**Rule:** Before accepting a doc sentence of the form "MTK already has/does X", check it with `ls`/`grep` against the tree, and phrase planned artifacts as "WS<n> plans X".

**Why:** A plan document that claims an artifact exists steers later work streams to skip building it.

**Applies to:** Reviewing docs, research notes or plans written by an implementer subagent.

## 2026-10-01 — The Claude directory portal times out on a large plugin folder; bisect it with throwaway branches

**What happened:** Validate in the directory portal (claude.ai/directory/manage) answered "The request took too long" on every attempt for 2 hours for `mtk-agent-toolkit@main` (plugin folder = repo root, ~475 files), while `gh-pages` and a third-party plugin returned in seconds. Every size limit in the pre-submission checklist was met. Bisecting with `dirtest/*` branches (validated via the portal's Branch field) showed each half of the repo and a 277-file runtime-only tree validating fine, while main minus any one component still timed out — the cost was the total payload.

**Rule:** Point the directory at a slim branch holding only the runtime payload (`scripts/build-plugin-branch.sh`, published by `release.yml`), never at a dev branch. When the portal fails without a named finding, bisect the tree on throwaway branches in the portal before guessing at causes.

**Why:** The portal's timeout carries no diagnostic, and its documented limits (50 MiB, 10,000 files) are not the binding constraint; only experiment finds the real one.

**Applies to:** Submitting or updating MTK (or any large plugin) in the Claude plugin directory; adding dev-only content to `main` that the slim-branch filter may need to exclude.

## 2026-10-01 — A dry run that creates refs belongs in a scratch clone, not the real repo

**What happened:** An implementer brief asked for a real-repo dry run into `plugin-dryrun-b2` followed by `git branch -D`. The permission system blocked the delete, stranding the ref; the orchestrator could not run it either without laundering the denial, so it went back to the engineer.

**Rule:** In implementer and reviewer briefs, put any step that creates refs into a scratch clone (`git clone -q <repo> <scratch>`) or a fixture repo, and say so explicitly; never plan a create-then-delete of a ref in the engineer's repo.

**Why:** Ref deletion is commonly permission-gated, so a create step that succeeds and a cleanup step that is denied leaves residue only a human can clear.

**Applies to:** Briefing subagents for dry runs, release rehearsals or ref-mutating tests.

## 2026-10-21 — A new hook event needs three test edits, and a retired hook name stays retired

**What happened:** Registering a `PostCompact` hook made `test-hooks-wiring.sh` fail twice, on its pinned (event, matcher) table and on its cut list of retired hooks, because the new file reused the retired name `post-compact.sh`. `test-mtk-doctor-liveness.sh` failed as well, because it re-derives the event-rare set independently. The implementer "fixed" the cut list by deleting the banned name.

**Rule:** When you add a hook event, update `hooks/hooks.json`, `hooks/lib/hook_registry.py` (rarity), the expected table in `test-hooks-wiring.sh` and the rarity derivation in `test-mtk-doctor-liveness.sh` in the same batch. Never reuse a name on the wiring test's cut list. Pick a new name; the list exists to keep the old hook from coming back.

**Why:** Those tests are deliberately independent oracles, so they do not follow the registry. Deleting a cut-list entry silently re-opens a door that a past release closed on purpose.

**Applies to:** Any change to `hooks/hooks.json` registrations, especially new events.

## 2026-10-21 — "references.index out of sync" is a stale local artifact, not a repo defect

**What happened:** `validate-toolkit.sh` failed on `main` with "references.index out of sync". It was reported as an inherited repo failure and planned as a release-batch fix, until `git check-ignore` showed that `.claude/references.index` is a gitignored build artifact.

**Rule:** When `validate-toolkit` reports the index out of sync, run `bash scripts/build-references-index.sh` locally and re-validate. Never commit the index, and never report it as a defect on the branch.

**Why:** The file is regenerated per checkout, so its drift says nothing about the commit being validated.

**Applies to:** Baseline captures and release checks that run `validate-toolkit.sh` in a long-lived checkout.

## 2026-10-21 — Review-lane briefs must ask for the coverage block

**What happened:** Lanes dispatched without an explicit request returned `findings` and `files_reviewed` but no `coverage` object. `review-coverage.sh` would have marked them `ABSTAINED: incomplete`, so each lane had to be resumed to add the block.

**Rule:** Every review-lane brief asks for `coverage.no_issues` and `coverage.skipped[{file, reason}]`, which together with `findings[]` must account for every path in the changed-file list. It also tells the lane to write its JSON to `$RUN/review/lane-<name>.json` and run `review-coverage.sh` on it before replying.

**Why:** Coverage is what proves that a PASS covered the whole diff. A lane that omits it costs a second round-trip, or a review that cannot pass.

**Applies to:** Phase 4 dispatch in `implement`, and `code-review-and-quality`.

## 2026-10-21 — Appending a line to .gitignore needs a trailing-newline check first

**What happened:** `printf '.mtk/\n' >> .gitignore` turned `node_modules` into `node_modules.mtk/` when the file had no trailing newline. The same pattern already sat in `mtk-doctor --fix`, and a reviewer reproduced it.

**Rule:** Before appending to any line-oriented file, add a newline when the file is non-empty and does not end in one: `[ -s f ] && [ -n "$(tail -c 1 f)" ] && printf '\n' >> f`.

**Why:** Editors and generators often leave the last line unterminated, and a glued entry silently breaks both the old rule and the new one.

**Applies to:** Doctor `--fix` paths, bootstrap snippets, and any script that appends to `.gitignore`, `.mtkignore` or `.claudeignore`.

## 2026-10-21 — Check the PR state before continuing on a branch someone named

**What happened:** The engineer asked to "continue on this branch" for PR-2. The PR-1 pull request (#128) had been merged about 20 minutes earlier, so new commits on that branch would need a new PR. Nothing in the session knew this until the run checkpointed itself and `gh` reported `PR #128 MERGED`.

**Rule:** Before planning commits or a PR onto an existing branch, run `workflow-artifact.sh resume <uuid>` online, or `gh pr list --head <branch> --state all`. When the PR is merged or closed, ask where the new work goes. Never assume a branch named earlier is still open.

**Why:** A branch named in the request is a snapshot of the moment it was typed. Merges happen in parallel, and the cost shows up only at commit or push time.

**Applies to:** implement, batch-fix and handoff runs that continue an earlier PR's branch, and any resume after `/clear`.

## 2026-10-21 — Two progress sources: the explicit list wins, the counter is only a fallback

**What happened:** The first checkpoint design marked a unit done when its id was in `completed_batches[]` **or** it was among the first `batches_completed` units. B5 finished before B1, so `batches_completed=1` would have marked B1 done, and the validator would then have rejected a `--next` naming the unit actually in progress.

**Rule:** When state carries both an explicit list of finished ids and a count, use the list exclusively whenever it is non-empty. Fall back to "first N in plan order" only when no list exists.

**Why:** Waves and parallel batches finish out of order. A count cannot say which units finished; a union of the two silently invents progress.

**Applies to:** Anything that renders or validates batch progress: the checkpoint note, resume drift, dashboards (PR-3), receipts.

## 2026-10-21 — Bump all three manifest versions at once, after the last batch

**What happened:** During B6 I bumped `plugin.json` and `marketplace.json` to 9.4.0 while a B4 implementer was still running `validate-toolkit` as its gate. Its C0.1 check (all three versions equal) would have failed on a manifest it did not own. I reverted, waited for B4, then bumped all three in one edit.

**Rule:** A version bump is one atomic edit of all three manifests. It is made only after every batch whose verify runs `validate-toolkit` has returned.

**Why:** A half-bumped tree fails C0.1 for everyone sharing the working tree. The failure lands on an innocent batch, which then wastes a respawn diagnosing it.

**Applies to:** The release batch of any multi-batch MTK run with concurrent or pending implementers.

## 2026-10-21 — Never list tasks/lessons.md or tasks/todo.md in a spec's change_manifest

**What happened:** The PR-2 sidecar listed `tasks/lessons.md` for Phase 7. `validate-handoff.sh` excludes todo and lessons files from "actually touched", because it treats them as collateral, the same way `scope-guard.sh` does. So the drift check reported a critical "declared but NOT touched" for a file that had in fact been edited.

**Rule:** Keep `tasks/lessons.md` and `tasks/todo.md` out of `change_manifest` and `plan.batches[].files`. They are workflow collateral, written by every run.

**Why:** Listing them turns a clean drift check into a false critical, and the false critical teaches people to ignore drift findings.

**Applies to:** Spec sidecars written by implement and batch-fix.

## 2026-12-08 — An optional `source` built from `$(cd … && pwd)` kills the script when the directory is missing

**What happened:** `scripts/review-receipt.sh` gained `_p="$(cd "$(dirname "$0")/../hooks/lib" 2>/dev/null && pwd)/python-resolve.sh"` followed by `[ -f "$_p" ] && . "$_p"`. The comment said "lib absent ⇒ plain python3". Under `set -e` a bare assignment takes the status of its command substitution, so a copy of the script with no `hooks/lib` beside it exited 1 with no message, before argument handling, on every platform. The tests passed because the directory always exists in the repo. The compliance reviewer reproduced it with a scripts-only copy.

**Rule:** Resolve an optional lib's directory with `d="$(cd … 2>/dev/null && pwd)" || d=""`, then source only when `d` is non-empty and the file exists. Test "absent" by copying the script alone into a scratch directory, not by removing the file from a directory that still exists.

**Why:** "The file may be absent" and "the directory may be absent" are different failures under `set -e`, and only the first is visible in a full checkout.

**Applies to:** Any script that sources a helper it claims to work without.

## 2026-12-08 — A check that quotes a config value in its finding needs a shape gate and a partial-leak test

**What happened:** The new `mtk-doctor` MCP check named the unpinned package in its WARN. With `npx --auth-token <secret> pkg` the "package" it named was the secret. After the first fix (skip option values), a token passed as `--package=<token>` or as the first positional was still echoed, and a mutation that printed the first 6 characters of a secret survived the test, which only looked for the whole string.

**Rule:** A finding echoes user config only when the value matches a strict shape for what it claims to be and does not match a token shape; otherwise it names the key and says what is wrong. The test plants a distinctive secret and asserts that a short prefix and a mid-slice are absent, in every output mode.

**Why:** Doctor output is pasted into issues and chats. "Never prints the value" is a claim about every argument position, and a whole-string grep proves only one of them.

**Applies to:** `scripts/mtk-doctor.sh`, `scripts/secret-scan.sh`, and any hook or script that reports on settings, `.mcp.json`, env or command lines.

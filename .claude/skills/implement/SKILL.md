---
name: implement
description: Use for substantial work that adds a feature, a public contract such as an endpoint, or a multi-file behavior change; the full loop of spec, plan, batched implementation, verification and review.
type: skill
allowed-tools: Read, Write, Edit, Bash, Glob, Grep, Agent, AskUserQuestion
argument-hint: <feature description, or a spec/plan path>
user-invocable: true
---

# MTK Implement — Full Feature Loop

## MTK File Resolution

Resolve MTK skill/reference/script paths per `.claude/references/mtk-file-resolution.md` unless the router already stated `MTK_ROOT=<path>` this session; `CLAUDE.md`, `.claude/tech-stack`, `.claude/rules/`, `tasks/`, `docs/`, `.mtk/` stay project-relative.

---

The entry point for substantial work: a feature, a public contract, or a behavior change across several files. Stack specifics come from the active tech stack skill; detail lives in the skills and `implement-*` references each phase names.

## Goal, order and done

**Goal.** Deliver the change the engineer asked for, inside a scope they approved, with evidence that it works and a review that someone other than its author could trust.

**What has to happen in order, and why.** Everything else in this skill is yours to sequence, combine or skip with a stated reason.

1. Spec, plan and todo are on disk before the approval gate, so the engineer approves something they can read and edit.
2. The engineer approves at Phase 2.5 before any source edit, and the approved scope is sealed. Approval is never inferred from the original request. Added scope goes back to the gate; reduced scope does not.
3. The baseline is captured before the first edit, or the run says it has none. Without it a red test later cannot be told from one that was already red.
4. Edits stay inside the approved manifest, and tests land with the code they cover.
5. Drift check, verification and review run on the finished change, once, before it is reported complete.

**Done** means: every success criterion is verified with fresh evidence (`verification-before-completion`), the drift check is clean, the review has passed with every lane accounted for, and the final report says what ran and what did not.

**Bookkeeping.** `"$WFA"` writes never get a turn of their own: append them with `&&` to the command they record, or group them in one `"$WFA" batch "$MTK_WF_UUID" <op> -- <op> …` call. Only `init`, `list`, `read` and `verify-seal` run alone. Record a phase that did not run as `event phase_skipped --data '{"phase":"<id>","reason":"<why>"}'`, never as passed.

## Phase 0: Load Context

1. **Workflow artifact** (`.claude/skills/workflow-artifacts/SKILL.md`). Plugin installs have no project-relative helper and `CLAUDE_PLUGIN_ROOT` is not set in the Bash environment (Claude Code substitutes the braced form into skill text at load time), so resolve it once and use `"$WFA"` throughout:
   ```bash
   WFA="$([ -n "${MTK_HELPER_ROOT:-}" ] && echo "$MTK_HELPER_ROOT/scripts/workflow-artifact.sh" || ([ -f scripts/workflow-artifact.sh ] && echo scripts/workflow-artifact.sh || echo "${CLAUDE_PLUGIN_ROOT}/scripts/workflow-artifact.sh"))"
   ```
   Run `"$WFA" list`. If one active `BUILD` workflow exists for this feature, ask via `AskUserQuestion` whether to resume it or start a new one. Otherwise prune, init and mark the phase in one call (the phase goes in `--data`): `"$WFA" prune --older-than 30 >/dev/null; MTK_WF_UUID=$("$WFA" init BUILD --goal "<one-line user goal>") && "$WFA" event "$MTK_WF_UUID" phase_started --data '{"phase":"phase-0"}'`.
2. **Context** (`.claude/skills/context-engineering/SKILL.md`): it resolves the stack for the files in scope and loads the stack skill and the references each phase needs. If neither `AGENTS.md` nor `CLAUDE.md` exists, stop and tell the engineer to run `/mtk-setup`.
3. **Lessons** for the scope (`learnings.sh query --phase implement`, else `tasks/lessons.md`, resolved from the main worktree).
4. **Dirty set.** Run `git status --porcelain` and remember the paths already modified or untracked. The spec's dirty-worktree step and the Phase 2.9 collision check need to tell "dirty before we started" from "dirty because this run touched it".

Output: `--terse` reports only decisions, actions, findings and evidence; `--verbose` adds rationale and alternatives; the default gives brief rationale for non-obvious decisions.

## Phase 0.5: Brainstorm (When Needed)

When the approach is unclear or several designs are plausible, follow `.claude/skills/brainstorming/SKILL.md` before writing the spec. Skip it when the engineer specified the approach or only one design is viable.

## Phase 0.7: Ingest a Supplied Plan or Spec (When Provided)

When the engineer hands over a spec or plan (a path, or an on-disk `docs/specs|plans/*.md` the request references), it is the source of truth. Do not write a new one over it or beside it under a `-impl` / `-v2` name.

- Record its path (`results.spec_path` / `results.plan_path`). Validate a JSON sidecar against `.claude/schemas/handoff.schema.json`, or derive one via `spec-driven-development` / `planning-and-task-breakdown` without rewriting the engineer's markdown.
- A supplied plan may be stale. Run `prior-work-check` in its existing-plan reconciliation mode, which classifies each batch `already-satisfied` / `partially-done` / `not-started` with `file:line` evidence. Mark satisfied batches complete in the sidecar and `tasks/todo.md`, and surface partially-done ones for the engineer to re-scope. No source edits in this phase.
- Author whichever half is missing (a supplied spec still needs a plan). The Phase 2.5 gate runs on the adopted and reconciled scope as it would on a fresh one.

## Phase 1: Produce The Executable Spec

Follow `.claude/skills/spec-driven-development/SKILL.md`. Ask about real ambiguity (two plausible designs, an undefined scope edge, an open architectural choice) via `AskUserQuestion` before drafting: the Phase 2.5 gate is a go/no-go on a fully informed plan, not the place open questions first appear.

Save the spec to `docs/specs/YYYY-MM-DD-<feature-slug>.md` and record `results.spec_path`. It carries the scope classification, change manifest, test manifest, batches, assumptions and risks. Extended spec mode (EARS + `lint-ears.sh`, INVEST+C, Constitution Check, baseline delta) applies when the engineer asks for it or the rigor level is MAX.

## Phase 2: Write The Task Breakdown

Follow `.claude/skills/planning-and-task-breakdown/SKILL.md`. Write `tasks/todo.md` (checkable batches and review items) and `docs/plans/YYYY-MM-DD-<feature-slug>.md` (same date and slug as the spec).

Then build the context pack, the one file a delegated implementer or a reviewer reads instead of CLAUDE.md, the stack skill and the full guidelines:

```bash
bash scripts/build-context-pack.sh "$MTK_WF_UUID" docs/specs/<date>-<slug>.json \
  && "$WFA" set "$MTK_WF_UUID" results.plan_path=docs/plans/<file> results.todo_path=tasks/todo.md \
       results.context_pack=.mtk/workflows/"$MTK_WF_UUID"/context-pack.md
```

It selects guideline sections by the kinds of files in the manifest, and its `## Applicable rules` lists the `.claude/rules/` files whose globs match; reviewers read those and no others. Pass the path, not the body, to every subagent, and rebuild it when the manifest is amended.

## Rigor Score (Continuous Ceremony Scaling)

Compute from the JSON sidecar after Phase 2, and recompute when the approved scope shrinks. The level sizes the review and the evidence; it does not choose who writes the code.

| Score | Level | Stage 2 reviewers | Baseline capture | `MTK_AUTO_PROCEED` |
|---|---|---|---|---|
| ≤ 3 | LIGHT | conditional | on request | eligible |
| 4–7 | STANDARD | conditional | on request | eligible |
| 8–11 | HIGH | `test-reviewer` + `context-miner` always; `architecture-reviewer` on boundary/slice | always | no |
| ≥ 12 | MAX | both + `silent-failure-hunter` + `context-miner` | always | no |

`batches >= 3`, `>= 6` non-mechanical `change_manifest` entries, or `security_impact != "none"` forces at least HIGH. State the score and level in one line at the gate, e.g. `Rigor: HIGH (score 9 — 3 batches, 8 files, security_impact=new-auth-path)`. The points table, the external vs internal-tooling contract rule, the mechanical definition and the recompute guardrails are in `.claude/references/implement-rigor-scoring.md`.

## Phase 2.4: Manifest Pre-Flight (Destinations)

A manifest can name a directory that does not exist, a file that lives elsewhere, or a filename shape no sibling uses. Found here it costs one edit; found at Phase 3.5 it costs a drift record and rework. Run it on the sidecar the gate is about to seal:

```bash
bash scripts/manifest-preflight.sh --human docs/specs/<date>-<slug>.json ; "$WFA" event "$MTK_WF_UUID" manifest_preflight --data '{"critical":<n>,"warning":<n>}'
```

Critical findings (MP001/MP002) block the gate: repoint the entry at the real path (MP002 names it) and re-run. Warnings (MP003–MP006) get an answer, not a waiver. MP004 in particular means reading how the codebase does this today; if the pattern really is new, say so in the spec as a design decision.

## Phase 2.5: Approval Gate (stop here)

Ask via `AskUserQuestion` (load it with `ToolSearch` if deferred; if the harness does not expose it, see the reference's fallbacks). Until the engineer answers, run read-only Bash only and make no source edits.

Print the plan in the terminal first, the content and not just paths: a scope/batch-count/rigor header line, the full `tasks/todo.md`, a per-batch breakdown (title, files, acceptance criteria, boundary), a `Gate sequence:` line, then the spec, plan and todo as bare repo-relative paths. If the session context has the `WORK SESSION:` line, also open the spec beside the terminal with the reference's best-effort `work show` line; it is silent and never blocks the gate.

Options: `Approve & run until done` · `Approve (interactive)` · `Edit first` · `Revise` · `Show full plan & spec in terminal`. In autonomous mode (`Approve & run until done`) do not ask again in Phases 3–7; when something needs the engineer, stop and report.

On approval, record the gate and seal the scope so a later edit cannot silently keep the approval:

```bash
"$WFA" batch "$MTK_WF_UUID" gate plan_trust_gate pass --reason "<approve mode>" -- seal
```

`MTK_AUTO_PROCEED=1` may take the recommended option only when the spec has no open decisions and no `[ASSUMED]` claims, there are no BLOCKING plan-gap findings and no open package-legitimacy checkpoint, the scope is neither breaking-change nor high `security_impact`, and the level is LIGHT or STANDARD. `.claude/references/implement-approval-gate.md` has the full rendering spec, what counts as approval, the complete precondition list, harness fallbacks, multi-spec `gate_scope` and standing-approval expiry.

## Phase 2.9: Pre-Flight (Collision, Dispatch, Baseline)

After approval and before the first edit (detail: `.claude/references/implement-preflight.md`):

1. **Collision.** Is another session or a dirty tree already touching a manifest file? If so, stop and ask (autonomous: stop and report).
2. **Dispatch capability.** Record whether this session can dispatch subagents (`dispatch_capability`; `MTK_SUBAGENT_DISPATCH=0` declares it absent). It decides whether a batch may be delegated and whether Phase 4 can fork its reviewer lanes. It never changes the rigor level.
3. **Baseline.** Capture build, test and typecheck state at the base commit. On by default at HIGH/MAX; `MTK_BASELINE_CAPTURE=1`/`=0` forces or skips. With no baseline, later checkpoints and the final report say so.

At HIGH/MAX, recommend a dedicated worktree and pin the branch before the first edit (`incremental-implementation` → *Batch policy*).

## Phase 3: Implement In Batches

Implement the batches yourself, in dependency order, following `.claude/skills/incremental-implementation/SKILL.md`: only in-manifest files, tests in the same batch, a green build and tests before the next batch, the batch ticked in `tasks/todo.md`. Test policy (failing test first, test level, no in-memory provider for database semantics, reading a dependency's real surface) is in that skill's *Batch policy*.

Delegating a batch to an implementer subagent is available when it pays: independent batches that can run in parallel as a wave, or a batch whose reading would flood this context. `.claude/skills/subagent-implementation/SKILL.md` says when that holds and how to check what comes back. It is never required by the rigor level.

Follow `security-and-hardening` when the scope touches auth, financial state, secrets or infra, and `research-context` when a choice depends on current external practice.

After the last batch, run the full test command, write an explicit behavioral diff, and close the phase in the same call: `<full test cmd> && "$WFA" batch "$MTK_WF_UUID" gate phase_exit_gate pass --reason "all batches green" -- event phase_completed --data '{"phase":"phase-3"}'` (on red, record `fail` and stop).

## Phase 3.5: Spec-Drift Check

Follow `.claude/skills/spec-drift-detection/SKILL.md`: files touched vs `change_manifest`, public contracts vs `public_contracts`, `security_impact` vs the security-surface files actually touched, and `out_of_scope` vs what was delivered. Review starts only when drift is clean, and drift is never repaired silently:

- The implementation is wrong: fix it within the manifest and re-run the check.
- The spec was incomplete: amend the spec and sidecar via `spec-driven-development`, re-open the Phase 2.5 gate for the added scope, and re-run.
- The scope shrank (batches deferred, dropped or split to a follow-up, with no new file, contract or security surface): no new approval is needed. Recompute the rigor level from what remains, record the transition on the artifact, and continue at that level.

## Phase 4: Review (Two-Stage)

Run `verification-before-completion`, then read `.claude/references/implement-review-lanes.md`, the single source for the lane set at each rigor level, the dispatch inputs, the review protocol (candidates, `review-input --record` / `--check`, `review-coverage.sh`, `finding-verifier` at HIGH/MAX, the receipt) and lane accounting. Stage 1 `compliance-reviewer` checks against the sealed spec; re-check the seal with `verify-seal`, and do not complete against a STALE one. Stage 2 runs once Stage 1 has no Critical findings. This is the run's one review: there are no review passes between batches.

## Phase 5: Fix Review Findings

Fix every critical issue, and every warning unless you record a one-line waiver with its reason (a valid `pre_existing` finding goes to the follow-up list, per `review-finding-schema.md`). Then re-run the build and tests and the reviewers whose findings you fixed. At most 3 review iterations; pass the merged findings to `remediation … --findings` so a stall escalates early (`implement-review-lanes.md` → *Iteration cap*).

## Phase 6: Cleanup

Follow `code-simplification` (built-in `/simplify` on Claude Code, with its finance carve-outs). If it changes code, re-run the build and tests.

## Phase 7: Compound (Learn And Strengthen)

If the run taught something a future run would otherwise relearn, record it; if it did not, say so and move on.

- A wrong spec assumption, a surprising framework behavior, a review finding that exposed a gap in the standards, or an engineer correction goes to `tasks/lessons.md`: what happened, the rule next time, why, and when it applies.
- A lesson with 3 or more similar entries, or a new stable pattern, becomes a proposed rule for `AGENTS.md`/`CLAUDE.md`. Propose it; do not edit the constitution silently.
- A security or compliance issue found in review goes to `.claude/references/pre-commit-review-list.md`.
- If this run reduced ceremony (a reviewer lane, a gate) for a reason a previous run in this repo already recorded, propose the durable fix (the env declaration such as `MTK_SUBAGENT_DISPATCH=0`, or a lesson naming the constraint) instead of logging it again.

## Phase 7.5: Archive (Delta Sync-Back)

Archive the run's spec/plan delta to the durable store per `.claude/references/implement-archive-receipt.md`. `MTK_RUN_RECEIPT=1` also writes `docs/specs/<date>-<slug>.receipt.md` with baseline vs final figures, gates, the Phase 3 path, drift and review outcomes, and timing derived from event timestamps. A field that was never recorded is written as `not recorded`, never reconstructed.

## Final Report

Close the workflow artifact in one call. The reason is what Phase 7 actually did (`2 lessons appended`, `ran, nothing to capture`):

```bash
"$WFA" batch "$MTK_WF_UUID" gate memory_sync_gate pass --reason "<what Phase 7 did>" -- \
  set status=completed -- event workflow_completed --data '{"summary":"<short>"}'
```

If Phase 6 or 7 did not run, add a `phase_skipped` op for each to that call; if Phase 7 was skipped, leave out the `memory_sync_gate pass` op so the gate stays `pending`.

Report:

- scope and files changed
- tests added or updated, as a delta against the Phase 2.9 baseline (`702 -> 762`), or a statement that no baseline was captured
- pre-existing failures carried from the baseline, named as inherited
- how Phase 3 ran (inline, or which batches were delegated) and `dispatch_capability` when it was not `available`
- review lanes used, their stage and outcome, the number of iterations, and any lane that ran inline
- the `hooks/collateral-guard.sh` verdict and what was reverted
- cleanup summary, or `Phase 6 not run: <why>`
- what compounded (lessons, proposed rules, pre-commit items), or `Phase 7 not run: <why>`
- whether `CLAUDE.md` changed

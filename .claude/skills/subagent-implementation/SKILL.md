---
name: subagent-implementation
description: Use in implement Phase 3 to delegate a batch when it pays — independent batches as a parallel wave, or one too context-heavy for inline — a fresh implementer subagent per batch, with drift checks.
type: skill
license: MIT
compatibility:
  - claude-code
user-invocable: false
---

# Subagent Implementation

## Overview

How `implement` Phase 3 hands a batch to an implementer subagent and accepts its result. Inline implementation (`incremental-implementation`) is the default at every rigor level; delegate a batch only when it pays.

## When To Use

Delegate a batch when one of these holds (read from `docs/specs/<date>-<slug>.json`):

- Two or more batches sit at the same `depends` level and share no file, so running them as a wave finishes sooner.
- The batch needs a lot of reading or output the rest of the run will not need (a wide sweep, an unfamiliar subsystem), so keeping it out of the main context is worth a fresh agent's start-up cost.
- The engineer asked for subagents or for the dynamic-workflow runtime.

### When NOT To Use

- A batch you can finish in a handful of edits, an all-mechanical batch (rename, formatting, generated, no public contract), or batches that build on each other's reasoning. A fresh agent re-reads what the main context already holds, and its result still has to be checked.
- The session cannot dispatch: Phase 2.9 recorded `dispatch_capability=forbidden|unavailable` (or `MTK_SUBAGENT_DISPATCH=0`), or the host probe says `overloaded`.

A run may mix the two: delegate the batches that benefit and implement the rest inline. Record which in `results.phase3_path` (for example `inline; B3+B4 delegated as a wave`).

## Workflow

Companion files: `.claude/references/subagent-implementer-prompt.md` (prompt template and result schema) and `.claude/references/subagent-dynamic-workflow.md`; resolve them under `${CLAUDE_PLUGIN_ROOT}` on a plugin install, else project-relative. If one cannot be resolved, stop that step and report the missing file rather than reconstructing it from memory.

The implementer never spawns subagents. The orchestrator does not edit the files of a batch it has dispatched while that batch is out; it checks the result when it returns.

### 1. Choose the dispatch mechanism and the model

- **Agent calls (default).** One `Agent` call per delegated batch.
- **Dynamic-workflow runtime.** Only when the engineer asks for it in this session and the `Workflow` tool is exposed; field runs of this path failed 5 of 5 on large refactors, so it is never the default. Read `.claude/references/subagent-dynamic-workflow.md` and follow it. Drift check, persistence and Phase 4 stay with the orchestrator after the run returns. Use one mechanism per feature.
- **Model.** The default is Sonnet, with Opus for batches the plan flags novel or tricky (`.claude/references/model-routing.md`). In interactive mode ask once via `AskUserQuestion` (`Sonnet (policy default)` / `Opus (novel logic, tricky concurrency, unfamiliar framework)`) and keep the answer for the run. In autonomous mode, or when `AskUserQuestion` is unavailable, do not ask: take the default and say so in one line.

### 2. Build the bundle and dispatch

Read `.claude/references/subagent-implementer-prompt.md` and fill its template with:

- the spec sections this batch needs (`Summary`, `Architecture and design`, `Security and compliance impact` when not none) and the batch object from `plan.batches[]`;
- a prior-batch summary, one line per completed batch (`id | n files | behavioral_diff`), prefixed with the count (`prior-batches: 3`) so a truncated handoff is detectable. No full diffs;
- the path of the context pack (`results.context_pack`), not its body. Rebuild the pack first if the manifest was amended since it was built;
- the full `change_manifest` and `out_of_scope` arrays, which are the implementer's boundary;
- `"$WFA" trap list "$MTK_WF_UUID"` in the "Known traps" block, so the batch inherits what earlier batches learned (S5.2).

Write the bundle to `.mtk/workflows/<uuid>/batch-<id>.prompt.md` and pass the path: a large prompt in `argv` caused arg-length failures and stalls. Run the prior-batch summary and any pasted command output through `scripts/mtk-compress.sh` first.

Dispatch with `subagent_type: general-purpose`, the chosen `model`, and `description: Batch <id> — <one-line intent>`. Batches at the same `depends` level go out together, one message with one `Agent` call each, at most `MTK_BATCH_WAVE_MAX` (default 3); the next wave starts when every result in the current one has been accepted. If a later batch reads an earlier batch's files and has no `depends` edge, fix the plan's edge instead of serializing by hand.

Emit `agent_dispatched` and `agent_returned` on the workflow artifact in the same shell call as a command you are running anyway (the post-return build, for instance). They are the only record of per-batch time and of what a kill cost.

### 3. Accept the result

The implementer returns one fenced JSON block: `batch_id, status(completed|blocked|inconclusive|partial), actual_files, build{ok,evidence}, tests{ok,evidence}, behavioral_diff, deviations[]` (`traps[]`, `resume_note`, `usage` optional). Schema and semantics are in the prompt reference.

| Result | What to do |
|---|---|
| `completed`, build and tests ok | Drift check, then persist (below) |
| `blocked` (build or tests red) | Up to 2 retries with the failure output added to the prompt |
| `partial` | Respawn one implementer with the `RESUME:` preamble and the `resume_note` |
| `inconclusive`, unparseable, or an acknowledgment with no JSON | Respawn with the scope narrowed to the missing deliverable. Never a pass, and no later batch builds on it |
| No result at all (killed: spend or rate limit, model error, harness kill, timeout) | Killed recovery (below) |

`partial`, `inconclusive` and killed share one counter per batch, `results.respawns.<batch_id>`, capped by `MTK_BATCH_MAX_RESPAWNS` (default 2). Increment it before each respawn and log the incident in `results.dispatch_incidents[]`. At the cap, or when retries run out, stop and report to the engineer, in autonomous mode too. Finishing the batch inline is always allowed instead of a respawn, and is usually cheaper once the main context has read the partial work.

**Killed recovery.** The dead implementer's partial work is on disk, so a narrowed respawn would redo it or build a second copy beside it.

1. Inventory with `git status --porcelain` and `git diff --stat`. A touched file outside `batch.files` is drift for the check below; do not delete it.
2. Run `bash scripts/host-load-probe.sh`. `overloaded` means the machine caused the kill (a silent build on a saturated host is what the 10-minute no-output watchdog kills) and a respawn dies the same way: record the incident with `reason:"host-overload"` and finish this batch and the remaining ones inline.
3. Otherwise build the partial state. If it compiles, respawn with the partial diff summary (files and one line each) and `RESUME: the files listed are your own earlier partial work; finish the batch from that state, do not re-implement or duplicate it`. If it does not compile, revert only the batch's own tracked files (`git checkout -- <batch.files that changed>`) and respawn from the original bundle.
4. If the kill was the tier being unavailable, respawn on the `default` slot and keep it for every remaining batch (`.claude/references/model-routing.md` → *Tier fallback*); do not ask again and do not retry the unavailable tier. If `default` is unavailable too, stop: implementer code never drops to `fast`.
5. Record `{batch_id, kind:"killed", reason, from_model, to_model, partial_compiled, ts_killed, ts_respawned}` in `results.dispatch_incidents[]` before dispatching the replacement, so a second kill cannot erase the first. A second kill on the same batch stops the loop: two external kills mean the environment is the problem.

**Drift check (orchestrator-side, no agent call).** Compare `actual_files` with `batch.files`:

- Clean: persist.
- An extra file that is in-package, adds no public contract, leaves `security_impact` unchanged and relaxes no test: add it to the sidecar `change_manifest` with a `deviations` note and continue.
- A cross-package file, a new public contract, an escalated `security_impact`, an `out_of_scope` path, or a relaxed test (a `test-relaxed` deviation, or an existing test whose diff raises a threshold, loosens or deletes an assertion, or skips a test): re-open the Phase 2.5 gate and wait for the engineer. A relaxed guard is their call even when the test's own comment prescribes it.

**Persist**, in one `"$WFA" batch` call riding on a command you are running anyway:

- append `{batch_id, actual_files, build, tests, behavioral_diff, deviations, implementer_model}` to `sidecar.implement.completed_batches[]` (`implementer_model` is the tier that produced the accepted result);
- one `trap add --title … --body … --phase <batch_id> --severity <warn|high>` op per entry in the result's `traps[]`;
- `set results.batches_completed=<n>`, then `checkpoint --next "<next batch id: intent>" --verify "<test cmd> => <result>"` as the last op (exit 3 means `--next` names a finished unit; fix it and re-run `checkpoint` alone).

Tick the batch in `tasks/todo.md`, and run `bash scripts/validate-handoff.sh docs/specs/<date>-<slug>.json` when it is available.

### 4. After the last batch

Write the aggregated `behavioral_diff` to `sidecar.implement.behavioral_diff` and return to `implement` Phase 3.5 (whole-feature drift) and Phase 4 (review), which run the same whether batches were delegated or not. If the approved batch set shrank during the run, recompute the rigor level first (`.claude/references/implement-rigor-scoring.md` → *Recompute on scope reduction*).

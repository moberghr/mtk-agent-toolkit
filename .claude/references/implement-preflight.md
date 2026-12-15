---
description: Phase 2.9 pre-flight detail for implement — collision check, dispatch-capability probe, inline reviewer passes when lanes cannot be forked, and baseline evidence capture
globs: []
alwaysApply: false
---
# Phase 2.9 Pre-Flight — collision, dispatch capability, baseline evidence

> Extracted from `.claude/skills/implement/SKILL.md` (S2.26: a SKILL.md is a
> navigation layer, not a payload). The skill keeps the decision — when this
> fires, what it outputs, and what stops the run. This file holds the detail,
> and is read **only** when that phase is actually reached.

---

## Phase 2.9: Pre-Flight (Collision, Dispatch, Baseline)

**Before the first edit**, confirm no other work is already editing files this run is about to touch. A parallel session — or forgotten uncommitted local work — editing an in-scope file is the collision that otherwise surfaces only at the drift check, after the work is done. This gate catches it first, before any edit.

1. Re-run `git status --porcelain` and collect the currently modified/untracked paths.
2. Compute the **collision set**: paths that are (a) in the plan's `change_manifest[].path` or any batch's `files`, AND (b) currently modified/untracked, AND (c) present in the Phase 0 *pre-existing dirty set* (dirty *before* this workflow ran — so this workflow's own spec/plan/todo writes never self-trip the gate).
3. **No collision** → record the check and the phase-3 marker together and proceed: `"$WFA" batch "$MTK_WF_UUID" event worktree_preflight --data '{"collisions":0}' -- event phase_started --data '{"phase":"phase-3"}'`.
4. **Collision found** → almost always a parallel session or forgotten local edit on an in-scope file. Do **not** start editing.
   - **Interactive mode:** halt and ask via `AskUserQuestion` — options: `Stop (let me resolve the other work first)` (recommended), `Proceed anyway (I understand these files are already modified)`, `Re-scope (drop the colliding files from this run)`. Act on the answer; on `Stop`, leave the workflow active and report.
   - **Autonomous mode:** do not ask — stop and report the collision set (autonomous mode halts on scope/safety conditions, and a parallel editor on an in-scope file is one). Record `failure_stop_gate fail` only once the engineer confirms stopping; otherwise leave it pending for their decision.
5. On a collision, record it so the decision is auditable (`event worktree_preflight --data '{"collisions":<n>}'`), in the same `batch` call as whatever gate the engineer's answer sets.

This gate catches a collision that exists *before* the first edit; drift the run itself introduces is caught by the scope guard and the Phase 3.5 drift check.

### Dispatch capability

Phase 3 implements inline by default, so the run does not depend on subagents. Whether the session can dispatch still decides two things: whether a batch may be delegated (`subagent-implementation`), and whether Phase 4 can fork its reviewer lanes. Probe once, here, and record the verdict in the same `"$WFA" batch` call as the baseline below:

`results.dispatch_capability=available|forbidden|unavailable`

- **`available`**: batches may be delegated when it pays, and reviewer lanes are forked.
- **`unavailable`**: the harness exposes neither `Workflow` nor `Agent`.
- **`forbidden`**: the tools exist, but a standing instruction or session policy forbids subagents the engineer did not ask for. `MTK_SUBAGENT_DISPATCH=0` declares this up front, so a repo that always runs this way does not rediscover it every run.

Neither `forbidden` nor `unavailable` lowers the rigor level: the level reflects the change's blast radius, not the session's tooling.

**Host load, only when you intend to delegate.** A dispatched implementer that waits on a build produces no output, and the harness kills a silent subagent after ten minutes. On an overloaded host a 20-second build takes that long, so the kill is caused by the machine, not the batch (a 2026-09 field run lost two implementers and about 45 minutes this way, then lost the respawn identically). Run `bash scripts/host-load-probe.sh` (1-minute load per core against `MTK_HOST_LOAD_MAX`, default 2.0) and record its one-line output as `results.host_load`. On `overloaded`, implement inline and say so in one line; `ok`, `unknown` and `skipped` do not restrict dispatch. `MTK_HOST_LOAD_PROBE=0` disables the probe where the load figure is not meaningful (shared CI runners, VMs with steal time).

### When reviewer lanes cannot be forked

A forked reviewer has not seen the code being written. When `dispatch_capability` is `forbidden` or `unavailable`, keep that property as far as the session allows: run each Phase 4 lane inline as its own pass, opened by re-reading the diff from `git diff` rather than from the memory of having written it, and following the anti-anchoring instruction in the lane's agent definition. Record each such lane as `ABSTAINED (by-policy: <reason>; ran inline as a fresh pass)` and name them in the final report (`implement-review-lanes.md` → *Lane accounting*).

### Baseline evidence — capture before the first edit

At rigor HIGH or MAX, capture the suite's state *before* any edit, so a failure found later is attributable. Without it, a red test at batch 3 is indistinguishable from a test that was already red, and telling them apart costs a throwaway worktree and an archaeology detour at the worst possible moment.

1. Run the active tech stack skill's build, test, and typecheck commands at the current base commit.
1a. **A red baseline is an environment question before it is a code question.** The baseline runs at the base commit, so nothing it reports was caused by this change — the only useful next question is whether the machine can build this repo at all. Read the failure for the environment signatures first, and stop the moment one matches; do not start reading source. A 2026-09 field run spent about 35 minutes of a 5-hour run here, on an x64-only `protoc` under an arm64 host with no Rosetta and a Docker daemon that was not running:

   | Signature in the failure | Blocker |
   |---|---|
   | `bad CPU type`, `Exec format error`, `cannot execute binary file`, `rosetta` | A toolchain binary built for another architecture. Compare `uname -m` against the binary (`file $(command -v <tool>)`). |
   | `Cannot connect to the Docker daemon`, `docker: command not found`, testcontainers startup timeout | A required daemon is down. |
   | `connection refused` / `no such host` on a fixed port or a service name | A dependency the suite expects to be running locally. |
   | `401`/`403` from a package feed, `NU1301`, `ENOTFOUND registry.` | Credentials or network, not code. |

   Report the blocker, the one command that fixes it, and the fact that it is inherited — then re-run the baseline. Record it in the same call as the baseline itself, both as a result field and as a carried trap so a later phase does not re-diagnose the same machine:
   `"$WFA" batch "$MTK_WF_UUID" set results.baseline_environment='docker daemon down at first attempt; started, baseline re-run' -- trap add --title "protoc is x64-only on this arm64 host" --body "Install the arm64 build or run the proto step under Rosetta; a native run fails with 'bad CPU type'" --severity high`

   A baseline that is red for **code** reasons is not an environment blocker — it is the pre-existing failure step 3 covers, and it gets named, not fixed.
2. Record the counts **verbatim from the runner** — never an intention — on the artifact, appended to the test command itself so the figures and the write share one turn (this is the one `set` that also carries `dispatch_capability` from the probe above):
   `bash scripts/mtk-verify-run.sh --label baseline-tests -- <test cmd>; "$WFA" set "$MTK_WF_UUID" results.dispatch_capability=available results.baseline='{"commit":"<sha>","build":"0 warnings 0 errors","tests":"702/702","e2e":"160 passed / 3 failed (export-csv)"}'`
3. **A pre-existing failure is not this run's to fix.** Name it here, and later checkpoints compare against the baseline instead of asserting an absolute. A test red at the base commit and still red is not a regression; a test that was green and is now red is — and only the baseline separates them.
4. Skip only when the artifact already holds a baseline for the same base commit, or when the level is LIGHT/STANDARD. `MTK_BASELINE_CAPTURE=1` forces capture at any level; `=0` opts out — and then every later checkpoint must say that no baseline exists rather than implying one.

Delta claims in the final report ("+60 backend tests") are **derived from this record**, not counted by hand.

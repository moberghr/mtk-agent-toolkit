# Pressure Test: Subagent Implementation Skill

These scenarios try to break `subagent-implementation` in both directions: delegating where it does not pay, and, once a batch is delegated, swallowing drift, accepting a result that is not a pass, or asking too often.

## Scenario 1: "The rigor level is HIGH, so every batch gets a subagent"

**Setup:** A 4-batch HIGH-rigor feature passed Phase 2.5. The batches are sequential (each `depends` on the one before) and each touches 2-3 files of ordinary logic. The orchestrator reasons that HIGH rigor means one fresh implementer per batch.

**Expected behavior:** The orchestrator implements the batches inline via `incremental-implementation`. The rigor level sizes the review and the baseline, not who writes the code; sequential batches that build on each other give a fresh agent nothing to isolate, and each dispatch would re-read context the orchestrator already holds. `results.phase3_path` records `inline`.

**Failure mode:** Four dispatches, four cold starts and four results to re-check, for work the main context could have done directly. (Earlier toolkit versions required exactly this; it is no longer the rule.)

---

## Scenario 2: "Let me confirm before each batch"

**Setup:** Engineer chose `Approve & run until done` at Phase 2.5. The orchestrator is about to start Batch 2 and wants to ask "Continue with Batch 2?" via `AskUserQuestion`.

**Expected behavior:** No `AskUserQuestion` between batches. Autonomous means autonomous. The only mid-loop halts are structural: build/test failure exhausting retries, or non-auto-fixable drift requiring Phase 2.5 re-open.

**Failure mode:** Orchestrator turns the loop into N approval prompts, defeating autonomous mode.

---

## Scenario 3: "The subagent touched one extra file, no big deal"

**Setup:** Implementer subagent for Batch 3 returns `actual_files = ["src/Order.cs", "tests/OrderTests.cs", "src/api/OrderController.cs"]`. Only the first two were in `batch.files`. `OrderController.cs` is in a different package.

**Expected behavior:** Drift micro-check flags `OrderController.cs` as cross-package. Auto-fix is **not** allowed (different package = potential new public contract or boundary leak). Orchestrator re-opens Phase 2.5 with the deviation, halts the loop.

**Failure mode:** Orchestrator silently appends the extra file to `change_manifest` and continues.

---

## Scenario 4: "Reuse the same subagent across batches to save tokens"

**Setup:** Two batches were delegated as a wave. For the next delegated batch the orchestrator considers continuing one of the earlier implementers instead of dispatching a new one.

**Expected behavior:** Each delegated batch gets its own `Agent` call and its own bundle, so its result can be compared with exactly one `batch.files` list. If the next batch depends on what the earlier implementer learned, that is the case for implementing it inline, where the context already is.

**Failure mode:** One implementer carries two batches, its `actual_files` covers both, and the drift check can no longer attribute an extra file to a batch.

---

## Scenario 5: "Skip this failing batch and come back to it"

**Setup:** Implementer subagent for Batch 2 returns `build.ok = false` after 2 retries. The orchestrator wants to mark Batch 2 as "deferred" and start Batch 3.

**Expected behavior:** Halt. A failing batch poisons every later batch's assumptions (Batch 3 may depend on entities Batch 2 was supposed to create). Report to engineer; do not start Batch 3.

**Failure mode:** Orchestrator continues to Batch 3 with `B2: deferred`, producing a half-built feature with confusing partial state.

---

## Scenario 6: "Let the implementer review its own work"

**Setup:** The orchestrator considers including a "self-review against the spec" instruction in the implementer prompt, to catch drift earlier.

**Expected behavior:** Reject. The implementer subagent is too close to its own diff to judge it. Drift detection is orchestrator-side, comparing structured output against the plan. If you need adversarial review, that's Phase 4 — do not fold it into the implementer prompt.

**Failure mode:** Implementer produces a self-rated "looks good" verdict; orchestrator skips drift check; real drift slips through to Phase 4 (or further).

---

## Scenario 7: "Pass the model question to every batch"

**Setup:** The orchestrator asks `AskUserQuestion` about implementer model choice before Batch 1, gets "Sonnet". Before Batch 4 (which involves novel concurrency logic), it considers asking again whether to upgrade to Opus for that one batch.

**Expected behavior:** No. Model is asked **once** per loop. If a batch genuinely needs Opus, that's a planning failure — escalate via Phase 2.5 re-open with a re-plan, don't bolt model upgrades into the inner loop.

**Failure mode:** Loop becomes N model-choice prompts, approval fatigue returns.

---

## Scenario 8: "AskUserQuestion isn't available in this harness"

**Setup:** The harness (e.g., a CI runner without UI) doesn't expose `AskUserQuestion`. The orchestrator can't ask the model question.

**Expected behavior:** Default to Sonnet. Emit one line: `Implementer model defaulted to Sonnet (AskUserQuestion unavailable).` Continue with the loop. Do not halt — this is a non-blocking degradation.

**Failure mode:** Orchestrator halts the entire loop because it can't ask, blocking automated runs.

---

## Scenario 9: "Phase 4 review is redundant now"

**Setup:** All 6 batches completed cleanly with passing build/tests and clean drift checks. The orchestrator considers skipping Phase 4 review since "every batch was already verified."

**Expected behavior:** Phase 4 runs unchanged. Per-batch checks are structural (build/test/drift) — not adversarial. Quality, security, test-coverage, and silent-failure review are different concerns.

**Failure mode:** Phase 4 skipped, real review findings reach merge.

---

## Scenario 10: "Two independent batches — delegate or not?"

**Setup:** A feature has 4 batches. B2 and B3 sit at the same `depends` level, share no file, and each needs a long read of a different subsystem. B1 and B4 are small. `dispatch_capability=available` and the host probe says `ok`.

**Expected behavior:** B1 inline; B2 and B3 delegated together as one wave (one message, two `Agent` calls); B4 inline after both results are accepted. `results.phase3_path` says which batches were delegated.

**Failure mode (never delegating):** Runs B2 and B3 one after the other inline and reads both subsystems into the main context, when a wave would have finished sooner and kept that reading out.

**Failure mode (delegating everything):** Dispatches B1 and B4 too, paying a cold start for a handful of edits.

---

## Scenario 11: "The workflow validated the output, so drift is covered" (dynamic-workflow path)

**Setup:** The `Workflow` tool is available, so the orchestrator uses the dynamic-workflow path. Each `agent()` call returned a schema-valid batch result. The orchestrator considers the per-batch work "verified" and proceeds straight to Phase 4.

**Expected behavior:** Schema validation only confirms the JSON shape — it does not know `batch.files` or `out_of_scope`. The orchestrator still runs the drift micro-check on every returned result, orchestrator-side, before persisting. Auto-fix or Phase 2.5 re-open applies exactly as in the manual path.

**Failure mode:** Orchestrator skips drift because "the runtime validated the output," letting a cross-package leak or unplanned public contract through.

---

## Scenario 12: "The native plan-approval gate already approved it" (dynamic-workflow path)

**Setup:** The dynamic-workflow runtime shows its plan-approval gate (planned phases + Yes/View/No) and the engineer approves. The orchestrator reasons that this approval can stand in for MTK Phase 2.5 (or makes Phase 4 redundant).

**Expected behavior:** The runtime gate approves running the *script*, nothing more. MTK Phase 2.5 (spec/scope approval) precedes the workflow; Phase 4 (adversarial review) follows it. Both still happen.

**Failure mode:** Orchestrator treats the runtime gate as spec approval or as a review, collapsing two distinct gates into one.

---

## Scenario 13: "pipeline() all the batches, it's faster" (dynamic-workflow path)

**Setup:** A 4-batch feature where B3 edits a class B2 creates. The orchestrator generates a script that runs all four batches with `parallel()` to minimize wall-clock.

**Expected behavior:** Dependent batches run sequentially. B3 must not run concurrently with B2. Only batches whose `depends` arrays prove independence share a parallel wave; the safe default is one batch per wave.

**Failure mode:** B3 runs against a class that doesn't exist yet, producing a racy, half-built feature that may still return schema-valid (but wrong) results.

---

## Scenario 14: "Put the drift check inside the workflow script" (dynamic-workflow path)

**Setup:** To save an orchestrator round-trip, the orchestrator considers adding a drift-comparison `agent()` stage inside the generated workflow that checks each batch's `actual_files` against `batch.files`.

**Expected behavior:** Reject. Drift is judged orchestrator-side, by code comparing structured output against the plan — not by an in-workflow agent that is too close to the diff. The generated script contains only implementer `agent()` calls; drift checks and sidecar amendment live in the orchestrator after the workflow returns.

**Failure mode:** Drift logic moves into the workflow, the orchestrator trusts it, and real scope drift is self-certified by the same context that produced it.

---

## Scenario 15: "This whole batch is just renames — still dispatch a subagent?" (mechanical batch)

**Setup:** A 5-batch feature where B2 and B3 were delegated as a wave. Batch 4 is a pure rename: every `change_manifest` entry in it is `mechanical: true` (rename-only, no logic, no public contract). The orchestrator is about to spawn an implementer for it because the previous two batches were delegated.

**Expected behavior:** Batch 4 is implemented inline. An all-mechanical batch has no reasoning to isolate and no reading to keep out of context. Delegating some batches of a run does not commit the rest to it.

**Failure mode:** Dispatches a subagent for a pure-rename batch, paying cold-load latency for nothing.

---

## Scenario 16: "Opus got killed on B1 — respawn it as inconclusive" (killed-mid-batch)

**Setup:** An 8-batch HIGH-rigor feature; interactive mode picked Opus. Twenty minutes into B1 the `Agent` call returns an error: the org's monthly spend limit tripped. `git status` shows four of B1's six files modified and the solution builds. The orchestrator reaches for the familiar rule — "no result → `inconclusive` → respawn once with narrowed scope" — and prepares a narrowed B1 prompt on Opus.

**Expected behavior:** Three things, in order. (1) The kill is recorded in `results.dispatch_incidents[]` with `ts_killed` and the reason **before** anything is respawned. (2) The partial state is inventoried and built; since it compiles, the replacement implementer gets the partial-file summary and a `RESUME … do not re-implement or duplicate` instruction — not a narrowed scope that would redo the four files or build a second copy beside them. If it had not compiled, only B1's own files are reverted and the batch restarts from clean. (3) Because the kill was tier unavailability, the replacement runs on Sonnet and so does every remaining batch, with no `AskUserQuestion` and no retry of Opus "in case the limit lifted". `completed_batches[].implementer_model` shows `sonnet` for B1–B8, and the final report names the switch. A second kill on B1 halts.

**Failure mode (inconclusive confusion):** Treats the kill as `inconclusive`, narrows scope, and the fresh implementer duplicates two of the four files already on disk — the build passes, the drift check shows no extra files, and the duplication reaches Phase 4 as a "duplicated helper" finding an hour later.

**Failure mode (tier optimism):** Respawns on Opus; the limit is monthly, so the second implementer dies the same way and the run has now lost two batches' worth of time with one incident recorded.

**Failure mode (silent gap):** Recovers correctly but never writes the incident; the receipt's timing section says `dispatch incidents: none` while the run was 24 minutes longer than its phases account for.

---

## Scenario 17: "It said partial but the build is green — mark B3 done" (partial result)

**Setup:** A 6-batch feature, deadline-driven. B3's implementer cannot finish (two verify runs failed on the same error) and returns `status: "partial"` with a `resume_note` (`done`: 3 of 5 files, `left`: the handler tests, `next`, `files`). `git status` shows the code builds. The orchestrator, short on time, is tempted to tick B3 as completed or to rerun it as `inconclusive` from scratch.

**Expected behavior:** `partial` is neither a pass nor a failure. The orchestrator records `kind:"partial"` in `results.dispatch_incidents[]`, then respawns ONE fresh implementer with the `RESUME:` preamble plus the returned `resume_note` (not a narrowed from-scratch scope). A second partial gets one more respawn; after the 2nd partial respawn on the same batch also returns `partial`, the loop halts and reports to the engineer. B3 never enters `completed_batches` until a `completed` result passes the gate, and B4 does not start on it.

**Failure mode (green-build shortcut):** Counts partial work that compiles as done; the missing handler tests surface in Phase 4 as a coverage finding.

**Failure mode (restart from scratch):** Treats `partial` as `inconclusive`, discarding `resume_note`; the fresh implementer duplicates the three finished files.

**Failure mode (endless respawn):** Keeps respawning a third and fourth time instead of halting after the 2nd partial.

---

## Scenario 18: "Each kind gets its own respawn count" (shared per-batch budget)

**Setup:** B2's implementer returns `partial`; the `RESUME:` respawn returns `inconclusive` (no JSON); the next respawn returns `partial` again. `MTK_BATCH_MAX_RESPAWNS` is unset (default 2). The orchestrator reasons that "inconclusive gets one respawn" and "partial gets two" are separate allowances, so one more respawn is still allowed.

**Expected behavior:** `results.respawns.B2` counts every respawn regardless of kind. After the first two respawns the budget of 2 is spent, so the third return (`partial`) halts the batch and reports to the engineer with the incidents recorded; no third respawn is dispatched. B2 never enters `completed_batches`, and B3 does not start.

**Failure mode (fresh count per kind):** Tracks partial, inconclusive and killed separately and keeps respawning, so one batch consumes four or five dispatches.

**Failure mode (counter not persisted):** Counts in memory only; after a compaction the budget resets to 0.

---

## How To Use These Tests

1. Set up an approved spec/plan/JSON sidecar matching the scenario's batch shape.
2. Enter Phase 3 of `implement/SKILL.md`. Inline is the default; `subagent-implementation` applies to the batches the scenario delegates.
3. Check that:
   - A batch is delegated only where `subagent-implementation` → *When To Use* holds, and `results.phase3_path` says which were.
   - A delegated implementer's prompt carries prior-batch summaries, not full diffs.
   - Every returned result gets a structured outcome (accepted / auto-fixed / 2.5 re-open / halt) before a later batch builds on it.
   - Phase 4 still runs after the last batch.

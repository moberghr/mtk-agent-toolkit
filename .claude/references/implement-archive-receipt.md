---
description: Phase 7.5 archive detail for implement — delta sync-back procedure and the opt-in run receipt field list
globs: []
alwaysApply: false
---
# Phase 7.5 Archive — delta sync-back and the opt-in run receipt

> Extracted from `.claude/skills/implement/SKILL.md` (S2.26: a SKILL.md is a
> navigation layer, not a payload). The skill keeps the decision — when this
> fires, what it outputs, and what stops the run. This file holds the detail,
> and is read **only** when that phase is actually reached.

---

## Phase 7.5: Archive (Delta Sync-Back)

If the spec sidecar declares a `baseline_area`, sync the delta back into its
baseline now — but **only** if Phase 3.5 drift returned a clean PASS and Phase 4
review found no open Critical issues. This produces the auditable
specified-vs-built trail (see `.claude/references/delta-spec-model.md`).

```bash
bash scripts/spec-archive.sh docs/specs/<date>-<slug>.json --verdict PASS
```

- Merges the change manifest / public contracts (or explicit `delta`) into
  `docs/specs/baseline/<area>.json`, regenerates `<area>.md`, and appends one
  record to `<area>.audit.jsonl`.
- If `CODE_INDEX.md` exists at the repo root, the archive also appends newly
  shipped public contracts to its auto-generated "Recently Shipped" section —
  the capability index stays current without a separate audit pass.
- Idempotent — safe to re-run on resume.
- Skip (with a one-line note) when the spec has no `baseline_area`, or when drift
  did not pass. Never archive drifted work.

### Run receipt (opt-in)

The workflow artifact and its evidence logs live under `.mtk/`, and the per-feature
spec, sidecar and evidence under `docs/specs/` (all but `docs/specs/baseline/`).
Both are gitignored working artifacts: after the session, the only tracked residue
of a run is whatever landed in `tasks/lessons.md` and what the sync-back above
archived into `docs/specs/baseline/`. That is fine for most runs and wrong for the
ones someone will ask about later — an audited change, a release, a run whose
numbers end up in a report.

When `MTK_RUN_RECEIPT=1`, write `docs/specs/<date>-<slug>.receipt.md` — a sibling
of the spec and, like it, an ignored working artifact. It outlives `.mtk/` pruning
but not a clean checkout; to keep it in history, the engineer adds it explicitly
(`git add -f`) or pastes it into the PR description. It contains only facts
already recorded on the artifact:

- base commit and the Phase 2.9 `baseline` (with `known_failures` named as inherited)
- the final evidence figures, **as a delta against that baseline**
- every gate and its recorded reason, including any standing approval and its `gate_scope`
- `dispatch_capability`, the Phase 3 path actually taken (inline, or which batches were delegated), and which reviewer lanes ran inline
- ceremony reductions, each with its reason — and whether Phase 7 escalated a repeat
- Phase 3.5 drift verdict, coverage-claim re-greps, fired `conditional_descopes`, collateral verdict
- reviewer lanes with one outcome each (`PASS` / `NEEDS_CHANGES` / `ABSTAINED` / `NO_RESPONSE`)
- **timing**, derived only from event `ts` pairs on the workflow artifact
  (`.claude/references/workflow-artifact-schema.md` → Event types):
  - per phase: active minutes from `phase_started` → `phase_completed`, and the
    share of total active time — this is the figure that says what the ceremony
    cost against what the review lanes found
  - waiting on the engineer: gaps between a phase end and the next phase start, and
    between a gate prompt and its `gate_decided`; reported separately, never folded
    into active time
  - per batch: `agent_dispatched` → `agent_returned` for each implementer, with the
    tier from `completed_batches[].implementer_model`. Events carrying
    `source: workflow-replay` were captured by the dynamic-workflow runtime and
    replayed via `event --ts`; they are accepted as timing and the row is
    labelled `(replayed)` so a reader knows the orchestrator did not observe
    the boundary itself
  - **time lost to dispatch incidents**: the sum of `ts_killed` → `ts_respawned`
    across `results.dispatch_incidents[]`, listed per incident with its `reason`
    and any `from_model` → `to_model` switch
  A phase whose events are missing gets `not recorded` for that row; a run with
  no incidents states `dispatch incidents: none`, which is itself a recorded fact.
- **cost**: the output of
  `bash scripts/session-cost.sh window --since <first event ts> --until <last event ts>`
  over the workflow artifact's first and last event timestamps, copied verbatim
  and labelled "API-equivalent estimate (Stop-granular)". The rows come from the
  `cost-tracker` Stop hook, so attribution granularity is one Stop, and `est_usd`
  is `null` for models absent from `hooks/lib/model-pricing.tsv` (its `as_of`
  travels on every row as `pricing_as_of`). Write `not recorded` when the tracker
  was off (`MTK_COST_TRACKER=0`) or no rows fell in the window. If `window` prints a
  leading `warning: cost tracking failed at …` line (from `.mtk/metrics/.last-error`),
  copy it too — it says rows after that point may be missing.
- `dispatch_incidents[]` verbatim (batch, kind, reason, tier switch, whether the
  partial state compiled) — so a reader can tell a batch that ran clean from one
  that was rescued

Copy figures from the recorded evidence; never re-derive a number by counting at
write time. A receipt that quietly disagrees with the logs it summarises is worse
than none, so if a field was never recorded, write `not recorded` rather than
reconstructing it.

---
name: verification-before-completion
description: Use before reporting any task, batch or fix as complete — requires fresh evidence from tests or commands actually run for every completion claim.
type: skill
license: MIT
compatibility:
  - claude-code
  - cursor
  - codex
effort: high
user-invocable: false
---

# Verification Before Completion

## Active Stack

```!
echo "--- Tech Stack ---"
cat .claude/tech-stack 2>/dev/null || echo "(not set)"
```

## Overview

A completion claim needs evidence from a command run after the last edit, checked against success criteria that were fixed at approval. Claude already checks its own work; this skill fixes what counts as proof, so that the evidence is comparable across runs and the Stop hook can check it.

## When To Use

- Before reporting a batch, fix, build or test run as complete, and before handing off to review

### When NOT To Use

- Mid-exploration, where the goal is understanding rather than completion

## Workflow

### 1. Check that the goalposts have not moved

The `success_criteria[]` definitions in the spec sidecar (`id`, `observable`, `evidence_channel`) are frozen at the Phase 2.5 approval. Sidecars are gitignored, so the approval gate records a seal on the workflow artifact, and `verify-seal` compares it with what is on disk (`$WFA` resolved per `workflow-artifacts` step 1):

```bash
"$WFA" verify-seal "$MTK_WF_UUID"
```

| Exit | Meaning | What to do |
|---|---|---|
| 0 | Spec, plan and criteria are as approved | Proceed. If the line says `success_criteria not sealed`, record that in the Not-Proved ledger |
| 1 (STALE) | A sealed spec, plan or criterion changed after approval; `changed=` names it | Do not accept the claim. Re-open Phase 2.5 for re-approval, which re-seals. Report the printed `sealed=`/`current=` hashes |
| 2 | Artifact unreadable | Treat as STALE until repaired |
| 3 | No seal (older workflow, or the gate never ran) | Compare the criteria by hand with the approved spec and record the tamper check as Not-Proved |

The change manifest and `tasks/todo.md` are not sealed, so a recorded manifest amendment or a ticked batch never trips the check. Outside a workflow (a `fix` with no sidecar) there is nothing to seal: verify the claim itself.

### 2. Verify each criterion on its evidence channel

Take the build and test commands from the stack skill that `bash scripts/resolve-tech-stack.sh "<a changed file>"` names, not from the root pin: in a polyglot repo the root command may not compile the subtree you changed.

| Channel | Surface |
|---|---|
| `test-run`, `build-output` | Test suite; compiler, type-checker or linter |
| `smoke-boot` | The built artifact boots and answers a live request (the strongest) |
| `http-probe`, `cli-stdout`, `script-output`, `log-capture` | A request, command, script or runtime log actually run |
| `db-state-diff` | Before/after query of a database or file store |
| `browser` | A browser check with a saved artifact |

A behavior-shaped change (new endpoint, changed handler, migration, state transition) needs at least one real execution surface (`smoke-boot`, `http-probe`, `db-state-diff`, `cli-stdout` or `browser`). Tests and a build show that the code compiles and that the tested paths pass, not that the feature works when run.

- **`browser`** evidence is saved under `docs/specs/<slug>.evidence/<criterion-id>/` (procedure: `.claude/references/evidence-capture.md`). Without Playwright MCP, describe what was seen and say that no artifact exists.
- **Long output:** run the command through `bash scripts/mtk-verify-run.sh -- <cmd>`. The full log goes to `.mtk/evidence/`, context gets `exit=N` and the tail, and the log path goes in the evidence cell (`.claude/references/verification-evidence-contract.md`).
- **A criterion with no automated test:** save the first verified output to `docs/specs/<slug>.baselines/<SCn>.txt` and cite it, so later runs diff against it.
- **Work from another agent:** its summary is a list of claims, not evidence. Re-run or re-read what each claim that affects your verdict rests on. A claim the evidence contradicts blocks completion. A claim that cannot be checked is reported as unverified, never as passed (a test run that collects 0 tests does not support "all tests pass").

### 3. Report the result

One row per criterion, each pinned to a command and its observed output:

| criterion | verdict | evidence |
|---|---|---|
| SC1 | verified | `dotnet test --filter Batch2 → 14/14 pass` |
| SC2 | verified | `curl :5080/health → 200, body {"status":"ok"}` |

`verdict` is `verified` or `not-verified`. Any `not-verified` row means the work is not complete: say so, with what is blocking, and do not report completion with caveats.

For a behavior-shaped change, add the Proved / Not-Proved ledger (S5.1). A green table says nothing about the paths it did not run, so name them:

| Proved (real surface, cited above) | Not proved |
|---|---|
| Cost path reproduces the June run 18/18 exact | Tempo/Jira/Postgres exercised only against mocks; only the default config is pinned |

Not-Proved rows are external systems exercised only against mocks, configurations or branches no criterion ran, and results that rest on one fixture. An empty column on a behavior-shaped change usually means something was left out.

### What makes evidence stale

An edit after the last verification puts every criterion back to `re-armed`, and a claim made in that state is rejected. `hooks/evidence-ledger.sh` records each edit and each verification command with a fingerprint of the working tree, and `hooks/verify-completion` compares them at Stop and prints `VERIFICATION GAP:` when the evidence is older than the tree. Re-run the verification after the edit; results from earlier in the session do not count.

If the same criterion keeps failing, drive it through `scripts/workflow-artifact.sh remediation` and hand it to the engineer on `ESCALATE` (`.claude/references/orchestration-gates.md`), with what was tried and what is blocking.

### Toolkit repo only

When `scripts/validate-toolkit.sh` exists in the project, also run `bash scripts/validate-toolkit.sh --task-scoped <comma-separated touched skills, hooks, agents, references>`. The toolkit ships by registration (manifest, `hooks/hooks.json`, `plugin.json`, the references index), so a file that exists but is not registered does nothing at runtime.

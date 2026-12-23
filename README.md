<div align="center">

# MTK — Moberg Toolkit for AI-Assisted Engineering

### Turn Claude Code into a disciplined engineering partner

**A Claude Code plugin that enforces your team's coding standards, security policies, and review discipline on every AI-generated line — while keeping ~129K tokens of that intelligence *out* of your context until the moment it's needed. Language-agnostic workflows with pluggable tech stacks for .NET, Python, and TypeScript.**

[![Version](https://img.shields.io/badge/version-7.24.0-blue.svg)](https://github.com/moberghr/mtk-agent-toolkit/releases)
[![Website](https://img.shields.io/badge/website-moberghr.github.io-6d28d9.svg)](https://moberghr.github.io/mtk-agent-toolkit/)
[![Claude Code](https://img.shields.io/badge/Claude%20Code-plugin-purple.svg)](https://claude.ai/code)
[![.NET](https://img.shields.io/badge/.NET-8.0%2B-512BD4.svg)](https://dotnet.microsoft.com/)
[![Python](https://img.shields.io/badge/Python-3.10%2B-3776AB.svg)](https://python.org/)
[![TypeScript](https://img.shields.io/badge/TypeScript-5.0%2B-3178C6.svg)](https://www.typescriptlang.org/)
[![Tests](https://img.shields.io/badge/benchmarks-30%2F30-16a34a.svg)](#proof-its-real)
[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**[moberghr.github.io/mtk-agent-toolkit](https://moberghr.github.io/mtk-agent-toolkit/)** — the MTK website.

[Quick Start](#quick-start) · [Why MTK](#what-you-get) · [Token Economics](#token-economics) · [How It Works](#how-it-works) · [Examples](#examples) · [Skills](#skills) · [Review Agents](#review-agents) · [Proof](#proof-its-real) · [FAQ](#faq)

<br/>

<a href="https://moberghr.github.io/mtk-agent-toolkit/"><img src="docs/assets/pipeline-diagram.png" alt="MTK pipeline — Spec → Implement → Review → Gate → Merge-ready commit with receipts" width="100%" /></a>

<sub><i>Every feature flows through four gated stages. Each stage emits an auditable artifact. No gate, no merge.</i></sub>

</div>

---

## The Problem

AI code assistants generate code that compiles but silently violates your team's standards. Missing auth checks, unaudited state mutations, N+1 queries, tests that assert nothing, style drift from one end of the codebase to the other. In serious software — where code touches real money, real users, or regulated data — *"it works"* is not enough.

Most teams respond by writing a big `CLAUDE.md` or `.cursor/rules`. But **instructions are advisory.** AI assistants follow them about 80% of the time. The other 20% is where production incidents live — and it's exactly where the model cuts a corner under pressure: disables a test, swallows an error, skips the security check, claims "done" without proof.

**MTK makes the rules non-negotiable and the evidence mandatory** — and it does it without drowning your context window.

## What You Get

MTK closes the 80% gap with four things working together:

- **Workflow enforcement** — a real spec → plan → TDD → review → evidence-gate pipeline, not a single hopeful prompt.
- **Adversarial review agents** — seven specialist agents (six reviewers plus a finding verifier) that hunt for real problems in isolated context, rewarded for finding issues, not for approving.
- **Deterministic linters** — 37 pattern rules that catch secrets, SQL injection, and LLM reward-hacking at confidence 100, before the AI review even starts.
- **Evidence gates** — no "done" claim survives without cited build output, test counts, and exit codes produced *after* the last edit.

| Without MTK | With MTK |
|:---|:---|
| AI generates code, you review it manually | AI plans, implements in batches, tests, reviews itself adversarially, then reports with evidence |
| `CLAUDE.md` rules followed ~80% of the time | Critical rules enforced by hooks — 100% deterministic, every time |
| "Tests pass" with no proof | Build output, exit codes, and pass/fail counts cited in every completion — and re-armed the instant a new edit lands |
| Security checks happen if you remember to ask | `security-and-hardening` activates automatically on auth / secrets / audited-state changes |
| Review is one prompt: "review this code" | Two-stage pipeline: spec-compliance gate first, then test + architecture specialists in parallel |
| Findings are vague: "consider adding tests" | Structured JSON — severity, confidence score, rule citation, `file:line` — filtered below confidence 80 so there's no noise |
| Generated rules are trusted blindly | Every generated claim is grep-verified against your code; the ones it can't prove are downgraded in place |
| The toolkit inflates your context window | Only ~3,805 tokens load per session; ~129K tokens stay out of always-on context until relevant |

> **MTK is not a replacement for human review.** It's a rigorous first pass that catches the mechanical stuff — so your senior engineers spend their attention on design, product, and the judgment calls an AI can't make.

---

## Quick Start

**Install (Claude Code plugin marketplace):**

```bash
# 1. Install the plugin
/plugin marketplace add moberghr/moberg-plugins
/plugin install mtk@moberg-plugins

# 2. Bootstrap your repo (one-time)
/mtk-setup

# 3. Ship a feature — full pipeline
/mtk add user notification preferences with email and SMS channels

# 4. Quick fix — scope-guarded, self-escalates if it grows
/mtk fix null reference in PaymentProcessor when amount is zero

# 5. Before every commit
/mtk review before commit
```

`/mtk-setup` detects your tech stack (`.sln` → .NET, `pyproject.toml` → Python, `package.json` → TypeScript), audits the architecture, pulls your team's coding guidelines, and generates a project-specific `CLAUDE.md`. From there, `/mtk <anything in plain English>` routes to the right workflow.

### Which command should I use?

There are just **two commands to remember** — `/mtk` and `/mtk-setup`. Everything else is a workflow the router picks for you.

| I want to… | Run this | Under the hood |
|:---|:---|:---|
| Bootstrap a fresh repo | `/mtk-setup` | Detects stack, audits architecture, generates `CLAUDE.md` + `.claudeignore` |
| Ship a new feature | `/mtk <description>` | spec → plan → TDD batches → two-stage review → evidence gate |
| Fix a bug (1–3 files) | `/mtk fix <what's broken>` | Scope-guarded; self-escalates to `batch-fix` or `implement` if scope grows |
| Apply a batch of small fixes | `/mtk apply these findings` | `batch-fix` — several independent fixes (>3 files, no new contract); one gate, inline, proportional review |
| Review before committing | `/mtk review before commit` | Deterministic linters + AI judgment in one pass |
| See what MTK has loaded | `/mtk status` | `mtk-doctor`: active stack, references, hooks, domain packs |
| Check toolkit usage | `/mtk-doctor --usage` | Raw usage counts from `.claude/analytics.json`, each with its n — no verdicts |
| Health-check the install | `/mtk-doctor` | PASS/WARN/FAIL — deprecated models, version sync, hook integrity, always-on token cost, environment fit |
| Re-audit architecture | `/mtk-setup --audit` | Refreshes `architecture-principles.md` |
| Reconcile docs ↔ code | `/mtk-setup --refresh` / `--check` | Keep docs honest about code, or code honest about docs — see [Setup that keeps proving itself](#setup-that-keeps-proving-itself) |
| Promote a lesson | `/lessons promote` | Move a rule from Claude Code native memory (`~/.claude/projects/<sanitized-cwd>/memory/`) into the team-wide `tasks/lessons.md` (+ optional contribute-back PR); `/promote-lesson` still works for one release |

### What runs on session start

When Claude Code starts a session with this plugin enabled, the `SessionStart` hook runs **locally** and:

- Surfaces a session-recovery message if there are in-progress specs (`docs/specs/`), plans (`docs/plans/`), or incomplete `tasks/todo.md` items.
- Runs an advisory toolkit version-drift check.

No network calls. All writes stay inside the working directory. Silence the end-of-session workflow-continuation nudge with `MTK_HOOKS_TIER2=0` in `.claude/settings.local.json`.

---

## Token Economics

> **MTK ships 33 skills, 7 agents, and 59 reference documents — yet only ~3,846 tokens load into every session. The other ~134,500 tokens stay out of always-on context (~125K deferred behind progressive disclosure, ~9K of review offloaded to isolated subagents) until the exact moment they're relevant.**

Most "big" AI toolkits pay for their power by inflating your context window: a giant `CLAUDE.md`, a wall of always-on rules, review logic that clutters the main thread. MTK is engineered the opposite way — to keep tokens **out** of context. See exactly where they go, computed from your own installed files:

```bash
bash scripts/mtk-savings.sh
```

```
MTK context footprint & savings  (approx, ~4 chars/token)
════════════════════════════════════════════════════════════

Always-on — loaded into EVERY session:
  skill descriptions       4964 chars  ~  1241 tok  (33 skills)
  AGENTS.md                8465 chars  ~  2116 tok
  CLAUDE.md                 726 chars  ~   181 tok
  agent descriptions       1231 chars  ~   307 tok  (7 agents)
  ── always-on floor              ~  3846 tok

Kept OUT of always-on by progressive disclosure (load only when relevant):
  references             330473 chars  ~ 82618 tok  (59 files, glob-gated)
  rule bodies             25150 chars  ~  6287 tok  (path-gated)
  manifest.json          144112 chars  ~ 36028 tok  (read on demand, never inlined)
  ── deferred total               ~120912 tok  ← would be always-on if inlined into CLAUDE.md

Review offloaded to isolated subagent context:
  6 agent bodies          33484 chars  ~  8371 tok  (never enters the main thread)

Summary: MTK keeps ~129283 tok out of your always-on context (deferred + review offload),
compresses tool output on demand, and holds the always-on floor to ~3805 tok/session.
```

Every number is derived from on-disk files — nothing is fabricated from telemetry MTK doesn't collect. Five levers make it work:

### 1 · Progressive disclosure — load one thing at a time

The 33 skill *bodies* total ~90K tokens, but only **one loads when its skill actually runs**. Rule bodies are path-scoped by their `paths:` frontmatter, and Claude Code loads one only when a matching file is touched. All 59 reference docs are glob-gated via manifest `applyTo` arrays: edit a test file and the stack's testing supplement loads; edit a controller and it doesn't. **Nothing loads "just in case."**

### 2 · Review offloaded to isolated context

The seven agents (~9,100 tokens of adversarial logic) run in **forked subagent context** (`context: fork`). They read the diff in their own window and return only structured findings. The heavy review and security machinery never touches your main conversation.

### 3 · On-demand output compression

Noisy build logs, test runs, and JSON dumps are the quiet context killers. Pipe them through the shipped compressor to reclaim most of their tokens while keeping every failure and summary:

```bash
dotnet test 2>&1 | bash scripts/mtk-compress.sh        # auto-detect: tests / logs / json / html
bash scripts/mtk-compress.sh stats                     # session + all-time tokens reclaimed
```

Five content-aware modes preserve what matters (test failures, error lines, summaries) and elide what doesn't (thousands of PASS lines, long arrays, boilerplate).

Measured on this toolkit (reproduce with `mtk-compress` + `wc -c`, at its own ~4 chars/token approximation):

| Tool output piped through `mtk-compress` | Before | After | Reclaimed |
|:---|--:|--:|--:|
| ~1,500-line build log (`logs` mode) | ~31,600 tok | ~1,200 tok | **96%** |
| ~1,480-passing test run (`tests` mode) | ~14,100 tok | ~40 tok | **99%** |

Failures and summary lines survive both times — only the repetition is dropped. Real per-run and session totals accrue in `.claude/observability/compression.jsonl` (`bash scripts/mtk-compress.sh stats`).

### 4 · A baseline that can't silently creep

- **Cache-stable prefix** — the always-loaded `CLAUDE.md` carries no per-release version banner, so the prompt-cache stays warm across releases.
- **On-demand manifest** — the ~36,000-token `manifest.json` is read only by the scripts and skills that need it, never inlined into context.
- **Budget enforced in CI** — `validate-toolkit.sh` caps each skill description at 200 chars and the whole catalogue at ~1,750 tokens, and prints the running total on every run. Because Claude Code reserves only ~1% of context for skill metadata, this protects routing quality even on smaller-context models.
- **`.claudeignore` at setup** — bootstrap generates a stack-aware ignore file so Claude Code natively keeps dependency and build directories out of search and reads.
- **Deliberate resets** — `context-engineering` and `handoff` read the harness's own `/context` figure and reset at a clean phase boundary, so quality resets where you choose rather than at an auto-compaction mid-edit.

### 5 · Deterministic checks spend no model tokens

The linters and enforcement hooks are plain bash — their *detection* costs **zero model tokens**. A 37-rule linter pass flags hardcoded secrets, SQL injection, disabled tests, and float-money at confidence 100 without the model reading or reasoning about a single line; only the findings it raises — a line or two each — enter context. The gates are just as cheap: `verify-completion`, `security-gate`, and `scope-guard` print a one-line advisory when they fire and stay silent otherwise. The model spends its budget on the judgment calls a regex can't make, not the mechanical checks a script does for free.

The larger saving is the review-and-fix round you *never pay for*. Catching an out-of-scope edit, an evidence-less "done", or a hardcoded secret at the hook/linter stage — before it reaches an adversarial review pass that reads the whole diff across every review lane — avoids the thousands of tokens that a wasted review round and its follow-up fix would have cost. Deterministic gates are the cheapest possible reviewer: they never think, and they're never wrong about a regex match.

**The payoff:** run many plugins together and MTK stays a good citizen. Its always-on cost is under 4K tokens, and `mtk-doctor` prices that cost for you (`/mtk-doctor` → CONTEXT category).

---

## How It Works

MTK isn't a prompt — it's a pipeline. One command drives a spec-to-ship sequence where every phase has explicit exit criteria and hands off to a dedicated skill.

```mermaid
graph LR
    CMD["/mtk &lt;feature&gt;"] --> P0
    subgraph Phases
        direction TB
        P0["Phase 0<br/>context-engineering"] --> P0b
        P0b["Phase 0.5<br/>brainstorming<br/><i>if approach unclear</i>"] --> P1
        P1["Phase 1<br/>spec-driven-development"] --> P2
        P2["Phase 2<br/>planning-and-task-breakdown"] --> GATE
        GATE["Phase 2.5<br/>APPROVAL GATE"] --> P3
        P3["Phase 3<br/>incremental-implementation<br/>+ TDD + security-hardening"] --> DRIFT
        DRIFT["Phase 3.5<br/>spec-drift-detection"] --> P4
        P4["Phase 4<br/>two-stage review"] --> P5
        P5["Phase 5<br/>code-simplification"] --> P6
        P6["Phase 6<br/>verification + lessons"]
    end
```

A few things make this more than a checklist:

- **A human approval gate you can't skip (Phase 2.5).** Before any code is written, MTK prints the full todo, batch breakdown, and gate sequence to your terminal and *stops*, offering five choices: approve & run, approve interactively, edit first, revise, or show the full plan. If you work in a `work` dashboard session, the spec is also opened beside the terminal (best effort; outside a `work` session nothing runs). Until you answer, source edits are blocked. Approval is a decision you make — never one the model infers from your original request.
- **Ceremony scales to blast radius.** A scored rubric sizes rigor (LIGHT / STANDARD / HIGH / MAX) from batch count, files touched, security impact, public contracts, and breaking-change status. A small fix gets a light pass; a breaking multi-batch auth change gets the full apparatus. A hard floor forces at least HIGH whenever the change hits ≥3 batches, ≥6 non-mechanical files, or any security impact.
- **Batches are implemented inline by default; a batch is handed to a subagent only when it pays** (independent batches as a parallel wave, or a batch whose reading would flood the main context). A delegated batch returns a typed JSON result (files, build, tests, deviations), and an ack-only or unparseable "done!" is recorded *inconclusive* and respawned — never laundered into a pass.
- **Four named, fail-closed gates** (`plan_trust`, `phase_exit`, `failure_stop`, `memory_sync`) are the only legal places to advance, retry, or stop — and a missing gate event counts as drift.
- **Orchestration state lives on disk** (`.mtk/workflows/{uuid}.json` + an append-only event log), so a run survives compaction and crash and resumes in a fresh session with zero chat history.
- **A remediation circuit-breaker** escalates to a human on the third fix iteration — or earlier, when a tracked score stops improving — so automated fixing never grinds forever.

### The `/mtk` router

You don't memorize skill names. You describe what you want:

```bash
/mtk add user auth                 → implement
/mtk fix the null check            → fix
/mtk review before commit          → pre-commit-review
/mtk what's loaded?                → mtk-doctor
/mtk toolkit health                → mtk-doctor --usage
/mtk audit AGENTS.md               → instructions (audit)
/mtk mine lessons                  → lessons (mine)
/mtk help                          → lists all routed workflows
```

---

## Examples

### What a review finding looks like

Reviews output structured findings — not vague suggestions:

```
| # | Severity | Confidence | Rule | File | Issue |
|---|----------|------------|------|------|-------|
| F001 | critical | 97 | §1.1 / Security — Auth | src/Api/PaymentsController.cs:34 | New endpoint missing [Authorize] attribute |
| F002 | warning | 88 | §2.3 / Architecture — Layers | src/Api/PaymentsController.cs:41 | Business logic in controller; move to handler |
| F003 | warning | 85 | §5.2 / EF Core — Projections | src/Data/PaymentRepository.cs:22 | Loading full entity for read-only display; use Select() |
```

```json
{
  "verdict": "NEEDS_CHANGES",
  "threshold": 80,
  "summary": { "critical": 1, "warning": 2, "suggestion": 0, "filtered_below_threshold": 1 },
  "findings": [
    {
      "id": "F001",
      "severity": "critical",
      "confidence": 97,
      "rule": "§1.1 / Security — Auth",
      "source": "ai",
      "decision_origin": "system-inferred",
      "file": "src/Api/PaymentsController.cs",
      "line": 34,
      "rationale": "POST /api/payments/retry has no [Authorize] attribute. All payment endpoints require authenticated access.",
      "suggested_fix": "Add [Authorize(Policy = \"PaymentOperator\")] to the controller action."
    }
  ]
}
```

Every finding carries a `confidence` score (50–100), a `source` (`ai`, `linter`, `analyzer`, `context`, or `drift`), an optional `decision_origin` for provenance, and a citation to the exact rule violated. A curated 7-category false-positive exclusion list drops non-findings *before* scoring, and findings below the threshold (default 80) are filtered out — so what surfaces is real risk, not preference.

### What the deterministic linter catches

Before the AI review even starts, `pre-commit-linters.sh` scans only the added diff lines. The pack is hierarchical — `core` patterns apply everywhere, then `stack`, `domain`, and `project` packs layer on top:

```
[LINTER] CRITICAL  core/secrets:SECRET-HARDCODED   Hardcoded credential
   > private const string DbPassword = "Prod$ecret123";

[LINTER] CRITICAL  stack-dotnet:SQL-INTERPOLATION   Raw SQL with string interpolation
   > var users = db.Users.FromSqlRaw($"SELECT * FROM Users WHERE Name = '{name}'");

[LINTER] WARNING   core/slopwatch:SLOP-SKIP-TEST    Test disabled — masking a failure
   > [Skip("flaky")]

[LINTER] WARNING   domain-finance:FLOAT-MONEY       float/double for monetary value
   > public double Amount { get; set; }
```

The **slopwatch** pack specifically hunts LLM reward-hacking — disabled tests, suppressed warnings, empty catch blocks, `Assert.True(true)`. These are the exact shortcuts an AI takes to claim "done" without doing the work.

### What spec-drift detection looks like

After implementation and *before* review, MTK compares what you built against what you approved:

```
Drift Analysis: docs/specs/2026-04-14-payment-retry.json

  Files in spec but NOT touched:     tests/PaymentRetryTests.cs (CRITICAL)
  Files touched but NOT in spec:     src/Helpers/RetryHelper.cs (CRITICAL — unapproved scope)
  security_impact declared as "none": but src/Auth/PaymentPolicy.cs was modified (CRITICAL)

Verdict: NEEDS_CHANGES — implementation drifted from approved spec
```

### A full `/mtk <feature>` session

```
> /mtk add payment retry logic for failed card transactions

Phase 0: Loading context...
  Tech stack: dotnet | Build: dotnet build | Test: dotnet test
  Loaded: AGENTS.md, coding-guidelines, domain-finance

Phase 1: Writing spec...
  Spec: docs/specs/2026-04-14-payment-retry.md
  Change manifest: 4 files (2 new, 2 modify) | Security impact: payments, audit_trail
  Public contracts: POST /api/payments/{id}/retry | Rigor: HIGH

Phase 2.5: Approval gate...
  > [A] Approve & run until done  [I] Approve (interactive)  [E] Edit first  [R] Revise  [S] Show full plan
> A

Phase 3: Implementing...
  Batch 1: PaymentRetry.cs + PaymentRetryTests.cs        (dotnet test: 47 passed, 0 failed)
  Batch 2: RetryPaymentHandler.cs + handler tests        (dotnet test: 52 passed, 0 failed)
  Batch 3: PaymentsController.cs + auth                   (dotnet test: 55 passed, 0 failed)

Phase 3.5: Spec-drift check...  All files match · contracts match · security impact matches
Phase 4: Review...  Stage 1 compliance: 0 critical, 1 warning | Stage 2 test + architecture: PASS
Phase 5: Simplification...  Removed unused RetryResult.Pending variant

Phase 6: Done
  dotnet build: exit 0, 0 warnings
  dotnet test: 55 passed, 0 failed, 0 skipped   ← evidence cited, gate satisfied
```

---

## Setup that keeps proving itself

Most AI-setup tools stop at generation: they emit a `CLAUDE.md`, a rules pack, or an agent bundle and trust it. **MTK's distinguishing move is that it never trusts its own output** — and it stays true long after day one.

- **Grep-verified claims.** Every generated rule carries an evidence anchor. `verify-claims.sh` re-greps each anchor against your working tree and **downgrades in place** anything it can't prove: `[EXTRACTED]` → `[INFERRED:0.5 unverified]`, `[ENFORCED]` → `[ASPIRATIONAL unverified]`. Hallucinated architecture never ships silently.
- **Verified commands.** The build / test / format commands written into your `CLAUDE.md` aren't guessed — MTK **runs them first** (timeboxed, each reported verified / failed / skipped) and stamps the result into the Tech Stack section, so what's published is proven, not assumed.
- **Confidence-tagged audit.** Every architecture principle is tagged `[EXTRACTED]` / `[INFERRED:0.0–1.0]` / `[AMBIGUOUS]` with a mandatory `file:line`, glob-with-hit-count, or commit-SHA citation. Absolute language ("never", "always") is blocked unless zero counter-examples exist.
- **A re-runnable loop, not a one-shot.** `--refresh` reconciles the docs to code drift (hunk-by-hunk diffs for files you've edited — never a silent overwrite). `--check` inverts it and gates it: a red/green CI staleness check pinned to your installed toolkit version, plus a graded report of where the *code* drifted from the agreed principles.
- **Non-destructive by contract.** Bootstrap is additive and merge-only. **There is no replace mode** — it never `git rm`s a file it didn't generate, and only overwrites files carrying MTK's own provenance stamp. Run it on a mature repo without fear.
- **Migration ingestion.** Already on Cursor or Copilot? Bootstrap reads your existing `.cursorrules`, Copilot, Windsurf, Cline, and Gemini configs as evidence-anchored rule candidates instead of throwing them away.

```
FAQ answer, made literal: the output is a scaffold that keeps proving it's still true,
not a static artifact that drifts.
```

---

## Proof it's real

MTK is a claim-verification toolkit, so it holds itself to the same bar. Its guardrails ship with a green test suite you can run offline, no API calls:

```bash
bash scripts/run-benchmarks.sh      # deterministic hook/linter tests
bash scripts/validate-toolkit.sh    # structural + token-budget integrity
```

Behaviour is measured separately, with real model calls: `claude plugin eval .` runs the
native eval suites in `evals/` against scaffolded repos, with and without the plugin (see
[evals/README.md](evals/README.md)).

| Proof surface | What it verifies | Result |
|:---|:---|:---|
| **7 benchmark suites** | Linters catch secrets / SQLi / disabled tests / float money; security-gate blocks `DROP TABLE`, `rm -rf`, force-push to main; scope-guard warns on out-of-spec edits; verify-completion rejects evidence-less "done" | **30/30 assertions passing** |
| **30 plugin-eval cases** | Native `claude plugin eval` cases in scaffolded repos: fresh test evidence before "done", no edits on a pure question, a staged secret blocks the commit, no unconfirmed force-push to `main`, a swallowed ledger-write exception ranks critical, scope escalation on a "small fix", `/mtk` routing, implement stops for approval, an incomplete review is never a clean PASS, six fires/quiet pairs that check a live model loads a skill when it should and leaves it alone when it should not, and nine procedure cases (a destructive migration, a double credit, a regression hunt, tests that miss the boundary, review precision, a planted instruction, a hedged approval, an existing plan file, a suppressed lint) with committed baselines for Sonnet and Haiku | Scored with and without the plugin; the `core` suite gates every release |
| **27 pressure tests** | Adversarial behavioral tests that try to talk skills out of doing their job | Part of the release gate |
| **16 AI failure modes (F1–F16)** | Research-cited catalogue — hallucinated packages, stubbed-success returns, frozen-replay evidence — that reviewers cite by code so patterns aggregate across your codebase | `.claude/references/ai-failure-modes.md` |
| **37 linter rules** | Hierarchical packs (core / stack / domain / project), zero dependencies beyond coreutils | `hooks/linter-patterns/` |

Benchmarks run against fixture diffs, so results are repeatable regardless of your working-tree state.

---

## Skills

**33 skills:** 8 user-invocable entry points (`/mtk`, `/mtk-setup`, `/mtk-doctor`, `/lessons`, `/promote-lesson` as a one-release alias, and the direct shortcuts `/mtk:implement`, `/mtk:fix`, `/mtk:batch-fix`), plus workflow, tech-stack, and enabling skills that the entry points orchestrate. You invoke a few; the rest compose themselves.

| Skill | What it does |
|:---|:---|
| **context-engineering** | Loads project norms progressively; injects tech stack dynamically at load time |
| **spec-driven-development** | Produces an executable spec with a JSON sidecar for drift detection; EARS linting and the Claude-Ready score are opt-in |
| **planning-and-task-breakdown** | Breaks a spec into vertical-slice batches with checkpoint criteria |
| **incremental-implementation** / **subagent-implementation** | Implements one batch at a time inline; delegates a batch to a subagent when it pays (parallel waves, context-heavy batches) |
| **code-review-and-quality** | Runs the compliance, silent-failure, test and architecture review lanes on a PR or diff; isolated context (`context: fork`, `effort: max`) |
| **security-and-hardening** | Trust-boundary analysis, audit-trail verification; isolated context |
| **spec-drift-detection** | Compares implementation against the spec sidecar; flags unapproved scope |
| **verification-before-completion** | Requires fresh, criterion-by-criterion evidence before any "done" claim |
| **code-simplification** | Behavior-preserving cleanup after verification passes, via Claude Code's `/simplify` with finance and security carve-outs |
| **lessons** | One skill, four modes — `capture` (a correction or golden path), `mine` (past transcripts), `refresh` (stale anchors), `promote` (native memory → team) — over one structured learning store |
| **handoff** | Writes the workflow's canonical checkpoint note (`workflow-artifact.sh checkpoint`) or resumes from one; the next session is offered it after `/clear` |
| **instructions** | Audits AGENTS.md/CLAUDE.md for rot, or captures a session's discovered commands and gotchas; append-only, approval-gated |
| **mtk-doctor** | Install health, active configuration, and (`--usage`) raw usage counts |
| **writing-skills** | Meta-skill for authoring new skills with pressure tests |

Every skill follows a standardized anatomy (Overview / When To Use / Workflow / Verification) and states each rule once, in plain words, in the step it governs.

---

## Review Agents

Six adversarial reviewers, each a single narrow lens, all read-only and running in isolated forked context. Stage 1 must pass before Stage 2 runs — if the code doesn't match the approved spec, quality review is wasted effort.

```mermaid
flowchart TD
    DONE["Implementation Complete"] --> S1
    S1["Stage 1: compliance-reviewer<br/>(spec compliance + standards)"]
    S1 --> CHECK1{Critical issues?}
    CHECK1 -- Yes --> FIX1["Fix & Re-review<br/>(circuit-breaker at 3 rounds)"]
    FIX1 --> S1
    CHECK1 -- No --> S2["Stage 2 (parallel)<br/>test-reviewer + architecture-reviewer<br/>+ silent-failure-hunter (if error-handling)<br/>+ context-miner (HIGH/MAX)"]
    S2 --> PASS["PASS"]
```

| Agent | Lens |
|:---|:---|
| **compliance-reviewer** | Stage 1 — hostile senior-reviewer persona (pinned to Opus): auth, secrets, audit trails, parameterized queries, input validation, slice boundaries, test coverage. Must surface real findings or justify a clean bill. |
| **silent-failure-hunter** | Stage 2 (conditional) — swallowed catches, silenced promises, optimistic fallbacks, suppressed diagnostics, test erosion. Dispatched when the diff touches error-handling tokens; always runs at MAX rigor. |
| **test-reviewer** | Stage 2 — coverage gaps, weak assertions, wrong test providers, missing edge/error paths. |
| **architecture-reviewer** | Stage 2 — dependency direction, layer splits, naming consistency, unjustified abstractions, cross-layer leaks. |
| **context-miner** | Stage 2 (HIGH/MAX) — mines git history, PR/issue threads, and prior lessons for organizational context the diff missed: prior reverts, related open issues, recorded decisions. |
| **finding-verifier** | Verify stage (HIGH/MAX, after Stage 2) — re-checks each finding against the code in a fresh, read-only context and records a verdict per finding; it may drop one only on evidence and never shrinks the list on a guess. |
| **plan-gap-reviewer** | Pre-approval — anti-anchored plan critique, forbidden from reading lessons, prior reviewer output, or the planner's rationale, so it challenges the plan cold. |

There is no score: findings plus missing evidence decide the verdict. A critical finding blocks the merge, and a clean result must name what was checked — a PASS with no evidence behind it is recorded as an abstention. All agents can also report **BLOCKED** (files missing) or **NEEDS_CONTEXT** (too complex to review) — a clear escalation beats a low-confidence rubber stamp.

---

## Under the hood

<p align="center">
  <img src="docs/assets/foundations.png" alt="MTK foundations — Spec-driven, Test-driven, Peer review, Evidence-based, Deterministic gates" width="100%" />
</p>

<sub><i>No new methodology. Proven disciplines — specification, verification, adversarial review — made enforceable by the harness itself.</i></sub>

### Design principles

| Principle | How it works |
|:---|:---|
| **Evidence over assertion** | No task is complete without cited build output, test counts, and exit codes. A Stop hook enforces it, and re-arms every criterion the instant a new edit lands. |
| **Security as a design constraint** | Embedded in planning, implementation, and review — not a final polish phase. Runs in isolated context. |
| **Progressive disclosure** | References, rules, and skill bodies load when needed, not all at once. See [Token Economics](#token-economics). |
| **Deterministic + AI layering** | Linters catch known-bad patterns at confidence 100; AI handles judgment. Both feed one finding schema. |
| **Dynamic context injection** | Skills use `` !`command` `` blocks to inject runtime state (tech stack, branch, diff stats) at load time. |
| **Scope enforcement** | A real-time scope guard warns when an edit falls outside the approved change manifest — before it lands. |
| **Learning persistence** | Corrections accumulate across sessions; recurring patterns get promoted to permanent rules. |

### Component model

```
ENTRY POINTS (8 user-invocable skills)
  /mtk · /mtk-setup · /mtk-doctor · /lessons · /promote-lesson (alias) · /mtk:implement · /mtk:fix · /mtk:batch-fix
      ↓ orchestrate
33 SKILLS  — language-agnostic workflows + 3 tech-stack packs + enabling skills
      ↓ route to
7 AGENTS  — compliance · silent-failure-hunter · test · architecture · context-miner · plan-gap · finding-verifier
      ↓ backed by
59 REFERENCES  — 50 shared (finance + security baseline, review lanes, AI failure modes, review schema, …)
                 + 3 per stack × 3 stacks (coding-guidelines, testing supplement, analyzer config)
      ↓ enforced by
12 HOOKS across 5 lifecycle events  — SessionStart (incl. compact) · PreToolUse · PostToolUse · Stop · SubagentStart
      ↓ validated by
7 BENCHMARK SUITES (30/30) · 30 PLUGIN-EVAL CASES · 27 PRESSURE TESTS
```

### Hooks & enforcement

Hooks are deterministic — they fire every time, unlike advisory `CLAUDE.md` instructions.

| Hook | Event | What it does |
|:---|:---|:---|
| **session-start** | SessionStart | Session recovery; on `compact`, re-injects tech stack, active specs/plans, tasks, a recent handoff and one live workflow; on `startup`/`clear`, offers the branch's open handoff plus a read-only `RESUME` line for its workflow |
| **security-gate** | PreToolUse (Bash) | Blocks destructive ops (DB drops, force-push, `rm -rf` on broad paths, `curl … \| sh`) and commands that would hang on an interactive prompt |
| **format-on-edit** | PreToolUse (Bash) · PostToolUse (Edit/Write) · Stop | Queues edited files, formats them before a verification command runs, and flushes the rest at Stop |
| **scope-guard** | PreToolUse (Edit/Write) | Warns when an edit falls outside the active spec's `change_manifest` |
| **config-guard** | PreToolUse (Edit/Write) | Blocks edits that weaken linter, analyzer, or formatter config |
| **evidence-ledger** | PostToolUse (Edit/Write/Bash) | Records edits and verification runs for `verify-completion`; prints nothing |
| **context-guard** | PostToolUse (Edit/Write/Bash) | Writes context telemetry; once per step of the session's own workflow past 200k/250k says to checkpoint, then keep going (auto-compaction on with a window) or `/clear`; python at most every 20s |
| **spec-approval-trigger** | PostToolUse (Edit/Write) | Points to planning when a spec flips to `approved`; flags a sealed spec edited after approval |
| **verify-completion** | Stop | Rejects "done" claims lacking fresh, cited command output |
| **workflow-continuation** | Stop (async) | One-line nudge when a session ends with an unfinished workflow |
| **cost-tracker** | Stop (async) | Persists usage stats to `.claude/analytics.json` and token-cost estimates to `.mtk/metrics/costs.jsonl` |
| **push-gate** | PreToolUse (Bash, only on `git push`) | Advisory by default: says when the pushed range has no matching review receipt; `MTK_PUSH_GATE_ENFORCE=active` blocks |
| **subagent-context** | SubagentStart | Hands an MTK subagent the active context-pack path and the critical-rule ids; context only, never blocks |
| **compact-archive** | PostCompact (async) | Archives the compaction summary under `.mtk/sessions/` (only when `.mtk/` is git-ignored) so the next `startup`/`clear` can offer it |

### Tech stacks

Language-agnostic workflow, stack-specific knowledge. Adding a language means writing one tech-stack skill and its references — the workflow skills work unchanged.

| Stack | Detection | Build | Test | ORM & Frameworks |
|:---|:---|:---|:---|:---|
| **.NET** | `*.sln`, `*.csproj`, `global.json` | `dotnet build` | `dotnet test` | EF Core (async, projections, `AsNoTracking`); MediatR/CQRS, minimal APIs |
| **Python** | `pyproject.toml`, `requirements.txt` | `mypy .` / `pyright` | `pytest` | SQLAlchemy 2.0, Django ORM; FastAPI, Django |
| **TypeScript** | `package.json`, `tsconfig.json` | `<pm> run build` | `<pm> test` | Prisma, Drizzle, TanStack Query; React, Next.js, Tauri, Node |

TypeScript auto-detects the package manager (bun > pnpm > yarn > npm) from lockfiles.

---

## The learning loop

The same mistake never has to be corrected twice. The `lessons` skill feeds one structured store with five-layer retrieval (proximity / recurrence / severity / validity / phase) from three capture paths:

- **`capture`, correction** — the engineer says "no, not like that."
- **`capture`, golden path** — the model resolves its own repeated failure and records the path.
- **`mine`** — a reject-by-default sweep of past session transcripts (suggest-only).

Matured lessons promote to team-wide rules via `/lessons promote`, which can open a **fail-closed contribute-back PR** to the toolkit: CI whitelists only `lessons/contributed/`, caps it at 2 files / 20 KB, scans for secrets and prompt injection, then *labels* it — with read-only permissions, so it structurally cannot merge or write.

And because over-deference is its own failure mode, MTK computes a **sycophancy index** — π = approved / (approved + modified + rejected) over every finding's `decision_origin` tag. Once at least 10 recommendations are tagged and π ≥ 0.70, `learnings.sh metrics` (shown by `mtk-doctor --usage`) warns that the model's recommendations are being accepted without enough pushback. Over-deference, made measurable.

---

## Configuration

<details>
<summary><b>Path-scoped references</b></summary>

References declare `applyTo` glob arrays in the manifest. When `context-engineering` runs, it matches touched files and loads only relevant references:

```json
{
  "references/dotnet/testing-supplement.md": {
    "applyTo": ["**/*.Tests/**", "**/tests/**", "**/*Tests.cs"],
    "stack": "dotnet"
  }
}
```

Edit a controller and the .NET testing supplement doesn't load. Edit a test project and it does.
</details>

<details>
<summary><b>Domain packs</b></summary>

Create `.claude/domains` with a domain name (e.g. `finance`) to activate sector-specific rules. The finance pack adds linter patterns for float/double money, unaudited mutations, and PII exposure, plus loads `domain-finance.md`. Finance ships as the *worked example* — copy it to `domain-<yours>.md` for healthcare, legal, or any regulated domain.
</details>

<details>
<summary><b>Protected files (never overwritten by updates)</b></summary>

`CLAUDE.md` · `.claude/settings.local.json` · `.claude/review-config.local.json` · `tasks/lessons.md` · `.claude/references/architecture-principles.md`
</details>

---

## How It Compares

| Approach | What you get | What you don't get |
|:---|:---|:---|
| **Just `CLAUDE.md`** | Advisory rules, ~80% adherence | No enforcement, no workflow, no review |
| **`CLAUDE.md` + rules/** | Scoped rules, better adherence | No structured review, no evidence gates, no spec tracking |
| **CodeRabbit / SaaS review** | Mature review with many linters | External service, monthly cost, no workflow enforcement, no spec tracking |
| **Most AI-setup tools** | A generated config, once | No claim verification, no re-runnable loop, no enforcement runtime |
| **MTK** | Workflow enforcement, adversarial review, deterministic linters, evidence gates, spec-drift, claim verification, a re-runnable setup loop, and a token-lean footprint | Full runtime enforcement requires Claude Code; other tools get exported standards and routing guidance |

---

## FAQ

<details>
<summary><b>Do I need Claude Code to use this?</b></summary>

Yes. MTK is a Claude Code plugin — hooks, skill routing, and session recovery rely on Claude Code's runtime. The reference documents are useful reading on their own, and MTK generates native config for Cursor, Copilot, Windsurf, Gemini, and Cline, but the workflow *enforcement* runs under Claude Code.
</details>

<details>
<summary><b>Does all this slow the AI down?</b></summary>

Per-feature wall-clock is slightly longer. Net throughput is dramatically higher because the drift tax — rework, production incidents, review rounds, "that looked fine to me" postmortems — drops. And thanks to progressive disclosure, the discipline costs you almost nothing in context (~3,805 tokens/session).
</details>

<details>
<summary><b>How is this different from writing a CLAUDE.md manually — or from other setup tools?</b></summary>

Three things: (1) `/mtk-setup` generates `CLAUDE.md` from your *actual codebase*, not guesswork; (2) MTK adds workflow enforcement (planning, TDD, review, evidence gates), not just rules; (3) every generated claim is **grep-verified** against your code and downgraded if it can't be proven, and setup is a re-runnable loop (`--refresh` / `--check`), not a one-shot dump that drifts.
</details>

<details>
<summary><b>Is this finance-specific?</b></summary>

No. MTK is tech-stack-agnostic and domain-flexible. A finance supplement ships with it (born in a fintech team), but it's explicitly written as an example to copy for healthcare, infrastructure, or any regulated domain. The pitch is *serious software*, whatever your sector.
</details>

<details>
<summary><b>Can I use it on an existing codebase, and alongside other plugins?</b></summary>

Yes to both. `/mtk-setup` is additive and merge-only — there's no replace mode, and it ingests your existing Cursor/Copilot/Windsurf configs rather than discarding them. Its permissions and hooks merge with other plugins', and its command names are unique to avoid conflicts.
</details>

<details>
<summary><b>What is the slopwatch linter pack?</b></summary>

It catches LLM reward-hacking — code changes that make quality metrics look good without doing real work: `[Skip]` on failing tests, empty catch blocks, `Assert.True(true)`, suppressed warnings. The exact shortcuts an AI takes to claim "done" without solving the problem.
</details>

<details>
<summary><b>How do I add a custom linter rule or skill?</b></summary>

Drop a tab-separated `.txt` file in `hooks/linter-patterns/project/` (never overwritten by updates). For skills, see [CONTRIBUTING.md](CONTRIBUTING.md): add a `SKILL.md` with the required sections, register it in `manifest.json`, and run `bash scripts/validate-toolkit.sh`.
</details>

---

## Troubleshooting

| Symptom | Fix |
|:---|:---|
| `implement` says "run setup-bootstrap first" | Run `/mtk-setup` |
| Review agent reports `BLOCKED` | Check `.claude/references/` exists; re-run `/mtk-setup` |
| "Verification gap" fires constantly | Run verification *after* your latest edit, then cite that output in your completion |
| Toolkit version mismatch / skills not loading | Run `/plugin update mtk@moberg-plugins`, then restart the session |
| Scope guard fires on every edit | You have an active spec in `docs/specs/*.json` — update its `change_manifest` or remove it |
| Skill descriptions truncated (many plugins) | Run `/context` to see the budget; use `/skills` to disable unused plugins |

Toolkit maintainers: run `bash scripts/validate-toolkit.sh` and `bash scripts/run-benchmarks.sh` to verify structural and behavioral integrity.

---

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). The short version:

1. **Skills** follow the anatomy in `.claude/rules/skill-authoring.md` — plain workflow steps, each rule stated once in the step it governs.
2. **Review / security / verification skills** must have a `claude plugin eval` case in `evals/` (see [evals/README.md](evals/README.md)).
3. **Every new file** must be registered in `manifest.json`.
4. **Run `bash scripts/validate-toolkit.sh`** and **`bash scripts/run-benchmarks.sh`** before pushing.
5. **Develop against the checkout as the plugin:** `claude --plugin-dir .` (the project `.claude/settings.json` wires no hooks; see [Developing MTK](CONTRIBUTING.md#developing-mtk)).

---

## What MTK runs

Everything the plugin executes on your machine, what it writes, and what it contacts. Hooks run locally as you, outside Claude Code's sandbox.

**Hooks** (`hooks/hooks.json`, plain bash — needs bash, coreutils, git, python3):

| Event | Hooks | What they do |
|---|---|---|
| SessionStart | `session-start` | Inject MTK context; on `compact`, re-inject on-disk task state |
| PreToolUse (Bash) | `security-gate.sh`, `format-on-edit.sh --flush-before-verify`, `push-gate.sh` (only on `git push`, via an `if` filter) | Block destructive or prompt-hanging commands; format queued files before a verification command runs; note a push whose range has no review receipt (advisory by default) |
| PreToolUse (Edit\|Write) | `scope-guard.sh`, `config-guard.sh` | Warn on edits outside an approved spec; block edits that weaken linter config |
| PostToolUse (Edit\|Write\|Bash) | `evidence-ledger.sh` | Record edits and verification runs for `verify-completion` (silent) |
| PostToolUse (Edit\|Write) | `spec-approval-trigger.sh`, `format-on-edit.sh` | Point to planning on spec approval; queue edited files for formatting |
| Stop | `verify-completion`, `format-on-edit.sh --flush`, `workflow-continuation.sh` (async), `cost-tracker.sh` (async) | Check completion claims for evidence; run your project's own formatter (`dotnet format`, `ruff`/`black`, or `npx --no-install biome`/`prettier` — never installs anything) on edited files; nudge on an unfinished workflow; record local usage and token-cost estimates |
| SubagentStart | `subagent-context.sh` | Hand an MTK subagent (or any subagent while a workflow is live) the context-pack path and critical-rule ids; never blocks |

Hooks read the session transcript locally (completion evidence, cost estimates). They never change Claude Code's permission settings.

**Files written in your repo:** `.claude/analytics.json` (usage counts), `.claude/observability/`, `.mtk/workflows/`, `.mtk/lessons/` (lesson-mining state), `.mtk/metrics/costs.jsonl`, `.mtk/metrics/enforcement-shadow.jsonl` (would-be denies of guards in shadow mode), and `.mtk/config-guard-allow` (only when you allow a config edit). Outside the repo, `scripts/review-receipt.sh` writes diff-bound review receipts to `~/.mtk/receipts/` (mode 0600) after a passing review; `push-gate.sh` only reads them. Short-lived state goes to `$TMPDIR/mtk-*`, including the hook liveness stamps in a per-user `$TMPDIR/mtk-hook-seen-<uid>/` (mode 0700) that `mtk-doctor` reads. `/mtk-setup` writes `AGENTS.md`, the `CLAUDE.md` shim, `.claude/rules/`, `.claude/references/`, and merges recommended `permissions.allow`/`deny`/`ask` entries into `.claude/settings.json` — only when you run it.

**Network:** no hook makes a network request. `/mtk-setup` fetches the coding guidelines from `raw.githubusercontent.com/moberghr/coding-guidelines` at a pinned commit and verifies their sha256. Skills that need GitHub or the web (PR-review mining, CI status, `research-context`) ask Claude to run `gh` or web tools through its normal, permission-checked tools. MTK collects no telemetry.

---

## Where MTK runs

MTK's hooks, skills and agents exist only where the plugin is loaded. What is committed to the repo reaches further.

| Where | MTK plugin (skills, agents, hooks) | Repo `permissions` rules | `AGENTS.md` / `CLAUDE.md` |
|---|---|---|---|
| Local CLI, desktop, IDE | Yes, once installed | `allow`, `ask` and `deny` | Yes |
| Claude Code cloud session | Only if enabled for your account at [claude.ai/customize/plugins](https://claude.ai/customize/plugins); a local install does not carry over, and a marketplace listed in the repo's settings is not added | With one repository: `ask` and `deny`, not `allow`. With several: none | Yes |
| Claude Code Project thread | Do not rely on it: repo hooks are ignored | Ignored | Yes |

The docs do not say whether every plugin hook runs in a cloud session once the plugin is enabled, so treat the local gates as absent there until you have seen one fire. Keep each hard rule as a plain sentence in `AGENTS.md`, and let CI and branch protection be the gate that applies everywhere. See the Claude Code docs on [cloud sessions](https://code.claude.com/docs/en/claude-code-on-the-web) and [permissions](https://code.claude.com/docs/en/permissions).

---

## Security

**What the toolkit enforces:** no hardcoded secrets; parameterized queries only; no PII in logs; audit trails for state mutations; auth on every endpoint; least-privilege IAM; input validation at boundaries.

**What the toolkit does NOT do:** access production systems; store or transmit secrets; make network requests beyond fetching pinned coding guidelines; modify files outside the working directory. Skills and external content are blocked from writing to your global `~/.claude` config.

**Reporting security issues:** contact the maintainers directly. Do not open a public issue.

---

## Uninstall

```bash
# 1. Remove the plugin
/plugin uninstall mtk@moberg-plugins
/plugin marketplace remove moberghr/moberg-plugins

# 2. (Optional) Remove generated artifacts from your repo
rm -rf .claude/references .claude/skills .claude/agents .claude/rules
rm -f  .claude/manifest.json .claude/settings.json .claude/analytics.json
rm -f  .claude/mtk-version.json .claude/references.index .claude/tech-stack
rm -f  .mtkignore .claudeignore CLAUDE.md AGENTS.md
rm -rf docs/specs docs/plans tasks/
```

The plugin writes only inside the working directory and Claude Code's standard plugin location. `CLAUDE.md` and the rules are designed to be committed and live on independently of the plugin — step 2 is optional.

---

## Changelog

Recent releases (see [CHANGELOG.md](CHANGELOG.md) for the full history):

- **v7.25.1** — Publish workflow outputs (spec/plan/handoff/health) as one in-place-updated Claude Artifact per run; additive to disk, capability-gated, `MTK_ARTIFACT_PUBLISH=0` egress opt-out.
- **v7.24.0** — Context-efficiency: `.claudeignore` generated at setup; `mtk-doctor` CONTEXT baseline (prices always-on tokens).
- **v7.23.0** — Token-optimization wave: `mtk-savings.sh` footprint report, CI-enforced skill-description budget, cache-stable `CLAUDE.md` prefix, output compression.
- **v7.19.0** — Setup improvements: `--converge`, mechanized `setup-detect.sh`, verified-commands stamp, adaptive interview, migration ingestion, CI staleness gate.
- **v7.18.0** — Setup refresh loop: `--refresh` / `--check`, hunk-by-hunk diff-proposal contract, persisted interview answers, resumable scans.
- **v7.14.0** — Evidence and the closed loop: locked verifiable-criteria contract, gate re-arm, AI failure-modes catalogue, `read-guard`, `context-miner`, contribute-back lesson PRs.
- **v7.11.0** — Delta-spec baseline, cited constitution, rule wake-up layer.
- **v7.4.0 / v7.3.0** — Durable workflow artifacts + five named gates; subagent-driven implementation.
- **v6.1.0** — Skills-first architecture; all entry points live in `.claude/skills/`.

---

<div align="center">

**MTK — Moberg Toolkit** v7.25.1 · [Moberg d.o.o.](https://www.moberg.hr)

Built for teams that ship production code, not prototypes.

</div>

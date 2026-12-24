# MTK Examples

Real-world standards files produced by `/mtk-setup` and lightly hand-edited. Use them as a reference for the content of your repo's `AGENTS.md` after bootstrap — or copy a matching stack to get started without running setup.

They date from when setup wrote everything into `CLAUDE.md`. Today the content goes into `AGENTS.md`, which every agent reads, and `CLAUDE.md` only imports it with a bare `@AGENTS.md` line. `user-level-CLAUDE.md` is still a `CLAUDE.md`.

| Template | Stack | Domain |
|:---|:---|:---|
| [`dotnet-akka-cluster-CLAUDE.md`](dotnet-akka-cluster-CLAUDE.md) | .NET 8 · Akka.NET · EF Core · MediatR | Distributed systems / fintech |
| [`python-fastapi-CLAUDE.md`](python-fastapi-CLAUDE.md) | Python 3.12 · FastAPI · SQLAlchemy 2.0 · Pydantic v2 | API services |
| [`typescript-nextjs-CLAUDE.md`](typescript-nextjs-CLAUDE.md) | TypeScript 5 · Next.js 15 · Prisma · tRPC | Full-stack web |
| [`user-level-CLAUDE.md`](user-level-CLAUDE.md) | Global overrides at `~/.claude/CLAUDE.md` | Personal preferences layered across all projects |

## How to use

**Option A — let `/mtk-setup` generate it.** Run `/mtk-setup` in a fresh repo. It detects your stack, audits your architecture, and produces an `AGENTS.md` sized to your codebase plus the `CLAUDE.md` that imports it. The files here show what that output typically looks like after one sprint of real use.

**Option B — copy-paste a template.** Pick the closest match, save it in your repo root as `AGENTS.md`, and adjust the commands and Critical Rules to fit. Then create a `CLAUDE.md` with the single line `@AGENTS.md`.

**Either way.** Plugin updates never overwrite `AGENTS.md` or `CLAUDE.md`. Your edits survive upgrades.

## Structure

Every template follows the same shape so skills can reliably extract context:

1. **Skill Routing** — which entry point does what
2. **Build & Test** — the exact commands for this stack
3. **What the code doesn't show** — optional: facts and reasons an agent cannot read from the project files; omitted when there are none
4. **Critical Rules** — stack-specific rules cited by reviewers as C0.x
5. **Standards Reference** — pointers to `.claude/rules/` and `.claude/references/`

Keep each section tight: 60–80 lines is the target for a new `AGENTS.md`, 120 the cap. Detail belongs in `.claude/rules/` or `.claude/references/`.

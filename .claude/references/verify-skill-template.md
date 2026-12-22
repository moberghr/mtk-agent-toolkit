---
name: verify-skill-template
description: Template and rules for the project .claude/skills/verify/SKILL.md that setup-bootstrap seeds from the commands STEP 3.5a verified. Read on-demand by setup-bootstrap STEP 3.5a.
globs: [".claude/skills/setup-bootstrap/**"]
alwaysApply: false
---

# Project Verify Skill

Claude Code (v2.1.286 and later) runs a **project** skill named `verify` before each commit. A plugin's skill does not count, so bootstrap writes a small one into the repo.

## When to write it

- `.claude/skills/verify/SKILL.md` exists → leave it untouched and report `preserved (existing)`. It belongs to the engineer from the first write on; refresh never regenerates it.
- Command verification did not run (`--no-verify-commands`, or the verifier was unavailable) → write nothing; report the reason.
- **build** came back `failed` → write nothing; a broken command before every commit is worse than none. Report it.
- Otherwise write it. Leave out any command that came back `failed`, and any step the stack has no command for (Python often has no build), then renumber.

## Which test command

STEP 3.5a never runs the suite: it runs a list-only variant or marks `test` as skipped. A list-only command proves nothing about the change, so **never write one here**. Write the real commands from the stack skill's `## Build & Test Commands`: the scoped form for step 2, the full form for the pull request. State in the file that setup did not run them. With no test command in the stack skill, leave step 2 and the last paragraph out.

It runs on every commit, so it must stay fast: only tests for what changed, never the full suite.

## Template

Pass the file through the STEP 3.5c secret scan like any other.

````markdown
---
name: verify
description: Build this project and run the tests for what changed. Use before each commit.
---

<!-- Seeded by MTK setup on [date]; yours to edit, never overwritten.
     Run by setup: [build ✓, format check ✓ — only the names that came back verified].
     Not run by setup: the test commands. Correct them here if they need a flag or a service. -->

1. Build: `[build command]`
2. Test what changed: `[scoped test command]`, with the test project, file or filter that covers the changed code. No test covers it → say so.
3. Format check: `[check-mode format command]`

Stop at the first failure and report the command with its output. Cite the exit code and the pass/fail counts.

Before a pull request, run the full suite once: `[full test command]`
````

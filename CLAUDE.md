# mtk-agent-toolkit — MTK Standards

@AGENTS.md

The project constitution lives in AGENTS.md — read that file. This one only imports it.

## Claude Code only

- Claude Code loads a `.claude/rules/*.md` file when you open a file that matches its `paths:`; other harnesses must read them explicitly.
- Keep every rule in AGENTS.md, never here: other harnesses read AGENTS.md and not this file, so a rule placed here is lost to them. By default Claude Code ignores AGENTS.md when a CLAUDE.md exists, so the bare `@AGENTS.md` line above is what loads it (modes: `docs/harness-support-matrix.md`).
- To run this checkout's own hooks, start Claude Code with `claude --plugin-dir .`. A plain `claude` session runs the hooks of the installed MTK plugin, or none, so an edit under `hooks/` seems to have no effect.

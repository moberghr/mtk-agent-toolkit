---
description: All-stacks Claude Code settings baseline (permissions.allow / deny / ask plus top-level scalar settings) that setup-bootstrap merges into every target repo's .claude/settings.json
globs: [".claude/settings.json", ".claude/settings.local.json"]
alwaysApply: false
---

# Settings Baseline (all stacks)

`setup-bootstrap` merges this block into the target repo's `.claude/settings.json`
for every stack, alongside the active tech-stack skill's `## Settings Additions`.
Each `### <key>` below is the Claude Code permission list of the same name
(`permissions.allow`, `permissions.deny`, `permissions.ask`); merge is a union
with whatever the repo already has (`hooks/merge-settings.sh`). Each bullet is
one rule: the backticked text is the rule, anything after the dash is a note and
is not written. The `### settings` section is the exception: each bullet is a
top-level scalar settings key written as `` `key: value` ``, added only when the
repo does not already set that key.

There is no `permissions.allowedTools` settings key. A list written under that
name is ignored, so repos bootstrapped before this was fixed are repaired with
`scripts/migrate-settings-permissions.sh` (run by `setup-refresh`, and by
`mtk-doctor --fix`).

Rule syntax, from the Claude Code permissions docs:

- Rules are evaluated deny, then ask, then allow; the first match wins and an
  allow rule cannot carve an exception out of a deny or ask rule.
- `Read(...)` / `Edit(...)` take gitignore-style paths. A bare or `**/` pattern
  (`Read(**/.env)`) matches at any depth under the working directory, the root
  included; `./path` is anchored at the working directory. `Read` deny rules
  cover Claude's file tools, the file commands Claude Code recognizes in Bash
  (`cat`, `head`, `tail`, `sed`, `tee`) and redirect targets. They do not cover
  a command that reads files without naming them, such as `grep -r pattern .`.
- `Bash(...)` matches the whole command text; `*` matches any text, including
  spaces, and may appear anywhere. A rule does not match the same program
  invoked another way (`git -C . push`, `sh -c '...'`).

### settings

- `autoCompactWindow: 300000` — Claude Code otherwise auto-compacts at ~967k tokens on 1M-context models, so sessions carry huge contexts; an engineer's existing value always wins (a key already present is never changed); capped at the model's window

### allow

Nothing is pre-authorized for every stack. Each tech-stack skill's
`### allow (merge: union)` list carries its own build, test and format commands.

### deny

- `Read(**/.env)` — covers `./.env` and nested copies
- `Read(**/.env.*)` — `.env.local`, `.env.production`; also blocks `.env.example`, which rarely matters
- `Read(**/*.pem)`
- `Read(**/*.key)`
- `Read(**/*.pfx)`
- `Read(**/*.p12)`
- `Read(**/*.jks)` — Java keystores
- `Read(**/*.keystore)`
- `Read(**/*.kdbx)` — KeePass databases
- `Read(**/id_rsa)` — SSH private keys; the `.*` rules also cover the `.pub` halves
- `Read(**/id_rsa.*)`
- `Read(**/id_dsa)`
- `Read(**/id_dsa.*)`
- `Read(**/id_ecdsa)`
- `Read(**/id_ecdsa.*)`
- `Read(**/id_ed25519)`
- `Read(**/id_ed25519.*)`
- `Read(**/.npmrc)` — registry tokens
- `Read(**/.netrc)`
- `Read(**/.pgpass)`
- `Read(**/credentials)` — AWS-style credentials files
- `Read(**/secrets/**)` — a directory named `secrets` at any depth
- `Read(**/secrets.*)` — `secrets.json`, `secrets.yaml`, `secrets.yml`, any extension
- `Read(**/*.secret)`
- `Read(**/*.secrets)`
- `Bash(git reset --hard*)` — discards uncommitted work for good; `git reset --soft`/`--mixed` still run
- `Bash(git reset * --hard*)`
- `Bash(git clean -f*)` — deletes untracked files for good; the common flag orders are spelled out because a deny on `-*f*` would also block a dry run on a path containing an `f` (`git clean -n src/foo`); the `ask` rule below catches the rest
- `Bash(git clean -df*)`
- `Bash(git clean -xf*)`
- `Bash(git clean -Xf*)`
- `Bash(git clean -dxf*)`
- `Bash(git clean -xdf*)`
- `Bash(git clean -d -f*)`
- `Bash(git clean -x -f*)`
- `Bash(git clean --force*)`
- `Bash(git stash drop*)`
- `Bash(git stash clear*)` — drops every stash, other worktrees' included

The test for a Bash deny is: if Claude gets this wrong once, can you take it back?
Deny it when the answer is no and no MTK step needs it. These rules are a second
layer behind `hooks/security-gate.sh`, which parses the flags and so also catches
orders not listed here. They also apply where the plugin is not loaded, except in a
cloud session with several repositories and in Project threads, which read no
repo permission rules.

The `Read` rules are the native replacement for the retired `hooks/read-guard.sh` and
covers every secret pattern that hook denied
(`tests/hooks/test-settings-baseline.sh` pins that). Unlike the hook it has no
`.example` / `.template` / `.sample` / `.dist` carve-out — an allow rule cannot
override a deny — so a sample such as `secrets.example.json` is unreadable too.
Repos bootstrapped before this list existed get the missing rules proposed by
`setup-refresh` and reported (and merged with `--fix`) by `mtk-doctor`, both via
`scripts/settings-baseline.sh`.

A blanket `Read(**/*secret*)` is deliberately absent: it also blocks source files
such as `SecretRotationService.cs` or `secret-store.ts`, which reviewers need to
read.

### ask

- `Bash(git push --force*)` — also matches `--force-with-lease`
- `Bash(git push -f*)`
- `Bash(git push * --force*)` — the flag after the remote or branch
- `Bash(git push * -f*)`
- `Bash(git push * +*)` — a `+refspec` is a force push
- `Bash(git clean -*f*)` — every flag order the deny list does not spell out (`-Xdf`, `-q -f`)
- `Bash(git checkout -- *)` — discards uncommitted edits to the named files
- `Bash(git checkout .)`
- `Bash(git checkout * -- *)`
- `Bash(git restore *)` — also prompts on the harmless `--staged` form; `git reset -- <file>` unstages without a prompt
- `Bash(dotnet ef database drop*)`

The per-path discards are `ask`, not `deny`, because MTK runs or suggests them
itself: the failed-batch revert in `subagent-implementation`, the side-effect
cleanup in `command-verification.md`, the remedy line of `collateral-guard.sh` and
the restore line `scripts/workflow-checkpoint.py` writes. A cloud session waits at
that prompt.

### Opt-in rules (not merged)

Bootstrap never writes these. Add them by hand to `permissions.deny` when the team
wants a person to do every merge:

```text
Bash(gh pr merge *)
Bash(gh api *merge*)
```

### Superseded rules

Until 9.14.0 the hard reset was `ask`. A settings merge is a
union, so older repos keep those `ask` entries beside the new `deny` ones. They are
harmless: deny is evaluated first. `scripts/settings-baseline.sh --superseded` lists
them, `mtk-doctor` names them, and `setup-refresh` offers to remove them.

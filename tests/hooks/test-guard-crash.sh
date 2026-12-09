#!/usr/bin/env bash
set -euo pipefail

# tests/hooks/test-guard-crash.sh — what each registered guard does under faults.
#
# Guards: security-gate.sh, push-gate.sh, scope-guard.sh, config-guard.sh,
# verify-completion. Faults: (a) empty stdin, (b) stdin that is not JSON,
# (c) a python3 that fails on every call. For (c) the guard gets a payload that
# reaches its python use where it has one; a PATH shim dir (python3, python, py
# all exit 1, timeout passes through) goes first on PATH for the guard only —
# this test never calls python through it. Each (c) case is paired with a
# control run of the same payload without the shim, so a pass proves the payload
# really reached the code under test.
#
# The test pins today's behaviour (R4.3). `# UNDOCUMENTED:` marks a behaviour no
# guard header or hooks/lib/hook-io.sh documents; `# CONTRADICTS:` marks code that
# disagrees with its own comment. Neither is fixed here.
#
# Every run uses a sandbox HOME, a fresh TMPDIR (scope-guard caches the manifest
# there) and CLAUDE_PROJECT_DIR pointing at a sandbox git repo.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOOKS="$REPO_ROOT/hooks"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
SANDBOX="$(cd "$SANDBOX" && pwd)"
mkdir -p "$SANDBOX/home" "$SANDBOX/shim"
export HOME="$SANDBOX/home"
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$SANDBOX/gitconfig"
export GIT_TERMINAL_PROMPT=0
unset MTK_PYTHON_PROBE MTK_PYTHON_CMD
cat >"$GIT_CONFIG_GLOBAL" <<'CFG'
[user]
	name = MTK Test
	email = mtk-test@example.invalid
[init]
	defaultBranch = main
[commit]
	gpgsign = false
[core]
	autocrlf = false
CFG

fails=0
pass() { printf '  PASS  %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); }
strip_cr() { tr -d '\r'; }

# Shim dir: every Python spelling fails; timeout runs its command so the payload
# read takes the same tier on every platform.
for py in python3 python py; do
  printf '#!/bin/sh\necho "shim %s: induced failure" >&2\nexit 1\n' "$py" >"$SANDBOX/shim/$py"
  chmod +x "$SANDBOX/shim/$py"
done
printf '#!/bin/sh\nshift\nexec "$@"\n' >"$SANDBOX/shim/timeout"
chmod +x "$SANDBOX/shim/timeout"

# Sandbox project: a git repo with one commit and an active spec whose manifest
# lists only src/a.txt; plus a transcript whose last assistant message claims
# completion.
PROJ="$SANDBOX/proj"
git init -q "$PROJ"
(
  cd "$PROJ"
  printf 'seed\n' >README.md
  git add README.md
  git commit -q -m "seed"
  mkdir -p docs/specs
  printf '{"slug":"crash-test","change_manifest":[{"path":"src/a.txt"}],"test_manifest":[]}\n' >docs/specs/crash-test.json
)
TRANSCRIPT="$SANDBOX/transcript.jsonl"
printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"All done. Task complete and fixed."}]}}' >"$TRANSCRIPT"

# Second project: a spec with no "slug" key (scope-guard crash case).
PROJ2="$SANDBOX/proj2"
git init -q "$PROJ2"
(
  cd "$PROJ2"
  printf 'seed\n' >README.md
  git add README.md
  git commit -q -m "seed"
  mkdir -p docs/specs
  printf '{"change_manifest":[{"path":"src/a.txt"}],"test_manifest":[]}\n' >docs/specs/noslug.json
)

N=0
# run_guard <guard> <project> <stdin text> <shim 0|1>  -> RC, OUT (stdout), ERR (stderr)
run_guard() {
  local g="$1" proj="$2" in="$3" useshim="$4" p="$PATH"
  N=$((N + 1))
  mkdir -p "$SANDBOX/tmp$N"
  [ "$useshim" = 1 ] && p="$SANDBOX/shim:$PATH"
  RC=0
  OUT="$(cd "$proj" && printf '%s' "$in" | env TMPDIR="$SANDBOX/tmp$N" PATH="$p" CLAUDE_PROJECT_DIR="$proj" \
    MTK_SCOPE_GUARD_ENFORCE=active MTK_PUSH_GATE_ENFORCE=advisory \
    bash "$HOOKS/$g" 2>"$SANDBOX/err" | strip_cr)" || RC=$?
  ERR="$(strip_cr <"$SANDBOX/err")"
}

# expect <label> <want-rc> <channel: out|err|none> <substring>
# any = rc only. none = rc only, stdout and stderr both empty (stderr may hold only the
# `[mtk-hook:` exit diagnostic when rc is non-zero).
expect() {
  local label="$1" want="$2" chan="$3" sub="${4:-}"
  if [ "$RC" != "$want" ]; then fail "$label: exit $RC, want $want (stdout: $OUT stderr: $ERR)"; return; fi
  case "$chan" in
    out) case "$OUT" in *"$sub"*) pass "$label" ;; *) fail "$label: stdout lacks [$sub]: $OUT" ;; esac ;;
    err) case "$ERR" in *"$sub"*) pass "$label" ;; *) fail "$label: stderr lacks [$sub]: $ERR" ;; esac ;;
    any) pass "$label" ;;
    none)
      if [ -z "$OUT" ] && [ -z "$ERR" ]; then pass "$label"; else fail "$label: want silence, got stdout [$OUT] stderr [$ERR]"; fi ;;
  esac
}

NOT_JSON='this is not json {{{'

# --- security-gate.sh --------------------------------------------------------
# Documented fail closed for a Bash payload it cannot parse (header; hook-io.sh
# mtk_read_payload "security-gate.sh deliberately fails closed"). It never calls
# python itself; python only backs the payload read on a host without timeout.
FORCE_PUSH='{"tool_name":"Bash","tool_input":{"command":"git push --force origin main"}}'
run_guard security-gate.sh "$PROJ" "" 0
expect "security-gate / empty stdin -> deny exit 2" 2 err "Unable to parse Bash command"
run_guard security-gate.sh "$PROJ" "$NOT_JSON" 0
expect "security-gate / non-JSON stdin -> deny exit 2" 2 err "Unable to parse Bash command"
run_guard security-gate.sh "$PROJ" "$FORCE_PUSH" 0
expect "security-gate / control (real python) -> deny force push" 2 err "Force push"
run_guard security-gate.sh "$PROJ" "$FORCE_PUSH" 1
# Pure bash on this path: a dead python3 changes nothing, the verdict stays a deny.
expect "security-gate / python3 fails -> same deny (never needs python)" 2 err "Force push"

# --- push-gate.sh ------------------------------------------------------------
# Header: "Fails OPEN, visibly where it can: an empty/unparseable payload ...
# passes silently; ... python3 absent or the classifier failing gets one 'could
# not classify the command; receipt not checked' note".
PUSH='{"tool_name":"Bash","tool_input":{"command":"git push"}}'
run_guard push-gate.sh "$PROJ" "" 0
expect "push-gate / empty stdin -> exit 0, silent" 0 none
run_guard push-gate.sh "$PROJ" "$NOT_JSON" 0
expect "push-gate / non-JSON stdin -> exit 0, silent" 0 none
run_guard push-gate.sh "$PROJ" "$PUSH" 0
expect "push-gate / control (real python) -> exit 0" 0 any
case "$OUT" in *"could not classify"*) fail "push-gate control printed the classify note: $OUT" ;; *) pass "push-gate / control has no classify note" ;; esac
run_guard push-gate.sh "$PROJ" "$PUSH" 1
expect "push-gate / python3 fails -> exit 0 + additionalContext 'could not classify'" 0 out "could not classify the command; receipt not checked"
case "$OUT" in *additionalContext*) pass "push-gate / python3 fails note rides in additionalContext" ;; *) fail "push-gate note is not additionalContext: $OUT" ;; esac

# --- scope-guard.sh ----------------------------------------------------------
# Header: advisory; active mode (MTK_SCOPE_GUARD_ENFORCE=active, set above)
# denies a file outside the manifest. A failing python3 falls back to awk
# (documented in the manifest-extraction comment), so the verdict is unchanged.
WRITE_OUT='{"tool_name":"Write","tool_input":{"file_path":"src/b.txt","content":"x"}}'
# UNDOCUMENTED: no guard header says what an empty or non-JSON payload does; the
# code finds no target path and exits 0 silently (fail open).
run_guard scope-guard.sh "$PROJ" "" 0
expect "scope-guard / empty stdin -> exit 0, silent (UNDOCUMENTED)" 0 none
# UNDOCUMENTED: same for a payload that is not JSON.
run_guard scope-guard.sh "$PROJ" "$NOT_JSON" 0
expect "scope-guard / non-JSON stdin -> exit 0, silent (UNDOCUMENTED)" 0 none
run_guard scope-guard.sh "$PROJ" "$WRITE_OUT" 0
expect "scope-guard / control (real python) -> deny exit 2" 2 err "not in approved manifest"
run_guard scope-guard.sh "$PROJ" "$WRITE_OUT" 1
expect "scope-guard / python3 fails -> awk fallback, same deny exit 2" 2 err "not in approved manifest"
# CONTRADICTS: the header says "Advisory only (exit 0)" and a spec it cannot read
# "guards nothing", but a sidecar with no "slug" key crashes the hook with exit 1
# (grep finds nothing under set -e -o pipefail) and the diagnostic line.
run_guard scope-guard.sh "$PROJ2" "$WRITE_OUT" 0
expect "scope-guard / spec without slug -> exit 1 crash (CONTRADICTS)" 1 err "[mtk-hook:scope-guard.sh] exit 1"

# --- config-guard.sh ---------------------------------------------------------
# Header: "Fails OPEN on an empty or unparseable payload". No python in the
# hook, so (c) must not change a deny.
WEAKEN='{"tool_name":"Edit","tool_input":{"file_path":".editorconfig","old_string":"root = true","new_string":"root = true\ndotnet_diagnostic.CA1000.severity = none"}}'
run_guard config-guard.sh "$PROJ" "" 0
expect "config-guard / empty stdin -> exit 0, silent" 0 none
run_guard config-guard.sh "$PROJ" "$NOT_JSON" 0
expect "config-guard / non-JSON stdin -> exit 0, silent" 0 none
run_guard config-guard.sh "$PROJ" "$WEAKEN" 0
expect "config-guard / control (real python) -> deny exit 2" 2 err "weakens .editorconfig"
run_guard config-guard.sh "$PROJ" "$WEAKEN" 1
expect "config-guard / python3 fails -> same deny (hook never calls python)" 2 err "weakens .editorconfig"

# --- verify-completion -------------------------------------------------------
# Header/S3.7: advisory Stop hook, "stays silent otherwise"; blocks once with a
# VERIFICATION GAP reason when a completion claim lacks evidence.
STOP="{\"transcript_path\":\"$TRANSCRIPT\"}"
# UNDOCUMENTED: an empty or non-JSON Stop payload has no documented behaviour;
# the hook finds no message and exits 0 silently.
run_guard verify-completion "$PROJ" "" 0
expect "verify-completion / empty stdin -> exit 0, silent (UNDOCUMENTED)" 0 none
# UNDOCUMENTED: same for a payload that is not JSON.
run_guard verify-completion "$PROJ" "$NOT_JSON" 0
expect "verify-completion / non-JSON stdin -> exit 0, silent (UNDOCUMENTED)" 0 none
run_guard verify-completion "$PROJ" "$STOP" 0
expect "verify-completion / control (real python) -> block with VERIFICATION GAP on stdout, exit 0" 0 out "VERIFICATION GAP"
# UNDOCUMENTED: the transcript reader runs python with `2>/dev/null || printf ''`;
# when python3 fails the claim is never read and the Stop passes with no note.
# The same payload blocks without the fault (control above).
run_guard verify-completion "$PROJ" "$STOP" 1
expect "verify-completion / python3 fails -> exit 0, silent, claim unchecked (UNDOCUMENTED)" 0 none

if [ "$fails" -gt 0 ]; then
  printf '\n%d case(s) failed\n' "$fails" >&2
  exit 1
fi
echo "All guard-crash cases passed"

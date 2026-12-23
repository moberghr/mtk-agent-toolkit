#!/usr/bin/env bash
set -euo pipefail

# tests/hooks/test-windows-smoke.sh — portable smoke test, the blocking step of
# the Windows CI job (.github/workflows/validate.yml) and a normal test on
# macOS and Linux.
#
# It checks the few things a Windows (Git Bash) runner must get right before any
# other hook test is worth reading: a working Python is found through the
# resolver, review receipts round-trip, the security gate denies and allows, the
# push gate stays quiet about internal errors, session-start prints one JSON
# object, and no shipped script carries a CR byte.
#
# Portability rules this file keeps: no symlink, no chmod or mode assertion, no
# timing assertion, no /dev/stdin, no process substitution into a native
# program, forward-slash paths in a mktemp -d sandbox, and program output is
# compared after stripping any \r. It never prints a line starting SKIP: a case
# that cannot run is a failure, because on Windows a skip would hide exactly the
# breakage this test exists to catch.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RECEIPT="$REPO_ROOT/scripts/review-receipt.sh"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
SANDBOX="$(cd "$SANDBOX" && pwd)"
mkdir -p "$SANDBOX/home" "$SANDBOX/tmp"
export HOME="$SANDBOX/home"
export TMPDIR="$SANDBOX/tmp"
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$SANDBOX/gitconfig"
export GIT_TERMINAL_PROMPT=0
export GIT_PAGER=cat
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

# --- 1. A working Python, found through the resolver -------------------------
# MTK_PYTHON_PROBE=1 makes the sourced lib define a python3 function everywhere,
# so this test goes through the same path a Git Bash hook does. Exported so the
# hooks and scripts under test resolve Python the same way.
export MTK_PYTHON_PROBE=1
# shellcheck disable=SC1091
. "$REPO_ROOT/hooks/lib/python-resolve.sh"
if mtk_python_resolve; then
  PYVER="$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>&1 | strip_cr || true)"
  case "$PYVER" in
    3.*) pass "python resolved through the resolver (MTK_PYTHON_CMD=$MTK_PYTHON_CMD, $PYVER)" ;;
    *) fail "the resolved python ran but printed [$PYVER], want a 3.x version" ;;
  esac
else
  fail "no working Python 3.8+ found (tried python3, python, py -3); every Python-backed hook would break"
fi

# --- Sandbox repo: seed -> bare remote -> work clone on a feature branch ----
git init -q "$SANDBOX/seed"
(
  cd "$SANDBOX/seed"
  printf 'seed\n' >README.md
  git add README.md
  git commit -q -m "seed commit"
)
git clone -q --bare "$SANDBOX/seed" "$SANDBOX/remote.git"
git clone -q "$SANDBOX/remote.git" "$SANDBOX/work"
WORK="$SANDBOX/work"
cd "$WORK"
git checkout -q -b feature
printf 'alpha\n' >a.txt
git add a.txt
git commit -q -m "feat: alpha"

# --- 2. review-receipt.sh write, then check --------------------------------
RC=0
OUT="$(bash "$RECEIPT" write --lanes compliance,test --rigor high 2>&1 | strip_cr)" || RC=$?
if [ "$RC" = 0 ]; then pass "review-receipt write exits 0"; else fail "review-receipt write exited $RC: $OUT"; fi
RC=0
OUT="$(bash "$RECEIPT" check 2>&1 | strip_cr)" || RC=$?
if [ "$RC" = 0 ]; then pass "review-receipt check exits 0 after write"; else fail "review-receipt check exited $RC: $OUT"; fi
case "$OUT" in
  "receipt: covered change_id="*) pass "review-receipt check reports the range covered" ;;
  *) fail "review-receipt check output unexpected: $OUT" ;;
esac

# Run a PreToolUse Bash hook: $1 hook path, $2 payload. Sets RC and OUT (stdout+stderr).
run_hook() {
  RC=0
  OUT="$(printf '%s' "$2" | CLAUDE_PROJECT_DIR="$WORK" bash "$1" 2>&1 | strip_cr)" || RC=$?
}

# --- 3. security-gate.sh: one deny, one allow -------------------------------
run_hook "$REPO_ROOT/hooks/security-gate.sh" \
  '{"tool_name":"Bash","tool_input":{"command":"git push --force origin main"}}'
if [ "$RC" = 2 ]; then pass "security-gate denies a destructive command (exit 2)"; else fail "security-gate on a force push exited $RC, want 2: $OUT"; fi
case "$OUT" in
  *BLOCKED*) pass "security-gate deny carries a BLOCKED reason" ;;
  *) fail "security-gate deny has no BLOCKED reason: $OUT" ;;
esac
run_hook "$REPO_ROOT/hooks/security-gate.sh" \
  '{"tool_name":"Bash","tool_input":{"command":"echo ok"}}'
if [ "$RC" = 0 ]; then pass "security-gate allows echo ok (exit 0)"; else fail "security-gate on echo ok exited $RC, want 0: $OUT"; fi

# --- 4. push-gate.sh on a git push payload ---------------------------------
run_hook "$REPO_ROOT/hooks/push-gate.sh" \
  '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"'"$WORK"'"}'
if [ "$RC" = 0 ]; then pass "push-gate on git push exits 0"; else fail "push-gate on git push exited $RC, want 0: $OUT"; fi
case "$OUT" in
  *"internal error"*) fail "push-gate reported an internal error: $OUT" ;;
  *"receipt not checked"*) fail "push-gate could not check the receipt: $OUT" ;;
  *) pass "push-gate output has no 'internal error' or 'receipt not checked'" ;;
esac
# Positive proof the gate ran: it stamps its liveness (hooks/lib/hook-io.sh) before any work.
STAMP_DIR="$(CLAUDE_PROJECT_DIR="$WORK" bash -c '. "$1" && mtk_hook_seen_dir' _ "$REPO_ROOT/hooks/lib/hook-io.sh" 2>/dev/null | strip_cr || true)"
if [ -n "$STAMP_DIR" ] && [ -f "$STAMP_DIR/push-gate.sh" ]; then
  pass "push-gate ran (liveness stamp written)"
else
  fail "push-gate left no liveness stamp (dir=[$STAMP_DIR]); it may not have run"
fi

# --- 5. session-start prints one valid JSON object -------------------------
RC=0
OUT="$(CLAUDE_PROJECT_DIR="$WORK" bash "$REPO_ROOT/hooks/session-start" </dev/null 2>"$SANDBOX/ss.err" | strip_cr)" || RC=$?
if [ "$RC" = 0 ]; then pass "session-start exits 0"; else fail "session-start exited $RC: $(strip_cr <"$SANDBOX/ss.err")"; fi
if printf '%s' "$OUT" | python3 -c 'import json, sys; sys.exit(0 if isinstance(json.load(sys.stdin), dict) else 1)'; then
  pass "session-start prints one valid JSON object"
else
  fail "session-start output is not one JSON object: $OUT"
fi

# --- 6. No CR byte in hooks/ or scripts/ -----------------------------------
CR="$(printf '\r')"
SCANNED="$(cd "$REPO_ROOT" && find hooks scripts -type f | wc -l | tr -d '[:space:]')"
if [ "${SCANNED:-0}" -gt 0 ]; then
  pass "CR scan covers $SCANNED file(s)"
else
  fail "CR scan found no files under hooks/ or scripts/ to scan"
fi
CR_RC=0
# -U: Git Bash's grep hides the CR of a CRLF without it. It goes before -I (BSD grep keeps the last).
CR_FILES="$(cd "$REPO_ROOT" && grep -rlUI "$CR" hooks scripts 2>"$SANDBOX/cr.err")" || CR_RC=$?
# grep exit 1 = no match (clean); 0 = match; 2 or more = grep itself failed.
if [ "$CR_RC" -ge 2 ]; then
  fail "CR scan: grep itself failed (exit $CR_RC): $(strip_cr <"$SANDBOX/cr.err")"
elif [ "$CR_RC" = 1 ] && [ -z "$CR_FILES" ]; then
  pass "no file under hooks/ or scripts/ contains a CR byte"
else
  fail "CR byte found in: $(printf '%s' "$CR_FILES" | tr '\n' ' ')"
fi

if [ "$fails" -gt 0 ]; then
  printf '\n%d case(s) failed\n' "$fails" >&2
  exit 1
fi
echo "All windows-smoke cases passed"

#!/usr/bin/env bash
set -euo pipefail

# hooks/lib/python-resolve.sh: python found by running it, not by `command -v`.
#   - with MTK_PYTHON_PROBE=1 a python3 stub that fails (Windows Store alias style)
#     is skipped and `python` is used; stdin and arguments pass through untouched
#   - nothing works -> status 127 and one line naming the three commands tried
#   - an inherited MTK_PYTHON_CMD outside the three literals is ignored
#   - on a normal platform sourcing defines mtk_python_resolve and no python3 function

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
LIB="$REPO_ROOT/hooks/lib/python-resolve.sh"

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
ok()   { printf 'PASS: %s\n' "$1"; }

[ -f "$LIB" ] || fail "hooks/lib/python-resolve.sh is missing"

D="$(mktemp -d -t mtk-pyres-XXXXXX)"
trap 'rm -rf "$D"' EXIT
REAL_PY="$(command -v python3)" || fail "test needs a real python3"

# Stub dirs: BAD has a python3 that fails like the Windows Store alias and a
# working `python`; NONE has only failing interpreters.
mkdir -p "$D/bad" "$D/none"
printf '#!/bin/sh\necho "Python was not found; run without arguments to install from the Microsoft Store" >&2\nexit 49\n' > "$D/bad/python3"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$REAL_PY" > "$D/bad/python"
printf '#!/bin/sh\nexit 49\n' > "$D/none/python3"
cp "$D/none/python3" "$D/none/python"
cp "$D/none/python3" "$D/none/py"
chmod +x "$D/bad/"* "$D/none/"*
BASE_PATH="/usr/bin:/bin"

# --- probe on, python3 stub broken, python works --------------------------------
out="$(env -i PATH="$D/bad:$BASE_PATH" MTK_PYTHON_PROBE=1 bash -c '
  set -euo pipefail
  . "$1"
  python3 -c "print(1)"
' _ "$LIB" 2>&1)" || fail "probe on: python3 must fall through to python. Got: $out"
[ "$out" = "1" ] || fail "probe on: expected 1, got: $out"
ok "broken python3 falls through to python"

out="$(env -i PATH="$D/bad:$BASE_PATH" MTK_PYTHON_PROBE=1 bash -c '
  set -euo pipefail
  . "$1"
  python3 -I - "a b" <<PYEOF
import sys
print(sys.argv[1])
PYEOF
' _ "$LIB" 2>&1)" || fail "stdin/arg pass-through failed: $out"
[ "$out" = "a b" ] || fail "argument with a space was split or stdin lost: $out"
ok "stdin and arguments with spaces pass through"

out="$(printf 'piped' | env -i PATH="$D/bad:$BASE_PATH" MTK_PYTHON_PROBE=1 bash -c '
  set -euo pipefail
  . "$1"
  python3 -c "import sys; print(sys.stdin.read())"
' _ "$LIB" 2>&1)" || fail "piped stdin failed: $out"
[ "$out" = "piped" ] || fail "piped stdin lost: $out"
ok "piped stdin passes through"

# --- nothing works ---------------------------------------------------------------
rc=0
out="$(env -i PATH="$D/none:$BASE_PATH" MTK_PYTHON_PROBE=1 bash -c '
  . "$1"
  python3 -c "print(1)"
' _ "$LIB" 2>&1)" || rc=$?
[ "$rc" -eq 127 ] || fail "no interpreter: expected 127, got $rc ($out)"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = "1" ] || fail "no interpreter: expected one line, got: $out"
case "$out" in *python3*python*py*) ;; *) fail "message must name python3, python, py: $out" ;; esac
ok "no working interpreter returns 127 with one line"

# --- bogus inherited MTK_PYTHON_CMD ---------------------------------------------
BOGUS='rm -rf x'
out="$(env -i PATH="$D/bad:$BASE_PATH" MTK_PYTHON_PROBE=1 MTK_PYTHON_CMD="$BOGUS" bash -c '
  set -euo pipefail
  . "$1"
  mtk_python_resolve
  printf "%s" "$MTK_PYTHON_CMD"
' _ "$LIB" 2>&1)" || fail "resolve with bogus MTK_PYTHON_CMD failed: $out"
[ "$out" = "python" ] || fail "bogus MTK_PYTHON_CMD must be ignored and re-probed, got: $out"
ok "bogus inherited MTK_PYTHON_CMD is ignored"

# --- inherited valid value is trusted without a probe ----------------------------
out="$(env -i PATH="$D/none:$BASE_PATH" MTK_PYTHON_CMD=python bash -c '
  set -euo pipefail
  . "$1"
  mtk_python_resolve
  printf "%s" "$MTK_PYTHON_CMD"
' _ "$LIB" 2>&1)" || fail "trusted MTK_PYTHON_CMD failed: $out"
[ "$out" = "python" ] || fail "trusted MTK_PYTHON_CMD changed: $out"
ok "valid inherited MTK_PYTHON_CMD is trusted without a probe"

# --- fallback order: python3, then python, then py -3 ------------------------------
# Stubs exec the real interpreter ($REAL_PY, found before PATH is shadowed).
mkdir -p "$D/both" "$D/pyonly" "$D/old3"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$REAL_PY" > "$D/both/python3"
# (a) both work: python3 wins, so `python` must not be picked even though it works.
printf '#!/bin/sh\nexec "%s" "$@"\n' "$REAL_PY" > "$D/both/python"
# (b) python3 and python broken; py needs -3 as its first argument.
printf '#!/bin/sh\nexit 49\n' > "$D/pyonly/python3"
cp "$D/pyonly/python3" "$D/pyonly/python"
printf '#!/bin/sh\n[ "${1:-}" = "-3" ] || exit 64\nshift\nexec "%s" "$@"\n' "$REAL_PY" > "$D/pyonly/py"
# (c) python3 behaves like a 3.7 (version probe exits 1), python works.
printf '#!/bin/sh\nexit 1\n' > "$D/old3/python3"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$REAL_PY" > "$D/old3/python"
chmod +x "$D/both/"* "$D/pyonly/"* "$D/old3/"*

resolve_in() { # $1 stub dir -> prints MTK_PYTHON_CMD
  env -i PATH="$1:$BASE_PATH" bash -c '
    set -euo pipefail
    . "$1"
    mtk_python_resolve
    printf "%s" "$MTK_PYTHON_CMD"
  ' _ "$LIB" 2>&1
}
out="$(resolve_in "$D/both")" || fail "python3 and python both work: resolve failed: $out"
[ "$out" = "python3" ] || fail "python3 must win over a working python, got: $out"
ok "order: python3 is tried before python"

out="$(resolve_in "$D/pyonly")" || fail "only py -3 works: resolve failed: $out"
[ "$out" = "py -3" ] || fail "python3 and python broken: expected 'py -3', got: $out"
out="$(env -i PATH="$D/pyonly:$BASE_PATH" MTK_PYTHON_PROBE=1 bash -c '
  set -euo pipefail
  . "$1"
  python3 -c "print(1)"
' _ "$LIB" 2>&1)" || fail "py -3 fallback: python3 shim must run through py -3. Got: $out"
[ "$out" = "1" ] || fail "py -3 fallback: expected 1, got: $out"
ok "order: py -3 is the last fallback and the shim runs through it"

out="$(resolve_in "$D/old3")" || fail "old python3 + python: resolve failed: $out"
[ "$out" = "python" ] || fail "python3 failing the 3.8 check must fall to python, got: $out"
ok "a python3 that fails the version probe is skipped"

# --- default platform: no python3 function, nothing probed -----------------------
out="$(env -i PATH="$D/none:$BASE_PATH" OSTYPE=linux-gnu bash -c '
  set -euo pipefail
  . "$1"
  type -t mtk_python_resolve
  if [ "$(type -t python3 || true)" = "function" ]; then echo FUNC; else echo NOFUNC; fi
' _ "$LIB" 2>&1)" || fail "default platform source failed: $out"
[ "$out" = "function
NOFUNC" ] || fail "default platform must define mtk_python_resolve and no python3 function, got: $out"
ok "no python3 function on a normal platform"

# --- sourcing under set -u is safe -------------------------------------------------
env -i PATH="$BASE_PATH" bash -c 'set -euo pipefail; . "$1"; . "$1"' _ "$LIB" || fail "double source under set -euo pipefail failed"
ok "sourcing twice under set -euo pipefail is safe"

printf '\nAll python-resolve checks passed.\n'

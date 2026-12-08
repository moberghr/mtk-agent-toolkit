#!/usr/bin/env bash
set -euo pipefail

# Sourced helper: find a Python 3 by running it, not by `command -v`.
# On Windows `python3` is often a Microsoft Store alias that exists on PATH and
# fails when run, so a presence check passes and the first real call breaks.
#
# Defines mtk_python_resolve: tries `python3`, `python`, `py -3` in that order by
# running a 3.8+ version check; the first that exits 0 is exported as
# MTK_PYTHON_CMD (one of those three literal strings, never a path). A non-empty
# inherited MTK_PYTHON_CMD that is one of the three is trusted without a probe;
# any other inherited value is ignored.
#
# Only on Git Bash/Cygwin (OSTYPE msys*/cygwin*/win32*) or with MTK_PYTHON_PROBE=1
# does this file also define a `python3` shell function that resolves on first
# use and runs the resolved command. Elsewhere `python3` stays the real binary.
# Nothing is probed at source time. Sourced lib: never `exit`. The pragma above
# matches its siblings (guard-mode.sh, gate-backstop.sh); every sourcer already runs
# under set -euo pipefail and every probe below is guarded.

mtk_python_resolve() {
  case "${MTK_PYTHON_CMD:-}" in
    python3|python|"py -3") export MTK_PYTHON_CMD; return 0 ;;
  esac
  MTK_PYTHON_CMD=""
  local _chk='import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)'
  if command python3 -c "$_chk" </dev/null >/dev/null 2>&1; then
    MTK_PYTHON_CMD="python3"
  elif command python -c "$_chk" </dev/null >/dev/null 2>&1; then
    MTK_PYTHON_CMD="python"
  elif command py -3 -c "$_chk" </dev/null >/dev/null 2>&1; then
    MTK_PYTHON_CMD="py -3"
  else
    export MTK_PYTHON_CMD
    return 1
  fi
  export MTK_PYTHON_CMD
  return 0
}

_mtk_python_wants_shim=0
case "${OSTYPE:-}" in msys*|cygwin*|win32*) _mtk_python_wants_shim=1 ;; esac
[ "${MTK_PYTHON_PROBE:-}" = "1" ] && _mtk_python_wants_shim=1

if [ "$_mtk_python_wants_shim" = "1" ]; then
  python3() {
    if ! mtk_python_resolve; then
      printf 'mtk: no working Python 3.8+ found (tried: python3, python, py -3)\n' >&2
      return 127
    fi
    case "${MTK_PYTHON_CMD:-}" in
      python3) command python3 "$@" ;;
      python) command python "$@" ;;
      "py -3") command py -3 "$@" ;;
      *) printf 'mtk: no working Python 3.8+ found (tried: python3, python, py -3)\n' >&2; return 127 ;;
    esac
  }
fi
unset _mtk_python_wants_shim

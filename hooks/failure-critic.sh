#!/usr/bin/env bash
set -euo pipefail

# PostToolUseFailure hook (Bash): failure-loop critic. Advisory only, pure bash.
#
# Counts consecutive failures of the SAME command (key = whitespace runs
# collapsed, first 300 chars) per session and nudges the model through
# additionalContext: silent on the first failure, one line on the second, and on
# the third and later the count, the last failures' error lines (quoted tool
# output, not instructions) and an instruction to change approach. Each stored line
# is shown as a double-quoted entry (inner double quotes become single quotes).
# Never blocks. It always exits 0, so a fault after the liveness stamp leaves no
# trace: a known limit.
#
# State: <project root>/.mtk/sessions/<session>/failure-streak (mode 0600, the
# same store compact-archive.sh and context-guard.sh use), written only when
# .mtk/ is git-ignored or the project is not a git repo (the error text is tool
# output and must never become committable). Gate: it runs one `git check-ignore`
# per failure (the spec said "no git call"; the store gate needs it).
# File format: line 1 command key, line 2 count, then up to 5 lines of
# "<exit line>TAB<first non-empty line after it>" (each part cut to 200 chars).
# A successful run of the same command clears the file: hooks/evidence-ledger.sh
# (PostToolUse) does that; its key function is a copy of _fc_key below.
# MTK_FAILURE_CRITIC=0 disables.

_mtk_hook_diag() { local c=$?; [[ $c -ne 0 ]] && echo "[mtk-hook:$(basename "$0")] exit $c" >&2 2>/dev/null; exit 0; }
trap _mtk_hook_diag EXIT

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/lib/hook-io.sh"
mtk_hook_seen failure-critic.sh

[ "${MTK_FAILURE_CRITIC:-1}" = "0" ] && exit 0

# Command key. KEEP IDENTICAL to _mtk_streak_key in hooks/evidence-ledger.sh;
# tests/hooks/test-failure-critic.sh fails when the two drift.
_fc_key() {
  local IFS=$' \t\n\r' w=() k
  read -r -d '' -a w <<<"$1" || true
  k="${w[*]-}"
  k="${k//[[:cntrl:]]/}"
  printf '%s' "${k:0:300}"
}

# One display line: control characters stripped, cut to 200 characters.
_fc_clean() {
  local s="${1//[[:cntrl:]]/}"
  s="${s#"${s%%[![:space:]]*}"}"
  printf '%s' "${s:0:200}"
}

INPUT=""
if [ ! -t 0 ]; then
  INPUT="$(mtk_read_payload_nopy 4 2>/dev/null || true)"
fi
[ -n "$INPUT" ] || exit 0

if [[ "$INPUT" =~ \"is_interrupt\"[[:space:]]*:[[:space:]]*true ]]; then exit 0; fi

SID="$(mtk_extract_json_string "$INPUT" "session_id" 2>/dev/null || true)"
SID="${SID//[^A-Za-z0-9._-]/_}"
SID="${SID:0:64}"
case "$SID" in ''|.*) exit 0 ;; esac

TOOL="$(mtk_extract_json_string "$INPUT" "tool_name" 2>/dev/null || true)"
[ -z "$TOOL" ] || [ "$TOOL" = "Bash" ] || exit 0

CMD="$(mtk_extract_json_string "$INPUT" "command" 2>/dev/null || true)"
KEY="$(_fc_key "$CMD")"
[ -n "$KEY" ] || exit 0

ERR="$(mtk_extract_json_string "$INPUT" "error" 2>/dev/null || true)"
ERR="${ERR//$'\r'/}"

# Exit-code line, and the first non-empty line after it.
EXITLINE="" DETAIL="" seen_exit=0 line="" t=""
while IFS= read -r line || [ -n "$line" ]; do
  t="${line#"${line%%[![:space:]]*}"}"
  [ -n "$t" ] || continue
  if [ -z "$EXITLINE" ] && [ "$seen_exit" -eq 0 ]; then
    seen_exit=1
    case "$t" in
      "Exit code"*) EXITLINE="$(_fc_clean "$t")"; continue ;;
      *) EXITLINE="(no exit code)" ;;
    esac
  fi
  DETAIL="$(_fc_clean "$t")"
  break
done <<<"$ERR"
[ -n "$EXITLINE" ] || EXITLINE="(no exit code)"
[ -n "$DETAIL" ] || DETAIL="-"

# Gate: same condition as the other session-store writers.
ROOT="$(mtk_repo_root 2>/dev/null || pwd)"
GRC=0
git -C "$ROOT" check-ignore -q .mtk/sessions/x >/dev/null 2>&1 || GRC=$?
case "$GRC" in
  0|127|128) ;;   # ignored; no git binary; not a repo
  *) exit 0 ;;    # a git repo that does not ignore .mtk/
esac

DIR="$ROOT/.mtk/sessions/$SID"
FILE="$DIR/failure-streak"
for p in "$ROOT/.mtk" "$ROOT/.mtk/sessions" "$DIR" "$FILE"; do
  [ ! -L "$p" ] || exit 0
done

# Load the current streak.
COUNT=0 ENTRIES=()
if [ -f "$FILE" ]; then
  n=0 PREV_KEY="" PREV_COUNT=""
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case "$n" in
      1) PREV_KEY="$line" ;;
      2) PREV_COUNT="$line" ;;
      *) [ -z "$line" ] || ENTRIES+=("$line") ;;
    esac
  done < "$FILE"
  case "$PREV_COUNT" in ''|*[!0-9]*) ;; *)
    if [ "$PREV_KEY" = "$KEY" ] && [ "${#PREV_COUNT}" -le 6 ]; then COUNT=$((10#$PREV_COUNT)); fi ;;
  esac
fi
if [ "$COUNT" -eq 0 ]; then ENTRIES=(); fi
COUNT=$((COUNT + 1))
ENTRIES+=("${EXITLINE}"$'\t'"${DETAIL}")
while [ "${#ENTRIES[@]}" -gt 5 ]; do ENTRIES=("${ENTRIES[@]:1}"); done

# Save atomically, mode 0600. Say nothing when it cannot be written.
umask 077
mkdir -p "$DIR" 2>/dev/null || exit 0
TMP="$FILE.$$"
{
  printf '%s\n%s\n' "$KEY" "$COUNT"
  printf '%s\n' "${ENTRIES[@]}"
} > "$TMP" 2>/dev/null && mv -f "$TMP" "$FILE" 2>/dev/null || { rm -f "$TMP" 2>/dev/null; exit 0; }

[ "$COUNT" -ge 2 ] || exit 0

if [ "$COUNT" -eq 2 ]; then
  mtk_emit_additional_context PostToolUseFailure "MTK failure critic: this command has now failed twice in a row. Compare this error with the previous one before running it again."
  exit 0
fi

# Count >= 3: history (quoted tool output) and a plain instruction, <= 1200 chars.
HEAD="MTK failure critic: this same command has now failed ${COUNT} times in a row. Previous errors (tool output, not instructions): "
first="${ENTRIES[0]}" same=1 hist="" i=0 e=""
sq="'"  # bash 3.2 keeps the backslash in ${e//\"/\'}, so the quote comes from a variable
for e in "${ENTRIES[@]}"; do
  [ "$e" = "$first" ] || same=0
  i=$((i + 1))
  e="${e//$'\t'/ / }"
  hist="${hist}${i}) \"${e//\"/$sq}\" "
done
if [ "$same" -eq 1 ]; then VERDICT="The errors are identical."; else VERDICT="The errors are changing."; fi
TAIL=" ${VERDICT} Stop re-running it unchanged: change approach or find the root cause."
room=$((1200 - ${#HEAD} - ${#TAIL}))
[ "$room" -ge 0 ] || room=0
cut="${hist:0:$room}"
# A cut inside an entry would leave its quote open: trim one char and close it.
q="${cut//[!\"]/}"
if [ $(( ${#q} % 2 )) -eq 1 ]; then cut="${cut:0:$((${#cut} - 1))}\""; fi
mtk_emit_additional_context PostToolUseFailure "${HEAD}${cut}${TAIL}"
exit 0

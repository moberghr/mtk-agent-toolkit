#!/usr/bin/env bash
set -euo pipefail

# How many processes security-gate.sh starts for an ordinary command.
#
# On Git Bash one process costs 25-90 ms (spikes near 300 ms), so the count, not
# the length of the command, decides whether the gate finishes inside its
# deadline. At 35-60 per call it denied `git status` and `wc -l` as "ran out of
# time". A count does not depend on how loaded the host is; a time would.
#
# Counted: programs started (each one logs through a PATH shim) plus subshells
# (distinct $BASHPID in an xtrace). bash 3.2 has no BASHPID, so there only the
# programs are counted.
#
# Also pinned, because the same change made them possible to break:
#   - the in-shell scan for referenced files gives what the greps it replaced give;
#   - a payload is read whole when it is long or arrives in pieces, and one that
#     stalls is denied, never judged cut off;
#   - both deadline limits: judging time, and time since the shell started.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GATE="$REPO_ROOT/hooks/security-gate.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0
fail() { echo "FAIL: $1" >&2; fails=$((fails + 1)); }

mkdir "$TMP/bin" "$TMP/work"
for tool in awk grep sed head tail tr sort cat timeout gtimeout git dirname basename mkdir id python3 cut cksum date; do
  real="$(command -v "$tool" 2>/dev/null)" || continue
  case "$real" in /*) ;; *) continue ;; esac
  printf '#!/bin/sh\necho %s >> "$MTK_COUNT_LOG"\nexec "%s" "$@"\n' "$tool" "$real" > "$TMP/bin/$tool"
  chmod +x "$TMP/bin/$tool"
done
printf '#!/usr/bin/env bash\n# drop the old rows by hand\necho "delete me"\n' > "$TMP/work/run.sh"

expect_max() { # $1 most processes allowed, $2 command
  local rc=0 esc="$2" n subs
  esc="${esc//\\/\\\\}"; esc="${esc//\"/\\\"}"; esc="${esc//$'\n'/\\n}"
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$esc" > "$TMP/payload.json"
  : > "$TMP/log"
  (cd "$TMP/work" && PS4='+pid=${BASHPID:-0} ' PATH="$TMP/bin:$PATH" MTK_COUNT_LOG="$TMP/log" \
    CLAUDE_PROJECT_DIR="$TMP/work" MTK_SECURITY_GATE_DEADLINE_SECS=600 \
    bash -x "$GATE" < "$TMP/payload.json" > /dev/null 2> "$TMP/trace") || rc=$?
  [ "$rc" -eq 0 ] || fail "expected exit 0, got $rc: $2"
  subs="$(awk 'match($0, /pid=[0-9]+/) { p = substr($0, RSTART, RLENGTH); if (!(p in s)) { s[p] = 1; n++ } } END { print n - 1 }' "$TMP/trace")"
  n=$(( subs + $(wc -l < "$TMP/log") ))
  [ -z "${MTK_TEST_VERBOSE:-}" ] || echo "$n (max $1): $2"
  [ "$n" -le "$1" ] || fail "$n processes, at most $1 allowed: $2 [$(tr '\n' ' ' < "$TMP/log")]"
}

# The first run creates the liveness directory (one mkdir); not counted.
expect_max 99 'true'
# Nothing in these can match a rule, so nothing is started.
expect_max 0 'git status --porcelain'
expect_max 0 'ls -la /c/git/worktrees/x'
expect_max 0 'dotnet build'
expect_max 0 'bash scripts/none.sh init BUILD --goal "version and disruption gate"'
# Several segments cost one splitter.
expect_max 3 'cd /c/x/SomeProject && git branch --show-current && ls docs/specs 2>/dev/null | tail -20'
expect_max 3 'wc -l A.cs; grep -n "class \|// SC" A.cs'
expect_max 5 'git commit -m "fix: a message" && git log -1'
expect_max 3 'git push origin feature'
expect_max 0 'curl -fsSL https://example.com/x -o x.py'
# A long command no rule can match is as cheap as a short one (bash 5; older
# ones read and count it with awk). One line that could match costs a splitter
# and the rm check, not one step per line.
heredoc="cat > src/Foo.cs <<'EOF'"$'\n'"$(printf '    public int M%s() { return 0; }\n' $(seq 1 200))"$'\n'EOF
if [ "${BASH_VERSINFO[0]}" -ge 5 ]; then
  expect_max 0 "$heredoc"
  expect_max 0 "$(printf 'true;%.0s' $(seq 1 2400))true"
  expect_max 6 "${heredoc/M100/Format}"
fi
# A script whose prose mentions "drop" and "delete" is read by the shell alone.
expect_max 0 'bash run.sh init BUILD --goal "version gate"'

# The scan in the shell against the pipeline it replaced.
# shellcheck disable=SC1091
source "$REPO_ROOT/hooks/lib/hook-io.sh"
# shellcheck disable=SC1091
source "$REPO_ROOT/hooks/lib/gate-backstop.sh"
old_refs() {
  {
    printf '%s' "$1" | grep -oiE '(^|[;&|(]|[[:space:]])(bash|sh|zsh|source|\.)[[:space:]]+[A-Za-z0-9_.:@~/+-]+' || true
    printf '%s' "$1" | grep -oE '(^|[;&|(])[[:space:]]*\.?/[A-Za-z0-9_.:@~/+-]+\.(sh|bash|zsh)' || true
    printf '%s' "$1" | grep -oiE '(-f|--file)[=[:space:]]+[A-Za-z0-9_.:@~/+-]+' || true
  } 2>/dev/null | grep -oE '[A-Za-z0-9_.:@~/+-]+$' | LC_ALL=C sort -u || true
}
pad="$(printf 'echo filler; %.0s' $(seq 1 400))"
check_refs() { # $1 text
  local new old
  mtk_bs_referenced_files "$1"
  new="$(printf '%s\n%s\n' "$MTK_BS_RUN_REFS" "$MTK_BS_F_REFS" | awk 'NF' | LC_ALL=C sort -u)"
  old="$(old_refs "$1")"
  [ "$new" = "$old" ] || fail "referenced files differ (${#1} chars): ${1: -60} -> [$new], grep gives [$old]"
}
for cmd in \
  'bash a.sh' 'bash a.sh; sh b.sh && . ./c.sh | source d' './x.sh' '/opt/x.bash -v; ./y.zsh' \
  'git add /tmp/x.sh' 'xbash a.sh' 'bash bash b.sh' 'bash "q.sh"' 'BASH A.sh; bash a.sh' \
  'psql -f x.sql --file=y.sql -F z.sql' 'psql --file  =x.sql' 'mysql -f=a -f b' 'cat a.b. c' \
  'bash x.sh bash x.sh bash x.shy' $'bash a.sh\n./b.sh\n  /c.sh\npsql -f\nd.sql' '(./x.sh)' \
  'sh -c "./x.sh; bash y.sh"' '. .' 'sh ./a.sh.sh;./b.sh.shx' 'echo $(bash z.sh) `./w.sh`' 'ls' ''; do
  check_refs "$cmd"
done
check_refs "${pad}bash a.sh; BASH A.sh; psql -f x.sql"
check_refs "${pad}./x.sh"

# Payload reading. rm is spelled apart to keep this file's text clear of it.
RM="r""m"
gate_rc() { RC=0; bash "$GATE" > /dev/null 2> "$TMP/err" || RC=$?; }
gate_rc < <(printf '{"tool_name":"Bash","tool_input":{"command":"%s%s -rf /"}}' "$pad" "$RM")
[ "$RC" -eq 2 ] || fail "delete at the end of a payload over 4 KB: expected exit 2, got $RC"
big="$(printf 'echo filler; %.0s' $(seq 1 6500))"
MTK_SECURITY_GATE_MAX_BYTES=100000 MTK_SECURITY_GATE_MAX_SEGMENTS=9000 MTK_SECURITY_GATE_DEADLINE_SECS=600 \
  gate_rc < <(printf '{"tool_name":"Bash","tool_input":{"command":"%s%s -rf /"}}' "$big" "$RM")
[ "$RC" -eq 2 ] && grep -q 'Recursive force-delete' "$TMP/err" || fail "delete at the end of a payload over 72 KB: got $RC, $(head -n 1 "$TMP/err")"
gate_rc < <(printf '{"tool_name":"Bash","tool_input":{"command":"echo a; '; sleep 1; printf '%s -rf /"}}' "$RM")
[ "$RC" -eq 2 ] || fail "delete in the second piece of a payload: expected exit 2, got $RC"
gate_rc < <(printf '{"tool_name":"Bash","tool_input":{"command":"echo a","x":"'; sleep 7)
[ "$RC" -eq 2 ] || fail "stalled payload: expected exit 2, got $RC"
gate_rc < <(printf '{"tool_name":"Bash","tool_input":{"command":"%s' "$pad"; sleep 7)
[ "$RC" -eq 2 ] || fail "stalled payload over 4 KB: expected exit 2, got $RC"

# Dropping trailing newlines in the shell is quadratic (36,000 took 15 s, before the
# judging clock starts), so a long run of them has to go to awk.
nls="$(printf '\\n%.0s' $(seq 1 50))"
! mtk_extract_string_var "{\"command\":\"ls${nls}\"}" command || fail "a long run of trailing newlines was not left to awk"
mtk_extract_string_var '{"command":"ls\n"}' command && [ "$MTK_VALUE" = ls ] || fail "one trailing newline: got [$MTK_VALUE]"

# The splitter leaves out repeated and harmless segments. A cd before a repeat
# changes what the repeat deletes, and a SQL comment can join two segments.
judged() { # $1 expected exit, $2 JSON text of the command
  MTK_SECURITY_GATE_DEADLINE_SECS=600 gate_rc < <(printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$2")
  [ "$RC" -eq "$1" ] || fail "$2: expected exit $1, got $RC"
}
judged 0 "$RM -rf x; true; $RM -rf x"
judged 2 "true; $RM -rf x; cd /etc; $RM -rf x"
judged 2 "cd /etc; true; $RM -rf x"
judged 2 'true; $X -rf /'
judged 2 "true; r\\\\\nm -rf /"
judged 2 "psql <<E\\nDR""OP /* a\\nplain\\nb */ TABLE x;\\nE"
judged 2 "cd /etc\\r\\n$RM -rf x\\r\\n"
# Git Bash drops every CR, so it joins a word split by one; other shells keep it.
case "${OSTYPE:-}" in
  msys*|cygwin*)
    judged 2 "r\\\\\r\nm -rf /"
    judged 2 "r\\\\\r\r\r\nm -rf /"
    judged 2 "psql -c 'DR\\\\\r\nOP TABLE x'"
    judged 2 "$(printf 'echo hi\\n%.0s' $(seq 1 700))r\\\\\r\nm -rf /"
    judged 2 "git pu""sh -f\\r\\r\\r\\r\\r\\r\\r"
    judged 2 'r\rm -rf /' ;;
esac

# The shell's quick look at a script must let every destructive spelling through
# to the real checks. Spelled apart for the same reason as RM.
DR="DR""OP"; DE="DEL""ETE"
script_case() { # $1 expected exit, $2 file name, $3 printf format of its content
  # shellcheck disable=SC2059
  printf "$3" > "$TMP/work/$2"
  gate_rc < <(printf '{"tool_name":"Bash","tool_input":{"command":"%s %s"}}' "$([ "${2##*.}" = sql ] && echo 'psql -f' || echo bash)" "$TMP/work/$2")
  [ "$RC" -eq "$1" ] || fail "script $3: expected exit $1, got $RC"
}
script_case 2 a.sh "psql -c \"$DR TABLE users\"\n"
script_case 2 b.sh "x\n$DR/**/TABLE users;\n"
script_case 2 c.sh "x\ndr""op  /* c */  schema s;\n"
script_case 2 d.sh "$DE FROM users;\n"
script_case 0 e.sh "echo ok # $DR TABLE users\n"
script_case 0 f.sh "echo we drop the rows and delete it\n"
script_case 2 g.sql "TRUN""CATE users;\n"
script_case 2 h.sql "D\\0R\\0O\\0P\\0 \\0T\\0A\\0B\\0L\\0E\\0 \\0t\\0"

# Deadline limits, on the shipped function with the clocks set by hand.
if [ -n "${EPOCHREALTIME:-}" ]; then
  now="${EPOCHREALTIME//[!0-9]/}"
  (SECONDS=0; MTK_GATE_T0=$((now - 1000000)); ! mtk_gate_late) || fail "late after 1 s of judging"
  (SECONDS=3; MTK_GATE_T0="$now"; ! mtk_gate_late) || fail "a slow start alone made it late at 3 s"
  (SECONDS=0; MTK_GATE_T0=$((now - 3100000)); mtk_gate_late) || fail "not late after 3.1 s of judging"
fi
(SECONDS=4; mtk_gate_late) || fail "not late 4 s after the shell started"

if [ "$fails" -gt 0 ]; then echo "test-security-gate-process-count: $fails failure(s)" >&2; exit 1; fi
echo "test-security-gate-process-count: PASS"

#!/usr/bin/env bash
set -euo pipefail

# Security-gate BACKSTOP: the de0c626 pattern set, kept verbatim (functions
# renamed mtk_bs_*). hooks/security-gate.sh runs its precise token checks AND
# this crude regex layer over the same text, and denies on a hit from either.
#
# Why keep the crude layer: the regexes match `rm -rf ~`, a force push to main
# or destructive SQL ANYWHERE in an executable segment, so they catch shapes a
# tokeniser does not model (a command hidden in an env var, an alias value, a
# quoted fragment, a heredoc written then run). Each time the precise checks
# replaced them outright, some of those shapes started passing again. The union
# makes the precise layer purely additive: it can only deny more.
#
# Do not "improve" the regexes here. New coverage belongs in security-gate.sh;
# this file's job is to keep base behaviour as a floor.
#
# One deliberate narrowing: the rm floor used to deny any recursive force
# delete whose FIRST operand started with . / ~ or $HOME, so
# `rm -rf ./node_modules` and `rm -rf /tmp/build-abc` were denied while
# `rm -rf build /` passed. A delete the 9.4.2 gate denied is now allowed only
# when EVERY operand is on an allow-list; one it allowed stays allowed unless
# it is one of the named bypasses (rm_broad in MTK_RM_AWK below, the one
# definition security-gate.sh uses too).
#
# Requires hooks/lib/hook-io.sh (mtk_repo_root, mtk_repo_relative_path).

# Prefix words (assignments, control words, wrappers) the segment judges peel
# before the command word. A real command has a handful; past this bound the
# whole segment is judged instead, so a 32 KB `time time time …` chain costs
# one pass. security-gate.sh also denies such a segment up front.
MTK_GATE_MAX_PREFIX=128

# Self-deadline. The harness gives the hook 10 s (hooks/hooks.json) and treats a
# timed-out hook as non-blocking, so a command that takes longer to judge would
# run unjudged.
# Every judging loop checks the clock (builtins only: no process) and stops and
# denies once either limit is reached:
#   - judging has run MTK_SECURITY_GATE_DEADLINE_SECS (default 3) seconds since
#     MTK_GATE_T0, in microseconds from EPOCHREALTIME (bash 5+). Starting the
#     shell and reading the payload do not count: on Git Bash they could use up
#     most of the budget before anything was judged;
#   - $SECONDS, which counts from the start of the shell, reaches 4 (or the
#     configured deadline when that is higher), however slow the start was.
# Both are checked between steps only, so the awk or grep already running, and
# the few between two checks, still run to their end. The rest of the 10 s is for
# that and for writing the deny: never use it up by raising a limit.
# Without EPOCHREALTIME (bash 3.2/4) the first limit uses $SECONDS too, as before.
MTK_GATE_DEADLINE="${MTK_SECURITY_GATE_DEADLINE_SECS:-}"
case "$MTK_GATE_DEADLINE" in ''|*[!0-9]*|0*) MTK_GATE_DEADLINE=3 ;; esac
MTK_GATE_HARD_STOP=4
[ "$MTK_GATE_DEADLINE" -le "$MTK_GATE_HARD_STOP" ] || MTK_GATE_HARD_STOP="$MTK_GATE_DEADLINE"
MTK_GATE_T0="${EPOCHREALTIME:-}"
MTK_GATE_T0="${MTK_GATE_T0//[!0-9]/}"

# Has judging run past the deadline?
mtk_gate_late() {
  [ "$SECONDS" -lt "$MTK_GATE_HARD_STOP" ] || return 0
  if [ -z "$MTK_GATE_T0" ]; then [ "$SECONDS" -ge "$MTK_GATE_DEADLINE" ]; return; fi
  local _now="${EPOCHREALTIME//[!0-9]/}"
  [ $(( _now - MTK_GATE_T0 )) -ge $(( MTK_GATE_DEADLINE * 1000000 )) ]
}
# Shells nested inside `bash -c` text deeper than this are not judged level by
# level; the command is denied as too complex instead.
MTK_GATE_MAX_NEST=8
# Lines the segment judges print instead of judged text. The callers turn
# either into a deny; command text can forge them only to get itself denied.
MTK_GATE_LATE='@@MTK_GATE_LATE@@'
MTK_GATE_SPLITERR='@@MTK_GATE_SPLITERR@@'
MTK_SPLIT_END='@@MTK_SPLIT_END@@'
MTK_GATE_LATE_REASON='this command is too complex for the security gate to judge in time (too long, or shells nested too deep). Split it into smaller commands, or move it into a script file and run that.'
MTK_GATE_SPLITERR_REASON='the security gate could not split this command into segments. Re-run it in a simpler form.'

MTK_RM_DENY_REASON='Recursive force-delete of a path that is not specific. Only literal paths inside the working directory or under /tmp may be deleted recursively: no home path, $VAR, $(…), glob, brace, or `.`/`..` component.'
MTK_RM_GIT_REASON='Recursive force-delete of a .git directory destroys the repository and its unpushed history.'
MTK_RM_XARGS_REASON='xargs rm -rf deletes whatever arrives on stdin. Delete specific paths instead.'

# MTK_RM_AWK: which recursive force-deletes are allowed. Shared as awk source
# by the backstop below and by the token checks in security-gate.sh; prepend
# it to an awk program and call rm_broad(line) on one segment of shell text.
#
# rm_broad(line) is 0 when the line is clean, 1 when a recursive force delete
# is denied, 2 when the only problem is a .git component, 3 when it deletes
# whatever xargs feeds it. The decision is anchored on the 9.4.2 gate
# (head_broad, below): what it denied stays denied unless EVERY operand is on
# the allow-list; what it allowed stays allowed except these named bypasses:
#   - a `..` component in any operand (build/.., a/../..);
#   - a .git component anywhere (foo/.git);
#   - the command word holds an expansion ($x -rf, r${E}m -rf,
#     $(which rm) -rf) and an operand is off the allow-list;
#   - an earlier cd/pushd to a target that is not literal, `-`, none, has a
#     `..` or .git component, or is absolute outside /tmp and the working
#     directory, then a relative operand (cd /etc && <delete> x);
#   - a construct the word splitter does not model: a standalone { or }, a (
#     among the operands (x(y), <( … )),
#     an escaped separator (x\;y), an fd close/dup or clobber redirect
#     (>&- <&0 >|), a here-doc, or a backslash-newline (MTKBSNL=1, added by
#     the segment splitter): then any operand that looks broad denies.
# Operands are the words after the command word up to a command boundary or
# an unquoted `#` word (a comment); redirect targets are not operands. Each
# line is judged raw (quotes honoured) and again with quotes and backslashes
# removed (so "rm" -rf / and r\m -rf / are still rm); rm_legacy keeps the
# 8.0.3 regex shape `rm -<x>r<x>f<x> <. / ~ $HOME>` (it matched farm -rf / too).
#
# specific_path(w) is the allow-list for one operand w (a shell word as
# written; balanced quotes are fine, so "my dir" is the literal my dir):
#   - fully literal: no $ ` { } * ? [ ~ and no unclosed quote;
#   - no `.` or `..` component (a single leading ./ excepted) and no .git
#     component in any letter case;
#   - relative with at least one real component (build, .next, ./dist/tmp),
#     or absolute with at least one real component below /tmp/ or
#     /private/tmp/ (/tmp/build-abc).
#
# Linear: each word is visited a fixed number of times.
MTK_RM_AWK='
function unquote(w,   n, ch, i, c, q, u) {
  UQBAD = 0; n = split(w, ch, ""); u = ""; q = ""
  for (i = 1; i <= n; i++) {
    c = ch[i]
    if (q == "\047") { if (c == "\047") q = ""; else u = u c; continue }
    if (q == "\"") {
      if (c == "\\" && i < n && ch[i + 1] ~ /["\\$`]/) { i++; u = u ch[i]; continue }
      if (c == "\"") q = ""; else u = u c
      continue
    }
    if (c == "\\") { if (i < n) { i++; u = u ch[i] } continue }
    if (c == "\047" || c == "\"") { q = c; continue }
    u = u c
  }
  if (q != "") UQBAD = 1
  return u
}
function specific_path(w,   p, n, c, i, real) {
  RMGIT = 0
  if (length(w) > 1024 || w ~ /[$`{}*?[~]/) return 0
  p = unquote(w)
  if (UQBAD || p == "") return 0
  n = split(p, c, "/")
  i = 1
  if (substr(p, 1, 1) == "/") {
    i = 2; while (i <= n && c[i] == "") i++
    if (c[i] == "private") { i++; while (i <= n && c[i] == "") i++ }
    if (c[i] != "tmp") return 0
    i++
  } else if (c[1] == "." && n > 1) i = 2
  real = 0
  for (; i <= n; i++) {
    if (c[i] == "") continue
    if (c[i] == "." || c[i] == "..") return 0
    if (tolower(c[i]) == ".git") { RMGIT = 1; return 0 }
    real++
  }
  return real > 0
}
# A cd/pushd target that keeps a later relative delete where it was meant:
# literal, no `..` or .git component, and relative, or absolute at or below
# /tmp, /private/tmp or the working directory (not / and not $HOME itself).
function cd_ok(w,   p, n, c, i, cwd) {
  if (w == "" || w == "-" || w ~ /[$`~{}*?[\\]/) return 0
  p = unquote(w)
  if (UQBAD || p == "") return 0
  n = split(p, c, "/")
  for (i = 1; i <= n; i++) if (c[i] == ".." || tolower(c[i]) == ".git") return 0
  if (substr(p, 1, 1) != "/") return 1
  if (p ~ /^\/(private\/)?tmp(\/|$)/) return 1
  cwd = ENVIRON["MTK_GATE_CWD"]
  if (cwd != "" && cwd != "/" && cwd != ENVIRON["HOME"] && (p == cwd || index(p, cwd "/") == 1)) return 1
  return 0
}
# Does word u (quotes and backslashes removed) look broad to the 9.4.2 rule:
# a piece, cut at ( ) { } ` and commas, starting with . / ~ $ or *?
function looks_broad(u,   P, n, k) {
  n = split(u, P, /[(){}`,]+/)
  for (k = 1; k <= n; k++) if (P[k] ~ /^[.\/~$*]/) return 1
  return 0
}
function odd_bs(w,   n, k) {
  n = length(w); k = 0
  while (n > 0 && substr(w, n, 1) == "\\") { k++; n-- }
  return k % 2
}
# The 9.4.2 gate on one line, widened only to cut brace alternatives at
# commas and to read abbreviated long options: quotes and backslashes removed,
# words split at blanks ( ) { } ` and commas; an rm with -r and -f whose later
# words include one starting
# with . / ~ $ or *, or that has no later word, is broad. Every later word
# counts, redirect targets and comments included.
function head_broad(line,   l, t, n, k, m, b, rec, frc, flags, paths, broad) {
  l = line; gsub(/[\\"\047]/, "", l)
  n = split(l, t, /[ \t(){}`,]+/)
  for (k = 1; k <= n; k++) {
    b = t[k]; sub(/^.*\//, "", b)
    if (b != "rm") continue
    rec = 0; frc = 0; flags = 1; paths = 0; broad = 0
    for (m = k + 1; m <= n; m++) {
      if (t[m] == "") continue
      if (flags && t[m] == "--") { flags = 0; continue }
      if (flags && t[m] ~ /^--/) {
        # GNU rm takes any unambiguous abbreviation (--rec, --forc).
        if (length(t[m]) >= 3 && index("--recursive", t[m]) == 1) rec = 1
        if (length(t[m]) >= 3 && index("--force", t[m]) == 1) frc = 1
        continue
      }
      if (flags && t[m] ~ /^-/) { if (t[m] ~ /[rR]/) rec = 1; if (t[m] ~ /f/) frc = 1; continue }
      paths++
      if (t[m] ~ /^[.\/~$*]/) broad = 1
    }
    if (rec && frc && (broad || paths == 0)) return 1
  }
  return 0
}
# Shell words of one line: RW[1..RN] raw text, RK[i] "w" word, "b" command
# boundary (an unquoted ; & | ( or ), or a standalone { or }), "r" redirection
# operator (its target is the next word). A ( right after $ stays in the word.
# With cm set, an unquoted word starting with # ends the line (a comment).
function rm_push(w) { RN++; RW[RN] = w; RK[RN] = (w == "{" || w == "}") ? "b" : "w" }
function rm_words(line, cm,   n, ch, i, c, q, w, inw, op) {
  RN = 0; n = split(line, ch, ""); w = ""; q = ""; inw = 0
  for (i = 1; i <= n; i++) {
    c = ch[i]
    if (q != "") {
      w = w c
      if (q == "\"" && c == "\\" && i < n) { i++; w = w ch[i]; continue }
      if (c == q) q = ""
      continue
    }
    if (cm && !inw && c == "#") break
    if (c == "\\") { w = w c; if (i < n) { i++; w = w ch[i] } inw = 1; continue }
    if (c == "\047" || c == "\"") { q = c; w = w c; inw = 1; continue }
    if (c == " " || c == "\t" || c == "\r") { if (inw) { rm_push(w); w = ""; inw = 0 } continue }
    if (c == "&" && i < n && ch[i + 1] == ">") {
      if (inw) { rm_push(w); w = ""; inw = 0 }
      i++; op = "&>"; while (i < n && ch[i + 1] ~ /[<>&|-]/) { i++; op = op ch[i] }
      RN++; RW[RN] = op; RK[RN] = "r"; continue
    }
    if (c == ")" || c == ";" || c == "&" || c == "|" || (c == "(" && !(inw && ch[i - 1] == "$"))) {
      if (inw) { rm_push(w); w = ""; inw = 0 }
      RN++; RW[RN] = c; RK[RN] = "b"; continue
    }
    if (c == "<" || c == ">") {
      op = ""
      if (inw && w ~ /^([0-9]+|&)$/) op = w
      else if (inw) rm_push(w)
      w = ""; inw = 0; op = op c
      while (i < n && ch[i + 1] ~ /[<>&|-]/) { i++; op = op ch[i] }
      RN++; RW[RN] = op; RK[RN] = "r"; continue
    }
    w = w c; inw = 1
  }
  if (inw) rm_push(w)
}
# hb: head_broad of the whole line. RMCD (an unsafe cd/pushd seen earlier in
# the text) persists across lines; G4L marks a line joined at backslash-newline.
function rm_scan(line, hb,   i, j, u, w, t, b, op, cmdpos, xa, cv, rec, frc, ops, bad, gb, dd, g4, lb, rel) {
  rm_words(line, 1)
  cmdpos = 1; xa = 0
  for (i = 1; i <= RN; i++) {
    if (RK[i] == "b") { cmdpos = 1; xa = 0; continue }
    if (RK[i] == "r") { if (i < RN && RK[i + 1] == "w") i++; continue }
    u = RW[i]; gsub(/[\\"\047]/, "", u)
    b = u; sub(/^.*\//, "", b)
    if (cmdpos && (u == "cd" || u == "pushd")) {
      t = ""
      for (j = i + 1; j <= RN && RK[j] == "w"; j++) {
        if (RW[j] ~ /^-[LPe@]$/) continue
        if (RW[j] == "--") { if (j < RN && RK[j + 1] == "w") t = RW[j + 1]; break }
        t = RW[j]; break
      }
      if (!cd_ok(t)) RMCD = 1
      cmdpos = 0; continue
    }
    # A command word holding an expansion ($x, r${E}m, $(which rm)).
    cv = cmdpos && u !~ /^[A-Za-z_][A-Za-z0-9_]*=/ && u ~ /[$`]/
    if (b == "rm" || cv) {
      rec = 0; frc = 0; ops = 0; bad = 0; gb = 0; dd = 0; g4 = G4L; lb = 0; rel = 0
      for (j = i + 1; j <= RN; j++) {
        # { } and ( never start a command here: x(y), <( … ), a { b.
        if (RK[j] == "b") { if (RW[j] == "{" || RW[j] == "}" || RW[j] == "(") { g4 = 1; continue } break }
        if (RK[j] == "r") {
          op = RW[j]
          if (op ~ /^([0-9]*|&)(>|>>|<)$/ || (op ~ /^[0-9]*>&$/ && j < RN && RW[j + 1] ~ /^[0-9]+$/)) {
            if (j < RN && RK[j + 1] == "w") j++
            continue
          }
          # Not modelled: its next word is judged as an operand.
          g4 = 1; continue
        }
        w = RW[j]
        if (index(w, "\\;") || index(w, "\\&") || index(w, "\\|") || odd_bs(w)) g4 = 1
        u = w; gsub(/[\\"\047]/, "", u)
        if (u ~ /^--./) {
          if (length(u) >= 3 && index("--recursive", u) == 1) rec = 1
          if (length(u) >= 3 && index("--force", u) == 1) frc = 1
          continue
        }
        if (u ~ /^-./) { if (u ~ /[rR]/) rec = 1; if (u ~ /f/) frc = 1; continue }
        if (u == "-" || u == "--") continue
        ops++
        if (!specific_path(w)) { if (RMGIT) gb = 1; else bad = 1 }
        t = unquote(w)
        if (("/" t "/") ~ /\/\.\.\//) dd = 1
        if (tolower("/" t "/") ~ /\/\.git\//) gb = 1
        if (substr(t, 1, 1) != "/") rel = 1
        if (looks_broad(u)) lb = 1
      }
      if (rec && frc) {
        if (xa) return 3
        if (ops == 0 || dd) return 1
        if (bad && (hb || cv)) return 1
        if (g4 && (hb || lb)) return 1
        if (RMCD && rel) return 1
        if (gb) return 2
      }
      i = j - 1; continue
    }
    if (b == "xargs") xa = 1
    if (cmdpos && u !~ /^[A-Za-z_][A-Za-z0-9_]*=/ && u !~ /^(sudo|env|command|builtin|exec|eval|nohup|time|nice|xargs|then|do|else|if|while|until|!)$/) cmdpos = 0
  }
  return 0
}
# The 8.0.3 regex shape `rm -<x>r<x>f<x> ` followed by . / ~ or $HOME, which
# also matched `farm -rf /`: denied unless every word after it, up to a
# command boundary or a comment, is on the allow-list.
function rm_legacy(l,   j, gb) {
  if (!match(l, /rm[ \t]+-[a-zA-Z]*r[a-zA-Z]*f[a-zA-Z]*[ \t]+([.\/~]|[$]HOME)/)) return 0
  rm_words(substr(l, RSTART), 1); gb = 0
  for (j = 2; j <= RN && RK[j] != "b"; j++) {
    if (RK[j] == "r") { if (j < RN && RK[j + 1] == "w") j++; continue }
    if (RW[j] ~ /^-/) continue
    if (!specific_path(RW[j])) { if (!RMGIT) return 1; gb = 1 }
  }
  return gb ? 2 : 0
}
function rm_broad(line,   crude, v, hb) {
  crude = line; gsub(/[\\"\047]/, "", crude)
  if (crude !~ /rm|[$]|cd|pushd/) return 0
  G4L = index(line, "MTKBSNL=1") > 0
  hb = (crude ~ /rm/) ? head_broad(line) : 0
  gsub(/`/, " ( ", crude)
  v = rm_scan(line, hb); if (v) return v
  v = rm_scan(crude, hb); if (v) return v
  return rm_legacy(line)
}
'
# The working directory, for cd_ok above (a cd into it is as safe as none).
MTK_GATE_CWD="$PWD"
export MTK_GATE_CWD

# MTK_SUBST_SPLIT_AWK: one segment holding $( … ) or backticks in, one line per
# substitution body out (innermost first), then the outer text with each
# substitution replaced by the word $MTKS. Each line is judged on its own, so
# `out=$(grep …)` is a grep and `grep "$(<delete>)"` still yields the delete,
# while the outer text keeps a non-literal marker where the substitution was:
# `rm -rf ./build/$(…)` stays an rm of a non-literal path, and `$(…) -rf /`
# keeps its command position. Quotes are not honoured: splitting can only
# produce more text to judge, never less. Linear in the segment length.
MTK_SUBST_SPLIT_AWK='
{
  s = $0; n = split(s, ch, ""); top = 0; buf[0] = ""; kind[0] = "o"; dep[0] = 0; run = 1
  for (i = 1; i <= n; i++) {
    c = ch[i]
    if (c == "$" && i < n && ch[i + 1] == "(") {
      buf[top] = buf[top] substr(s, run, i - run)
      top++; buf[top] = ""; kind[top] = "s"; dep[top] = 0; i++; run = i + 1; continue
    }
    if (c == "`") {
      buf[top] = buf[top] substr(s, run, i - run); run = i + 1
      if (kind[top] == "b") { print buf[top]; top--; buf[top] = buf[top] "$MTKS" }
      else { top++; buf[top] = ""; kind[top] = "b"; dep[top] = 0 }
      continue
    }
    if (c == "(") { dep[top]++; continue }
    if (c == ")") {
      if (dep[top] > 0) { dep[top]--; continue }
      if (kind[top] == "s") {
        buf[top] = buf[top] substr(s, run, i - run); run = i + 1
        print buf[top]; top--; buf[top] = buf[top] "$MTKS"
      }
      continue
    }
  }
  buf[top] = buf[top] substr(s, run)
  while (top > 0) { print buf[top]; top--; buf[top] = buf[top] "$MTKS" }
  print buf[0]
}'

# MTK_SEG_SPLIT_AWK: the whole command in, one line per segment out, each
# prefixed with `:`, then a line `E` (so a reader can tell a finished split
# from a failed one; no segment line can equal it). One process for the whole
# command: forking a splitter per segment cost ~7.5 ms each.
#   - Segments are cut at ; | and &, except the redirect spellings &> >& <&
#     and >| (cutting `x &>/dev/null /` before its last word hid an operand).
#   - A line with an escaped separator (x\;y) is also emitted cut only at
#     unescaped ones, so the word the shell sees is judged too.
#   - Lines joined at backslash-newline are also emitted as the one line the
#     shell sees, each segment prefixed `MTKBSNL=1 ` (an assignment word every
#     judge peels; rm_broad reads it as "joined").
#   - Unless RAW is set, a segment holding $( … ) or backticks is emitted as
#     each substitution body (innermost first) and then the outer text with
#     each substitution replaced by the word $MTKS: `out=$(grep …)` is a grep,
#     `grep "$(<delete>)"` still yields the delete, and `rm -rf ./b/$(…)` stays
#     an rm of a non-literal path. Quotes are not honoured: splitting can only
#     produce more text to judge, never less.
#   - A segment no rule can match is not emitted (put), nor is a repeat. The
#     shell judges spend about 1 ms per segment on Git Bash, so a heredoc of
#     ordinary code used to run into the deadline. put works on the segment with
#     quotes and backslashes removed, which can only join text into more
#     matches, and keeps everything a rule over the judged text reads:
#       the words the rules key on; $ or a backtick next to a flag (it can
#       expand to rm); cd, pushd, popd, GIT_DIR and GIT_WORK_TREE, which decide
#       how LATER lines are judged; SQL comment marks, which can join lines;
#       shell -c, whose nesting is bounded; and the marker lines.
#     A line that changes state starts a new EP, so a repeat after a cd is
#     judged again. A new rule needs its word here and in mtk_bs_inert, and a deny
#     case in tests/hooks/fixtures/security-gate-superset.cases, which is what
#     test-security-gate-prechecks.sh finds a missing word with.
# Linear in the text.
MTK_SEG_SPLIT_AWK='
function put(s,   u) {
  u = s; gsub(/["\047\\]/, "", u)
  if (!(u ~ /[$`]/ && index(u, "-")) \
      && u !~ /rm|git|find|dotnet|cd|pushd|popd|GIT_|[\/][*]|[*][\/]|@@MTK_|sh[ \t\r\v\f]+-(c|lc|ec)/ \
      && u !~ /[Dd][Rr][Oo][Pp]|[Tt][Rr][Uu][Nn][Cc][Aa][Tt][Ee]|[Dd][Ee][Ll][Ee][Tt][Ee]/) return
  if (u ~ /cd|pushd|popd|GIT_|[\/][*]|[*][\/]/) EP++
  else if ((EP, s) in SEEN) return
  else SEEN[EP, s] = 1
  print ":" s
}
function sub_out(s, pre,   n, ch, top, buf, kind, dep, run, i, c) {
  n = split(s, ch, ""); top = 0; buf[0] = ""; kind[0] = "o"; dep[0] = 0; run = 1
  for (i = 1; i <= n; i++) {
    c = ch[i]
    if (c == "$" && i < n && ch[i + 1] == "(") {
      buf[top] = buf[top] substr(s, run, i - run)
      top++; buf[top] = ""; kind[top] = "s"; dep[top] = 0; i++; run = i + 1; continue
    }
    if (c == "`") {
      buf[top] = buf[top] substr(s, run, i - run); run = i + 1
      if (kind[top] == "b") { put(pre buf[top]); top--; buf[top] = buf[top] "$MTKS" }
      else { top++; buf[top] = ""; kind[top] = "b"; dep[top] = 0 }
      continue
    }
    if (c == "(") { dep[top]++; continue }
    if (c == ")") {
      if (dep[top] > 0) { dep[top]--; continue }
      if (kind[top] == "s") {
        buf[top] = buf[top] substr(s, run, i - run); run = i + 1
        put(pre buf[top]); top--; buf[top] = buf[top] "$MTKS"
      }
      continue
    }
  }
  buf[top] = buf[top] substr(s, run)
  while (top > 0) { put(pre buf[top]); top--; buf[top] = buf[top] "$MTKS" }
  put(pre buf[0])
}
function emit(s, pre) {
  if (!RAW && (index(s, "$(") || index(s, "`"))) sub_out(s, pre)
  else put(pre s)
}
function seg_split(l, esc, pre,   n, ch, i, c, p, run) {
  n = split(l, ch, ""); run = 1; p = ""
  for (i = 1; i <= n; i++) {
    c = ch[i]
    if (esc && c == "\\") { i++; p = ""; continue }
    if (c == ";" || (c == "|" && p != ">") || (c == "&" && p != "<" && p != ">" && ch[i + 1] != ">")) {
      emit(substr(l, run, i - run), pre); run = i + 1
    }
    p = c
  }
  emit(substr(l, run), pre)
}
function has_esc(l) { return index(l, "\\;") || index(l, "\\&") || index(l, "\\|") }
function odd_tail(l,   n, k) {
  n = length(l); k = 0
  while (n > 0 && substr(l, n, 1) == "\\") { k++; n-- }
  return k % 2
}
{
  l = $0
  seg_split(l, 0, "")
  if (has_esc(l)) seg_split(l, 1, "")
  if (odd_tail(l)) { J = J substr(l, 1, length(l) - 1); NJ = 1; next }
  if (NJ) {
    J = J l; seg_split(J, 0, "MTKBSNL=1 ")
    if (has_esc(J)) seg_split(J, 1, "MTKBSNL=1 ")
    J = ""; NJ = 0
  }
}
END {
  if (NJ) { seg_split(J, 0, "MTKBSNL=1 "); if (has_esc(J)) seg_split(J, 1, "MTKBSNL=1 ") }
  print "E"
}'

# Run a command with text $1 on stdin. Not always a here-string: bash 5 writes one
# into a pipe before the reader starts, and on Git Bash 65537 to 65663 bytes block
# there forever. For text that can pass 64 KB: a file, or the judged segments.
mtk_bs_feed() {
  local _text="$1"; shift
  if [ "${#_text}" -lt 16000 ]; then "$@" <<<"$_text"   # at most 4 bytes a character
  else "$@" < <(printf '%s\n' "$_text" 2>/dev/null); fi
}

# What the segment judges output, one element per mtk_bs_out call. Not stdout:
# capturing that takes a $(…), and the judges run on every Bash call. Not a
# string: appending to one copies it, which is quadratic.
MTK_BS_OUT=()
mtk_bs_out() { MTK_BS_OUT[${#MTK_BS_OUT[@]}]="$1"; }

# The non-empty lines of $1 (or its pieces between the characters of $2) into the
# array $_MTK_BS_LINES. Not a `read` loop: the builtin reads a here-string one
# byte at a time, ~50 us each on Git Bash.
_MTK_BS_LINES=()
_mtk_bs_lines() {
  local IFS=$'\n' _noglob=0
  [ -z "${2-}" ] || IFS="$2"
  case "$-" in *f*) _noglob=1 ;; esac
  set -f
  # shellcheck disable=SC2206
  _MTK_BS_LINES=($1)
  [ "$_noglob" = 1 ] || set +f
}

# 0 when put (MTK_SEG_SPLIT_AWK) would drop every segment of $1, so no splitter
# is needed. Same words. A backslash-newline can join two halves of a word, and
# $ or a backtick needs the split to be judged.
mtk_bs_inert() {
  case "$1" in *'$'*|*'`'*|*'\'$'\n'*) return 1 ;; esac
  mtk_bs_plain "$1"
  case "$MTK_BS_PLAIN" in
    '$'|*rm*|*git*|*find*|*dotnet*|*cd*|*pushd*|*popd*|*GIT_*|*'/*'*|*'*/'*|*@@MTK_*|*sh[[:space:]]*-[cle]*) return 1 ;;
    *[Dd][Rr][Oo][Pp]*|*[Tt][Rr][Uu][Nn][Cc][Aa][Tt][Ee]*|*[Dd][Ee][Ll][Ee][Tt][Ee]*) return 1 ;;
  esac
}

# Split $1 into $MTK_BS_SEGS (MTK_SEG_SPLIT_AWK's output format). Text with no
# separator, substitution or backslash is one segment: no process. The first
# split is kept, because both layers judge the same command text.
_MTK_BS_SEG_KEY=""
_MTK_BS_SEG_VAL=""
mtk_bs_split() {
  local _raw="${MTK_SPLIT_RAW:-0}"
  if mtk_bs_inert "$1"; then MTK_BS_SEGS="E"; return 0; fi
  case "$1" in
    *[\;\|\&\\\`]*|*'$('*|*$'\n'*) ;;
    *) MTK_BS_SEGS=":${1}"$'\n'"E"; return 0 ;;
  esac
  if [ -n "$_MTK_BS_SEG_KEY" ] && [ "$_MTK_BS_SEG_KEY" = "${_raw}${1}" ]; then
    MTK_BS_SEGS="$_MTK_BS_SEG_VAL"; return 0
  fi
  MTK_BS_SEGS="$(awk -v RAW="$_raw" "$MTK_SEG_SPLIT_AWK" <<<"$1" 2>/dev/null)" || MTK_BS_SEGS=""
  if [ -z "$_MTK_BS_SEG_KEY" ]; then _MTK_BS_SEG_KEY="${_raw}${1}"; _MTK_BS_SEG_VAL="$MTK_BS_SEGS"; fi
}

# Split $2 and run judge $1 on every segment; the judge adds to $MTK_BS_OUT.
# Checks the deadline before each segment; adds MTK_GATE_LATE instead once it
# has passed, and MTK_GATE_SPLITERR when the splitter did not finish. The
# callers deny on either marker.
mtk_bs_judge_text() {
  local _judge="$1" _seg _end=0 MTK_BS_SEGS=""
  # Also before the split: text with nothing to judge never enters the loop.
  if mtk_gate_late; then mtk_bs_out "$MTK_GATE_LATE"; return 0; fi
  mtk_bs_split "${2-}"
  _mtk_bs_lines "$MTK_BS_SEGS"
  for _seg in ${_MTK_BS_LINES[@]+"${_MTK_BS_LINES[@]}"}; do
    case "$_seg" in
      :*) ;;
      E) _end=1; break ;;
      *) break ;;
    esac
    if mtk_gate_late; then mtk_bs_out "$MTK_GATE_LATE"; return 0; fi
    "$_judge" "${_seg#:}"
  done
  [ "$_end" = 1 ] || mtk_bs_out "$MTK_GATE_SPLITERR"
}

# mtk_bs_judge_text $1 $2, with everything the judge kept in $MTK_BS_TEXT (no
# trailing newlines). `|| :` turns errexit off inside, as the $(…) it replaces
# did: a non-zero status in a judge must never end the gate, because an exit
# status other than 2 lets the command run.
mtk_bs_judged() {
  local IFS=$' \t\n'
  MTK_BS_OUT=()
  mtk_bs_judge_text "$1" "${2-}" || :
  IFS=$'\n'
  MTK_BS_TEXT="${MTK_BS_OUT[*]-}"
  MTK_BS_TEXT="${MTK_BS_TEXT%"${MTK_BS_TEXT##*[!$'\n']}"}"
}

# Every segment as it is, no exemption (text piped into a shell executes).
mtk_bs_print_seg() { mtk_bs_out "$1"; }

# Reduce a command to the parts that could actually EXECUTE something.
#
# A search or print command MENTIONS text, it does not run it: `grep -rn '<delete>'`
# and `echo "never run <delete>"` are safe, and denying them is expensive — a
# PreToolUse deny forces the model to re-plan and re-issue, costing a whole extra
# turn. Split on the shell's own separators and drop segments whose command word is
# a read-only tool; everything else is judged exactly as before.
#
# The command word is found AFTER peeling what the shell itself would peel: leading
# `VAR=value` assignments, control words (`if grep …`, `do grep …`, `! grep …`),
# pass-through wrappers (`xargs grep`, `time grep`, `find … -exec grep`), read-only
# `git` subcommands (`git grep`, `git log`), and `bash -c "<inner>"` (the inner text
# is judged as its own command). A 2026-08 field run was blocked on
# `for f in …; do grep -H '<delete>' "$f"; done` — the grep was read-only, the
# segment's first word was `do`.
#
# Command substitutions are judged by RECURSION, never exempted wholesale: `$(` `)`
# and backticks become segment boundaries, so `out=$(grep -c '<delete>' f)` is a
# grep, while `grep "$(<delete>)"` still yields the inner `<delete>` as its own
# segment. Splitting can only produce MORE fragments to judge, never fewer — the
# same argument that already applies to `|` cutting a quoted regex in half.
mtk_bs_readonly_word() {
  # A long word is never a tool name, and `##*/` on it is quadratic.
  [ "${#1}" -le 256 ] || return 1
  case "${1##*/}" in
    grep|egrep|fgrep|rg|ack|ag|echo|printf|cat|head|tail|less|more|strings|wc| \
    awk|gawk|mawk|nawk|sort|uniq|cut|tr|diff|comm|jq|ls|stat|file|test|'['|true|false|type|which) return 0 ;;
  esac
  return 1
}

# Drop the first word of $rest (and its leading whitespace); refresh $word.
# Each call copies $rest, so the judges below stop peeling after
# MTK_GATE_MAX_PREFIX words and judge the whole segment instead: a 32 KB chain
# of `time ` or `xargs -0 ` costs one bounded pass, not one copy per word.
mtk_bs_shift_word() {
  _peel=$((_peel + 1))
  rest="${rest#"$word"}"; rest="${rest#"${rest%%[![:space:]]*}"}"; word="${rest%%[[:space:]]*}"
}

# One segment holding $( … ) or backticks: judge each substitution body and the
# outer text on its own (MTK_SUBST_SPLIT_AWK). $1 is the judge to recurse into.
# When awk fails the segment is judged whole: nothing is ever dropped.
mtk_bs_split_subst() {
  local _judge="$1" _seg="$2" _out _inner
  if ! _out="$(printf '%s\n' "$_seg" | awk "$MTK_SUBST_SPLIT_AWK")"; then
    mtk_bs_out "$_seg"; return 0
  fi
  while IFS= read -r _inner || [ -n "$_inner" ]; do
    case "$_inner" in *[![:space:]]*) "$_judge" "$_inner" ;; esac
  done <<<"$_out"
}

# One separator-free segment in, the text to judge out (nothing if exempt).
mtk_bs_judge_segment() {
  # _peel is inherited (dynamic scope) by the find -exec and bash -c recursion,
  # so nesting counts toward the same bound.
  local seg="$1" rest word inner _peel="${_peel:-0}"
  case "$seg" in
    *'$('*|*'`'*) mtk_bs_split_subst mtk_bs_judge_segment "$seg"; return 0 ;;
  esac
  rest="${seg#"${seg%%[![:space:]]*}"}"
  word="${rest%%[[:space:]]*}"
  # Peel assignments, control words, and wrappers until a real command word remains.
  while [ -n "$word" ] && [ "$_peel" -le "$MTK_GATE_MAX_PREFIX" ]; do
    case "$word" in
      *=*|do|done|then|else|elif|fi|if|while|until|'!'|'{'|'}'|'('|')'|time|nice|nohup|command|builtin|exec)
        mtk_bs_shift_word ;;
      xargs)
        mtk_bs_shift_word
        # Drop xargs' own flags; -I/-n/-P/-L/-d/-s/-E take a separate argument.
        while [ -n "$word" ] && [ "$_peel" -le "$MTK_GATE_MAX_PREFIX" ]; do
          case "$word" in
            -I|-n|-P|-L|-d|-s|-E) mtk_bs_shift_word; mtk_bs_shift_word ;;
            -*) mtk_bs_shift_word ;;
            *) break ;;
          esac
        done ;;
      git)
        mtk_bs_shift_word
        while [ -n "$word" ] && [ "$_peel" -le "$MTK_GATE_MAX_PREFIX" ]; do
          case "$word" in
            -C|-c) mtk_bs_shift_word; mtk_bs_shift_word ;;
            --no-pager|--paginate|-p) mtk_bs_shift_word ;;
            *) break ;;
          esac
        done
        [ "$_peel" -le "$MTK_GATE_MAX_PREFIX" ] || break
        case "$word" in
          grep|log|diff|show|status|blame|ls-files|rev-parse|describe|shortlog|cat-file|rev-list|name-rev) return 0 ;;
          *) mtk_bs_out "$seg"; return 0 ;;
        esac ;;
      find)
        # `find … -exec <cmd> …`: judge <cmd>. `-delete` and anything else: judge whole.
        # A regex, not ${rest#* -exec}: that prefix match is quadratic in bash.
        if [[ "$rest" =~ [[:space:]]-exec(dir)?[[:space:]](.*)$ ]]; then
          _peel=$((_peel + 1)); mtk_bs_judge_segment "${BASH_REMATCH[2]}"; return 0
        fi
        mtk_bs_out "$seg"; return 0 ;;
      bash|sh|zsh|dash|ksh)
        mtk_bs_shift_word
        case "$word" in
          -c|-lc|-ec)
            inner="${rest#"$word"}"; inner="${inner#"${inner%%[![:space:]]*}"}"
            # Strip one layer of surrounding quotes and judge the inner command text.
            case "$inner" in
              \"*\") inner="${inner#\"}"; inner="${inner%\"}" ;;
              \'*\') inner="${inner#\'}"; inner="${inner%\'}" ;;
            esac
            # Shells nested past MTK_GATE_MAX_NEST: not judged, denied.
            local _mtk_cdepth=$(( ${_mtk_cdepth:-0} + 1 ))
            if [ "$_mtk_cdepth" -gt "$MTK_GATE_MAX_NEST" ]; then mtk_bs_out "$MTK_GATE_LATE"; return 0; fi
            # Inner text with no separator, substitution or backslash is one
            # segment: judge it here, without a splitter process.
            case "$inner" in
              *';'*|*'|'*|*'&'*|*'`'*|*'\'*|*'$('*) mtk_bs_judge_text mtk_bs_judge_segment "$inner" ;;
              *) mtk_bs_judge_segment "$inner" ;;
            esac
            return 0 ;;
          *) mtk_bs_out "$seg"; return 0 ;;
        esac ;;
      sed)
        # sed is a filter unless it edits in place.
        case " $rest " in
          *' -i'*|*' --in-place'*) mtk_bs_out "$seg" ;;
        esac
        return 0 ;;
      *) break ;;
    esac
  done
  # Past the peel bound: judge the whole segment (never exempt it).
  if [ "$_peel" -gt "$MTK_GATE_MAX_PREFIX" ]; then mtk_bs_out "$seg"; return 0; fi
  [ -n "$word" ] || return 0
  mtk_bs_readonly_word "$word" || mtk_bs_out "$seg"
}

# Segments are cut by MTK_SEG_SPLIT_AWK (one process for the whole command);
# the output ends in a marker line when the deadline passed or the split failed.
mtk_bs_executable_text() { mtk_bs_judged mtk_bs_judge_segment "${1-}"; }

# S3.17: a match never sits behind a pipe. grep -q exits on its first match, the
# producer takes SIGPIPE (141), and pipefail turns that *success* into a non-zero
# pipeline — so `if <pipeline>` reads FALSE and the guard FAILS OPEN on exactly
# the destructive commands it exists to block. mtk_bs_feed's producer is not in a
# pipeline, so its status is ignored.
# The destructive-SQL pattern lives in one place so the command text and any file the
# command executes are judged by identical rules.
#
# mtk_bs_sql_word: does text hold a verb every SQL rule needs? A cheap test that
# keeps grep, sed and awk off text that cannot match.
mtk_bs_sql_word() {
  case "${1-}" in
    *[Dd][Rr][Oo][Pp]*|*[Tt][Rr][Uu][Nn][Cc][Aa][Tt][Ee]*|*[Dd][Ee][Ll][Ee][Tt][Ee]*) return 0 ;;
  esac
  return 1
}
# Tighter, for whole scripts, whose prose is full of "drop" and "delete": is a
# verb followed by its object, or by a comment that could stand between the two
# (`DROP/**/TABLE`)? Matches everything mtk_bs_has_destructive_sql and
# mtk_sql_hit d can. Not for .sql files, where TRUNCATE needs no TABLE.
mtk_bs_sql_statement() {
  local LC_ALL=C _nc=0 _rc=0
  local _re='(drop[[:space:]]*(table|database|schema|/[*]|--)|truncate[[:space:]]*(table|/[*]|--)|delete[[:space:]]*(from|/[*]|--))'
  mtk_bs_sql_word "$1" || return 1
  shopt -q nocasematch && _nc=1
  shopt -s nocasematch
  [[ $1 =~ $_re ]] || _rc=1
  [ "$_nc" = 1 ] || shopt -u nocasematch
  return "$_rc"
}
mtk_bs_has_destructive_sql() {
  mtk_bs_sql_word "${1-}" || return 1
  mtk_bs_feed "${1-}" grep -qiE '(DROP\s+(TABLE|DATABASE|SCHEMA)|TRUNCATE\s+TABLE|DELETE\s+FROM\s+\S+\s*;?\s*$)'
}

# Files this command would execute or feed to a database client.
#
# Matching the command text alone is not enough: `bash rebuild.sh` and `psql -f drop.sql`
# contain no SQL themselves, so a DROP SCHEMA sitting in the file sails straight through.
# That is not hypothetical — it is how one got past this gate on 2026-08-10 minutes after
# the same statements had been blocked when typed inline.
# Only paths the command actually runs count. Matching every .sh/.sql path mentioned
# anywhere would block `git add rebuild.sh` and `cat drop.sql`, which execute nothing —
# reading and staging a file is not running it.
#
# mtk_bs_referenced_files sets $MTK_BS_RUN_REFS (scripts it runs) and
# $MTK_BS_F_REFS (-f/--file values), one path per line. Kept for the last text,
# because security-gate.sh asks for the scripts of the same command again. The
# shell scans the text line by line with the same regexes; text with a line over
# 4 KB goes to grep, because each match in the shell copies the rest of the line.
#   run:    an interpreter runs it: bash x.sh, sh ./x.sh, source x.sh, . x.sh
#   direct: it is executed directly: ./x.sh, /opt/x.bash. Anchored to command
#           position — after a separator, not after a space — because
#           `git add /tmp/x.sh` passes an absolute path as an argument and that
#           is not execution.
#   client: a database client reads it: psql -f x.sql, mysql --file=x.sql
MTK_BS_RE_RUN='(^|[;&|(]|[[:space:]])(bash|sh|zsh|source|\.)[[:space:]]+[A-Za-z0-9_.:@~/+-]+'
MTK_BS_RE_DIRECT='(^|[;&|(])[[:space:]]*\.?/[A-Za-z0-9_.:@~/+-]+\.(sh|bash|zsh)'
MTK_BS_RE_CLIENT='(-f|--file)[=[:space:]]+[A-Za-z0-9_.:@~/+-]+'
_MTK_BS_REFS_KEY=""

# grep -o in the shell: the trailing path of every match of regex $2 in each
# line of $1, into $_found, one per line, no duplicates. $3 = i ignores case.
_mtk_bs_scan() {
  local _line _rest _m _p _all="" _nc=0
  shopt -q nocasematch && _nc=1
  [ "${3-}" != i ] || shopt -s nocasematch
  _mtk_bs_lines "$1"
  for _line in ${_MTK_BS_LINES[@]+"${_MTK_BS_LINES[@]}"}; do
    _rest="$_line"
    while [[ $_rest =~ $2 ]]; do
      _m="${BASH_REMATCH[0]}"
      _all="${_all}${_m##*[!A-Za-z0-9_.:@~/+-]}"$'\n'
      # `x` stands for the consumed text, so ^ does not match again.
      _rest="x${_rest#*"$_m"}"
    done
  done
  # Case matters again here: A.sh and a.sh can be two files.
  [ "$_nc" = 1 ] || shopt -u nocasematch
  _found=""
  while IFS= read -r _p; do
    case $'\n'"$_found" in *$'\n'"$_p"$'\n'*) ;; *) _found="${_found}${_p}"$'\n' ;; esac
  done <<<"$_all"
}
_mtk_bs_long_line() { # is any line of $1 over 4 KB?
  local _line
  _mtk_bs_lines "$1"
  for _line in ${_MTK_BS_LINES[@]+"${_MTK_BS_LINES[@]}"}; do [ "${#_line}" -le 4096 ] || return 0; done
  return 1
}
_mtk_bs_paths() { grep -oE '[A-Za-z0-9_.:@~/+-]+$' | sort -u; }

mtk_bs_referenced_files() {
  local _cmd="${1-}" _found="" _run="" _may_run=0 _may_direct=0 _may_client=0
  if [ -n "$_MTK_BS_REFS_KEY" ] && [ "$_MTK_BS_REFS_KEY" = "$_cmd" ]; then return 0; fi
  _MTK_BS_REFS_KEY="$_cmd"; MTK_BS_RUN_REFS=""; MTK_BS_F_REFS=""
  # The fixed text each regex needs, so ordinary text is not scanned at all.
  case "$_cmd" in *[Ss][Hh][[:space:]]*|*[Ss][Oo][Uu][Rr][Cc][Ee][[:space:]]*|*.[[:space:]]*) _may_run=1 ;; esac
  case "$_cmd" in */*.sh*|*/*.bash*|*/*.zsh*) _may_direct=1 ;; esac
  case "$_cmd" in *-[Ff][=[:space:]]*|*--[Ff][Ii][Ll][Ee][=[:space:]]*) _may_client=1 ;; esac
  [ "$_may_run$_may_direct$_may_client" != 000 ] || return 0
  if [ "${#_cmd}" -gt 4096 ] && _mtk_bs_long_line "$_cmd"; then
    MTK_BS_RUN_REFS="$( {
      grep -oiE "$MTK_BS_RE_RUN" <<<"$_cmd" || true
      grep -oE "$MTK_BS_RE_DIRECT" <<<"$_cmd" || true
    } 2>/dev/null | _mtk_bs_paths || true)"
    MTK_BS_F_REFS="$( { grep -oiE -e "$MTK_BS_RE_CLIENT" <<<"$_cmd" || true; } 2>/dev/null | _mtk_bs_paths || true)"
    return 0
  fi
  local LC_ALL=C
  if [ "$_may_run" = 1 ]; then _mtk_bs_scan "$_cmd" "$MTK_BS_RE_RUN" i; _run="$_found"; fi
  _found=""
  if [ "$_may_direct" = 1 ]; then _mtk_bs_scan "$_cmd" "$MTK_BS_RE_DIRECT"; fi
  MTK_BS_RUN_REFS="${_run}${_found}"
  if [ "$_may_client" = 1 ]; then _mtk_bs_scan "$_cmd" "$MTK_BS_RE_CLIENT" i; MTK_BS_F_REFS="$_found"; fi
}

# What file $1 could execute, into $MTK_BS_BODY: its first 200 KB, `#` comments
# removed unless it is .sql. Empty when it holds no SQL the callers look for.
# Kept for the last file (both layers read the same one). A file with a NUL
# (UTF-16) or over 64 KB is read by head: $(…) drops NULs, so UTF-16 SQL is still
# seen (the builtin stops at the first one), and the builtin reads byte by byte,
# ~3 us each on Git Bash.
_MTK_BS_BODY_KEY=""
mtk_bs_ref_body() {
  [ "$_MTK_BS_BODY_KEY" != "$1" ] || return 0
  local LC_ALL=C _rc=0
  _MTK_BS_BODY_KEY="$1"; MTK_BS_BODY=""
  { IFS= read -r -d '' -n 65536 MTK_BS_BODY < "$1"; } 2>/dev/null || _rc=$?
  [ "$_rc" -ne 0 ] || MTK_BS_BODY="$(head -c 200000 "$1" 2>/dev/null || true)"
  case "$1" in
    *.sql|*.SQL) mtk_bs_sql_word "$MTK_BS_BODY" || MTK_BS_BODY="" ;;
    *)
      if mtk_bs_sql_statement "$MTK_BS_BODY"; then
        MTK_BS_BODY="$(mtk_bs_feed "$MTK_BS_BODY" sed 's/[[:space:]]*#.*$//' 2>/dev/null || true)"
      else
        MTK_BS_BODY=""
      fi ;;
  esac
}

# A file under the repo's own tests/ tree carries destructive statements as fixtures, not
# as work to run: tests/hooks/test-security-gate.sh asserts that `DROP SCHEMA` is blocked,
# so it must contain the string to test for it. Scanning it makes the gate block its own
# regression suite — `bash tests/hooks/test-security-gate.sh` was denied outright. Scoped
# to tests/ inside this repo and resolved by device+inode (S1.17), so a destructive script
# anywhere else, or a tests/ path in some other checkout, is still read and still caught.
mtk_bs_is_repo_test_file() {
  local _f="${1-}" _abs _root _rel
  _root="$(mtk_repo_root 2>/dev/null || true)"
  [ -n "$_root" ] || return 1
  case "$_f" in
    /*) _abs="$_f" ;;
    *)  _abs="$PWD/$_f" ;;
  esac
  _rel="$(mtk_repo_relative_path "$_abs" "$_root" 2>/dev/null || true)"
  [ -n "$_rel" ] || return 1
  case "$_rel" in tests/*) return 0 ;; esac
  return 1
}

# $1 with quotes and backslashes removed, into $MTK_BS_PLAIN, for the cheap
# "could this match at all" tests. It joins the pieces between them, because the
# substitution ${1//[…]/} is super-linear: 3.3 s, not 1 ms, on 4 KB with 280
# quotes on bash 3.2. There, text over 4 KB still gets a `$`, which every such
# test treats as "might match"; mtk_referenced_files relies on that limit.
mtk_bs_plain() {
  if [ "${#1}" -gt 4096 ] && [ "${BASH_VERSINFO[0]}" -lt 5 ]; then MTK_BS_PLAIN='$'; return 0; fi
  _mtk_bs_lines "$1" "\"'\\"
  local IFS=''
  MTK_BS_PLAIN="${_MTK_BS_LINES[*]-}"
}

# Reason the base gate would have denied `text`, into $MTK_BS_REASON; returns 0
# on a hit and 1 when the base gate would have allowed it. Call it in the main
# shell (not in $(…)), so the splits and files it read are reused.
mtk_backstop_reason() {
  local text="${1-}" exec_text ref
  MTK_BS_REASON=""
  mtk_bs_executable_text "$text"; exec_text="$MTK_BS_TEXT"
  case "$exec_text" in
    *"$MTK_GATE_LATE"*) MTK_BS_REASON="$MTK_GATE_LATE_REASON"; return 0 ;;
    *"$MTK_GATE_SPLITERR"*) MTK_BS_REASON="$MTK_GATE_SPLITERR_REASON"; return 0 ;;
  esac
  if mtk_bs_has_destructive_sql "$exec_text"; then
    MTK_BS_REASON='Destructive database operation detected. Use a migration instead.'; return 0
  fi
  mtk_bs_referenced_files "$text"
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    if mtk_gate_late; then MTK_BS_REASON="$MTK_GATE_LATE_REASON"; return 0; fi
    [ -f "$ref" ] || continue
    mtk_bs_ref_body "$ref"
    if mtk_bs_has_destructive_sql "$MTK_BS_BODY" && ! mtk_bs_is_repo_test_file "$ref"; then
      MTK_BS_REASON="Destructive database operation found in ${ref}. Use a migration instead."; return 0
    fi
  done <<MTK_BS_REFS
${MTK_BS_RUN_REFS}
${MTK_BS_F_REFS}
MTK_BS_REFS
  case "$exec_text" in
    *push*--force*)
      if mtk_bs_feed "$exec_text" grep -qE 'git\s+push\s+.*--(force|force-with-lease)\s+.*\b(main|master)\b'; then
        MTK_BS_REASON='Force push to main/master is not allowed.'; return 0
      fi ;;
  esac
  # Prefilter only: quotes and backslashes can spell rm without the letters
  # being adjacent (r''m, r\m), so they are dropped first; $ and a backtick can
  # expand to it. rm_broad answers 0 for any text with none of the three.
  mtk_bs_plain "$exec_text"
  case "$MTK_BS_PLAIN" in
    *rm*|*'$'*|*'`'*)
      # Every operand of every recursive force delete is judged by rm_broad.
      # Status 1 is "clean"; anything else, an awk failure included, denies.
      local rc=0
      mtk_bs_feed "$exec_text" awk "$MTK_RM_AWK"'
        { v = rm_broad($0); if (v) { hit = v; exit } }
        END { exit (hit ? 10 + hit : 1) }
      ' || rc=$?
      case "$rc" in
        1) ;;
        12) MTK_BS_REASON="$MTK_RM_GIT_REASON"; return 0 ;;
        13) MTK_BS_REASON="$MTK_RM_XARGS_REASON"; return 0 ;;
        *) MTK_BS_REASON="$MTK_RM_DENY_REASON"; return 0 ;;
      esac ;;
  esac
  return 1
}

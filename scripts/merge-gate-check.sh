#!/usr/bin/env bash
set -euo pipefail

# merge-gate-check.sh — does anything outside the session stop a bad merge?
#
# Read-only. Four items, each pass | fail | unknown:
#   ci-workflow      a workflow under .github/workflows/ runs on pull requests
#   status-check     the default branch requires at least one status check
#   pull-request     the default branch requires a pull request
#   codeowners       CODEOWNERS covers .claude/ and the constitution
#
# "unknown" means it could not be read (no gh, not signed in, no permission) and
# is never reported as a failure. Two GitHub sources are combined, because
# neither covers both systems:
#   repos/{o}/{r}/rules/branches/{b}       rulesets, readable by any reader
#   repos/{o}/{r}/branches/{b}/protection  classic protection, admin only. For
#       an admin, 404 "Branch not protected" is a real no; 404 "Not Found" only
#       says the token may not look.
#
# Usage: merge-gate-check.sh [--json]
# Exit 0 always (advisory); 2 on a usage error.

JSON=0
case "${1:-}" in
  "") ;;
  --json) JSON=1 ;;
  *) echo "usage: merge-gate-check.sh [--json]" >&2; exit 2 ;;
esac
command -v python3 >/dev/null 2>&1 || { echo "Merge gate: skipped (python3 not found)"; exit 0; }
ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
REASON=""; BRANCH=""; RULES_RC=1; CLASSIC_RC=1
: > "$TMP/rules"; : > "$TMP/classic"
if ! command -v gh >/dev/null 2>&1; then
  REASON="gh CLI not installed"
elif ! gh auth status >/dev/null 2>&1; then
  REASON="gh not authenticated"
elif ! BRANCH="$(gh repo view --json defaultBranchRef --jq .defaultBranchRef.name 2>/dev/null)" || [ -z "$BRANCH" ]; then
  REASON="no GitHub repository or default branch found"
else
  ENC="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$BRANCH")"
  RULES_RC=0; gh api "repos/{owner}/{repo}/rules/branches/$ENC" > "$TMP/rules" 2>/dev/null || RULES_RC=$?
  # On an HTTP error gh prints the JSON body on stdout and the message on stderr; keep both.
  CLASSIC_RC=0; gh api "repos/{owner}/{repo}/branches/$ENC/protection" > "$TMP/classic" 2>"$TMP/classic.err" || CLASSIC_RC=$?
  [ "$CLASSIC_RC" -eq 0 ] || cat "$TMP/classic.err" >> "$TMP/classic"
fi

python3 - "$JSON" "$BRANCH" "$REASON" "$RULES_RC" "$CLASSIC_RC" "$TMP" <<'PY'
import sys; sys.stdout.reconfigure(newline="\n")  # LF even on Windows python3: bash parses this output
import fnmatch, glob, json, os, re
as_json, branch, reason, rules_rc, classic_rc, tmp = sys.argv[1] == "1", sys.argv[2], sys.argv[3], sys.argv[4] == "0", sys.argv[5] == "0", sys.argv[6]
items = []

def add(name, status, detail):
    items.append({"item": name, "status": status, "detail": detail})

def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""

# --- ci-workflow -------------------------------------------------------------
flows = sorted(glob.glob(".github/workflows/*.yml") + glob.glob(".github/workflows/*.yaml"))
def on_pr(path):
    text = "\n".join(l.split("#", 1)[0] for l in read(path).splitlines())
    return re.search(r"\b(pull_request|pull_request_target|merge_group)\b", text)
pr = [os.path.basename(f) for f in flows if on_pr(f)]
if pr:
    add("ci-workflow", "pass", "runs on pull requests: " + ", ".join(pr[:3]))
else:
    add("ci-workflow", "fail", "no workflow under .github/workflows/ runs on pull requests" + (" (another CI system is not detected)" if not flows else ""))

# --- branch rules --------------------------------------------------------------
def load(name):
    try:
        return json.loads(read(os.path.join(tmp, name)))
    except ValueError:
        return None
rules = load("rules") if rules_rc else None
rules = rules if isinstance(rules, list) else None
classic, classic_known = None, False
if classic_rc:
    classic = load("classic")
    classic_known = isinstance(classic, dict)
elif "Branch not protected" in read(os.path.join(tmp, "classic")):
    classic, classic_known = {}, True

def has_rule(kind):
    for r in rules or []:
        if isinstance(r, dict) and r.get("type") == kind:
            if kind != "required_status_checks" or (r.get("parameters") or {}).get("required_status_checks"):
                return True
    return False
cl = classic if isinstance(classic, dict) else {}
checks = cl.get("required_status_checks") or {}
found = {
    "status-check": has_rule("required_status_checks") or bool(checks.get("contexts") or checks.get("checks")),
    "pull-request": has_rule("pull_request") or bool(cl.get("required_pull_request_reviews")),
}
for name, what in (("status-check", "a status check"), ("pull-request", "a pull request")):
    if found[name]:
        add(name, "pass", "'%s' requires %s" % (branch, what))
    elif reason:
        add(name, "unknown", reason)
    elif rules is not None and classic_known:
        add(name, "fail", "'%s' does not require %s" % (branch, what))
    else:
        add(name, "unknown", "no ruleset requires it, and classic branch protection needs admin access to read" if rules is not None
            else "the branch rules could not be read")

# --- codeowners ------------------------------------------------------------------
owners = next((p for p in (".github/CODEOWNERS", "CODEOWNERS", "docs/CODEOWNERS") if os.path.isfile(p)), None)
if not owners:
    add("codeowners", "fail", "no CODEOWNERS file")
else:
    entries = []
    for line in read(owners).splitlines():
        parts = line.split("#", 1)[0].split()
        if parts:
            entries.append((parts[0], len(parts) > 1))
    def matches(pat, path):
        anchored = "/" in pat.rstrip("/")
        p = pat.lstrip("/")
        if p.endswith("/"):
            p += "**"
        rx = re.escape(p).replace(r"\*\*/", "(.*/)?").replace(r"\*\*", ".*").replace(r"\*", "[^/]*").replace(r"\?", "[^/]")
        tail = "" if p.endswith("*") else "(/.*)?"
        return re.fullmatch(("" if anchored else "(.*/)?") + rx + tail, path) is not None
    def owned(path):  # the last matching line wins; a line without owners removes ownership
        result = False
        for pat, has_owner in entries:
            if matches(pat, path):
                result = has_owner
        return result
    want = {".claude/": ".claude/settings.json"}
    for doc in ("AGENTS.md", "CLAUDE.md"):
        if os.path.isfile(doc):
            want[doc] = doc
    gaps = [k for k, v in want.items() if not owned(v)]
    if gaps:
        add("codeowners", "fail", "%s does not cover: %s" % (owners, ", ".join(gaps)))
    else:
        add("codeowners", "pass", "%s covers %s" % (owners, ", ".join(want)))

if as_json:
    print(json.dumps({"branch": branch or None, "items": items}))
else:
    mark = {"pass": "✅ pass", "fail": "❌ fail", "unknown": "❔ unknown"}
    print("## Merge gate\n\n| Item | Status | Detail |\n|---|---|---|")
    for i in items:
        print("| %s | %s | %s |" % (i["item"], mark[i["status"]], i["detail"].replace("|", "\\|")))
PY

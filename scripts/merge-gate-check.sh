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
# Workflows and CODEOWNERS are read from origin/<default branch>, so a feature
# branch cannot make the gate look better than it is. Without that ref they come
# from the working tree, and the detail says so.
#
# Usage: merge-gate-check.sh [--json]
# Exit 0 always (advisory); 2 on a usage error.

JSON=0
case "${1:-}" in
  "") ;;
  --json) JSON=1 ;;
  *) echo "usage: merge-gate-check.sh [--json]" >&2; exit 2 ;;
esac
if ! command -v python3 >/dev/null 2>&1; then
  if [ "$JSON" = 1 ]; then echo '{"branch": null, "items": [], "skipped": "python3 not found"}'
  else echo "Merge gate: skipped (python3 not found)"; fi
  exit 0
fi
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
  RULES_RC=0; gh api "repos/{owner}/{repo}/rules/branches/$ENC?per_page=100" > "$TMP/rules" 2>/dev/null || RULES_RC=$?
  # On an HTTP error gh prints the JSON body on stdout and the message on stderr; keep both.
  CLASSIC_RC=0; gh api "repos/{owner}/{repo}/branches/$ENC/protection" > "$TMP/classic" 2>"$TMP/classic.err" || CLASSIC_RC=$?
  [ "$CLASSIC_RC" -eq 0 ] || cat "$TMP/classic.err" >> "$TMP/classic"
fi

REF=""
for r in "${BRANCH:+origin/$BRANCH}" "$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)" origin/main origin/master; do
  if [ -n "$r" ] && git rev-parse -q --verify "refs/remotes/$r^{commit}" >/dev/null 2>&1; then REF="$r"; break; fi
done

python3 - "$JSON" "$BRANCH" "$REASON" "$RULES_RC" "$CLASSIC_RC" "$TMP" "$REF" <<'PY'
import sys; sys.stdout.reconfigure(newline="\n")  # LF even on Windows python3: bash parses this output
import glob, json, os, re, subprocess
as_json, branch, reason, rules_rc, classic_rc, tmp = sys.argv[1] == "1", sys.argv[2], sys.argv[3], sys.argv[4] == "0", sys.argv[5] == "0", sys.argv[6]
ref = sys.argv[7]
where = "" if ref else " (working tree: no default-branch ref here)"
items = []

def add(name, status, detail):
    items.append({"item": name, "status": status, "detail": detail})

def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""

def git(*args):
    p = subprocess.run(["git"] + list(args), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return p.stdout.decode("utf-8", "replace") if p.returncode == 0 else None

def repo_read(path):  # None = no such file on the default branch
    if ref:
        return git("show", "%s:%s" % (ref, path))
    return read(path) if os.path.isfile(path) else None

def workflows():
    if ref:
        names = (git("ls-tree", "-z", "--name-only", ref, ".github/workflows/") or "").split("\0")
    else:
        names = glob.glob(".github/workflows/*")
    return sorted(n for n in names if n.endswith((".yml", ".yaml")))

# --- ci-workflow -------------------------------------------------------------
flows = workflows()
def on_pr(path):  # only the top-level on: block; an `if:` that names the event is no trigger
    block, inside = [], False
    for line in (repo_read(path) or "").splitlines():
        line = line.split("#", 1)[0].rstrip()
        m = re.match(r"""(?:on|"on"|'on')\s*:(.*)$""", line)
        if m:
            inside = True
            block.append(m.group(1))
        elif inside and line and not line[0].isspace() and line[0] not in "-]}":
            break
        elif inside:
            block.append(line)
    return re.search(r"\b(pull_request|pull_request_target|merge_group)\b", "\n".join(block))
pr = [os.path.basename(f) for f in flows if on_pr(f)]
if pr:
    add("ci-workflow", "pass", "runs on pull requests: " + ", ".join(pr[:3]) + where)
else:
    add("ci-workflow", "fail", "no workflow under .github/workflows/ runs on pull requests" + (" (another CI system is not detected)" if not flows else "") + where)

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
owners = next((p for p in (".github/CODEOWNERS", "CODEOWNERS", "docs/CODEOWNERS") if repo_read(p) is not None), None)
if not owners:
    add("codeowners", "fail", "no CODEOWNERS file" + where)
else:
    entries = []
    for line in (repo_read(owners) or "").splitlines():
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
    # One path per kind of file, so owning only settings.json is not "covers .claude/".
    want = {".claude/": [".claude/settings.json", ".claude/rules/x.md", ".claude/skills/x/SKILL.md", ".claude/agents/x.md", ".claude/hooks/x.sh"]}
    for doc in ("AGENTS.md", "CLAUDE.md"):
        if repo_read(doc) is not None:
            want[doc] = [doc]
    gaps = [k for k, v in want.items() if not all(owned(p) for p in v)]
    if gaps:
        add("codeowners", "fail", "%s does not fully cover: %s%s" % (owners, ", ".join(gaps), where))
    else:
        # Ownership alone only requests a review; say whether the branch requires it.
        needed = bool((cl.get("required_pull_request_reviews") or {}).get("require_code_owner_reviews")) or any(
            isinstance(r, dict) and r.get("type") == "pull_request" and (r.get("parameters") or {}).get("require_code_owner_review")
            for r in rules or [])
        note = "an owner's review is required" if needed else (
            "but no rule requires an owner's review" if rules is not None and classic_known and not reason else "whether an owner's review is required could not be read")
        add("codeowners", "pass", "%s covers %s; %s%s" % (owners, ", ".join(want), note, where))

if as_json:
    print(json.dumps({"branch": branch or None, "items": items}))
else:
    mark = {"pass": "✅ pass", "fail": "❌ fail", "unknown": "❔ unknown"}
    print("## Merge gate\n\n| Item | Status | Detail |\n|---|---|---|")
    for i in items:
        print("| %s | %s | %s |" % (i["item"], mark[i["status"]], i["detail"].replace("|", "\\|")))
PY

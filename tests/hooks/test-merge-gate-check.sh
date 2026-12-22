#!/usr/bin/env bash
set -euo pipefail

# merge-gate-check.sh against a stub gh:
#   - ruleset or classic protection → pass; both readable and empty → fail
#   - no gh, a 403, and a 404 "Not Found" → unknown, never fail
#   - 404 "Branch not protected" (admin) is a real no
#   - CODEOWNERS: last match wins, a line without owners removes ownership
#   - workflows and CODEOWNERS come from origin/<default>, not the working tree
#   - only GET requests go through gh

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CHECK="$REPO_ROOT/scripts/merge-gate-check.sh"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
ok()   { printf 'PASS: %s\n' "$1"; }
command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not available" >&2; exit 0; }

SBX="$(mktemp -d)"; trap 'rm -rf "$SBX"' EXIT
mkdir -p "$SBX/bin" "$SBX/repo/.github/workflows"
cd "$SBX/repo"; git init -q .
export GH_LOG="$SBX/gh.log" STUB="$SBX/stub"; mkdir -p "$STUB"; : > "$GH_LOG"
cat > "$SBX/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
case "$1 $2" in
  "auth status") exit 0 ;;
  "repo view") echo main; exit 0 ;;
esac
case "$2" in
  */rules/branches/main\?per_page=100) f=rules ;;
  */branches/main/protection) f=classic ;;
  *) exit 9 ;;
esac
cat "$STUB/$f"
[ ! -f "$STUB/$f.err" ] || { cat "$STUB/$f.err" >&2; exit 1; }
SH
chmod +x "$SBX/bin/gh"
export PATH="$SBX/bin:$PATH"
set_api() { # name  body  [stderr → failure]
  printf '%s' "$2" > "$STUB/$1"; rm -f "$STUB/$1.err"
  [ -z "${3:-}" ] || printf '%s\n' "$3" > "$STUB/$1.err"
}
st() { bash "$CHECK" --json | python3 -c 'import json,sys; print(" ".join(i["item"]+"="+i["status"] for i in json.load(sys.stdin)["items"]))'; }
expect() { local got; got="$(st)"; for w in "${@:2}"; do case " $got " in *" $w "*) ;; *) fail "$1: want $w, got: $got" ;; esac; done; ok "$1"; }
NOPE='{"message":"Not Found","status":"404"}'

set_api rules '[]'; set_api classic '{"message":"Branch not protected"}' 'gh: Branch not protected (HTTP 404)'
expect "nothing configured is a fail" ci-workflow=fail status-check=fail pull-request=fail codeowners=fail

set_api rules '[{"type":"pull_request"},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"ci"}]}}]'
set_api classic "$NOPE" 'gh: Not Found (HTTP 404)'
expect "a ruleset passes without admin access" status-check=pass pull-request=pass

set_api rules '[{"type":"required_status_checks","parameters":{"required_status_checks":[]}}]'
expect "an empty check list is not a pass; 404 Not Found is unknown" status-check=unknown pull-request=unknown

set_api rules '[]'; set_api classic '{"required_status_checks":{"contexts":["ci"]},"required_pull_request_reviews":{"required_approving_review_count":1}}'
expect "classic protection passes" status-check=pass pull-request=pass
set_api classic '{"required_status_checks":{"contexts":["ci"]}}'
expect "classic protection without a pull request rule" status-check=pass pull-request=fail

set_api rules '{"message":"Forbidden"}' 'gh: Forbidden (HTTP 403)'; set_api classic '{"message":"Forbidden"}' 'gh: Forbidden (HTTP 403)'
expect "403 is unknown" status-check=unknown pull-request=unknown

# --- local files -----------------------------------------------------------------
printf 'on:\n  push: {}\n  # pull_request:\n' > .github/workflows/ci.yml
expect "a commented trigger does not count" ci-workflow=fail
printf "on: push\njobs:\n  a:\n    if: github.event_name != 'pull_request'\n" > .github/workflows/ci.yml
expect "an if: that names the event is no trigger" ci-workflow=fail
printf 'on:\n- push\n- pull_request\njobs: {}\n' > .github/workflows/ci.yml
expect "a block list of triggers" ci-workflow=pass
printf 'on:\n  push:\n\n  pull_request:\n    branches: [main]\njobs: {}\n' > .github/workflows/ci.yml
expect "a block map of triggers" ci-workflow=pass
printf 'on: [push, pull_request]\n' > .github/workflows/ci.yml
touch AGENTS.md CLAUDE.md
printf '* @team\n' > .github/CODEOWNERS
expect "a catch-all covers everything" ci-workflow=pass codeowners=pass
printf '* @team\n/.claude/\n' > .github/CODEOWNERS
expect "a later line without owners removes ownership" codeowners=fail
printf '/.claude/ @team\n*.md @docs\n' > .github/CODEOWNERS
expect "directory and extension patterns" codeowners=pass
printf '/.claude/ @team\n/AGENTS.md @docs\n' > .github/CODEOWNERS
expect "an uncovered constitution file fails" codeowners=fail

for p in '*.json @data' '/.claude/settings.json @t'; do
  printf '%s\n/AGENTS.md @t\n/CLAUDE.md @t\n' "$p" > .github/CODEOWNERS
  expect "owning only settings.json does not cover .claude/ ($p)" codeowners=fail
done
printf '* @team\n' > .github/CODEOWNERS
set_api rules '[]'; set_api classic '{"required_pull_request_reviews":{"require_code_owner_reviews":true}}'
case "$(bash "$CHECK")" in *"an owner's review is required"*) ok "owner review requirement is reported" ;; *) fail "owner review requirement not reported" ;; esac
set_api classic '{"required_pull_request_reviews":{}}'
case "$(bash "$CHECK")" in *"no rule requires an owner's review"*) ok "ownership without a requirement says so" ;; *) fail "missing owner review not reported" ;; esac

# --- the default branch, not the working tree ----------------------------------------
git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
git update-ref refs/remotes/origin/main HEAD
expect "uncommitted workflow and CODEOWNERS do not count" ci-workflow=fail codeowners=fail
git add -A; git -c user.name=t -c user.email=t@example.com commit -q -m gate
expect "nor do they on a feature branch" ci-workflow=fail codeowners=fail
git update-ref refs/remotes/origin/main HEAD
rm -r .github
expect "files on the default branch count" ci-workflow=pass codeowners=pass

! grep -qE '(-X|--method|-f |-F |--field|--input|POST|PUT|PATCH|DELETE)' "$GH_LOG" || fail "gh was used to write: $(cat "$GH_LOG")"
ok "gh is only read from"

# --- no gh --------------------------------------------------------------------------
mkdir "$SBX/nogh"
for c in bash git python3 mktemp rm cat; do ln -s "$(command -v "$c")" "$SBX/nogh/$c"; done
PATH="$SBX/nogh" bash "$CHECK" > "$SBX/out"
[ "$(grep -c 'unknown | gh CLI not installed' "$SBX/out")" = "2" ] || fail "without gh the branch items must be unknown: $(cat "$SBX/out")"
ok "no gh is unknown"
printf '\nAll merge-gate checks passed.\n'

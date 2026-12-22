#!/usr/bin/env bash
set -euo pipefail

# pr-review-mine.sh against a stub gh: a phrase needs two PRs, and each one
# carries a first guess at where it could be enforced.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not available" >&2; exit 0; }
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not available" >&2; exit 0; }

SBX="$(mktemp -d)"; trap 'rm -rf "$SBX"' EXIT
mkdir -p "$SBX/bin" "$SBX/repo"; cd "$SBX/repo"; git init -q .
cat > "$SBX/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$1 $2" in
  "auth status") exit 0 ;;
  "repo view") echo main; exit 0 ;;
  "pr list") printf '1\n2\n'; exit 0 ;;
esac
case "$2" in
  */pulls/*/comments) n="${2%/comments}"; n="${n##*/}" ;;
  *) exit 0 ;;
esac
for b in "Add tests for this handler" "Prefer records over classes here" "Avoid deploy steps in scripts" "Wrap this call in a transaction"; do
  printf '{"pr": %s, "body": "%s"}\n' "$n" "$b"
done
[ "$n" != 1 ] || printf '{"pr": 1, "body": "Rename this variable to total"}\n'
SH
chmod +x "$SBX/bin/gh"
out="$(PATH="$SBX/bin:$PATH" bash "$REPO_ROOT/scripts/pr-review-mine.sh" --prs 2)"
want() { grep -qE "$1" <<<"$out" || fail "want /$1/, got: $out"; }
want '`add tests for this` \| 2 \| #1, #2 \| test \|'
want '`prefer records over classes` \| 2 \| #1, #2 \| lint rule \|'
want '`avoid deploy steps in` \| 2 \| #1, #2 \| deny rule \|'
want '`wrap this call in` \| 2 \| #1, #2 \| review line \|'
! grep -q 'rename this' <<<"$out" || fail "a phrase from one PR must not be listed: $out"
printf 'PASS: mined phrases need two PRs and name where they could be enforced\n'

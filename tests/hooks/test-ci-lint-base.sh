#!/usr/bin/env bash
#
# Verifies scripts/ci-lint.sh actually uses --base to diff base...HEAD, instead
# of the old vacuous `git diff HEAD` that is always empty on a clean CI
# checkout. Proves:
#   1. A PR branch that commits a critical pattern → non-zero exit.
#   2. A PR branch with only clean commits → exit 0 (PASS).
#   3. A PR cannot hide a finding: not with .gitattributes, a NUL byte, UTF-16 or
#      a byte that is not UTF-8.
#   4. A lint that did not run fails the job instead of passing it.
#   5. The base commit decides which rule packs run.
# ci-lint.sh loads pattern packs from its own checkout while diffing the repo in
# the current working directory (the simulated PR checkout).

set -euo pipefail

TOOLKIT_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CI_LINT="$TOOLKIT_ROOT/scripts/ci-lint.sh"

SANDBOX="$(mktemp -d)"
cleanup() { rm -rf "$SANDBOX"; }
trap cleanup EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

# --- Scratch repo with a base branch -----------------------------------------
REPO="$SANDBOX/repo"
mkdir -p "$REPO"
cd "$REPO"
git init -q -b main
git config user.email test@example.com
git config user.name "MTK Test"
git config core.excludesFile /dev/null
printf 'def add(a, b):\n    return a + b\n' > math_utils.py
git add math_utils.py
git commit -q -m "base"

# --- Case 1: PR branch introduces a critical pattern → FAIL (non-zero) --------
git checkout -q -b feature-secret
printf 'api_key = "abcdef1234567890xyz"\n' > secrets_cfg.py
git add secrets_cfg.py
git commit -q -m "add secret"
if bash "$CI_LINT" --base main >/dev/null 2>&1; then
  fail "ci-lint returned PASS for a PR that commits a hardcoded secret"
fi
echo "PASS: ci-lint failed on a PR with a critical finding"

# --- Case 2: clean PR branch → PASS (exit 0) ---------------------------------
git checkout -q main
git checkout -q -b feature-clean
printf 'def sub(a, b):\n    return a - b\n' >> math_utils.py
git add math_utils.py
git commit -q -m "clean change"
if bash "$CI_LINT" --base main >/dev/null 2>&1; then
  echo "PASS: ci-lint passed on a clean PR"
else
  fail "ci-lint failed on a clean PR (should PASS)"
fi

# --- Case 3: a PR cannot hide a finding ---------------------------------------
KEY='string apiKey = "abcdef1234567890xyz"; // api_key = "abcdef1234567890xyz"'
hidden() { # $1 = branch, $2 = file that must be reported; the files are already written
  git add -A && git commit -q -m "$1"
  if bash "$CI_LINT" --base main >"$SANDBOX/out" 2>&1; then
    cat "$SANDBOX/out" >&2; fail "$1: the planted key was not found"
  fi
  grep -q "file=$2," "$SANDBOX/out" || { cat "$SANDBOX/out" >&2; fail "$1: no finding on $2"; }
  echo "PASS: found the key hidden by $1"
}
start() { git checkout -q main; git checkout -q -b "$1"; }

start gitattributes
printf '*.cs -diff\n' > .gitattributes; printf '%s\n' "$KEY" > hidden.cs
hidden gitattributes hidden.cs

start nul-byte
printf 'x\0\n%s\n' "$KEY" > "nul byte.cs"
hidden nul-byte "nul byte.cs"

start late-nul-byte
{ awk 'BEGIN { for (i = 0; i < 1500; i++) print "var filler = 1;" }'; printf 'var a = 1; /*\0*/ %s\n' "$KEY"; } > late.cs
hidden late-nul-byte late.cs

start utf-16
printf '%s\n' "$KEY" | iconv -f UTF-8 -t UTF-16 > wide.cs
hidden utf-16 wide.cs

start invalid-utf-8
printf '/* \351t\351 */ %s // \351t\351\n' "$KEY" > latin.cs
hidden invalid-utf-8 latin.cs

start images
printf '\211PNG\0\n%s\n' "$KEY" > logo.PNG
git add -A; git commit -q -m images
bash "$CI_LINT" --base main >/dev/null 2>&1 || fail "a binary image was linted as text"
echo "PASS: an image is not linted as text"

# --- Case 4: a lint that did not run is not a pass ----------------------------
if bash "$CI_LINT" --base no-such-ref >"$SANDBOX/out" 2>&1; then fail "a bad base ref passed"; fi
grep -q 'did not run' "$SANDBOX/out" || fail "a bad base ref is not explained"

mkdir -p "$SANDBOX/kit/hooks" "$SANDBOX/kit/scripts"
cp "$CI_LINT" "$SANDBOX/kit/scripts/"
printf '#!/usr/bin/env bash\necho "linter broke here" >&2\nexit 3\n' > "$SANDBOX/kit/hooks/pre-commit-linters.sh"
if GITHUB_STEP_SUMMARY="$SANDBOX/summary" bash "$SANDBOX/kit/scripts/ci-lint.sh" --base main >"$SANDBOX/out" 2>&1; then
  fail "a crashing linter passed"
fi
grep -q 'stopped with an error' "$SANDBOX/out" || fail "a crashing linter is not named as the reason"
grep -q 'linter broke here' "$SANDBOX/out" || fail "the linter's own error is not shown"
grep -q 'DID NOT RUN' "$SANDBOX/summary" || fail "the summary does not say the lint did not run"
printf '#!/usr/bin/env bash\nexit 0\n' > "$SANDBOX/kit/hooks/pre-commit-linters.sh"
if bash "$SANDBOX/kit/scripts/ci-lint.sh" --base main >"$SANDBOX/out" 2>&1; then fail "an empty linter report passed"; fi
grep -q 'printed no verdict' "$SANDBOX/out" || fail "an empty linter report is not explained"
echo "PASS: a lint that did not run fails the job"

# --- Case 5: the base commit decides which rule packs run ---------------------
SQL='var q = db.Users.FromSqlRaw($"select {id}");'
git checkout -q main
mkdir -p .claude; printf 'dotnet\n' > .claude/tech-stack; printf 'finance\n' > .claude/domains
git add -A; git commit -q -m "set up MTK"

lint_sql() { # $1 = branch name; the branch's .claude is already changed
  printf '%s\nfloat amount = 1;\n' "$SQL" > Repo.cs
  git add -A; git commit -q -m "$1"
  if bash "$CI_LINT" --base main >"$SANDBOX/out" 2>&1; then
    cat "$SANDBOX/out" >&2; fail "$1: the base's stack pack did not run"
  fi
  grep -q 'title=RAW-SQL-INTERPOLATED' "$SANDBOX/out" || { cat "$SANDBOX/out" >&2; fail "$1: no stack finding"; }
  grep -q "title=$FINANCE_RULE" "$SANDBOX/out" || { cat "$SANDBOX/out" >&2; fail "$1: no domain finding"; }
  echo "PASS: $1 does not switch the packs off"
}
FINANCE_RULE=FLOAT-MONEY-CS
start deletes-config; git rm -q -r .claude; lint_sql deletes-config
start changes-stack; printf 'python\n' > .claude/tech-stack; printf '# none\n' > .claude/domains; lint_sql changes-stack
start adds-map; printf '. python\n' > .claude/tech-stack.map; lint_sql adds-map

git checkout -q main
git rm -q .claude/tech-stack; printf 'backend/** python\n' > .claude/tech-stack.map
git checkout -q -b map-only; git add -A; git commit -q -m "map only"
git checkout -q -b adds-stack
printf 'dotnet\n' > .claude/tech-stack; printf '%s\n' "$SQL" > Repo.cs
git add -A; git commit -q -m "add a stack"
bash "$CI_LINT" --base map-only >/dev/null 2>&1 || fail "the branch's tech-stack was read although the base has a map"
echo "PASS: a base with only a map decides alone"

git checkout -q -b bare feature-clean
git checkout -q -b first-setup
mkdir -p .claude; printf 'dotnet\n' > .claude/tech-stack; printf '%s\n' "$SQL" > Repo.cs
git add -A; git commit -q -m "add MTK"
if bash "$CI_LINT" --base bare >/dev/null 2>&1; then fail "a PR that first adds MTK is not linted with its packs"; fi
echo "PASS: a PR that first adds MTK is linted with its own packs"

echo "ALL PASS: test-ci-lint-base"

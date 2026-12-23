#!/usr/bin/env bash
set -euo pipefail

# Each tech-stack skill's `## Settings Additions` is written into target repos:
#   - every `### allow` entry is an exact command on hooks/lib/narrow-permissions.txt
#   - no entry is an interpreter or package-manager wildcard
#   - each stack denies its own publish commands, without a `*publish*` wildcard

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not available" >&2; exit 0; }

python3 - "$REPO_ROOT" <<'PY'
import re, sys
root = sys.argv[1]
narrow = {l.strip() for l in open(root + "/hooks/lib/narrow-permissions.txt", encoding="utf-8")
          if l.strip() and not l.startswith("#")}
BARE = {"python", "python3", "pip", "poetry", "poetry run", "npm", "npm run", "npx", "npx tsc", "node", "pnpm", "yarn", "bun", "cargo", "dotnet"}
PUBLISH = {
    "dotnet": ["dotnet nuget push a.nupkg", "dotnet publish -c Release"],
    "python": ["twine upload dist/a", "poetry publish", "uv publish"],
    "typescript": ["npm publish", "pnpm publish", "yarn publish", "yarn npm publish", "bun publish --access public",
                   "pnpm -r publish", "pnpm --filter app publish", "npm --workspace a publish", "yarn workspace a npm publish",
                   "pnpm -r publish --access public", "pnpm --recursive publish", "pnpm --filter=app publish", "pnpm -F app publish --tag next",
                   "pnpm -C dir publish", "npm -w a publish --tag next", "npm --workspace=a publish", "npm --workspaces publish", "npm --prefix dir publish",
                   "yarn --cwd dir publish", "bun --cwd dir publish", "yarn npm publish --access public", "yarn workspace a npm publish --access public",
                   "yarn workspaces foreach -A npm publish", "npm run publish", "pnpm run publish", "yarn run publish", "bun run publish",
                   "npx changeset publish", "changeset publish", "pnpm changeset publish", "yarn changeset publish", "npm exec changeset publish",
                   "npx lerna publish", "lerna publish from-git", "pnpm exec lerna publish", "cargo publish"],
}
errors = []

def bullets(text, key):
    block = re.search(r"^### %s[^\n]*\n(.*?)(?=^### |^## |\Z)" % key, text, re.S | re.M)
    return re.findall(r"^- `([^`]+)`(.*)$", block.group(1), re.M) if block else []

def matches(rule, cmd):
    body = rule[5:-1]
    if body.endswith(":*"):
        return cmd == body[:-2] or cmd.startswith(body[:-2] + " ")
    # A trailing " *" matches the bare command only as the rule's only wildcard.
    if body.endswith(" *") and body.count("*") == 1 and cmd == body[:-2]:
        return True
    return bool(re.fullmatch(re.escape(body).replace(r"\*", ".*"), cmd))

if BARE & narrow:
    errors.append("narrow-permissions.txt lists a bare runner: %s" % sorted(BARE & narrow))
for stack, publish in PUBLISH.items():
    text = open("%s/.claude/skills/tech-stack-%s/SKILL.md" % (root, stack), encoding="utf-8").read()
    text = text[text.index("## Settings Additions"):]
    allow, deny = bullets(text, "allow"), [r for r, _ in bullets(text, "deny")]
    if not allow:
        errors.append("%s: no allow entries found" % stack)
    for rule, note in allow:
        m = re.fullmatch(r"Bash\((.+):\*\)", rule)
        if not m or m.group(1) not in narrow:
            errors.append("%s: allow %s is not on narrow-permissions.txt" % (stack, rule))
            continue
        pm = m.group(1).split()[0]
        if pm in ("npm", "pnpm", "yarn", "bun") and "only if the package manager is " + pm not in note:
            errors.append("%s: allow %s lacks its package-manager condition" % (stack, rule))
    bash_deny = [r for r in deny if r.startswith("Bash(")]
    for cmd in publish:
        if not any(matches(r, cmd) for r in bash_deny):
            errors.append("%s: no deny rule matches '%s'" % (stack, cmd))
    for cmd in ("git log --grep=publish", "cat docs/publishing.md", "npm test -- publisher", "pnpm test publishing",
                "pnpm --filter app test publishing", "yarn workspace a test publisher", "npm run build", "npm view publish"):
        if any(matches(r, cmd) for r in bash_deny):
            errors.append("%s: a deny rule blocks the harmless '%s'" % (stack, cmd))
if errors:
    sys.exit("FAIL: " + "\nFAIL: ".join(errors))
print("PASS: stack allow entries are exact and narrow; publish denies name real commands")
PY

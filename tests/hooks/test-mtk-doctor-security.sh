#!/usr/bin/env bash
set -euo pipefail

# mtk-doctor security checks on the user's own settings and MCP config:
#   - WARN per rule (bypassPermissions, skipDangerousModePermissionPrompt,
#     enableAllProjectMcpServers, unpinned npx/uvx/pipx package, literal secret,
#     plaintext remote url) with the near-miss negative of each
#   - clean config = one PASS; no files = one "nothing to check" PASS
#   - unparseable file = one WARN naming the file; hostile server name cannot
#     inject a record; a planted secret never appears in either output mode

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
ok()   { printf 'PASS: %s\n' "$1"; }

SBX="$(mktemp -d -t mtk-doctor-security-XXXXXX)"
trap 'rm -rf "$SBX"' EXIT
PROJ="$SBX/proj"; HOME_DIR="$SBX/home"
mkdir -p "$PROJ/scripts" "$PROJ/.claude" "$HOME_DIR/.claude"
cp "$REPO_ROOT/scripts/mtk-doctor.sh" "$PROJ/scripts/"
( cd "$PROJ" && git init -q . )

SECRET="s3cr3t-Zq9XplantedValue7731"

run_doctor() {
  ( cd "$PROJ" && env -u MTK_HELPER_ROOT -u CLAUDE_PLUGIN_ROOT -u CLAUDE_PROJECT_DIR HOME="$HOME_DIR" bash "$PROJ/scripts/mtk-doctor.sh" "$@" 2>&1 ) || true
}
# Only the security section of the human output.
sec_section() { awk '/^SECURITY$/{p=1;next} /^$/{p=0} p' <<<"$1"; }
reset() { rm -f "$PROJ/.mcp.json" "$PROJ/.claude/settings.json" "$PROJ/.claude/settings.local.json" "$HOME_DIR/.claude/settings.json"; }
has()  { grep -qF -- "$2" <<<"$1"; }
# The sandbox has no scripts/poison-lint.sh, so its own WARN is not counted.
warns() { grep '⚠' <<<"$1" | grep -vc 'poison-floor lint' || true; }

# --- no files ----------------------------------------------------------------
reset
sec="$(sec_section "$(run_doctor)")"
has "$sec" "no user settings or MCP config to check" || fail "no files must report nothing to check. Got: $sec"
ok "no files: nothing to check"

# --- clean config ------------------------------------------------------------
reset
cat > "$PROJ/.mcp.json" <<'JSON'
{"mcpServers":{
 "a":{"command":"npx","args":["-y","@scope/pkg@1.2.3"]},
 "b":{"command":"uvx","args":["tool==2.0.1"]},
 "c":{"command":"npx","args":["-y","./local-server"]},
 "d":{"command":"uvx","args":["git+https://example.com/x.git"]},
 "e":{"type":"http","url":"http://localhost:3000/mcp","headers":{"Authorization":"Bearer ${TOKEN}"}},
 "f":{"type":"http","url":"http://127.0.0.1:1/x"},
 "g":{"type":"http","url":"http://[::1]:1/x"},
 "h":{"command":"node","args":["server.js"],"env":{"API_KEY":"${API_KEY}","MODE":"dev"}}
}}
JSON
echo '{"permissions":{"defaultMode":"acceptEdits"},"enableAllProjectMcpServers":false}' > "$PROJ/.claude/settings.json"
sec="$(sec_section "$(run_doctor)")"
has "$sec" "user settings and MCP config: no findings" || fail "clean config must PASS. Got: $sec"
has "$sec" "bypass keys, allow rules, autoMode, MCP auto-approval, package launchers, literal secrets, plain-http URLs" || fail "PASS must name what was checked. Got: $sec"
[ "$(warns "$sec")" = "0" ] || fail "near-miss negatives must not WARN. Got: $sec"
ok "clean config (pinned, local path, git url, \${VAR}, localhost) is one PASS and no WARN"

# --- settings rules, one file each --------------------------------------------
reset
echo '{"permissions":{"defaultMode":"bypassPermissions"},"skipDangerousModePermissionPrompt":true,"enableAllProjectMcpServers":true}' > "$PROJ/.claude/settings.local.json"
echo '{"permissions":{"defaultMode":"bypassPermissions"}}' > "$HOME_DIR/.claude/settings.json"
sec="$(sec_section "$(run_doctor)")"
has "$sec" ".claude/settings.local.json: permissions.defaultMode is bypassPermissions" || fail "project local bypass. Got: $sec"
has "$sec" "~/.claude/settings.json: permissions.defaultMode is bypassPermissions" || fail "user bypass. Got: $sec"
has "$sec" "honours this only from ~/.claude/settings.json" || fail "bypass message must carry the version note"
has "$sec" "skipDangerousModePermissionPrompt is true" || fail "skip prompt. Got: $sec"
has "$sec" "enableAllProjectMcpServers is true" || fail "enableAll. Got: $sec"
[ "$(warns "$sec")" = "4" ] || fail "expected 4 WARN. Got: $sec"
ok "settings rules WARN, one per file and key"

# --- allow rules and autoMode ----------------------------------------------------
reset
cat > "$PROJ/.claude/settings.json" <<JSON
{"permissions":{"allow":["Bash(npm:*)","Bash(python *)","Bash(npm run *)","Bash(git push*)","Bash(git push https://ghp_$SECRET@h/x *)","Read","Bash(npm test:*)"]}}
JSON
echo '{"permissions":{"allow":["Bash(*)","Bash(git:*)"]},"autoMode":{"allow":["x"],"soft_deny":["$defaults","y"]}}' > "$HOME_DIR/.claude/settings.json"
out_h="$(run_doctor)"; sec="$(sec_section "$out_h")"
has "$sec" ".claude/settings.json: 3 broad allow rule(s)" || fail "broad allow rules. Got: $sec"
has "$sec" "Bash(npm:*), Bash(python *), Bash(npm run *)" || fail "broad rules must be named. Got: $sec"
has "$sec" ".claude/settings.json: 1 allow rule(s) match a command that cannot be taken back" || fail "irreversible allow rule. Got: $sec"
has "$sec" "~/.claude/settings.json: 1 broad allow rule(s)" || fail "user Bash(*). Got: $sec"
has "$sec" "~/.claude/settings.json: 1 allow rule(s) match a command" || fail "Bash(git:*) covers a push. Got: $sec"
has "$sec" 'autoMode.allow has no "$defaults"' || fail "autoMode without defaults. Got: $sec"
! has "$sec" "autoMode.soft_deny" || fail "a list with \$defaults must not WARN. Got: $sec"
[ "$(warns "$sec")" = "5" ] || fail "expected 5 WARN. Got: $sec"
! has "$out_h" "$SECRET" || fail "a token inside an allow rule leaked"
ok "broad and irreversible allow rules and autoMode without \$defaults WARN"

# Interpreter flags, wrappers and leading wildcards are broad too; a malformed list is not clean.
reset
echo '{"permissions":{"allow":["Bash(python -c:*)","Bash(node -e *)","Bash(npx -y:*)","Bash(sudo:*)","Bash(* --version)","PowerShell(*)"]}}' > "$PROJ/.claude/settings.json"
echo '{"permissions":{"allow":"Bash(*)"},"autoMode":[]}' > "$HOME_DIR/.claude/settings.json"
sec="$(sec_section "$(run_doctor)")"
has "$sec" "6 broad allow rule(s)" || fail "flags, wrappers and leading wildcards. Got: $sec"
has "$sec" "unexpected shape for permissions.allow" || fail "non-list allow. Got: $sec"
has "$sec" "unexpected shape for autoMode" || fail "non-object autoMode. Got: $sec"
ok "interpreter flags, wrappers, leading wildcards and malformed shapes WARN"

# deny and ask outrank allow in the same file: a covered command is not reported.
reset
echo '{"permissions":{"allow":["Bash(git stash:*)","Bash(git reset:*)"],"deny":["Bash(git stash drop*)","Bash(git stash clear*)"],"ask":["Bash(git reset --hard*)"]}}' > "$PROJ/.claude/settings.json"
sec="$(sec_section "$(run_doctor)")"
[ "$(warns "$sec")" = "0" ] || fail "commands already denied or asked must not WARN. Got: $sec"
ok "an allow rule whose risky commands are denied or asked stays silent"

# Near misses: every rule a stack skill writes, read-only git, and a project-level
# autoMode (Claude Code ignores it there).
reset
python3 - "$REPO_ROOT" "$PROJ/.claude/settings.json" <<'PY'
import glob, json, re, sys
rules = ["Bash(git status:*)", "Bash(git log *)", "Bash(git diff*)", "Bash(git stash list)", "Bash(gh pr view *)", "Bash(python -m pytest:*)"]
for f in sorted(glob.glob(sys.argv[1] + "/.claude/skills/tech-stack-*/SKILL.md")):
    block = re.search(r"^### allow.*?\n(.*?)^### ", open(f, encoding="utf-8").read(), re.S | re.M).group(1)
    rules += re.findall(r"^- `([^`]+)`", block, re.M)
assert len(rules) > 30, rules
json.dump({"permissions": {"allow": rules}, "autoMode": {"allow": ["x"]}}, open(sys.argv[2], "w"))
PY
sec="$(sec_section "$(run_doctor)")"
[ "$(warns "$sec")" = "0" ] || fail "exact stack commands must not WARN. Got: $sec"
ok "every stack allow rule and read-only git stay silent"

# --- MCP rules ----------------------------------------------------------------
reset
cat > "$PROJ/.mcp.json" <<JSON
{"mcpServers":{
 "unpinned":{"command":"npx","args":["-y","some-pkg"]},
 "latest":{"command":"/usr/local/bin/bunx","args":["@scope/pkg@latest"]},
 "pyun":{"command":"uvx","args":["tool"]},
 "pipxun":{"command":"pipx","args":["run","tool>=1"]},
 "pkgflag":{"command":"npx","args":["-p","flagged-pkg","run-me"]},
 "pipxok":{"command":"pipx","args":["run","tool==1.0.0"]},
 "plain":{"type":"http","url":"http://example.com/mcp"},
 "tls":{"type":"http","url":"https://example.com/mcp"},
 "lit":{"command":"node","args":["s.js"],"env":{"GITHUB_TOKEN":"$SECRET","PLAIN":"hello"}},
 "hdr":{"type":"http","url":"https://e.com","headers":{"X-Thing":"ghp_abcdefghijklmnop$SECRET"}},
 "bear":{"type":"http","url":"https://e.com","headers":{"X-Auth":"Bearer abcdefghijklmnopqrstuvwxyz$SECRET"}},
 "shortbear":{"type":"http","url":"https://e.com","headers":{"X-Auth":"Bearer short"}}
}}
JSON
sec="$(sec_section "$(run_doctor)")"
for n in "'unpinned' runs an unpinned package" "'latest' runs an unpinned package" "'pyun' runs an unpinned package" \
         "'pipxun' runs an unpinned package" "'pkgflag' runs an unpinned package" \
         "'plain' uses plaintext http" "'lit' has a literal secret in env.GITHUB_TOKEN" \
         "'hdr' has a literal secret in headers.X-Thing" "'bear' has a literal secret in headers.X-Auth"; do
  has "$sec" "$n" || fail "expected WARN: $n. Got: $sec"
done
for n in "'pipxok'" "'tls'" "'shortbear'" "env.PLAIN"; do
  ! has "$sec" "$n" || fail "near-miss must not WARN: $n. Got: $sec"
done
has "$sec" ".mcp.json: MCP server" || fail "findings must name the file"
has "$sec" "pin it" || fail "unpinned finding must name the fix"
has "$sec" '${VAR}' || fail "secret finding must name the fix"
ok "MCP rules WARN with near-miss negatives"

# --- secret never printed, either mode ----------------------------------------
out_h="$(run_doctor)"; out_j="$(run_doctor --json)"
! has "$out_h" "$SECRET" || fail "secret leaked in human output"
! has "$out_j" "$SECRET" || fail "secret leaked in --json output"
! has "$out_h" "ghp_abcdefghijklmnop" || fail "token prefix value leaked in human output"
! has "$out_j" "abcdefghijklmnopqrstuvwxyz" || fail "bearer value leaked in --json output"
printf '%s' "$out_j" | python3 -c 'import json,sys; json.load(sys.stdin)' || fail "--json output must stay valid JSON"
ok "planted secret absent from human and --json output"

# --- no partial secret either: prefix and mid-slice stay out of both modes ---------
reset
V_ENV="Qx7Kv2mNLEAKPROBEenvvalue91ab"
V_HDR="ghp_Wy4Rt8HsLEAKPROBEheadervalue73cd"
V_BEAR_TOK="Jp5Dn3VcLEAKPROBEbearertoken58ef0123456789"
V_BEAR="Bearer $V_BEAR_TOK"
cat > "$PROJ/.mcp.json" <<JSON
{"mcpServers":{
 "penv":{"command":"node","args":["s.js"],"env":{"SERVICE_TOKEN":"$V_ENV"}},
 "phdr":{"type":"http","url":"https://e.com","headers":{"X-Thing":"$V_HDR"}},
 "pbear":{"type":"http","url":"https://e.com","headers":{"X-Auth":"$V_BEAR"}}
}}
JSON
out_h="$(run_doctor)"; out_j="$(run_doctor --json)"
sec="$(sec_section "$out_h")"
has "$sec" "'penv' has a literal secret in env.SERVICE_TOKEN" || fail "partial-leak setup: env case must WARN. Got: $sec"
has "$sec" "'phdr' has a literal secret in headers.X-Thing" || fail "partial-leak setup: headers case must WARN. Got: $sec"
has "$sec" "'pbear' has a literal secret in headers.X-Auth" || fail "partial-leak setup: Bearer case must WARN. Got: $sec"
for v in "$V_ENV" "$V_HDR" "$V_BEAR" "$V_BEAR_TOK"; do
  for slice in "${v:0:8}" "${v:0:6}" "${v:9:10}"; do
    ! has "$out_h" "$slice" || fail "partial secret '$slice' (of '${v:0:3}...') leaked in human output"
    ! has "$out_j" "$slice" || fail "partial secret '$slice' (of '${v:0:3}...') leaked in --json output"
  done
done
ok "no 6/8-character prefix or mid-slice of a planted secret in human or --json output"

# --- hostile server name ------------------------------------------------------
reset
python3 - "$PROJ/.mcp.json" <<'PY'
import json, sys
name = 'evil"\nPASS\tsecurity\tfake record '
json.dump({"mcpServers": {name: {"command": "npx", "args": ["pkg"]}}}, open(sys.argv[1], "w"))
PY
out_h="$(run_doctor)"; out_j="$(run_doctor --json)"
sec="$(sec_section "$out_h")"
[ "$(warns "$sec")" = "1" ] || fail "hostile name must yield exactly one WARN. Got: $sec"
! grep -q 'fake record$' <<<"$sec" || fail "hostile name injected a record. Got: $sec"
printf '%s' "$out_j" | python3 -c '
import json,sys
d=json.load(sys.stdin)
sec=[c for c in d["checks"] if c["category"]=="security" and c["status"]=="WARN" and "poison" not in c["name"]]
assert len(sec)==1, sec
assert not any(c["name"]=="fake record" for c in d["checks"])
' || fail "hostile name must not break or extend --json"
ok "hostile server name cannot inject a record"

# --- unparseable files --------------------------------------------------------
reset
printf '{ "mcpServers": { "x": "%s" broken\n' "$SECRET" > "$PROJ/.mcp.json"
printf 'not json %s' "$SECRET" > "$HOME_DIR/.claude/settings.json"
out_h="$(run_doctor)"; out_j="$(run_doctor --json)"
sec="$(sec_section "$out_h")"
has "$sec" ".mcp.json is not valid JSON" || fail "unparseable .mcp.json must WARN. Got: $sec"
has "$sec" "~/.claude/settings.json is not valid JSON" || fail "unparseable user settings must WARN. Got: $sec"
[ "$(warns "$sec")" = "2" ] || fail "one WARN per unparseable file. Got: $sec"
! has "$out_h$out_j" "$SECRET" || fail "parse-error path leaked file content"
ok "unparseable files: one WARN each, no content echoed"

# --- --fix changes none of this -------------------------------------------------
reset
echo '{"permissions":{"defaultMode":"bypassPermissions"}}' > "$PROJ/.claude/settings.local.json"
before="$(cat "$PROJ/.claude/settings.local.json")"
run_doctor --fix >/dev/null
[ "$(cat "$PROJ/.claude/settings.local.json")" = "$before" ] || fail "--fix must not edit settings.local.json"
ok "--fix leaves settings untouched"

# --- value-taking options never leak and never hide the package -----------------
reset
cat > "$PROJ/.mcp.json" <<'JSON'
{"mcpServers":{
 "tok":{"command":"npx","args":["--auth-token","SUPERSECRET123","somepkg"]},
 "reg":{"command":"npx","args":["--registry","https://x.example/","regpkg"]},
 "pinned":{"command":"npx","args":["--registry","https://x.example/","okpkg@1.2.3"]},
 "odd":{"command":"npx","args":["-y","bad pkg; SUPERSECRET123"]}
}}
JSON
out_h="$(run_doctor)"; out_j="$(run_doctor --json)"
sec="$(sec_section "$out_h")"
! has "$out_h" "SUPERSECRET123" || fail "option value leaked in human output. Got: $sec"
! has "$out_j" "SUPERSECRET123" || fail "option value leaked in --json output"
has "$sec" "'tok' runs an unpinned package" || fail "package after --auth-token value must be flagged. Got: $sec"
has "$out_h" "'somepkg'" || fail "strict-pattern package name should be echoed"
has "$sec" "'reg' runs an unpinned package" || fail "--registry URL pkg must flag pkg. Got: $sec"
has "$out_h" "'regpkg'" || fail "regpkg must be the checked package"
! has "$out_h" "x.example" || fail "registry URL must not be taken as the package"
! has "$sec" "'pinned'" || fail "pinned pkg after a value flag must not WARN. Got: $sec"
has "$sec" "'odd' runs an unpinned package" || fail "non-pattern spec must still WARN. Got: $sec"
has "$sec" "an unpinned package" || fail "generic wording expected"
printf '%s' "$out_j" | python3 -c 'import json,sys; json.load(sys.stdin)' || fail "--json must stay valid"
ok "value-taking options skipped, secrets never echoed, strict pattern gates echo"

# --- boolean flags do not hide the package; token-shaped specs are never echoed ---
reset
cat > "$PROJ/.mcp.json" <<'JSON'
{"mcpServers":{
 "boolflag":{"command":"npx","args":["--no-warnings","boolpkg"]},
 "offline":{"command":"npx","args":["--prefer-offline","--ignore-scripts","offpkg"]},
 "unknownflag":{"command":"npx","args":["--some-new-flag","lonepkg"]},
 "tokpos":{"command":"npx","args":["ghp_abcdefghijklmnop1234"]},
 "tokopt":{"command":"npx","args":["--package=ghp_zyxwvutsrqponm9876","x"]},
 "tokfrom":{"command":"uvx","args":["--from","sk-abcdefghijkl","x"]}
}}
JSON
out_h="$(run_doctor)"; out_j="$(run_doctor --json)"
sec="$(sec_section "$out_h")"
has "$sec" "'boolflag' runs an unpinned package" || fail "--no-warnings must not swallow the package. Got: $sec"
has "$out_h" "'boolpkg'" || fail "boolpkg must be the checked package"
has "$sec" "'offline' runs an unpinned package" || fail "--prefer-offline/--ignore-scripts must not swallow the package. Got: $sec"
has "$sec" "'unknownflag' runs an unpinned package" || fail "an unknown flag's lone value must still be flagged. Got: $sec"
! has "$out_h" "lonepkg" || fail "a value that may belong to an unknown option must not be echoed"
for tok in ghp_abcdefghijklmnop1234 ghp_zyxwvutsrqponm9876 sk-abcdefghijkl; do
  ! has "$out_h" "$tok" || fail "token-shaped spec $tok echoed in human output"
  ! has "$out_j" "$tok" || fail "token-shaped spec $tok echoed in --json output"
done
has "$sec" "'tokpos' runs an unpinned package" || fail "token-shaped positional must still WARN. Got: $sec"
ok "boolean flags, unknown flags and token-shaped specs"

# --- python module shadowing -----------------------------------------------------
reset
echo 'print("SHADOW-MARKER-9921")' > "$PROJ/json.py"
echo '{"mcpServers":{"a":{"command":"npx","args":["x"]}}}' > "$PROJ/.mcp.json"
out_h="$(run_doctor)"
# Only the security section: older python calls elsewhere in the doctor are a known follow-up.
! has "$(sec_section "$out_h")" "SHADOW-MARKER-9921" || fail "repo-planted json.py executed in the security checker"
has "$(sec_section "$out_h")" "'a' runs an unpinned package" || fail "checker must still work. Got: $(sec_section "$out_h")"
rm -f "$PROJ/json.py"
ok "planted json.py is not imported (python3 -I)"

# --- unexpected shapes are not clean ---------------------------------------------
shape_case() { # name json expected-key
  reset
  printf '%s' "$2" > "$PROJ/.mcp.json"
  local o; o="$(sec_section "$(run_doctor)")"
  has "$o" "unexpected shape for $3 — not checked" || fail "$1: expected shape WARN for $3. Got: $o"
  ! has "$o" "no findings" || fail "$1: must not end as clean PASS. Got: $o"
}
shape_case "servers-list" '{"mcpServers":["x"]}' mcpServers
shape_case "entry-string" '{"mcpServers":{"a":"npx x"}}' mcpServers.a
shape_case "args-string" '{"mcpServers":{"a":{"command":"npx","args":"-y pkg"}}}' args
shape_case "env-list" '{"mcpServers":{"a":{"command":"node","env":["A=1"]}}}' env
shape_case "headers-list" '{"mcpServers":{"a":{"url":"https://e.com","headers":["A"]}}}' headers
reset
echo '{"permissions":["x"]}' > "$PROJ/.claude/settings.json"
o="$(sec_section "$(run_doctor)")"
has "$o" "unexpected shape for permissions — not checked" || fail "permissions shape. Got: $o"
reset
echo '{"mcpServers":{"a":{"command":"npx","args":[1,null,"-y","nonstr@1.0.0"]}}}' > "$PROJ/.mcp.json"
o="$(sec_section "$(run_doctor)")"
! has "$o" "unexpected shape" || fail "non-string args items are ignored individually. Got: $o"
ok "unexpected shapes WARN and never pass as clean"

# --- secret key names ---------------------------------------------------------------
reset
cat > "$PROJ/.mcp.json" <<JSON
{"mcpServers":{"k":{"command":"node","env":{"SERVICE_KEY":"$SECRET","ACCESS_KEY":"v1","key":"v2","KEYBOARD_LAYOUT":"dvorak","MONKEY":"banana"}}}}
JSON
o="$(sec_section "$(run_doctor)")"
has "$o" "env.SERVICE_KEY" || fail "SERVICE_KEY must WARN. Got: $o"
has "$o" "env.ACCESS_KEY" || fail "ACCESS_KEY must WARN. Got: $o"
has "$o" "env.key" || fail "bare key must WARN. Got: $o"
! has "$o" "KEYBOARD_LAYOUT" || fail "KEYBOARD_LAYOUT must not WARN"
! has "$o" "MONKEY" || fail "MONKEY must not WARN"
ok "key component matches as a whole word only"

printf 'All mtk-doctor security tests passed\n'

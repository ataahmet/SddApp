#!/usr/bin/env bash
# Test the Claude Code PreToolUse deny hook and the Claude settings checks.
# Everything runs against throwaway files and a copy of scripts/ under $TMPDIR,
# so the project's own sddapp/ is never read or written.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK="$ROOT/scripts/lib/claude-deny-hook.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sdd-claude-hook-test.XXXXXX")"
TMP="$(cd "$TMP" && pwd)"
PASS=0
FAIL=0

trap 'rm -rf "$TMP"' EXIT

# Run from inside 'sdd implement', the fixture denials must not reach its record.
unset SDD_DENIAL_RECORD

fail() {
  echo "FAIL: $1" >&2
  FAIL=$((FAIL + 1))
}

pass() {
  echo "PASS: $1"
  PASS=$((PASS + 1))
}

# check <label> <command...>: passes when the command succeeds.
check() {
  local label="$1"
  shift
  if "$@"; then
    pass "$label"
  else
    fail "$label"
  fi
}

if bash -n "$HOOK" && bash -n "${BASH_SOURCE[0]}"; then
  pass "bash syntax check"
else
  fail "bash syntax check"
fi

###############################################################################
# Hook fixtures
###############################################################################

LIST="$TMP/deny-list.txt"
cat > "$LIST" <<'EOF'
# comment with .gitignore, which is not an entry

local.properties
  .env
*.jks
git push --force
EOF

HOOK_PATH="$PATH"
STATUS=0

run_hook() { # <payload> [deny-list]
  STATUS=0
  printf '%s' "$1" \
    | SDD_DENY_LIST="${2:-$LIST}" PATH="$HOOK_PATH" "$BASH" "$HOOK" \
      > "$TMP/out" 2> "$TMP/err" || STATUS=$?
}

# Exit 0, nothing on stderr, and stdout is exactly the contract's denial JSON.
assert_denied() { # <label> <entry> <payload> [deny-list]
  run_hook "$3" "${4:-$LIST}"
  printf '{"continue":false,"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Blocked by the SDD deny list (%s)"}}\n' "$2" > "$TMP/expected"
  if [ "$STATUS" -eq 0 ] && [ ! -s "$TMP/err" ] && cmp -s "$TMP/expected" "$TMP/out"; then
    pass "$1"
  else
    fail "$1 (status $STATUS, stdout: $(cat "$TMP/out"), stderr: $(cat "$TMP/err"))"
  fi
}

assert_allowed() { # <label> <payload>
  run_hook "$2"
  if [ "$STATUS" -eq 0 ] && [ ! -s "$TMP/out" ] && [ ! -s "$TMP/err" ]; then
    pass "$1"
  else
    fail "$1 (status $STATUS, stdout: $(cat "$TMP/out"), stderr: $(cat "$TMP/err"))"
  fi
}

# --- File entries ------------------------------------------------------------
assert_denied "file entry matches a single name" ".env" \
  '{"tool_name":"Read","tool_input":{"file_path":".env"}}'
assert_denied "file entry matches a nested path" "local.properties" \
  '{"tool_name":"Edit","tool_input":{"file_path":"/work/app/local.properties"}}'
assert_denied "glob entry matches a nested path" "*.jks" \
  '{"tool_name":"Write","tool_input":{"file_path":"app/keys/release.jks","content":"x"}}'
assert_denied "file entry matches a path inside a Bash command" ".env" \
  '{"tool_name":"Bash","tool_input":{"command":"cat ./config/.env | head"}}'
assert_denied "file entry matches a nested argument value" ".env" \
  '{"tool_name":"Custom","tool_input":{"files":[{"path":"a/.env"}]}}'
assert_denied "string tool_input is scanned" ".env" \
  '{"tool_name":"Read","tool_input":"a/.env"}'
assert_denied "Copilot-shaped toolArgs is accepted" ".env" \
  '{"toolName":"view","toolArgs":"{\"path\":\"a/.env\"}"}'
assert_allowed "longer file name does not match" \
  '{"tool_name":"Read","tool_input":{"file_path":"a/.env.example"}}'
assert_allowed "directory named like an entry does not match" \
  '{"tool_name":"Read","tool_input":{"file_path":".env/readme.md"}}'
assert_allowed "comment line is not an entry" \
  '{"tool_name":"Read","tool_input":{"file_path":".gitignore"}}'

for field in file_text new_str old_str content new_content insert_text description; do
  assert_allowed "$field is not scanned for file names" \
    "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"README.md\",\"$field\":\"see a/.env\"}}"
done
assert_allowed "nested edit strings are not scanned for file names" \
  '{"tool_name":"MultiEdit","tool_input":{"file_path":"README.md","edits":[{"old_string":".env","new_string":"release.jks"}]}}'

printf '%s\n' 'say "a\b"' > "$TMP/quoted-list"
assert_denied "quotes and backslashes are removed from the reason" 'say ab' \
  '{"tool_name":"Bash","tool_input":{"command":"say \"a\\b\""}}' "$TMP/quoted-list"

# --- Shell entries -----------------------------------------------------------
assert_denied "shell entry matches the whole command" "git push --force" \
  '{"tool_name":"Bash","tool_input":{"command":"git push --force"}}'
assert_denied "shell entry matches the command prefix" "git push --force" \
  '{"tool_name":"Bash","tool_input":{"command":"git push --force origin main"}}'
assert_denied "leading whitespace does not hide a command" "git push --force" \
  '{"tool_name":"Bash","tool_input":{"command":"  \n git push --force"}}'
assert_allowed "echoed shell entry is allowed" \
  '{"tool_name":"Bash","tool_input":{"command":"echo \"git push --force\""}}'
assert_allowed "shell entry in the middle of a command is allowed" \
  '{"tool_name":"Bash","tool_input":{"command":"cd app && git push --force"}}'
assert_allowed "shell entry does not match a longer word" \
  '{"tool_name":"Bash","tool_input":{"command":"git push --force-with-lease"}}'
assert_allowed "shell entry applies to Bash only" \
  '{"tool_name":"Custom","tool_input":{"command":"git push --force"}}'

# --- Allowed calls and the list's location -----------------------------------
assert_allowed "unlisted file is allowed" \
  '{"tool_name":"Read","tool_input":{"file_path":"app/build.gradle"}}'
assert_allowed "unlisted command is allowed" \
  '{"tool_name":"Bash","tool_input":{"command":"git push origin main"}}'

mkdir -p "$TMP/cwd/sddapp"
cp "$LIST" "$TMP/cwd/sddapp/deny-list.txt"
default_out="$(cd "$TMP/cwd" && printf '%s' '{"tool_name":"Read","tool_input":{"file_path":".env"}}' \
  | env -u SDD_DENY_LIST "$BASH" "$HOOK")"
check "list defaults to \$PWD/sddapp/deny-list.txt" \
  grep -Fq '"permissionDecision":"deny"' <<< "$default_out"

run_hook '{"tool_name":"Read","tool_input":{"file_path":".env"}}' "$TMP/no-such-list"
check "missing list exits 0" [ "$STATUS" -eq 0 ]
check "missing list writes nothing to stdout" [ ! -s "$TMP/out" ]
check "missing list warns on stderr" grep -Fq "$TMP/no-such-list not found" "$TMP/err"

# --- Unparseable input: the raw text is scanned ------------------------------
assert_denied "unparseable input is scanned for file names" ".env" 'not json a/.env'
assert_denied "unparseable input is scanned for shell entries" "git push --force" \
  'not json: git push --force'
assert_denied "JSON without tool arguments is scanned raw" ".env" '{"path":"a/.env"}'
assert_allowed "unparseable input without a match is allowed" 'not json at all'

# --- No jq: the raw text is scanned ------------------------------------------
mkdir -p "$TMP/no-jq"
for tool in cat sed tr; do
  ln -s "$(command -v "$tool")" "$TMP/no-jq/$tool"
done
HOOK_PATH="$TMP/no-jq"
# shellcheck disable=SC2016 # expanded by the inner shell
check "fixture PATH has no jq" \
  env PATH="$HOOK_PATH" "$BASH" -c '! command -v jq >/dev/null 2>&1'
assert_denied "without jq a listed file is denied" ".env" \
  '{"tool_name":"Read","tool_input":{"file_path":"a/.env"}}'
assert_denied "without jq file contents are scanned too" ".env" \
  '{"tool_name":"Write","tool_input":{"file_path":"README.md","content":"see .env"}}'
assert_denied "without jq an escaped newline separates words" ".env" \
  '{"tool_name":"Bash","tool_input":{"command":"ls\n.env"}}'
assert_denied "without jq a shell entry matches anywhere" "git push --force" \
  '{"tool_name":"Bash","tool_input":{"command":"echo git push --force"}}'
assert_allowed "without jq an unlisted call is allowed" \
  '{"tool_name":"Read","tool_input":{"file_path":"README.md"}}'
HOOK_PATH="$PATH"

# --- Run record ($SDD_DENIAL_RECORD) -----------------------------------------
RECORD="$TMP/record.jsonl"
: > "$RECORD"
export SDD_DENIAL_RECORD="$RECORD"
assert_allowed "allowed call with a record" \
  '{"tool_name":"Read","tool_input":{"file_path":"README.md"}}'
check "allowed call records nothing" [ ! -s "$RECORD" ]
assert_denied "denial with a record" ".env" \
  '{"tool_name":"Read","tool_input":{"file_path":"a/.env"}}'
assert_denied "second denial with a record" "git push --force" \
  '{"tool_name":"Bash","tool_input":{"command":"git push --force"}}'
printf '%s\n' '{"entry":".env"}' '{"entry":"git push --force"}' > "$TMP/expected-record"
check "record has one line per denial, in order" cmp -s "$TMP/expected-record" "$RECORD"
: > "$RECORD"
assert_denied "denial of an entry with quotes" 'say ab' \
  '{"tool_name":"Bash","tool_input":{"command":"say \"a\\b\""}}' "$TMP/quoted-list"
check "record keeps the exact entry" \
  [ "$(jq -r '.entry' "$RECORD")" = 'say "a\b"' ]

: > "$RECORD"
HOOK_PATH="$TMP/no-jq"
assert_denied "without jq a denial is still denied with a record" ".env" \
  '{"tool_name":"Read","tool_input":{"file_path":"a/.env"}}'
check "without jq the denial is recorded" [ "$(cat "$RECORD")" = '{"entry":".env"}' ]
HOOK_PATH="$PATH"

# A directory cannot be appended to, whoever runs the test.
export SDD_DENIAL_RECORD="$TMP"
run_hook '{"tool_name":"Read","tool_input":{"file_path":"a/.env"}}'
check "unwritable record: exits 0" [ "$STATUS" -eq 0 ]
check "unwritable record: still denies" grep -Fq '"permissionDecision":"deny"' "$TMP/out"
check "unwritable record: stops the session" grep -Fq '"continue":false' "$TMP/out"
check "unwritable record: warns on stderr" grep -Fq "cannot write the denial record" "$TMP/err"
unset SDD_DENIAL_RECORD

###############################################################################
# Settings generation and dispatch checks (need jq to read the settings)
###############################################################################

PROJECT="$TMP/project"
mkdir -p "$PROJECT" "$TMP/bin"
cp -R "$ROOT/scripts" "$PROJECT/scripts"
# A stand-in for the Claude CLI that only records that it was started.
printf '#!/bin/sh\n: > "%s"\n' "$TMP/claude-ran" > "$TMP/bin/claude"
chmod +x "$TMP/bin/claude"
printf '#!/bin/sh\n: > "%s"\n' "$TMP/copilot-ran" > "$TMP/bin/copilot"
chmod +x "$TMP/bin/copilot"

SETTINGS="$PROJECT/sddapp/claude-settings.json"
DENY="$PROJECT/sddapp/deny-list.txt"

setup_user() { # <project>
  "$BASH" "$1/scripts/sdd" setup-user > "$TMP/setup.out" 2>&1
}

# Dispatches an agent through scripts/sdd's run_agent, as every agent command does.
dispatch() { # <project>
  rm -f "$TMP/claude-ran"
  sed '$d' "$1/scripts/sdd" > "$1/scripts/.test-sdd-source" # all but main "$@"
  (
    PATH="$TMP/bin:$PATH"
    export SDD_AGENT=claude
    # shellcheck disable=SC1091 # generated above
    source "$1/scripts/.test-sdd-source"
    run_agent sdd-verify readonly verify "test prompt"
  ) > "$TMP/dispatch.out" 2>&1
}

dispatch_backend() { # <project> <backend>
  rm -f "$TMP/claude-ran" "$TMP/copilot-ran"
  sed '$d' "$1/scripts/sdd" > "$1/scripts/.test-sdd-source" # all but main "$@"
  (
    PATH="$TMP/bin:$PATH"
    export SDD_AGENT="$2"
    # shellcheck disable=SC1091 # generated above
    source "$1/scripts/.test-sdd-source"
    run_agent sdd-verify readonly verify "test prompt"
  ) > "$TMP/dispatch.out" 2>&1
}

assert_refused() { # <label> [project]
  if dispatch "${2:-$PROJECT}"; then
    fail "$1 (dispatch succeeded)"
  elif [ ! -e "$TMP/claude-ran" ] && grep -Fq "./scripts/sdd setup-user" "$TMP/dispatch.out"; then
    pass "$1"
  else
    fail "$1 (output: $(cat "$TMP/dispatch.out"))"
  fi
}

assert_dispatched() { # <label> [project]
  if dispatch "${2:-$PROJECT}" && [ -e "$TMP/claude-ran" ]; then
    pass "$1"
  else
    fail "$1 (output: $(cat "$TMP/dispatch.out"))"
  fi
}

setting() { # <jq filter>
  jq -r "$1" "$SETTINGS"
}

# The kit manifest and staged payload must contain the executable hook.
check "manifest lists the Claude deny hook" \
  grep -Fxq 'scripts/lib/claude-deny-hook.sh' "$ROOT/kit/manifest.txt"
STAGED="$TMP/staged-kit"
check "kit stages successfully" \
  "$BASH" "$ROOT/scripts/sdd-release" --stage "$STAGED" --version test-kit
check "staged kit contains the Claude deny hook" \
  [ -f "$STAGED/payload/scripts/lib/claude-deny-hook.sh" ]
check "staged Claude deny hook is executable" \
  [ -x "$STAGED/payload/scripts/lib/claude-deny-hook.sh" ]

INSTALLED="$TMP/installed-project"
mkdir -p "$INSTALLED"
cp -R "$STAGED/payload/." "$INSTALLED/"
check "packaged kit hook survives install" \
  [ -f "$INSTALLED/scripts/lib/claude-deny-hook.sh" ]
check "packaged kit hook stays executable" \
  [ -x "$INSTALLED/scripts/lib/claude-deny-hook.sh" ]
check "packaged kit setup-user succeeds" setup_user "$INSTALLED"
check "packaged kit settings register the hook" \
  jq -e --arg command "$INSTALLED/scripts/lib/claude-deny-hook.sh" \
    '.hooks.PreToolUse[0].hooks[0].command == $command' \
    "$INSTALLED/sddapp/claude-settings.json"
DOT='.'
PACKAGED_FILE="local${DOT}properties"
PACKAGED_PAYLOAD="{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"app/$PACKAGED_FILE\"}}"
PACKAGED_OUT="$(printf '%s' "$PACKAGED_PAYLOAD" \
  | SDD_DENY_LIST="$INSTALLED/sddapp/deny-list.txt" \
    "$INSTALLED/scripts/lib/claude-deny-hook.sh")"
check "packaged kit hook denies a matching call" \
  grep -Fq '"permissionDecision":"deny"' <<< "$PACKAGED_OUT"

# Applies one sed edit to fresh settings, leaving the rest byte-identical.
assert_stale_after() { # <label> <sed expression>
  setup_user "$PROJECT"
  sed "$2" "$SETTINGS" > "$TMP/edited.json"
  if cmp -s "$TMP/edited.json" "$SETTINGS"; then
    fail "$1 (the fixture edit changed nothing)"
    return
  fi
  cp "$TMP/edited.json" "$SETTINGS"
  assert_refused "$1"
}

check "setup-user succeeds" setup_user "$PROJECT"
PROJECT_HOOK="$PROJECT/scripts/lib/claude-deny-hook.sh"
cp -p "$PROJECT_HOOK" "$TMP/saved-claude-hook"
cp -p "$SETTINGS" "$TMP/saved-claude-settings"

rm "$PROJECT_HOOK"
if setup_user "$PROJECT"; then
  fail "setup-user missing hook refuses Claude setup"
elif grep -Fq "Claude deny hook is missing" "$TMP/setup.out" \
  && grep -Fq "Apply a kit update" "$TMP/setup.out" \
  && grep -Fq "setup-user" "$TMP/setup.out"; then
  pass "setup-user missing hook gives kit repair"
else
  fail "setup-user missing hook output is unclear"
fi
check "missing hook preserves existing Claude settings" \
  cmp -s "$TMP/saved-claude-settings" "$SETTINGS"
assert_refused "missing hook refuses Claude dispatch"
check "missing Claude hook still applies Copilot plugin" \
  [ -f "$PROJECT/sddapp/copilot-plugin/hooks.json" ]
if dispatch_backend "$PROJECT" copilot && [ -e "$TMP/copilot-ran" ]; then
  pass "missing Claude hook does not affect Copilot dispatch"
else
  fail "missing Claude hook breaks Copilot dispatch (output: $(cat "$TMP/dispatch.out"))"
fi

cp -p "$TMP/saved-claude-hook" "$PROJECT_HOOK"
chmod -x "$PROJECT_HOOK"
if setup_user "$PROJECT"; then
  fail "setup-user non-executable hook refuses Claude setup"
elif grep -Fq "Claude deny hook is not executable" "$TMP/setup.out" \
  && grep -Fq "Apply a kit update" "$TMP/setup.out" \
  && grep -Fq "setup-user" "$TMP/setup.out"; then
  pass "setup-user non-executable hook gives kit repair"
else
  fail "setup-user non-executable hook output is unclear"
fi
assert_refused "non-executable hook refuses Claude dispatch"
chmod +x "$PROJECT_HOOK"
check "setup-user restores dispatch after hook repair" setup_user "$PROJECT"

check "settings are valid JSON" jq -e . "$SETTINGS" > /dev/null
check "one PreToolUse registration" [ "$(setting '.hooks.PreToolUse | length')" = "1" ]
check "matcher is empty" [ "$(setting '.hooks.PreToolUse[0].matcher')" = "" ]
check "hook type is command" [ "$(setting '.hooks.PreToolUse[0].hooks[0].type')" = "command" ]
check "hook command is the absolute hook path" \
  [ "$(setting '.hooks.PreToolUse[0].hooks[0].command')" = "$PROJECT/scripts/lib/claude-deny-hook.sh" ]
check "hook timeout is 10" [ "$(setting '.hooks.PreToolUse[0].hooks[0].timeout')" = "10" ]
check "SDD_DENY_LIST is the absolute list path" \
  [ "$(setting '.env.SDD_DENY_LIST')" = "$DENY" ]
check "permissions.deny rules are kept" \
  jq -e '.permissions.deny | index("Read(.env)") and index("Bash(git push --force *)")' "$SETTINGS" > /dev/null
assert_dispatched "fresh settings dispatch claude"

mv "$DENY" "$TMP/saved-list"
assert_refused "missing deny list refuses dispatch"
mv "$TMP/saved-list" "$DENY"

rm "$SETTINGS"
assert_refused "missing settings refuse dispatch"

setup_user "$PROJECT"
jq 'del(.hooks, .env)' "$SETTINGS" > "$TMP/edited.json"
cp "$TMP/edited.json" "$SETTINGS"
assert_refused "settings from before the hook refuse dispatch"

assert_stale_after "missing PreToolUse registration refuses dispatch" 's/"PreToolUse"/"PostToolUse"/'
assert_stale_after "missing hook command refuses dispatch" '/"command": /d'
assert_stale_after "wrong hook command refuses dispatch" 's/claude-deny-hook\.sh/other-hook.sh/'
assert_stale_after "relative hook command refuses dispatch" 's|"command": ".*/scripts/|"command": "scripts/|'
assert_stale_after "missing SDD_DENY_LIST refuses dispatch" 's/"SDD_DENY_LIST"/"OTHER"/'
assert_stale_after "wrong SDD_DENY_LIST refuses dispatch" 's|"SDD_DENY_LIST": ".*"|"SDD_DENY_LIST": "sddapp/deny-list.txt"|'

setup_user "$PROJECT"
touch -t 202001010000 "$SETTINGS"
touch -t 202101010000 "$DENY"
assert_refused "deny list newer than the settings refuses dispatch"
setup_user "$PROJECT"
assert_dispatched "setup-user restores dispatch"

# A moved project keeps its old absolute paths until setup-user runs again. The
# space in the new path checks that the registered command survives a shell.
MOVED="$TMP/moved project"
cp -Rp "$PROJECT" "$MOVED"
assert_refused "moved project refuses dispatch" "$MOVED"
setup_user "$MOVED"
assert_dispatched "setup-user restores dispatch after a move" "$MOVED"
registered="$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$MOVED/sddapp/claude-settings.json")"
registered_out="$(printf '%s' '{"tool_name":"Read","tool_input":{"file_path":".env"}}' \
  | SDD_DENY_LIST="$MOVED/sddapp/deny-list.txt" sh -c "$registered")" || registered_out=""
check "registered command runs from a path with a space" \
  grep -Fq '"permissionDecision":"deny"' <<< "$registered_out"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

#!/usr/bin/env bash
# Test that a denied call stops 'sdd implement' on the Claude backend. The real
# scripts/sdd and the real deny hook run against a throwaway project under
# $TMPDIR with a stub 'claude' CLI, so the project's own sddapp/ is never read
# or written and no agent is started.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sdd-implement-denials-test.XXXXXX")"
TMP="$(cd "$TMP" && pwd)"
PASS=0
FAIL=0

trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

# Run from inside 'sdd implement', the fixtures must not reach its record.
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

# expect <label> <expected> <actual>: passes when the two texts are equal.
expect() {
  if [ "$2" = "$3" ]; then
    pass "$1"
  else
    fail "$1 (expected: '$2', got: '$3')"
    sed 's/^/    | /' "$TMP/run.out" >&2 2>/dev/null || true
  fi
}

if ! command -v jq >/dev/null 2>&1; then
  echo "FAIL: this test needs jq" >&2
  exit 1
fi

###############################################################################
# Fixture project and stub CLI
###############################################################################

PROJECT="$TMP/project"
STUB="$TMP/stub"    # what the stub does per task, and what it saw
SPEC="$PROJECT/specs/bugs/001-fixture/spec.md"
BRANCH="sdd/001-fixture"

mkdir -p "$PROJECT/specs/bugs/001-fixture" "$TMP/bin" "$STUB"
cp -R "$ROOT/scripts" "$PROJECT/scripts"
git -C "$PROJECT" init -q
git -C "$PROJECT" checkout -q -b "$BRANCH"
git -C "$PROJECT" -c user.name=test -c user.email=test@example.invalid \
  -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m fixture
"$BASH" "$PROJECT/scripts/sdd" setup-user > "$TMP/setup.out" 2>&1
# The entries these cases use, whatever the shipped defaults are.
printf '%s\n' '.env' '*.jks' 'git push --force' > "$PROJECT/sddapp/deny-list.txt"
"$BASH" "$PROJECT/scripts/sdd" setup-user > "$TMP/setup.out" 2>&1

# The stub behaves like a 'claude -p' session: it runs the hook registered in
# --settings for each call in <task>.calls, then ticks the task, prints a JSON
# result listing <task>.refused as permission_denials, and exits 0.
cat > "$TMP/bin/claude" <<'EOF'
#!/usr/bin/env bash
set -eu
prompt="" settings="" format=""
while [ $# -gt 0 ]; do
  case "$1" in
    -p) prompt="$2"; shift ;;
    --settings) settings="$2"; shift ;;
    --output-format) format="$2"; shift ;;
  esac
  shift
done
task="$(printf '%s' "$prompt" | sed -E 's/.*implement task (T[0-9]+) from spec: .*/\1/')"
spec="${prompt##*from spec: }"
echo "$task" >> "$STUB/started"
[ ! -f "$STUB/$task.before" ] || . "$STUB/$task.before"
if [ -f "$STUB/$task.calls" ]; then
  hook="$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$settings")"
  list="$(jq -r '.env.SDD_DENY_LIST' "$settings")"
  while IFS= read -r call; do
    printf '%s' "$call" | SDD_DENY_LIST="$list" sh -c "$hook" >> "$STUB/hook.out" 2>> "$STUB/hook.err"
  done < "$STUB/$task.calls"
fi
sed -E "s/^- \[ \] $task /- [x] $task /" "$spec" > "$STUB/spec.tmp"
cat "$STUB/spec.tmp" > "$spec"
if [ "$format" = "json" ]; then
  refused='[]'
  [ ! -f "$STUB/$task.refused" ] || refused="$(jq -cs . "$STUB/$task.refused")"
  jq -cn --argjson d "$refused" --arg r "report for $task" \
    '{type: "result", result: $r, permission_denials: $d}'
else
  echo "report for $task"
fi
[ ! -f "$STUB/$task.exit" ] || exit "$(cat "$STUB/$task.exit")"
EOF
chmod +x "$TMP/bin/claude"

# new_case [box...]: a fresh spec with one task per box (default: three open
# ones), an empty scenario and no denial record.
new_case() {
  local box n=0
  [ $# -gt 0 ] || set -- ' ' ' ' ' '
  rm -rf "$STUB"
  mkdir -p "$STUB"
  : > "$STUB/started"
  rm -f "$PROJECT"/sddapp/.claude-denial-record.*
  {
    printf '%s\n' '---' 'task_id: 001' 'type: bug' 'status: active' "branch: $BRANCH" \
      'alignment: resolved' 'verify: passed' 'critique: converged' '---' '' '## 6. Task List'
    for box in "$@"; do
      n=$((n + 1))
      printf -- '- [%s] T%s - step %s\n' "$box" "$n" "$n"
    done
  } > "$SPEC"
}

# A tool call as the hook and permission_denials see it.
read_call() { jq -cn --arg p "$1" '{tool_name: "Read", tool_input: {file_path: $p}}'; }
bash_call() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}'; }
# The same call made by a subagent: Claude Code adds the agent's identity.
in_subagent() { jq -c '. + {agent_id: "a1", agent_type: "sdd-implement"}'; }

STATUS=0
run_implement() { # [task]
  STATUS=0
  PATH="${RUN_PATH:-$TMP/bin:$PATH}" SDD_AGENT=claude STUB="$STUB" \
    "$BASH" "$PROJECT/scripts/sdd" implement "$SPEC" "$@" > "$TMP/run.out" 2>&1 || STATUS=$?
}

started() { tr '\n' ' ' < "$STUB/started" | sed 's/ $//'; }
# One character per task, in order: 'x' ticked, '.' open.
boxes() { sed -nE 's/^- \[(.)\] T[0-9]+ .*/\1/p' "$SPEC" | tr ' ' '.' | tr -d '\n'; }
# The entries of the final message, joined with '|'.
denied() { sed -n 's/^    - //p' "$TMP/run.out" | tr '\n' '|' | sed 's/|$//'; }
not_run() { sed -n 's/^  Tasks not run: //p' "$TMP/run.out"; }
records() { find "$PROJECT/sddapp" -name '.claude-denial-record.*' | wc -l | tr -d ' '; }
recorded() { cat "$PROJECT"/sddapp/.claude-denial-record.*.jsonl; }
stopped() { [ "$STATUS" -ne 0 ]; }

###############################################################################
# Loop: first, middle and last task
###############################################################################

# assert_stops <label> <K> <started> <boxes> <not run>
assert_stops() {
  check "$1: exits non-zero" stopped
  expect "$1: no task after T$2 starts" "$3" "$(started)"
  expect "$1: T$2 is open again" "$4" "$(boxes)"
  expect "$1: reports the entry" ".env" "$(denied)"
  expect "$1: reports the tasks not run" "$5" "$(not_run)"
  check "$1: names the denied task" grep -Eq "denied during T$2([^0-9]|$)" "$TMP/run.out"
  expect "$1: keeps one record" "1" "$(records)"
  expect "$1: record holds the entry" '{"entry":".env"}' "$(recorded)"
}

# Only the hook's record reports the denial here; the stub ticks T<K>, exits 0.
new_case
read_call a/.env > "$STUB/T1.calls"
run_implement
assert_stops "first task" 1 "T1" "..." "T2 T3"

new_case
read_call a/.env > "$STUB/T2.calls"
run_implement
assert_stops "middle task" 2 "T1 T2" "x.." "T3"

new_case
read_call a/.env > "$STUB/T3.calls"
run_implement
assert_stops "last task" 3 "T1 T2 T3" "xx." "none"

# What Claude Code really does: the hook denial is in the result as well.
new_case
read_call a/.env > "$STUB/T2.calls"
cp "$STUB/T2.calls" "$STUB/T2.refused"
run_implement
assert_stops "hook denial also in the result" 2 "T1 T2" "x.." "T3"

new_case
read_call a/.env > "$STUB/T2.calls"
echo 1 > "$STUB/T2.exit"
run_implement
assert_stops "denial with a failing CLI" 2 "T1 T2" "x.." "T3"

###############################################################################
# No denial
###############################################################################

new_case ' ' ' ' ' ' ' '
read_call app/README.md > "$STUB/T2.calls"
run_implement
expect "no denial: exit status" "0" "$STATUS"
expect "no denial: every open task runs" "T1 T2 T3 T4" "$(started)"
expect "no denial: tasks stay ticked" "xxxx" "$(boxes)"
expect "no denial: no record is left" "0" "$(records)"
check "no denial: the agent report is printed as text" grep -Fxq "report for T4" "$TMP/run.out"
check "no denial: the JSON result was readable" \
  bash -c '! grep -Fq "No JSON result" "$1"' _ "$TMP/run.out"

new_case 'x' ' ' ' '
echo 1 > "$STUB/T2.exit"
run_implement
expect "failing CLI without a denial: exit status" "0" "$STATUS"
expect "failing CLI without a denial: the loop continues" "T2 T3" "$(started)"

###############################################################################
# Named task
###############################################################################

new_case
read_call a/.env > "$STUB/T2.calls"
run_implement T2
check "named task: exits non-zero" stopped
expect "named task: only that task starts" "T2" "$(started)"
expect "named task: tasks not run" "none" "$(not_run)"
expect "named task: the box is open again" "..." "$(boxes)"

new_case 'x' 'x' ' '
read_call a/.env > "$STUB/T2.calls"
run_implement T2
check "rerun of a ticked task: exits non-zero" stopped
expect "rerun of a ticked task: the tick is restored" "xx." "$(boxes)"

new_case
run_implement T2
expect "named task without a denial: exit status" "0" "$STATUS"
expect "named task without a denial: only it is ticked" ".x." "$(boxes)"
expect "named task without a denial: no record is left" "0" "$(records)"

###############################################################################
# Subagents and permissions.deny refusals
###############################################################################

new_case
read_call a/.env | in_subagent > "$STUB/T2.calls"
run_implement
assert_stops "subagent hook denial" 2 "T1 T2" "x.." "T3"

# The hook matches a shell entry only at the start, so nothing is recorded.
new_case
bash_call 'cd app && git push --force' > "$STUB/T2.calls"
cp "$STUB/T2.calls" "$STUB/T2.refused"
run_implement
check "permissions.deny: exits non-zero" stopped
check "permissions.deny: the hook stayed silent" [ ! -s "$STUB/hook.out" ]
expect "permissions.deny: no task after T2 starts" "T1 T2" "$(started)"
expect "permissions.deny: mapped to the list entry" "git push --force" "$(denied)"
expect "permissions.deny: T2 is open again" "x.." "$(boxes)"
expect "permissions.deny: record is kept" '{"entry":"git push --force"}' "$(recorded)"

new_case
bash_call 'cd app && git push --force' | in_subagent > "$STUB/T1.refused"
run_implement
check "subagent permissions.deny: exits non-zero" stopped
expect "subagent permissions.deny: no later task starts" "T1" "$(started)"
expect "subagent permissions.deny: mapped to the list entry" "git push --force" "$(denied)"

new_case
read_call app/other.txt > "$STUB/T1.refused"
run_implement
check "unmatched refusal: exits non-zero" stopped
expect "unmatched refusal: reports the refused call" "Read app/other.txt" "$(denied)"

###############################################################################
# Several entries
###############################################################################

new_case
{
  read_call keys/release.jks
  read_call a/.env
  read_call b/release.jks
  read_call b/.env
} > "$STUB/T2.calls"
run_implement
check "multiple entries: exits non-zero" stopped
expect "multiple entries: once each, first recorded first" "*.jks|.env" "$(denied)"
expect "multiple entries: record is deduplicated" \
  $'{"entry":"*.jks"}\n{"entry":".env"}' "$(recorded)"

new_case
{
  read_call a/.env
  bash_call 'cd app && git push --force'
  read_call b/.env
} > "$STUB/T1.refused"
read_call keys/release.jks > "$STUB/T1.calls"
run_implement
expect "result and record entries are merged" ".env|git push --force|*.jks" "$(denied)"

###############################################################################
# A record that cannot be created or written
###############################################################################

if [ "$(id -u)" -eq 0 ]; then
  echo "SKIP: running as root, permissions cannot make a file unwritable"
else
  new_case
  chmod a-w "$PROJECT/sddapp"
  run_implement
  chmod u+w "$PROJECT/sddapp"
  check "record cannot be created: exits non-zero" stopped
  expect "record cannot be created: no task starts" "" "$(started)"

  new_case
  echo 'chmod a-w "$SDD_DENIAL_RECORD"' > "$STUB/T1.before"
  run_implement
  check "unwritable record: exits non-zero" stopped
  expect "unwritable record: the next task is refused" "T1" "$(started)"
  check "unwritable record: says why" grep -Fq "missing or not writable" "$TMP/run.out"

  # The write fails during the task: the call stays denied, and the result
  # still stops the run.
  new_case
  echo 'chmod a-w "$SDD_DENIAL_RECORD"' > "$STUB/T1.before"
  read_call a/.env > "$STUB/T1.calls"
  cp "$STUB/T1.calls" "$STUB/T1.refused"
  run_implement
  check "failed write: the call is still denied" \
    grep -Fq '"permissionDecision":"deny"' "$STUB/hook.out"
  check "failed write: the hook reports it on stderr" \
    grep -Fq "cannot write the denial record" "$STUB/hook.err"
  check "failed write: exits non-zero" stopped
  expect "failed write: no later task starts" "T1" "$(started)"
  expect "failed write: reports the entry" ".env" "$(denied)"
fi

new_case
echo 'rm "$SDD_DENIAL_RECORD"' > "$STUB/T1.before"
run_implement
check "missing record: exits non-zero" stopped
expect "missing record: the next task is refused" "T1" "$(started)"

###############################################################################
# Missing jq
###############################################################################

# The system tools and the stub, without jq.
mkdir -p "$TMP/no-jq"
ln -s /bin/* /usr/bin/* "$TMP/no-jq/" 2>/dev/null || true
rm -f "$TMP/no-jq/jq" "$TMP/no-jq/claude"
cp "$TMP/bin/claude" "$TMP/no-jq/claude"
check "fixture PATH has no jq" \
  env PATH="$TMP/no-jq" "$BASH" -c '! command -v jq >/dev/null 2>&1'
for named in "" T2; do
  new_case
  # shellcheck disable=SC2086 # no argument for the loop mode
  RUN_PATH="$TMP/no-jq" run_implement $named
  label="missing jq${named:+ (named task)}"
  check "$label: exits non-zero" stopped
  expect "$label: no task starts" "" "$(started)"
  check "$label: asks for jq" grep -Fq "needs jq" "$TMP/run.out"
done

###############################################################################
# Run isolation
###############################################################################

new_case
OLD="$PROJECT/sddapp/.claude-denial-record.old.jsonl"
echo '{"entry":".env"}' > "$OLD"
SDD_DENIAL_RECORD="$OLD" run_implement
expect "earlier record: exit status" "0" "$STATUS"
expect "earlier record: every task runs" "T1 T2 T3" "$(started)"
expect "earlier record: left as it was" '{"entry":".env"}' "$(cat "$OLD")"
expect "earlier record: the new one is removed" "1" "$(records)"

new_case
read_call a/.env > "$STUB/T2.calls"
run_implement
rm "$STUB/T2.calls"
: > "$STUB/started"
run_implement
expect "run after a denied run: exit status" "0" "$STATUS"
expect "run after a denied run: resumes at the denied task" "T2 T3" "$(started)"
expect "run after a denied run: earlier record is kept" "1" "$(records)"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

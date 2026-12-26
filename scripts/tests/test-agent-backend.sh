#!/usr/bin/env bash
# Test agent backend selection and the critique same-family note.
# Everything runs against a copy of scripts/ under $TMPDIR with stub 'claude'
# and 'copilot' binaries, so the project's own sddapp/ is never read or written
# and no real agent CLI is reachable.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sdd-backend-test.XXXXXX")"
TMP="$(cd "$TMP" && pwd)"
PASS=0
FAIL=0

trap 'rm -rf "$TMP"' EXIT

fail() {
  echo "FAIL: $1" >&2
  FAIL=$((FAIL + 1))
}

pass() {
  echo "PASS: $1"
  PASS=$((PASS + 1))
}

###############################################################################
# Fixtures
###############################################################################

PROJ="$TMP/proj"
mkdir -p "$PROJ" "$TMP/tools" "$TMP/claude-bin" "$TMP/copilot-bin"
cp -R "$ROOT/scripts" "$PROJ/scripts"
# The CLI without its final 'main "$@"', so its functions can be called.
SOURCE="$PROJ/scripts/.sdd-source"
sed '$d' "$PROJ/scripts/sdd" > "$SOURCE"

# Only these tools are on PATH, which keeps any real agent CLI out of it.
for tool in cat cmp cp dirname git grep mkdir sed tr wc; do
  ln -s "$(command -v "$tool")" "$TMP/tools/$tool"
done
for cli in claude copilot; do
  printf '#!%s\nexit 0\n' "$BASH" > "$TMP/$cli-bin/$cli"
  chmod +x "$TMP/$cli-bin/$cli"
done

NONE="$TMP/tools"
ONLY_CLAUDE="$TMP/claude-bin:$TMP/tools"
ONLY_COPILOT="$TMP/copilot-bin:$TMP/tools"
BOTH="$TMP/claude-bin:$TMP/copilot-bin:$TMP/tools"

setup_user() {
  PATH="$NONE" "$BASH" "$PROJ/scripts/sdd" setup-user > "$TMP/setup.out" 2>&1 || {
    cat "$TMP/setup.out" >&2
    echo "FAIL: setup-user in the temporary project" >&2
    exit 1
  }
}

STATUS=0

# Calls a function of the CLI. <SDD_AGENT> 'unset' leaves the variable unset.
run_sdd() { # <SDD_AGENT> <PATH> <function> [args...]
  local agent="$1" path="$2"
  shift 2
  STATUS=0
  (
    if [ "$agent" = "unset" ]; then
      unset SDD_AGENT
    else
      export SDD_AGENT="$agent"
    fi
    PATH="$path" "$BASH" -c 'source "$1"; shift; "$@"' _ "$SOURCE" "$@"
  ) > "$TMP/out" 2> "$TMP/err" || STATUS=$?
}

report() { # <label>
  fail "$1 (status $STATUS, stdout: $(cat "$TMP/out"), stderr: $(cat "$TMP/err"))"
}

# Exit 0, stdout is exactly the backend, nothing on stderr.
assert_backend() { # <label> <backend> <SDD_AGENT> <PATH>
  run_sdd "$3" "$4" resolve_agent_backend
  if [ "$STATUS" -eq 0 ] && [ "$(cat "$TMP/out")" = "$2" ] && [ ! -s "$TMP/err" ]; then
    pass "$1"
  else
    report "$1"
  fi
}

# Exit 1, nothing on stdout, and stderr is exactly the one expected line.
assert_error() { # <label> <stderr> <SDD_AGENT> <PATH>
  run_sdd "$3" "$4" resolve_agent_backend
  if [ "$STATUS" -eq 1 ] && [ ! -s "$TMP/out" ] && [ "$(cat "$TMP/err")" = "$2" ]; then
    pass "$1"
  else
    report "$1"
  fi
}

# As assert_error, but the not-found line is followed by the manual protocol.
assert_not_found() { # <label> <first-line> <SDD_AGENT> <PATH>
  run_sdd "$3" "$4" resolve_agent_backend
  if [ "$STATUS" -eq 1 ] && [ ! -s "$TMP/out" ] \
     && [ "$(sed -n '1p' "$TMP/err")" = "$2" ] \
     && grep -Fq "Manual fallback protocol" "$TMP/err"; then
    pass "$1"
  else
    report "$1"
  fi
}

# Exit 0, nothing on stdout, and stderr is exactly the expected text.
assert_note() { # <label> <stderr> <reviewer-model> <executor-model> <backend>
  run_sdd unset "$NONE" critique_warn_same_family "$3" "$4" "$5"
  if [ "$STATUS" -eq 0 ] && [ ! -s "$TMP/out" ] && [ "$(cat "$TMP/err")" = "$2" ]; then
    pass "$1"
  else
    report "$1"
  fi
}

setup_user

###############################################################################
# Selection
###############################################################################

NOT_FOUND_AUTO="No agent CLI found: neither 'claude' nor 'copilot' is on PATH (SDD_AGENT=auto). See kit/sdd-usage.md for setup."
NOT_FOUND_CLAUDE="No agent CLI found: 'claude' is not on PATH (SDD_AGENT=claude). See kit/sdd-usage.md for setup."
NOT_FOUND_COPILOT="No agent CLI found: 'copilot' is not on PATH (SDD_AGENT=copilot). See kit/sdd-usage.md for setup."

for agent in unset auto; do
  assert_backend "$agent, both CLIs: claude" claude "$agent" "$BOTH"
  assert_backend "$agent, only claude: claude" claude "$agent" "$ONLY_CLAUDE"
  assert_backend "$agent, only copilot: copilot" copilot "$agent" "$ONLY_COPILOT"
  assert_not_found "$agent, neither CLI: not found" "$NOT_FOUND_AUTO" "$agent" "$NONE"
done

###############################################################################
# Explicit values
###############################################################################

assert_backend "explicit claude, present" claude claude "$BOTH"
assert_backend "explicit copilot, present" copilot copilot "$BOTH"
assert_not_found "explicit claude, missing: no fallback" "$NOT_FOUND_CLAUDE" claude "$ONLY_COPILOT"
assert_not_found "explicit copilot, missing: no fallback" "$NOT_FOUND_COPILOT" copilot "$ONLY_CLAUDE"
assert_error "unknown value" "Unknown SDD_AGENT 'gemini' (expected: claude|copilot|auto)." gemini "$BOTH"

###############################################################################
# Invalid Claude deny-list setup with a usable Copilot
###############################################################################

STALE="✗ The deny list is not applied for Claude Code yet, or its settings are out of date (sddapp/claude-settings.json). Run: ./scripts/sdd setup-user"
echo '{}' > "$PROJ/sddapp/claude-settings.json"
assert_backend "invalid claude setup: copilot itself is usable" copilot copilot "$BOTH"
for agent in unset auto claude; do
  assert_error "$agent, invalid claude setup: stops, no fallback" "$STALE" "$agent" "$BOTH"
done

###############################################################################
# Critique same-family note
###############################################################################

WARNING="  ⚠ reviewer and executor are both 'claude' models — correlated blind spots are more likely."
SUGGESTION="    ARIS's recommended configuration pairs different families. Set e.g.:
      SDD_MODEL_CRITIQUE=<a model from another family> ./scripts/sdd critique <spec>"

assert_note "same family on claude: one line" "$WARNING" opus sonnet claude
assert_note "same family on copilot: three lines" "$WARNING
$SUGGESTION" opus sonnet copilot
assert_note "unknown family: silent" "" auto auto copilot
assert_note "different families: silent" "" gpt-5 sonnet copilot

echo
echo "Agent backend tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

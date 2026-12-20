#!/usr/bin/env bash
# Test the alignment parsing and resolution helpers.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sdd-alignment-test.XXXXXX")"
PASS=0
FAIL=0

cleanup() {
  rm -f "$ROOT/scripts/.test-sdd-source"
  rm -rf "$ROOT/specs/features/hook-test"
  rm -rf "$ROOT/specs/features/hook-copilot"
  rm -rf "$ROOT/specs/features/hook-copilot-no-env"
  rm -rf "$ROOT/specs/features/other-hook"
  rm -rf "$TMP"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $1" >&2
  FAIL=$((FAIL + 1))
}

pass() {
  echo "PASS: $1"
  PASS=$((PASS + 1))
}

assert_file_contains() {
  local file="$1"
  local text="$2"
  local label="$3"
  if grep -Fq -- "$text" "$file"; then
    pass "$label"
  else
    fail "$label"
  fi
}

assert_file_not_contains() {
  local file="$1"
  local text="$2"
  local label="$3"
  if grep -Fq -- "$text" "$file"; then
    fail "$label"
  else
    pass "$label"
  fi
}

assert_line_present_once() {
  local file="$1"
  local text="$2"
  local label="$3"
  if [ "$(grep -Fxc -- "$text" "$file")" -eq 1 ]; then
    pass "$label"
  else
    fail "$label"
  fi
}

source "$ROOT/scripts/lib/alignment.sh"
source "$ROOT/scripts/lib/cli-messages.sh"

new_spec() {
  local file="$1"
  cat > "$file" <<'EOF'
---
status: ready
alignment: pending
---

# Test Spec

## 8. Open Decisions (Alignment)
EOF
}

# The helper must remain syntax-compatible with bash 3.2 and bash 5.
if bash -n "$ROOT/scripts/lib/alignment.sh" "$ROOT/scripts/tests/test-alignment.sh"; then
  pass "bash syntax check"
else
  fail "bash syntax check"
fi
if [ -z "${SDD_TEST_BASH_COMPAT:-}" ] && [ -x /bin/bash ]; then
  if bash -n "$ROOT/scripts/lib/alignment.sh" &&
     bash -n "$ROOT/scripts/tests/test-alignment.sh" &&
     SDD_TEST_BASH_COMPAT=1 /bin/bash "$ROOT/scripts/tests/test-alignment.sh" >/dev/null 2>&1; then
    pass "bash 3.2/bash 5 compatibility syntax check"
  else
    fail "bash 3.2/bash 5 compatibility syntax check"
  fi
fi

# Prefilled alignment answers are cleared only inside the Alignment section.
spec="$TMP/prefilled.md"
cat > "$spec" <<'EOF'
---
status: ready
alignment: pending
---

# Test Spec

## 8. Open Decisions (Alignment)
1. **Question:** Choose one.
    - [x] A) Alpha
    - [ ] B) Beta
    - [ ] C) Gamma
    - [ ] D) Delta
    - [x] Other: Custom value
    - **Answer:** Agent answer

<!--
- [x] A) This full comment line remains untouched
- [ ] Other: Comment text
- **Answer:** Comment answer
-->

## 9. Other Section
- [x] A) Outside alignment
- [ ] Other: Outside text
- **Answer:** Outside answer
EOF
cp "$spec" "$TMP/prefilled.before"
cleared="$(alignment_clear_answers "$spec")"
if [ "$cleared" -eq 4 ]; then
  pass "prefilled items are counted by changed lines"
else
  fail "prefilled items are counted by changed lines"
fi
assert_file_contains "$spec" "    - [ ] A) Alpha" "prefilled A checkbox cleared"
assert_file_contains "$spec" "    - [ ] Other:" "prefilled Other checkbox and text normalized"
assert_file_not_contains "$spec" "Custom value" "prefilled Other text removed"
assert_file_contains "$spec" "    - **Answer:**" "prefilled Answer text removed"
assert_file_contains "$spec" "- [x] A) This full comment line remains untouched" "full HTML comment line untouched"
assert_file_contains "$spec" "- [ ] Other: Outside text" "other section untouched"
assert_file_contains "$spec" "- [x] A) Outside alignment" "outside checkbox untouched"
assert_file_contains "$spec" "- **Answer:** Outside answer" "outside Answer untouched"
if cmp -s "$TMP/prefilled.before" "$spec"; then
  fail "prefilled spec is rewritten"
else
  pass "prefilled spec is rewritten"
fi

# A clean spec is byte-identical and emits a zero count.
clean="$TMP/clean.md"
cat > "$clean" <<'EOF'
## 8. Open Decisions (Alignment)
1. **Question:** Choose one.
    - [ ] A) Alpha
    - [ ] B) Beta
    - [ ] C) Gamma
    - [ ] D) Delta
    - [ ] Other:
    - **Answer:** 
EOF
cp "$clean" "$TMP/clean.before"
cleared="$(alignment_clear_answers "$clean")"
if [ "$cleared" -eq 0 ]; then
  pass "clean spec returns zero"
else
  fail "clean spec returns zero"
fi
if cmp -s "$TMP/clean.before" "$clean"; then
  pass "clean spec is byte-identical"
else
  fail "clean spec is byte-identical"
fi

# Inline HTML comments are masked, while answer syntax outside the comment is cleaned.
inline="$TMP/inline-comment.md"
cat > "$inline" <<'EOF'
## 8. Open Decisions (Alignment)
1. **Question:** Choose one.
    - [x] A) <!-- keep --> Alpha
    - [ ] B) Beta
    - [ ] C) Gamma
    - [ ] D) Delta
    - [ ] Other:
    - **Answer:** <!-- keep --> Agent answer
EOF
cleared="$(alignment_clear_answers "$inline")"
if [ "$cleared" -eq 2 ]; then
  pass "inline comment answer syntax is cleaned"
else
  fail "inline comment answer syntax is cleaned"
fi
assert_file_contains "$inline" "- [ ] A) <!-- keep --> Alpha" "inline comment checkbox unticked"
assert_file_contains "$inline" "- **Answer:**" "inline comment Answer text removed"

# Clearing leaves align-resolve unable to resolve and alignment pending.
cleared_spec="$TMP/align-resolve-cleared.md"
cat > "$cleared_spec" <<'EOF'
---
status: ready
alignment: pending
---

## 8. Open Decisions (Alignment)
1. **Question:** Choose one.
    - [ ] A) Alpha
    - [ ] B) Beta
    - [ ] C) Gamma
    - [ ] D) Delta
    - [ ] Other:
    - **Answer:** Agent answer
EOF
alignment_clear_answers "$cleared_spec" >/dev/null
cp "$cleared_spec" "$TMP/align-resolve-cleared.before"
if "$ROOT/scripts/sdd" align-resolve "$cleared_spec" >"$TMP/align-resolve-cleared.out" 2>&1; then
  fail "align-resolve refuses cleared spec"
else
  pass "align-resolve refuses cleared spec"
fi
assert_file_contains "$TMP/align-resolve-cleared.out" "Q1: no option selected" "cleared spec reports no option selected"
assert_file_contains "$cleared_spec" "alignment: pending" "cleared spec remains pending"
if cmp -s "$TMP/align-resolve-cleared.before" "$cleared_spec"; then
  pass "failed resolution on cleared spec is byte-identical"
else
  fail "failed resolution on cleared spec is byte-identical"
fi

# check_alignment_format accepts indentation and retains the existing warning.
format_valid="$TMP/format-valid.md"
new_spec "$format_valid"
cat >> "$format_valid" <<'EOF'
1. **Question:** Choose the implementation scope.
    - [ ] A) Unit only
    - [x] B) Unit and UI
    - [ ] C) UI only
    - [ ] D) No tests
    - [ ] Other:
    - **Answer:** 
EOF
sed '$d' "$ROOT/scripts/sdd" > "$ROOT/scripts/.test-sdd-source"
source "$ROOT/scripts/.test-sdd-source"
format_valid_out="$(check_alignment_format "$format_valid")"
if printf '%s\n' "$format_valid_out" | grep -Fq "Q1"; then
  fail "valid indented options have no format warning"
else
  pass "valid indented options have no format warning"
fi

format_wrong="$TMP/format-wrong.md"
new_spec "$format_wrong"
cat >> "$format_wrong" <<'EOF'
1. **Question:** Choose the implementation scope.
    - [ ] A) Unit only
    - [x] B) Unit and UI
    - [ ] D) No tests
    - [ ] Other:
    - **Answer:** 
EOF
format_wrong_out="$(check_alignment_format "$format_wrong")"
if printf '%s\n' "$format_wrong_out" | grep -Fq "Q1"; then
  pass "wrong indented option count keeps format warning"
else
  fail "wrong indented option count keeps format warning"
fi

# Valid single selection.
spec="$TMP/valid.md"
new_spec "$spec"
cat >> "$spec" <<'EOF'
1. **Question:** Choose the implementation scope.
    - [ ] A) Unit only
    - [x] B) Unit and UI
    - [ ] C) UI only
    - [ ] D) No tests
    - [ ] Other:
    - **Answer:** 
EOF
cp "$spec" "$TMP/valid.before"
if "$ROOT/scripts/sdd" align-resolve "$spec" >"$TMP/valid.out" 2>&1; then
  pass "valid selection resolves"
else
  fail "valid selection resolves"
fi
assert_file_contains "$spec" "- **Answer:** Unit and UI" "selected option copied to Answer"
assert_file_contains "$spec" "alignment: resolved" "valid selection sets alignment resolved"
assert_line_present_once "$spec" "    - [ ] A) Unit only" "indented A option preserved"
assert_line_present_once "$spec" "    - [x] B) Unit and UI" "indented selected option preserved"
assert_line_present_once "$spec" "    - [ ] C) UI only" "indented C option preserved"
assert_line_present_once "$spec" "    - [ ] D) No tests" "indented D option preserved"
assert_line_present_once "$spec" "    - [ ] Other:" "indented Other option preserved"

# Valid Other selection.
spec="$TMP/other.md"
new_spec "$spec"
cat >> "$spec" <<'EOF'
1. **Question:** Choose the test framework.
- [ ] A) XCTest
- [ ] B) Espresso
- [ ] C) Robolectric
- [ ] D) JUnit
- [x] Other: Kotest
- **Answer:** 
EOF
cp "$spec" "$TMP/other.before"
"$ROOT/scripts/sdd" align-resolve "$spec" >"$TMP/other.out" 2>&1
assert_file_contains "$spec" "- **Answer:** Kotest" "Other text copied to Answer"
assert_line_present_once "$spec" "- [ ] A) XCTest" "unindented A option preserved"
assert_line_present_once "$spec" "- [ ] B) Espresso" "unindented B option preserved"
assert_line_present_once "$spec" "- [ ] C) Robolectric" "unindented C option preserved"
assert_line_present_once "$spec" "- [ ] D) JUnit" "unindented D option preserved"
assert_line_present_once "$spec" "- [x] Other: Kotest" "unindented selected Other preserved"

# Invalid selections fail atomically and leave the spec byte-identical.
spec="$TMP/invalid.md"
new_spec "$spec"
cat >> "$spec" <<'EOF'
1. **Question:** Choose one.
    - [ ] A) Alpha
    - [ ] B) Beta
    - [ ] C) Gamma
    - [ ] D) Delta
    - [ ] Other:
    - **Answer:** 
2. **Question:** Choose multiple.
    - [x] A) Alpha
    - [x] B) Beta
    - [ ] C) Gamma
    - [ ] D) Delta
    - [ ] Other:
    - **Answer:** 
3. **Question:** Choose Other.
    - [ ] A) Alpha
    - [ ] B) Beta
    - [ ] C) Gamma
    - [ ] D) Delta
    - [x] Other:
    - **Answer:** 
EOF
cp "$spec" "$TMP/invalid.before"
if "$ROOT/scripts/sdd" align-resolve "$spec" >"$TMP/invalid.out" 2>&1; then
  fail "invalid selections fail"
else
  pass "invalid selections fail"
fi
if cmp -s "$TMP/invalid.before" "$spec"; then
  pass "failed resolution is byte-identical"
else
  fail "failed resolution is byte-identical"
fi
assert_file_contains "$spec" "alignment: pending" "failed resolution remains pending"
assert_file_contains "$TMP/invalid.out" "Q1: no option selected" "no selection reported"
assert_file_contains "$TMP/invalid.out" "Q2: more than one option selected" "multiple selections reported"
assert_file_contains "$TMP/invalid.out" "Q3: Other is selected but its text is empty" "empty Other reported"

# Legacy open-ended questions remain valid and are not rewritten.
spec="$TMP/legacy.md"
new_spec "$spec"
cat >> "$spec" <<'EOF'
1. **Question:** What approach should be used?
- **Answer:** Preserve the existing behavior.
EOF
"$ROOT/scripts/sdd" align-resolve "$spec" >"$TMP/legacy.out" 2>&1
assert_file_contains "$spec" "- **Answer:** Preserve the existing behavior." "legacy Answer retained"
assert_file_not_contains "$spec" "- [ ] A)" "legacy format remains open-ended"

# Mixed checkbox and legacy questions validate independently.
spec="$TMP/mixed.md"
new_spec "$spec"
cat >> "$spec" <<'EOF'
1. **Question:** Choose the implementation scope.
    - [ ] A) Unit only
    - [ ] B) Unit and UI
    - [x] C) UI only
    - [ ] D) No tests
    - [ ] Other:
    - **Answer:** 
2. **Question:** Describe the migration.
- **Answer:** Keep the old format during migration.
3. **Question:** Choose the delivery mode.
- [ ] A) Incremental
- [x] B) Coordinated
- [ ] C) Single phase
- [ ] D) Big bang
- [ ] Other:
- **Answer:** 
EOF
"$ROOT/scripts/sdd" align-resolve "$spec" >"$TMP/mixed.out" 2>&1
assert_file_contains "$spec" "- **Answer:** UI only" "mixed checkbox resolved"
assert_file_contains "$spec" "- **Answer:** Keep the old format during migration." "mixed legacy retained"
assert_file_contains "$spec" "- **Answer:** Coordinated" "mixed unindented checkbox resolved"

# The align cleanup hook is silent, always succeeds, and remains scoped.
hook="$ROOT/scripts/lib/align-clear-hook.sh"
if [ -x "$hook" ]; then
  pass "align hook script is executable"
else
  fail "align hook script is executable"
fi

hook_spec="$ROOT/specs/features/hook-test/spec.md"
mkdir -p "$(dirname "$hook_spec")"
cat > "$hook_spec" <<'EOF'
## 8. Open Decisions (Alignment)
- [x] A) Alpha
- [ ] Other: Custom
- **Answer:** Agent answer
## 9. Other
- [x] Outside
EOF

hook_output="$TMP/hook.out"
hook_error="$TMP/hook.err"
unset SDD_ALIGN_SPEC
if printf '{"tool_input":{"file_path":"%s"}}' "$hook_spec" |
  CLAUDE_PROJECT_DIR="$ROOT" "$hook" >"$hook_output" 2>"$hook_error"; then
  pass "Claude payload hook exits zero"
else
  fail "Claude payload hook exits zero"
fi
if [ ! -s "$hook_output" ] && [ ! -s "$hook_error" ]; then
  pass "Claude payload hook is silent"
else
  fail "Claude payload hook is silent"
fi
assert_file_contains "$hook_spec" "- [ ] A) Alpha" "Claude payload unticks checkbox"
assert_file_contains "$hook_spec" "- [ ] Other:" "Claude payload normalizes Other"
assert_file_contains "$hook_spec" "- **Answer:**" "Claude payload clears Answer"

copilot_spec="$ROOT/specs/features/hook-copilot/spec.md"
mkdir -p "$(dirname "$copilot_spec")"
cat > "$copilot_spec" <<'EOF'
## 8. Open Decisions (Alignment)
- [x] A) Alpha
- [x] Other: Copilot text
- **Answer:** Copilot answer
EOF
cp "$copilot_spec" "$TMP/copilot.before"
if printf '{"toolArgs":{"filePath":"%s","content":"ignored"}}' "$copilot_spec" |
 SDD_ALIGN_SPEC="$copilot_spec" CLAUDE_PROJECT_DIR="$ROOT" "$hook" >"$hook_output" 2>"$hook_error"; then
 pass "Copilot payload hook exits zero"
else
 fail "Copilot payload hook exits zero"
fi
if [ ! -s "$hook_output" ] && [ ! -s "$hook_error" ]; then
 pass "Copilot payload hook is silent"
else
 fail "Copilot payload hook is silent"
fi
assert_file_contains "$copilot_spec" "- [ ] A) Alpha" "Copilot payload unticks checkbox"
assert_file_contains "$copilot_spec" "- [ ] Other:" "Copilot payload normalizes Other"

unset SDD_ALIGN_SPEC
copilot_no_env="$ROOT/specs/features/hook-copilot-no-env/spec.md"
mkdir -p "$(dirname "$copilot_no_env")"
cat > "$copilot_no_env" <<'EOF'
## 8. Open Decisions (Alignment)
- [x] A) Alpha
- **Answer:** Must remain
EOF
cp "$copilot_no_env" "$TMP/copilot-no-env.before"
printf '{"toolArgs":{"filePath":"%s"}}' "$copilot_no_env" |
 CLAUDE_PROJECT_DIR="$ROOT" "$hook" >"$hook_output" 2>"$hook_error"
if cmp -s "$TMP/copilot-no-env.before" "$copilot_no_env"; then
 pass "Copilot payload without SDD_ALIGN_SPEC is ignored"
else
 fail "Copilot payload without SDD_ALIGN_SPEC is ignored"
fi

non_spec="$TMP/not-a-spec.txt"
printf '%s\n' "- [x] A) Keep" > "$non_spec"
if printf '{"tool_input":{"file_path":"%s"}}' "$non_spec" |
  CLAUDE_PROJECT_DIR="$ROOT" "$hook" >"$hook_output" 2>"$hook_error"; then
  pass "non-spec hook payload exits zero"
else
  fail "non-spec hook payload exits zero"
fi
assert_file_contains "$non_spec" "- [x] A) Keep" "non-spec path is unchanged"

other_spec="$ROOT/specs/features/other-hook/spec.md"
mkdir -p "$(dirname "$other_spec")"
cat > "$other_spec" <<'EOF'
## 8. Open Decisions (Alignment)
- [x] A) Alpha
- **Answer:** Must remain
EOF
printf '{"tool_input":{"file_path":"%s"}}' "$other_spec" |
  SDD_ALIGN_SPEC="$hook_spec" CLAUDE_PROJECT_DIR="$ROOT" "$hook" >"$hook_output" 2>"$hook_error"
assert_file_contains "$other_spec" "- [x] A) Alpha" "SDD_ALIGN_SPEC mismatch is ignored"

printf '{malformed' |
  CLAUDE_PROJECT_DIR="$ROOT" "$hook" >"$hook_output" 2>"$hook_error"
if [ "$?" -eq 0 ] && [ ! -s "$hook_output" ] && [ ! -s "$hook_error" ]; then
  pass "malformed hook JSON exits zero and is silent"
else
  fail "malformed hook JSON exits zero and is silent"
fi

plugin_hooks="$ROOT/sddapp/copilot-plugin/hooks.json"
if [ -f "$plugin_hooks" ] && grep -q '"postToolUse"' "$plugin_hooks" &&
   grep -Fq "align-clear-hook.sh" "$plugin_hooks"; then
  pass "Copilot plugin contains postToolUse alignment hook"
else
  fail "Copilot plugin contains postToolUse alignment hook"
fi

# sync-agents rebuilds the Copilot align agent without Claude-only hooks.
copilot_align="$ROOT/.github/agents/sdd-align.agent.md"
cp "$copilot_align" "$TMP/sdd-align.agent.before"
if "$ROOT/scripts/sdd" sync-agents >"$TMP/sync-agents.out" 2>&1; then
  pass "sync-agents regenerates Copilot agents"
else
  fail "sync-agents regenerates Copilot agents"
fi
if [ -f "$copilot_align" ] && ! grep -q '^hooks:' "$copilot_align"; then
  pass "generated Copilot align agent has no hooks key"
else
  fail "generated Copilot align agent has no hooks key"
fi
if cmp -s "$TMP/sdd-align.agent.before" "$copilot_align"; then
  pass "sync-agents leaves generated Copilot align agent otherwise unchanged"
else
  fail "sync-agents leaves generated Copilot align agent otherwise unchanged"
fi

echo
echo "Alignment tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

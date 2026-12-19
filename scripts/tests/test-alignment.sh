#!/usr/bin/env bash
# Test the alignment parsing and resolution helpers.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sdd-alignment-test.XXXXXX")"
PASS=0
FAIL=0

cleanup() {
  rm -f "$ROOT/scripts/.test-sdd-source"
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

echo
echo "Alignment tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

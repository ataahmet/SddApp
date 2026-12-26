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

# alignment_clean / alignment_is_clean fixtures.
assert_cleans_to() { # <input> <expected> <label>
  local work="$TMP/clean-work.md"
  cp "$1" "$work"
  if alignment_is_clean "$work"; then
    fail "$3: detected as not clean"
  else
    pass "$3: detected as not clean"
  fi
  if alignment_clean "$work" && cmp -s "$2" "$work"; then
    pass "$3: cleaned"
  else
    fail "$3: cleaned"
    diff "$2" "$work" >&2 || true
  fi
  if alignment_is_clean "$work" && alignment_clean "$work" && cmp -s "$2" "$work"; then
    pass "$3: idempotent"
  else
    fail "$3: idempotent"
  fi
}

# One leftover per case, so alignment_is_clean is checked against each kind.
assert_line_cleans_to() { # <line> <expected-line> <label>
  new_spec "$TMP/line.md"
  cp "$TMP/line.md" "$TMP/line.expected"
  printf '%s\n' "$1" >> "$TMP/line.md"
  printf '%s\n' "$2" >> "$TMP/line.expected"
  assert_cleans_to "$TMP/line.md" "$TMP/line.expected" "$3"
}

for letter in A B C D; do
  assert_line_cleans_to "    - [x] $letter) Option" "    - [ ] $letter) Option" "marked option $letter"
done
assert_line_cleans_to "- [X] A) Option" "- [ ] A) Option" "capital X mark"
assert_line_cleans_to "- [x] Other:" "- [ ] Other:" "marked Other"
assert_line_cleans_to "- [x] Other: Kotest" "- [ ] Other:" "marked Other with text"
assert_line_cleans_to "- [ ] Other: Kotest" "- [ ] Other:" "unmarked Other with text"
assert_line_cleans_to "- **Answer:** Unit only" "- **Answer:**" "single-line answer"
for tag in "(Recommended)" "[preferred]" "(SUGGESTED)" "[Best]"; do
  assert_line_cleans_to "- [ ] A) Option $tag" "- [ ] A) Option" "trailing tag $tag"
done
assert_line_cleans_to "- [ ] B) (best) Option" "- [ ] B) Option" "leading tag"
assert_line_cleans_to "- [ ] C) One (recommended) two" "- [ ] C) One two" "middle tag"
assert_line_cleans_to "- [x] D) (Recommended)" "- [ ] D) " "tag that empties an option"

# A tag that empties an option is then reported by the format warning.
new_spec "$TMP/emptied.md"
cat >> "$TMP/emptied.md" <<'EOF'
1. **Question:** Choose one.
- [ ] A) Alpha
- [ ] B) Beta
- [ ] C) Gamma
- [ ] D) (Recommended)
- [ ] Other:
- **Answer:**
EOF
alignment_clean "$TMP/emptied.md"
check_alignment_format "$TMP/emptied.md" > "$TMP/emptied.out"
assert_file_contains "$TMP/emptied.out" "Q1" "emptied option is reported by the format warning"

# Multi-line text, boundaries and content that must survive.
cat > "$TMP/multi.md" <<'EOF'
# Spec (recommended)
- [x] A) Outside the section (best)
- **Answer:** outside before

## 9. Open Decisions (Alignment)
<!-- Format:
- [x] B) Commented (recommended)
- **Answer:** commented
## commented heading
-->
<!-- - [x] C) Single-line comment (best) -->
1. **Question:** Is the (default) recommended?
- **Answer:** before the options
  and its continuation
- [x] A) Keep (default) value
- [ ] B) The recommended way
      wrapped (Recommended)
- [ ] C) Quote `<!--` in text
- [ ] D) Literal `[x]` mark
- **Answer:** between the options
- [x] Other: first line
  second line

  second paragraph
- **Answer:** first paragraph
  still the first
- a bullet inside the answer

second answer paragraph

2. **Question:** Next? <!-- note -->
- **Answer:** text <!-- keep me -->
3. **Question:** Last?
- **Answer:** text
<!-- trailing comment -->
Note after the comment.

## 10. Deviations
- [x] A) Outside after (recommended)
- **Answer:** outside after
EOF
cat > "$TMP/multi.expected" <<'EOF'
# Spec (recommended)
- [x] A) Outside the section (best)
- **Answer:** outside before

## 9. Open Decisions (Alignment)
<!-- Format:
- [x] B) Commented (recommended)
- **Answer:** commented
## commented heading
-->
<!-- - [x] C) Single-line comment (best) -->
1. **Question:** Is the (default) recommended?
- **Answer:**
- [ ] A) Keep (default) value
- [ ] B) The recommended way
      wrapped
- [ ] C) Quote `<!--` in text
- [ ] D) Literal `[x]` mark
- **Answer:**
- [ ] Other:

- **Answer:**


2. **Question:** Next? <!-- note -->
- **Answer:** <!-- keep me -->
3. **Question:** Last?
- **Answer:**
<!-- trailing comment -->
Note after the comment.

## 10. Deviations
- [x] A) Outside after (recommended)
- **Answer:** outside after
EOF
assert_cleans_to "$TMP/multi.md" "$TMP/multi.expected" "multi-line section"

# CRLF endings and a missing final newline are kept.
printf '## Open Decisions (Alignment)\r\n- [x] A) Alpha\r\n- **Answer:** Alpha\r\nmore' > "$TMP/crlf.md"
printf '## Open Decisions (Alignment)\r\n- [ ] A) Alpha\r\n- **Answer:**\r\n' > "$TMP/crlf.expected"
assert_cleans_to "$TMP/crlf.md" "$TMP/crlf.expected" "CRLF with removed last line"
printf '## Open Decisions (Alignment)\n- [x] A) Alpha' > "$TMP/nonl.md"
printf '## Open Decisions (Alignment)\n- [ ] A) Alpha' > "$TMP/nonl.expected"
assert_cleans_to "$TMP/nonl.md" "$TMP/nonl.expected" "no final newline"

# Clean input is left unwritten, including a marker followed only by spaces.
new_spec "$TMP/clean.md"
printf -- '- [ ] A) Alpha\n- [ ] Other:  \n- **Answer:** \n\n' >> "$TMP/clean.md"
cp "$TMP/clean.md" "$TMP/clean.before"
touch -t 200001010000 "$TMP/clean.md"
touch -t 200101010000 "$TMP/clean.reference"
if alignment_is_clean "$TMP/clean.md" && alignment_clean "$TMP/clean.md" &&
   cmp -s "$TMP/clean.before" "$TMP/clean.md" &&
   [ "$TMP/clean.reference" -nt "$TMP/clean.md" ]; then
  pass "clean input is left unwritten"
else
  fail "clean input is left unwritten"
fi

new_spec "$TMP/mode.md"
echo "- [x] A) Alpha" >> "$TMP/mode.md"
chmod 640 "$TMP/mode.md"
if alignment_clean "$TMP/mode.md" && [ "$(ls -l "$TMP/mode.md" | cut -c1-10)" = "-rw-r-----" ]; then
  pass "file mode preserved"
else
  fail "file mode preserved"
fi

mkdir "$TMP/write-fail"
new_spec "$TMP/write-fail/spec.md"
echo "- [x] A) Alpha" >> "$TMP/write-fail/spec.md"
cp "$TMP/write-fail/spec.md" "$TMP/write-fail.before"
if (mv() { return 1; }; alignment_clean "$TMP/write-fail/spec.md"); then
  fail "write failure returns non-zero"
else
  pass "write failure returns non-zero"
fi
if cmp -s "$TMP/write-fail.before" "$TMP/write-fail/spec.md" &&
   [ "$(ls -A "$TMP/write-fail")" = "spec.md" ]; then
  pass "write failure leaves the original and no temp file"
else
  fail "write failure leaves the original and no temp file"
fi

# alignment_hook_target
mkdir "$TMP/hook" "$TMP/hook/sub"
: > "$TMP/hook/spec.md"
: > "$TMP/hook/other.md"
ln -s "$TMP/hook/spec.md" "$TMP/hook/link.md"
assert_target() { # <expected: yes|no> <SDD_ALIGN_SPEC> <written-path> <label>
  local got=no
  if (ROOT="$TMP/hook"; SDD_ALIGN_SPEC="$2"; alignment_hook_target "$3"); then
    got=yes
  fi
  if [ "$got" = "$1" ]; then
    pass "$4"
  else
    fail "$4"
  fi
}
assert_target no "" "$TMP/hook/spec.md" "hook target: variable empty"
if (unset SDD_ALIGN_SPEC; alignment_hook_target "$TMP/hook/spec.md"); then
  fail "hook target: variable unset"
else
  pass "hook target: variable unset"
fi
assert_target no "$TMP/hook/spec.md" "$TMP/hook/other.md" "hook target: other path"
assert_target yes "$TMP/hook/spec.md" "$TMP/hook/spec.md" "hook target: matching path"
assert_target yes "$TMP/hook/spec.md" "" "hook target: empty path"
assert_target yes "$TMP/hook/spec.md" "sub/../spec.md" "hook target: relative path"
assert_target yes "$TMP/hook/spec.md" "$TMP/hook/link.md" "hook target: symlink"

echo
echo "Alignment tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

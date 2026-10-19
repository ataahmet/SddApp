#!/usr/bin/env bash
# Frontmatter classification helpers for `sdd sync-rules`.
#
# rules_parse_frontmatter <file> sets:
#   RULE_CLASSIFICATION: always | conditional | unparseable | error
#   RULE_PATTERNS:       parsed conditional patterns, in source order
#   RULE_REASON:         reason for an unparseable frontmatter block
#
# Unparseable frontmatter is a successful classification so callers can warn
# and safely generate an always-loaded instruction. Unsupported comma patterns
# are errors: they print the source file and offending pattern, and return 1.
rules_parse_frontmatter() {
  local file="$1"
  local tmp record tab
  RULE_CLASSIFICATION="always"
  RULE_PATTERNS=()
  RULE_REASON=""
  tab="$(printf '\t')"
  tmp="$(mktemp "${TMPDIR:-/tmp}/sdd-rules.XXXXXX")" || return 1

  if ! awk '
    function trim(s) {
      sub(/^[ ]+/, "", s)
      sub(/[ ]+$/, "", s)
      return s
    }
    function strip_comment(s,    q, i, c) {
      q = ""
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if ((c == "\"" || c == "\047") && (i == 1 || substr(s, i - 1, 1) != "\\")) {
          if (q == "") q = c
          else if (q == c) q = ""
        } else if (c == "#" && q == "" && i > 1 && substr(s, i - 1, 1) == " ") {
          return substr(s, 1, i - 1)
        }
      }
      return s
    }
    function append_pattern(item, commas_are_invalid,    q, i, c, value) {
      item = trim(item)
      if (item == "") {
        reason = "empty paths item"
        return
      }
      if (index(item, "\t") > 0) {
        reason = "tab indentation or tab in paths value"
        return
      }

      q = substr(item, 1, 1)
      if (q == "\"" || q == "\047") {
        if (length(item) < 2 || substr(item, length(item), 1) != q) {
          reason = "unbalanced quotes in paths value"
          return
        }
        value = substr(item, 2, length(item) - 2)
        for (i = 1; i <= length(value); i++) {
          c = substr(value, i, 1)
          if (c == "\\" && i < length(value) && substr(value, i + 1, 1) == q) {
            reason = "escaped quotes are not supported in paths"
            return
          }
          if (c == q) {
            reason = "unexpected quote in paths value"
            return
          }
        }
        item = value
      } else if (item ~ /["\047]/) {
        reason = "unbalanced quotes in paths value"
        return
      }

      item = trim(item)
      if (item == "") {
        reason = "empty paths item"
        return
      }
      if (commas_are_invalid && index(item, ",") > 0) {
        error_pattern = item
        return
      }
      if (item ~ /\{[^}]*,[^}]*\}/) {
        error_pattern = item
        return
      }
      patterns[++pattern_count] = item
    }
    function split_items(value, commas_are_invalid,    start, i, c, q, braces) {
      start = 1
      q = ""
      braces = 0
      for (i = 1; i <= length(value); i++) {
        c = substr(value, i, 1)
        if ((c == "\"" || c == "\047") && (i == 1 || substr(value, i - 1, 1) != "\\")) {
          if (q == "") q = c
          else if (q == c) q = ""
        } else if (q == "") {
          if (c == "{") braces++
          else if (c == "}" && braces > 0) braces--
          else if (c == "," && braces == 0) {
            append_pattern(substr(value, start, i - start), commas_are_invalid)
            if (reason != "" || error_pattern != "") return
            start = i + 1
          }
        }
      }
      if (q != "") {
        reason = "unbalanced quotes in paths value"
        return
      }
      append_pattern(substr(value, start), commas_are_invalid)
    }
    function classify_paths(first_line, last_line,    line, value, i, n, close_pos, inside, stripped, saw_item, q, c, wrapped, brackets) {
      line = fm[first_line]
      if (line ~ /\t/) {
        reason = "tab indentation is not supported"
        return
      }
      sub(/^[ ]*paths[ ]*:[ ]*/, "", line)
      value = trim(strip_comment(line))

      if (value == "") {
        saw_item = 0
        for (i = first_line + 1; i < last_line; i++) {
          line = fm[i]
          if (line ~ /^[ ]*$/ || line ~ /^[ ]*#/) continue
          if (line ~ /^\t/ || line ~ /^[ ]*\t/) {
            reason = "tab indentation is not supported"
            return
          }
          stripped = strip_comment(line)
          if (stripped ~ /^[ ]*-[ ]*/) {
            sub(/^[ ]*-[ ]*/, "", stripped)
            append_pattern(stripped, 1)
            saw_item = 1
            if (reason != "" || error_pattern != "") return
          } else {
            break
          }
        }
        if (!saw_item) reason = "empty paths block list"
        return
      }

      if (substr(value, 1, 1) == "[") {
        close_pos = 0
        q = ""
        brackets = 1
        n = length(value)
        for (i = 2; i <= n; i++) {
          c = substr(value, i, 1)
          if ((c == "\"" || c == "\047") && (i == 1 || substr(value, i - 1, 1) != "\\")) {
            if (q == "") q = c
            else if (q == c) q = ""
          } else if (q == "") {
            if (c == "[") brackets++
            else if (c == "]") {
              brackets--
              if (brackets == 0) {
                close_pos = i
                break
              }
            }
          }
        }
        if (close_pos == 0) {
          reason = "unbalanced flow list"
          return
        }
        if (trim(substr(value, close_pos + 1)) != "") {
          reason = "invalid content after flow list"
          return
        }
        inside = substr(value, 2, close_pos - 2)
        if (trim(inside) == "") {
          reason = "empty paths flow list"
          return
        }
        split_items(inside, 1)
        return
      }
      if (substr(value, 1, 1) == "]") {
        reason = "unbalanced flow list"
        return
      }

      # A quoted whole scalar is still the supported comma-separated form.
      q = substr(value, 1, 1)
      if (q == "\"" || q == "\047") {
        wrapped = 1
        for (i = 2; i <= length(value); i++) {
          if (substr(value, i, 1) == q && substr(value, i - 1, 1) != "\\") {
            if (i != length(value)) wrapped = 0
            break
          }
        }
        if (wrapped && substr(value, length(value), 1) == q) {
          value = substr(value, 2, length(value) - 2)
        }
      }
      split_items(value, 0)
    }
    BEGIN {
      opened = 0
      closed = 0
      fm_count = 0
      pattern_count = 0
    }
    {
      line = $0
      sub(/\r$/, "", line)
      if (NR == 1) sub("^\357\273\277", "", line)
      if (NR == 1) {
        if (line != "---") {
          print "A"
          exit
        }
        opened = 1
        next
      }
      if (!closed && line == "---") {
        closed = 1
        next
      }
      if (!closed) fm[++fm_count] = line
    }
    END {
      if (!opened) exit
      if (!closed) {
        print "U\tno closing ---"
        exit
      }

      paths_line = 0
      paths_count = 0
      for (i = 1; i <= fm_count; i++) {
        if (fm[i] ~ /^[ \t]*paths[ \t]*:/) {
          paths_line = i
          paths_count++
        }
      }
      if (paths_count > 1) {
        print "U\tduplicate paths key"
        exit
      }
      if (paths_count == 0) {
        print "A"
        exit
      }

      classify_paths(paths_line, fm_count + 1)
      if (reason != "") {
        print "U\t" reason
        exit
      }
      if (error_pattern != "") {
        print "E\t" error_pattern
        exit
      }
      if (pattern_count == 0) {
        print "U\tempty paths value"
        exit
      }
      print "C"
      for (i = 1; i <= pattern_count; i++) print "P\t" patterns[i]
    }
  ' "$file" > "$tmp"; then
    RULE_CLASSIFICATION="error"
    rm -f "$tmp"
    echo "rules: unable to parse '$file'" >&2
    return 1
  fi

  while IFS= read -r record || [ -n "$record" ]; do
    case "$record" in
      A) RULE_CLASSIFICATION="always" ;;
      C) RULE_CLASSIFICATION="conditional" ;;
      U"$tab"*)
        RULE_CLASSIFICATION="unparseable"
        RULE_REASON="${record#U"$tab"}"
        ;;
      E"$tab"*)
        RULE_CLASSIFICATION="error"
        RULE_REASON="${record#E"$tab"}"
        echo "rules: '$file': unsupported comma in pattern '$RULE_REASON'" >&2
        rm -f "$tmp"
        return 1
        ;;
      P"$tab"*) RULE_PATTERNS+=("${record#P"$tab"}") ;;
    esac
  done < "$tmp"
  rm -f "$tmp"
  return 0
}

# Generates the instruction body without a YAML frontmatter block, preserving any
# literal '---' text that appears later in the file as content.
rules_body() {
  local file="$1"
  awk '
    NR == 1 && /^---[[:space:]]*$/ { infm = 1; next }
    infm && /^---[[:space:]]*$/ { infm = 0; started = 1; next }
    started || !infm { print }
  ' "$file"
}

rules_apply_to_from_patterns() {
  local out=""
  local i
  for i in "$@"; do
    out="${out:+$out,}$i"
  done
  printf '%s' "$out"
}

# Writes a generated instruction file into the staging directory, never into the
# live tree until every source file has been validated.
rules_write_generated() { # <src> <dst> <apply_to> <stage_dir>
  local src="$1" dst="$2" apply_to="$3" stage_dir="$4"
  local rel="${src#${ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/}}"
  local rel_short="${rel#./}"
  local body
  # When the source path is already relative to the repo root, use it directly.
  if [ -n "$rel_short" ] && [ "$rel_short" != "$rel" ]; then
    rel="$rel_short"
  fi

  {
    echo "---"
    echo "applyTo: \"$apply_to\""
    echo "---"
    echo "<!-- GENERATED by ./scripts/sdd sync-rules from .claude/rules/${rel#./} — do not edit -->"
    rules_body "$src"
  } > "$stage_dir/$dst"
}

cmd_sync_rules() {
  local root src_dir dst_dir stage_dir
  root="${ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  src_dir="$root/.claude/rules"
  dst_dir="$root/.github/instructions"

  [ -d "$src_dir" ] || { echo "nothing to sync"; return 0; }

  local -a sources=() planned_sources=() planned_dests=() errors=()
  while IFS= read -r src; do
    sources+=("$src")
  done < <(find "$src_dir" -type f -name '*.md' -print | LC_ALL=C sort)

  if [ "${#sources[@]}" -eq 0 ]; then
    echo "nothing to sync"
    return 0
  fi

  stage_dir="$(mktemp -d "${TMPDIR:-/tmp}/sdd-sync-rules.XXXXXX")"
  local src rel dest_name dest apply_to reason reason_file source_rel i j

  for src in "${sources[@]}"; do
    rel="${src#$src_dir/}"
    dest_name="${rel//\//-}"
    dest_name="${dest_name%.md}.instructions.md"
    dst_dir="${dst_dir}"

    for i in "${!planned_dests[@]}"; do
      if [ "${planned_dests[$i]}" = "$dest_name" ]; then
        errors+=("${src#$root/} collides with ${planned_sources[$i]#$root/} → .github/instructions/$dest_name")
      fi
    done
    planned_sources+=("$src")
    planned_dests+=("$dest_name")

    if ! rules_parse_frontmatter "$src"; then
      errors+=("failed to classify $src")
      continue
    fi

    case "${RULE_CLASSIFICATION:-always}" in
      always)
        apply_to="**"
        ;;
      unparseable)
        echo "Warning: $src has unparseable frontmatter (${RULE_REASON:-unknown reason}); treating it as an always rule (applyTo: \"**\")." >&2
        apply_to="**"
        ;;
      conditional)
        apply_to="$(rules_apply_to_from_patterns "${RULE_PATTERNS[@]}")"
        ;;
      *)
        apply_to="**"
        ;;
    esac

    if [ -e "$root/.github/instructions/$dest_name" ] && ! grep -qF "GENERATED by ./scripts/sdd sync-rules from .claude/rules/${rel} — do not edit" "$root/.github/instructions/$dest_name" 2>/dev/null; then
      errors+=("$src would overwrite hand-written .github/instructions/$dest_name")
      continue
    fi

    mkdir -p "$stage_dir"
    {
      echo "---"
      echo "applyTo: \"$apply_to\""
      echo "---"
      echo "<!-- GENERATED by ./scripts/sdd sync-rules from .claude/rules/${rel} — do not edit -->"
      rules_body "$src"
    } > "$stage_dir/$dest_name"
  done

  if [ "${#errors[@]}" -gt 0 ]; then
    printf '%s\n' "${errors[@]}" >&2
    rm -rf "$stage_dir"
    return 1
  fi

  mkdir -p "$dst_dir"
  # Remove stale generated files whose source no longer exists, but never touch
  # hand-written files without the GENERATED marker.
  for dest in "$dst_dir"/*.instructions.md; do
    [ -f "$dest" ] || continue
    if ! grep -qF "GENERATED by ./scripts/sdd sync-rules" "$dest" 2>/dev/null; then
      continue
    fi
    source_rel="$(sed -n 's|.*from \(.*\) — do not edit -->.*|\1|p' "$dest" | head -n 1)"
    if [ -n "$source_rel" ] && [ ! -f "$root/$source_rel" ]; then
      rm -f "$dest"
    fi
  done

  for dest in "$stage_dir"/*.instructions.md; do
    [ -f "$dest" ] || continue
    mv "$dest" "$dst_dir/$(basename "$dest")"
  done
  rm -rf "$stage_dir"
  return 0
}

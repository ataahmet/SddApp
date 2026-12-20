#!/usr/bin/env bash
# alignment.sh — parse and resolve alignment questions in spec Markdown.
# This file is bash 3.2-compatible: it deliberately avoids associative arrays
# and other bash-4+ features.

# Clear answers pre-filled by an alignment agent.  Questions and all other
# sections remain unchanged.  The return value is 0 on success; the number of
# cleared items is printed to stdout.
alignment_clear_answers() { # <file>
  local spec="$1"
  local tmp count_file count

  [ -f "$spec" ] || return 1
  [ -r "$spec" ] || return 1

  tmp="$spec.tmp.$$"
  count_file="$spec.count.$$"
  rm -f "$tmp" "$count_file"

  if ! awk -v count_file="$count_file" '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function mask_inline(s, a) {
      a=s
      while (match(a, /<!--[^>]*-->/)) {
        m=""
        for (i=1; i<RSTART; i++) m=m substr(a,i,1)
        for (i=RSTART; i<RSTART+RLENGTH; i++) m=m " "
        for (i=RSTART+RLENGTH; i<=length(a); i++) m=m substr(a,i,1)
        a=m
      }
      return a
    }
    BEGIN { insec=0; incomment=0; count=0 }
    /^#{1,6}[[:space:]].*Open Decisions \(Alignment\)/ {
      insec=1
      print
      next
    }
    insec && /^#{1,6}[[:space:]]/ {
      insec=0
      print
      next
    }
    !insec { print; next }
    insec {
      line=$0

      if (incomment) {
        if (line ~ /-->/) {
          sub(/^.*-->/, "", line)
          if (trim(line)=="" || line ~ /^[[:space:]]*$/) {
            print $0
            incomment=0
            next
          }
          incomment=0
          $0=line
        } else {
          print $0
          next
        }
      }

      if (line ~ /^[[:space:]]*<!--/ && line !~ /-->/) {
        print $0
        incomment=1
        next
      }

      masked=mask_inline(line)
      changed=0

      if (masked ~ /^[[:space:]]*-[[:space:]]+\[[xX]\][[:space:]]+[A-D][)][[:space:]]/) {
        sub(/\[[xX]\]/, "[ ]", line)
        count++
        changed=1
      }

      if (masked ~ /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+Other:[[:space:]]*/) {
        other=masked
        sub(/^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+Other:[[:space:]]*/, "", other)

        mark_line=masked
        sub(/^[[:space:]]*-[[:space:]]+\[/, "", mark_line)
        mark=substr(mark_line,1,1)
        if (mark=="x" || mark=="X") {
          sub(/\[[xX]\]/, "[ ]", line)
          count++
        }

        original=masked
        sub(/^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+Other:[[:space:]]*/, "", original)
        if (trim(other)!="" && trim(original)!="") {
          indent=line
          sub(/-.*/, "", indent)
          line=indent "- [ ] Other:"
          count++
        }
      }

      if (masked ~ /\*\*Answer:\*\*/) {
        answer=masked
        sub(/^.*\*\*Answer:\*\*/, "", answer)
        if (trim(answer)!="") {
          sub(/\*\*Answer:\*\*.*$/, "**Answer:**", line)
          count++
        }
      }

      print line
    }
    END { print count > count_file }
  ' "$spec" > "$tmp"; then
    rm -f "$tmp" "$count_file"
    return 1
  fi

  if [ ! -f "$count_file" ]; then
    rm -f "$tmp"
    return 1
  fi
  count="$(cat "$count_file")"
  rm -f "$count_file"

  if [ "$count" -gt 0 ]; then
    if ! mv "$tmp" "$spec"; then
      rm -f "$tmp"
      return 1
    fi
  else
    rm -f "$tmp"
  fi

  printf '%s\n' "$count"
  return 0
}

# Return 0 when exactly one checkbox option is selected.  Print a validation
# reason on stderr for the caller.
alignment_validate_checkbox() { # <file> <question-number>
  local spec="$1"
  local number="$2"
  awk -v target="$number" '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    BEGIN { insec=0; question=0; inquestion=0 }
    /^#{1,6}[[:space:]].*Open Decisions \(Alignment\)/ { insec=1; next }
    insec && /^#{1,6}[[:space:]]/ { insec=0 }
    insec {
      if ($0 ~ /\*\*Question:\*\*/) {
        question++
        inquestion=(question==target)
        next
      }
      if (!inquestion) next
      if (/^#{1,6}[[:space:]]/) inquestion=0
      if (inquestion && /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+[A-D][)][[:space:]]+/) {
        line=$0
        sub(/^[[:space:]]*-[[:space:]]+\[/, "", line)
        mark=substr(line,1,1)
        if (mark=="x" || mark=="X") selected++
        next
      }
      if (inquestion && /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+Other:[[:space:]]*/) {
        line=$0
        sub(/^[[:space:]]*-[[:space:]]+\[/, "", line)
        mark=substr(line,1,1)
        if (mark=="x" || mark=="X") {
          selected++
          other=1
          sub(/^.[[:space:]]*\][[:space:]]*Other:[[:space:]]*/, "", line)
          other_text=trim(line)
        }
      }
    }
    END {
      if (selected==0) exit 10
      if (selected>1) exit 11
      if (other && other_text=="") exit 12
      exit 0
    }
  ' "$spec"
}

# Print alignment counts in the existing key=value format.
alignment_check() { # <file>
  local spec="$1"
  awk '
    function trim(s){ gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    BEGIN { insec=0; quest=0; answ=0; empty=0; miss=""; incmt=0 }
    /^#{1,6}[[:space:]].*Open Decisions \(Alignment\)/ { insec=1; next }
    insec && /^#{1,6}[[:space:]]/ { insec=0 }
    insec {
      line=$0
      if (incmt) { if (line ~ /-->/) incmt=0; next }
      if (line ~ /<!--/ && line !~ /-->/) { incmt=1; next }
      gsub(/<!--.*-->/,"",line)
      if (line ~ /\*\*Question:\*\*/) {
        quest++
        q=line
        sub(/.*\*\*Question:\*\*/,"",q)
        lastq=trim(q)
        incheckbox=0
        next
      }
      if (line ~ /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+[A-D][)]/) incheckbox=1
      if (line ~ /\*\*Answer:\*\*/) {
        answ++
        a=line
        sub(/.*\*\*Answer:\*\*/,"",a)
        a=trim(a)
        if (incheckbox) {
          if (a=="") next
        } else if (a=="") {
          empty++
          miss=miss (miss=="" ? ("# " answ) : lastq)
        }
      }
    }
    END {
      printf "QUEST=%d ANSW=%d EMPTY=%d\n", quest, answ, empty
      if (empty>0) printf "MISS=%s\n", miss
    }
  ' "$spec"
}

# Print one invalid line for each unresolved checkbox or legacy question.
# Returns 0 when every question is resolved, 1 otherwise.
alignment_validate() { # <file>
  local spec="$1"
  local count=0
  local invalid=0
  local -a invalid_lines
  invalid_lines=()

  count="$(awk '
    /^#{1,6}[[:space:]].*Open Decisions \(Alignment\)/ { insec=1; next }
    insec && /^#{1,6}[[:space:]]/ { insec=0 }
    insec && /\*\*Question:\*\*/ { count++ }
    END { print count+0 }
  ' "$spec")"

  local i
  i=1
  while [ "$i" -le "$count" ]; do
    reason=""
    checkbox="$(awk -v target="$i" '
      function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
      BEGIN { insec=0; question=0; inquestion=0; checkbox=0 }
      /^#{1,6}[[:space:]].*Open Decisions \(Alignment\)/ { insec=1; next }
      insec && /^#{1,6}[[:space:]]/ { insec=0 }
      insec {
        if ($0 ~ /\*\*Question:\*\*/) {
          question++
          inquestion=(question==target)
          next
        }
        if (!inquestion) next
        if (/^#{1,6}[[:space:]]/) inquestion=0
        if (inquestion && /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+[A-D][)][[:space:]]+/) checkbox=1
        if (inquestion && /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+Other:[[:space:]]*/) checkbox=1
      }
      END { print checkbox?1:0 }
    ' "$spec")"

    if [ "$checkbox" -eq 0 ]; then
      answer="$(
        awk -v target="$i" '
          function trim(s){ gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
          BEGIN { insec=0; question=0; inquestion=0 }
          /^#{1,6}[[:space:]].*Open Decisions \(Alignment\)/ { insec=1; next }
          insec && /^#{1,6}[[:space:]]/ { insec=0 }
          insec {
            if ($0 ~ /\*\*Question:\*\*/) { question++; inquestion=(question==target); next }
            if (!inquestion) next
            if (/^#{1,6}[[:space:]]/) inquestion=0
            if (inquestion && /\*\*Answer:\*\*/) {
              a=$0
              sub(/.*\*\*Answer:\*\*/,"",a)
              print trim(a)
              exit
            }
          }
        ' "$spec"
      )"
      [ -n "$answer" ] || reason="no option selected"
    else
      if alignment_validate_checkbox "$spec" "$i"; then
        status=0
      else
        status=$?
      fi
      case "$status" in
        10) reason="no option selected" ;;
        11) reason="more than one option selected" ;;
        12) reason="Other is selected but its text is empty" ;;
        *) [ "$status" -eq 0 ] || reason="no option selected" ;;
      esac
    fi

    if [ -n "$reason" ]; then
      invalid=$((invalid + 1))
      invalid_lines+=("Q$i: $reason")
    fi
    i=$((i + 1))
  done

  if [ "$invalid" -gt 0 ]; then
    echo "✗ $invalid alignment question(s) are not resolved:"
    i=0
    while [ "$i" -lt "${#invalid_lines[@]}" ]; do
      echo "${invalid_lines[$i]}"
      i=$((i + 1))
    done
    return 1
  fi
  return 0
}

# Copy one selected option (or Other text) into every existing Answer line.
# Writes only after full validation succeeds.
alignment_resolve() { # <file>
  local spec="$1"

  alignment_validate "$spec" || return 1

  local tmp="$spec.tmp"
  rm -f "$tmp"
  awk '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    BEGIN {
      insec=0
      question=0
      inquestion=0
      checkbox=0
      selected=""
    }
    /^#{1,6}[[:space:]].*Open Decisions \(Alignment\)/ {
      insec=1
      print
      next
    }
    insec && /^#{1,6}[[:space:]]/ {
      insec=0
      print
      next
    }
    insec {
      if ($0 ~ /\*\*Question:\*\*/) {
        question++
        inquestion=1
        checkbox=0
        selected=""
        print
        next
      }
      if (inquestion && /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+[A-D][)][[:space:]]+/) {
        checkbox=1
        line=$0
        sub(/^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+[A-D][)][[:space:]]*/, "", line)
        mark_line=$0
        sub(/^[[:space:]]*-[[:space:]]+\[/, "", mark_line)
        mark=substr(mark_line,1,1)
        if (mark=="x" || mark=="X") selected=trim(line)
        print
        next
      }
      if (inquestion && /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+Other:[[:space:]]*/) {
        checkbox=1
        line=$0
        sub(/^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]*Other:[[:space:]]*/, "", line)
        mark_line=$0
        sub(/^[[:space:]]*-[[:space:]]+\[/, "", mark_line)
        mark=substr(mark_line,1,1)
        if (mark=="x" || mark=="X") selected=trim(line)
        print
        next
      }
      if (inquestion && /\*\*Answer:\*\*/) {
        if (checkbox) {
          line=$0
          sub(/\*\*Answer:\*\*.*$/, "**Answer:** " selected, line)
          print line
        } else {
          print
        }
        inquestion=0
        next
      }
    }
    { print }
  ' "$spec" > "$tmp" || { rm -f "$tmp"; return 1; }

  mv "$tmp" "$spec" || { rm -f "$tmp"; return 1; }
  return 0
}

#!/usr/bin/env bash
# alignment.sh — parse and resolve alignment questions in spec Markdown.
# This file is bash 3.2-compatible: it deliberately avoids associative arrays
# and other bash-4+ features.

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

# Print the spec with every selection mark, Other text, answer and preference
# tag removed from the Alignment section. Read-only.
_alignment_clean_render() { # <file>
  local spec="$1"
  local nonl=0
  [ -z "$(tail -c 1 "$spec" 2>/dev/null)" ] || nonl=1
  # LC_ALL=C keeps awk byte-exact, whatever the spec contains.
  LC_ALL=C awk -v nonl="$nonl" '
    # Blank out inline code (same length), so a quoted "<!--" opens no comment.
    function mask(s,   fill, i) {
      while (match(s, /`[^`]*`/)) {
        fill=""
        for (i=0; i<RLENGTH; i++) fill=fill "_"
        s=substr(s,1,RSTART-1) fill substr(s,RSTART+RLENGTH)
      }
      return s
    }
    # Split s into seg[1..n]; isc[] marks comments, opens an unclosed one.
    function split_comments(s,   m, pos, k, e, len) {
      m=mask(s); n=0; opens=0; pos=1
      while (pos <= length(s)) {
        k=index(substr(m,pos), "<!--")
        if (!k) { seg[++n]=substr(s,pos); isc[n]=0; break }
        if (k > 1) { seg[++n]=substr(s,pos,k-1); isc[n]=0; pos+=k-1 }
        e=index(substr(m,pos+4), "-->")
        if (!e) { seg[++n]=substr(s,pos); isc[n]=1; opens=1; break }
        len=e+6
        seg[++n]=substr(s,pos,len); isc[n]=1; pos+=len
      }
    }
    function visible(   i, out) {
      out=""
      for (i=1; i<=n; i++) if (!isc[i]) out=out seg[i]
      return out
    }
    # Clear the mark of a leading checkbox only, never a "[x]" in the text.
    function unmark(s) {
      if (!match(s, /^[[:space:]]*-[[:space:]]+\[[xX]\]/)) return s
      return substr(s,1,RLENGTH-2) " ]" substr(s,RLENGTH+1)
    }
    function strip_tags(body,   before, after) {
      while (match(tolower(body), /\([[:space:]]*(recommended|preferred|suggested|best)[[:space:]]*\)|\[[[:space:]]*(recommended|preferred|suggested|best)[[:space:]]*\]/)) {
        before=substr(body,1,RSTART-1)
        after=substr(body,RSTART+RLENGTH)
        if (before ~ /^[[:space:]]*$/) sub(/^[[:space:]]+/, "", after)
        else sub(/[[:space:]]+$/, "", before)
        body=before after
      }
      return body
    }
    # Strip tags outside comments, leaving the first skip characters alone.
    function untag(skip,   i, out) {
      out=""
      for (i=1; i<=n; i++) {
        if (isc[i]) out=out seg[i]
        else if (i==1) out=out substr(seg[i],1,skip) strip_tags(substr(seg[i],skip+1))
        else out=out strip_tags(seg[i])
      }
      return out
    }
    # Drop the text after marker, keeping any comments that follow it.
    function truncate(line, marker,   i, j, k, head, rest, kept, text) {
      head=""
      for (i=1; i<=n; i++) {
        k=isc[i] ? 0 : index(seg[i], marker)
        if (k) break
        head=head seg[i]
      }
      if (i > n) return line
      head=head substr(seg[i], 1, k+length(marker)-1)
      rest=substr(seg[i], k+length(marker))
      text=(rest !~ /^[[:space:]]*$/)
      kept=""
      for (j=i+1; j<=n; j++) {
        if (isc[j]) kept=kept " " seg[j]
        else if (seg[j] !~ /^[[:space:]]*$/) text=1
      }
      return text ? head kept : line
    }
    function emit(s) {
      if (have) printf "%s\n", pending
      pending=s cr; have=1; lastnr=NR
    }
    {
      line=$0; cr=""
      if (sub(/\r$/, "", line)) cr="\r"
    }
    insec && incmt {
      k=index(line, "-->")
      if (k) { split_comments(substr(line,k+3)); incmt=opens }
      emit(line); next
    }
    line ~ /^#{1,6}[[:space:]].*Open Decisions \(Alignment\)/ {
      insec=1; incmt=0; cont=""; emit(line); next
    }
    insec && line ~ /^#{1,6}[[:space:]]/ { insec=0 }
    !insec { emit(line); next }
    {
      split_comments(line)
      text=visible()
      comment=0
      for (i=1; i<=n; i++) if (isc[i]) comment=1
      if (opens) incmt=1

      if (index(text, "**Question:**")) {
        cont=""
      } else if (match(text, /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+[A-D][)][[:space:]]*/)) {
        skip=RLENGTH
        seg[1]=unmark(seg[1])
        line=untag(skip)
        cont="option"
      } else if (text ~ /^[[:space:]]*-[[:space:]]+\[[ xX]\][[:space:]]+Other:/) {
        seg[1]=unmark(seg[1])
        line=truncate(unmark(line), "Other:")
        cont="other"
      } else if (index(text, "**Answer:**")) {
        line=truncate(line, "**Answer:**")
        cont="answer"
      } else if (line ~ /^[[:space:]]*$/) {
        # A blank line ends an option, but not an answer or an Other text.
        if (cont=="option") cont=""
      } else if (cont=="option") {
        if (text ~ /^[[:space:]]*-[[:space:]]+\[[ xX]\]/) cont=""
        else line=untag(0)
        if (comment) cont=""
      } else if (cont != "") {
        if (cont=="other" && text ~ /^[[:space:]]*-[[:space:]]+\[[ xX]\]/) cont=""
        else if (!comment) next
        else {
          # Continuation text in front of a comment goes; the comment stays.
          if (!isc[1] && seg[1] !~ /^[[:space:]]*$/) {
            line=""
            for (i=2; i<=n; i++) line=line seg[i]
          }
          cont=""
        }
      }
      emit(line)
    }
    END {
      if (have) {
        printf "%s", pending
        if (!(nonl && lastnr==NR)) printf "\n"
      }
    }
  ' "$spec"
}

# Return 0 when alignment_clean would change nothing. Read-only.
alignment_is_clean() { # <file>
  local spec="$1"
  [ -f "$spec" ] && [ -r "$spec" ] || return 1
  _alignment_clean_render "$spec" | cmp -s - "$spec"
}

# Remove LLM-written selections, answers and preference tags from the spec.
# Writes only when the content changes; the original survives any failure.
alignment_clean() { # <file>
  local spec="$1"
  local tmp

  alignment_is_clean "$spec" && return 0

  tmp="$(mktemp "$(dirname "$spec")/.alignment-clean.XXXXXX")" || return 1
  cp -p "$spec" "$tmp" &&
    _alignment_clean_render "$spec" > "$tmp" &&
    mv "$tmp" "$spec" || { rm -f "$tmp"; return 1; }
  return 0
}

# Return 0 when a write to <written-path> puts the spec under alignment in
# scope for cleanup. Relative paths are resolved against ROOT.
alignment_hook_target() { # <written-path>
  local path="${1:-}"

  [ -n "${SDD_ALIGN_SPEC:-}" ] || return 1
  [ -n "$path" ] || return 0
  case "$path" in
    /*) ;;
    *) path="$ROOT/$path" ;;
  esac
  [ "$path" -ef "$SDD_ALIGN_SPEC" ]
}

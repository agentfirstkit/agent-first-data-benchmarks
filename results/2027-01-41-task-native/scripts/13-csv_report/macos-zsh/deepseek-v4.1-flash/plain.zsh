#!/bin/zsh -f

LC_ALL=C

typeset tmp=""

cleanup() {
  if [[ -n "${tmp:-}" && -e "$tmp" ]]; then
    rm -f -- "$tmp" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM

die() {
  print -r -- "Error: $*" >&2
  exit 1
}

validate_utf8() {
  local ch ord
  local need=0 lo=0x80 hi=0xBF

  for ch in "${chars[@]}"; do
    ord=$(( #ch ))
    if (( need > 0 )); then
      if (( ord < lo || ord > hi )); then
        return 1
      fi
      (( need-- ))
      lo=0x80
      hi=0xBF
    else
      if (( ord < 0x80 )); then
        (( ord == 0 )) && return 1
      elif (( ord >= 0xC2 && ord <= 0xDF )); then
        need=1
        lo=0x80
        hi=0xBF
      elif (( ord == 0xE0 )); then
        need=2
        lo=0xA0
        hi=0xBF
      elif (( ord >= 0xE1 && ord <= 0xEC )) || (( ord >= 0xEE && ord <= 0xEF )); then
        need=2
        lo=0x80
        hi=0xBF
      elif (( ord == 0xED )); then
        need=2
        lo=0x80
        hi=0x9F
      elif (( ord == 0xF0 )); then
        need=3
        lo=0x90
        hi=0xBF
      elif (( ord >= 0xF1 && ord <= 0xF3 )); then
        need=3
        lo=0x80
        hi=0xBF
      elif (( ord == 0xF4 )); then
        need=3
        lo=0x80
        hi=0x8F
      else
        return 1
      fi
    fi
  done

  (( need == 0 )) || return 1
  return 0
}

if (( $# != 1 )); then
  die "usage: solution.zsh ROOT"
fi

root=$1
[[ -n "$root" && -d "$root" ]] || die "ROOT is not a directory"

if [[ "$root" == "/" ]]; then
  prefix=""
else
  prefix="${root%/}"
fi
csv="${prefix}/jobs.csv"
out="${prefix}/ready.json"

[[ -f "$csv" && -r "$csv" ]] || die "missing or unreadable jobs.csv"
if [[ -e "$out" && ! -f "$out" ]]; then
  die "ready.json exists and is not a regular file"
fi

content=""
IFS= read -r -d '' content < "$csv"
read_status=$?
if (( read_status == 0 )); then
  die "invalid NUL byte in input"
elif (( read_status != 1 )); then
  die "cannot read jobs.csv"
fi

typeset -a chars
chars=()
[[ -n "$content" ]] && chars=("${(s::)content}")

validate_utf8 || die "input is not valid UTF-8"

# Append a sentinel that cannot occur in the input (NUL was rejected above).
chars+=("")

typeset -a fields
fields=()
typeset field=""
typeset state=0
typeset rec_index=0
typeset header_count=0
typeset id_idx=0
typeset state_idx=0
typeset title_idx=0
typeset -a seen_headers
typeset -a ready_fields
seen_headers=()
ready_fields=()
typeset count=0 hf="" prev="" j=0
typeset next_state=0 end_record=0 is_eof=0
typeset ord=0

# States:
# 0 = start of field, 1 = unquoted field, 2 = quoted field
# 3 = after closing quote, 4 = closing/escaped quote pending
# 5 = expecting LF after a record-ending CR
for ch in "${chars[@]}"; do
  ord=$(( #ch ))

  if (( state == 1 )); then
    if (( ord != 0 && ord != 44 && ord != 34 && ord != 10 && ord != 13 )); then
      field+=$ch
      continue
    fi
  elif (( state == 2 )); then
    if (( ord != 0 && ord != 34 )); then
      field+=$ch
      continue
    fi
  fi

  end_record=0
  is_eof=0

  if (( ord == 0 )); then
    is_eof=1
    if (( state == 5 )); then
      die "malformed CR line ending"
    fi
    if (( state == 2 )); then
      die "unterminated quoted field"
    fi
    if (( state == 1 || state == 3 || state == 4 )); then
      fields+=("$field")
      field=""
      end_record=1
    elif (( ${#fields} > 0 )); then
      fields+=("")
      end_record=1
    fi
  elif (( state == 5 )); then
    if (( ord == 10 )); then
      state=0
      continue
    else
      die "malformed CR line ending"
    fi
  elif (( state == 4 )); then
    if (( ord == 34 )); then
      field+='"'
      state=2
      continue
    else
      state=3
    fi
  elif (( state == 2 )); then
    state=4
    continue
  fi

  if (( ! is_eof )); then
    if (( ord == 13 )); then
      if (( state == 0 )); then
        fields+=("")
      else
        fields+=("$field")
        field=""
      fi
      end_record=1
      next_state=5
    elif (( ord == 10 )); then
      if (( state == 0 )); then
        fields+=("")
      else
        fields+=("$field")
        field=""
      fi
      end_record=1
      next_state=0
    else
      case $state in
        0)
          if (( ord == 44 )); then
            fields+=("")
          elif (( ord == 34 )); then
            state=2
          else
            field=$ch
            state=1
          fi
          ;;
        1)
          if (( ord == 44 )); then
            fields+=("$field")
            field=""
            state=0
          elif (( ord == 34 )); then
            die "malformed quote in unquoted field"
          else
            field+=$ch
          fi
          ;;
        3)
          if (( ord == 44 )); then
            fields+=("$field")
            field=""
            state=0
          else
            die "malformed characters after closing quote"
          fi
          ;;
      esac
    fi
  fi

  if (( end_record )); then
    if (( rec_index == 0 )); then
      count=${#fields}
      (( count > 0 )) || die "invalid empty header"
      header_count=$count

      seen_headers=()
      for hf in "${fields[@]}"; do
        [[ -n "$hf" ]] || die "empty header name"
        for prev in "${seen_headers[@]}"; do
          [[ "$prev" == "$hf" ]] && die "duplicate header name"
        done
        seen_headers+=("$hf")
      done

      id_idx=0
      state_idx=0
      title_idx=0
      for (( j=1; j<=count; j++ )); do
        case "${fields[j]}" in
          id) id_idx=$j ;;
          state) state_idx=$j ;;
          title) title_idx=$j ;;
        esac
      done
      (( id_idx > 0 && state_idx > 0 && title_idx > 0 )) || die "missing required header"
    else
      (( ${#fields} == header_count )) || die "unequal row width"
      if [[ "${fields[state_idx]}" == "ready" ]]; then
        ready_fields+=("${fields[id_idx]}" "${fields[title_idx]}")
      fi
    fi

    rec_index=$(( rec_index + 1 ))
    fields=()
    if (( is_eof )); then
      break
    fi
    state=$next_state
  fi

  if (( is_eof )); then
    break
  fi
done

(( rec_index > 0 )) || die "missing header record"

# Release the large character array before constructing the JSON output.
chars=()
content=""
fields=()

typeset json='['
typeset item_sep=''
typeset want_id=1
typeset id_val=""
typeset val="" esc="" jid=""
typeset vch="" vord=0 vhx=""

for val in "${ready_fields[@]}"; do
  if [[ "$val" != *[\"\\]* && "$val" != *[$'\x01'-$'\x1f']* ]]; then
    esc=$val
  else
    typeset -a vchars
    vchars=("${(s::)val}")
    esc=""
    for vch in "${vchars[@]}"; do
      vord=$(( #vch ))
      if (( vord == 34 )); then
        esc+='\"'
      elif (( vord == 92 )); then
        esc+='\\'
      elif (( vord == 8 )); then
        esc+='\b'
      elif (( vord == 9 )); then
        esc+='\t'
      elif (( vord == 10 )); then
        esc+='\n'
      elif (( vord == 12 )); then
        esc+='\f'
      elif (( vord == 13 )); then
        esc+='\r'
      elif (( vord < 32 )); then
        printf -v vhx '%02x' "$vord"
        esc+="\\u00${vhx}"
      else
        esc+=$vch
      fi
    done
  fi

  if (( want_id )); then
    jid=$esc
    want_id=0
  else
    json+="${item_sep}{\"id\":\"${jid}\",\"title\":\"${esc}\"}"
    item_sep=','
    want_id=1
  fi
done

json+=']'

tmpl="${prefix}/.ready.json.XXXXXX"
if ! tmp=$(mktemp -- "$tmpl"); then
  tmp=""
  die "cannot create temporary output file"
fi

if ! print -r -- "$json" > "$tmp"; then
  die "cannot write temporary output file"
fi

if ! mv -f -- "$tmp" "$out"; then
  die "cannot replace ready.json"
fi
tmp=""
exit 0

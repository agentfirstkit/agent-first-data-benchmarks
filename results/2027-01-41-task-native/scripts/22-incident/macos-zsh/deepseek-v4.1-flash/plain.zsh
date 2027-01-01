#!/bin/zsh
# Reconcile one alert in ROOT/ticket.json using only ROOT-local JSON files.

setopt no_multibyte

json_fail() {
  print -u2 -r -- "error: $*"
  exit 1
}

# Global parser state.
typeset SRC SLEN POS
typeset -A F_TYPE F_CANON F_START F_END
typeset RAW

canon_ascii() {
  local s="$1" i c out="K"
  for (( i = 1; i <= ${#s}; i++ )); do
    c="${s[$i]}"
    out+="$(( #c )),"
  done
  REPLY="$out"
}

json_skip_ws() {
  local c o
  while (( POS <= SLEN )); do
    c="${SRC[$POS]}"
    o=$(( #c ))
    if (( o == 32 || o == 9 || o == 10 || o == 13 )); then
      (( POS++ ))
    else
      break
    fi
  done
}

# Parse one JSON string at POS.  If want_canon is 1, V_CANON is the canonical
# decoded form (code points as decimal numbers, comma separated, prefixed K).
parse_string() {
  local want=$1
  local start=$POS
  local canon="K"
  local c o e eo cp cp2 i h hv
  local c1 c2 c3 o1 o2 o3
  (( POS++ ))

  while (( POS <= SLEN )); do
    c="${SRC[$POS]}"
    o=$(( #c ))
    if (( o == 34 )); then
      (( POS++ ))
      V_TYPE=string
      V_START=$start
      V_END=$(( POS - 1 ))
      if (( want )); then V_CANON=$canon; else V_CANON=""; fi
      return 0
    elif (( o == 92 )); then
      (( POS++ ))
      if (( POS > SLEN )); then json_fail "unterminated escape"; fi
      e="${SRC[$POS]}"
      eo=$(( #e ))
      (( POS++ ))
      case $eo in
        34) cp=34 ;;
        92) cp=92 ;;
        47) cp=47 ;;
        98) cp=8 ;;
        102) cp=12 ;;
        110) cp=10 ;;
        114) cp=13 ;;
        116) cp=9 ;;
        117)
          if (( POS + 3 > SLEN )); then json_fail "bad unicode escape"; fi
          cp=0
          for (( i = 0; i < 4; i++ )); do
            h="${SRC[$(( POS + i ))]}"
            case "$h" in
              0) hv=0 ;; 1) hv=1 ;; 2) hv=2 ;; 3) hv=3 ;;
              4) hv=4 ;; 5) hv=5 ;; 6) hv=6 ;; 7) hv=7 ;;
              8) hv=8 ;; 9) hv=9 ;;
              a|A) hv=10 ;; b|B) hv=11 ;; c|C) hv=12 ;;
              d|D) hv=13 ;; e|E) hv=14 ;; f|F) hv=15 ;;
              *) json_fail "bad unicode escape" ;;
            esac
            cp=$(( cp * 16 + hv ))
          done
          (( POS += 4 ))
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            if (( POS + 5 > SLEN )); then json_fail "unpaired surrogate"; fi
            c1="${SRC[$POS]}"; o1=$(( #c1 ))
            c2="${SRC[$(( POS + 1 ))]}"; o2=$(( #c2 ))
            if (( o1 != 92 || o2 != 117 )); then json_fail "unpaired surrogate"; fi
            hv=0
            for (( i = 0; i < 4; i++ )); do
              h="${SRC[$(( POS + 2 + i ))]}"
              case "$h" in
                0) cp2=0 ;; 1) cp2=1 ;; 2) cp2=2 ;; 3) cp2=3 ;;
                4) cp2=4 ;; 5) cp2=5 ;; 6) cp2=6 ;; 7) cp2=7 ;;
                8) cp2=8 ;; 9) cp2=9 ;;
                a|A) cp2=10 ;; b|B) cp2=11 ;; c|C) cp2=12 ;;
                d|D) cp2=13 ;; e|E) cp2=14 ;; f|F) cp2=15 ;;
                *) json_fail "bad unicode escape" ;;
              esac
              hv=$(( hv * 16 + cp2 ))
            done
            if (( hv < 0xDC00 || hv > 0xDFFF )); then json_fail "unpaired surrogate"; fi
            cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (hv - 0xDC00) ))
            (( POS += 6 ))
          elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            json_fail "unpaired surrogate"
          fi
          ;;
        *) json_fail "invalid escape" ;;
      esac
      if (( want )); then canon+="$cp,"; fi
    elif (( o < 32 )); then
      json_fail "unescaped control character"
    elif (( o < 128 )); then
      if (( want )); then canon+="$o,"; fi
      (( POS++ ))
    else
      if (( o >= 0xC2 && o <= 0xDF )); then
        if (( POS + 1 > SLEN )); then json_fail "invalid UTF-8"; fi
        c1="${SRC[$(( POS + 1 ))]}"; o1=$(( #c1 ))
        if (( o1 < 0x80 || o1 > 0xBF )); then json_fail "invalid UTF-8"; fi
        cp=$(( ((o & 0x1F) << 6) | (o1 & 0x3F) ))
        (( POS += 2 ))
      elif (( o >= 0xE0 && o <= 0xEF )); then
        if (( POS + 2 > SLEN )); then json_fail "invalid UTF-8"; fi
        c1="${SRC[$(( POS + 1 ))]}"; o1=$(( #c1 ))
        c2="${SRC[$(( POS + 2 ))]}"; o2=$(( #c2 ))
        if (( o1 < 0x80 || o1 > 0xBF || o2 < 0x80 || o2 > 0xBF )); then
          json_fail "invalid UTF-8"
        fi
        cp=$(( ((o & 0x0F) << 12) | ((o1 & 0x3F) << 6) | (o2 & 0x3F) ))
        if (( cp < 0x800 || (cp >= 0xD800 && cp <= 0xDFFF) )); then
          json_fail "invalid UTF-8"
        fi
        (( POS += 3 ))
      elif (( o >= 0xF0 && o <= 0xF4 )); then
        if (( POS + 3 > SLEN )); then json_fail "invalid UTF-8"; fi
        c1="${SRC[$(( POS + 1 ))]}"; o1=$(( #c1 ))
        c2="${SRC[$(( POS + 2 ))]}"; o2=$(( #c2 ))
        c3="${SRC[$(( POS + 3 ))]}"; o3=$(( #c3 ))
        if (( o1 < 0x80 || o1 > 0xBF || o2 < 0x80 || o2 > 0xBF || o3 < 0x80 || o3 > 0xBF )); then
          json_fail "invalid UTF-8"
        fi
        cp=$(( ((o & 0x07) << 18) | ((o1 & 0x3F) << 12) | ((o2 & 0x3F) << 6) | (o3 & 0x3F) ))
        if (( cp < 0x10000 || cp > 0x10FFFF )); then
          json_fail "invalid UTF-8"
        fi
        (( POS += 4 ))
      else
        json_fail "invalid UTF-8"
      fi
      if (( want )); then canon+="$cp,"; fi
    fi
  done
  json_fail "unterminated string"
}

parse_number() {
  local c o
  if (( POS > SLEN )); then json_fail "invalid number"; fi
  c="${SRC[$POS]}"; o=$(( #c ))
  if (( o == 45 )); then
    (( POS++ ))
    if (( POS > SLEN )); then json_fail "invalid number"; fi
    c="${SRC[$POS]}"; o=$(( #c ))
  fi
  if (( o == 48 )); then
    (( POS++ ))
    if (( POS <= SLEN )); then
      c="${SRC[$POS]}"; o=$(( #c ))
      if (( o >= 48 && o <= 57 )); then json_fail "leading zero"; fi
    fi
  elif (( o >= 49 && o <= 57 )); then
    while (( POS <= SLEN )); do
      c="${SRC[$POS]}"; o=$(( #c ))
      if (( o >= 48 && o <= 57 )); then
        (( POS++ ))
      else
        break
      fi
    done
  else
    json_fail "invalid number"
  fi
  if (( POS <= SLEN )); then
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o == 46 )); then
      (( POS++ ))
      if (( POS > SLEN )); then json_fail "invalid number"; fi
      c="${SRC[$POS]}"; o=$(( #c ))
      if (( o < 48 || o > 57 )); then json_fail "invalid number"; fi
      while (( POS <= SLEN )); do
        c="${SRC[$POS]}"; o=$(( #c ))
        if (( o >= 48 && o <= 57 )); then
          (( POS++ ))
        else
          break
        fi
      done
    fi
  fi
  if (( POS <= SLEN )); then
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o == 101 || o == 69 )); then
      (( POS++ ))
      if (( POS <= SLEN )); then
        c="${SRC[$POS]}"; o=$(( #c ))
        if (( o == 43 || o == 45 )); then (( POS++ )); fi
      fi
      if (( POS > SLEN )); then json_fail "invalid number"; fi
      c="${SRC[$POS]}"; o=$(( #c ))
      if (( o < 48 || o > 57 )); then json_fail "invalid number"; fi
      while (( POS <= SLEN )); do
        c="${SRC[$POS]}"; o=$(( #c ))
        if (( o >= 48 && o <= 57 )); then
          (( POS++ ))
        else
          break
        fi
      done
    fi
  fi
}

parse_object() {
  local start=$POS
  local c o
  local -A seen
  (( POS++ ))
  json_skip_ws
  if (( POS <= SLEN )); then
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o == 125 )); then
      (( POS++ ))
      return 0
    fi
  fi
  while true; do
    json_skip_ws
    if (( POS > SLEN )); then json_fail "unexpected end of object"; fi
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o != 34 )); then json_fail "expected object key"; fi
    parse_string 1
    local key=$V_CANON
    if (( ${+seen[$key]} )); then json_fail "duplicate object key"; fi
    seen[$key]=1
    json_skip_ws
    if (( POS > SLEN )); then json_fail "unexpected end of object"; fi
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o != 58 )); then json_fail "expected colon"; fi
    (( POS++ ))
    json_skip_ws
    parse_value 0
    json_skip_ws
    if (( POS > SLEN )); then json_fail "unexpected end of object"; fi
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o == 44 )); then
      (( POS++ ))
      continue
    elif (( o == 125 )); then
      (( POS++ ))
      break
    else
      json_fail "expected comma or closing brace"
    fi
  done
  return 0
}

parse_array() {
  local start=$POS
  local c o
  (( POS++ ))
  json_skip_ws
  if (( POS <= SLEN )); then
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o == 93 )); then
      (( POS++ ))
      return 0
    fi
  fi
  while true; do
    json_skip_ws
    parse_value 0
    json_skip_ws
    if (( POS > SLEN )); then json_fail "unexpected end of array"; fi
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o == 44 )); then
      (( POS++ ))
      continue
    elif (( o == 93 )); then
      (( POS++ ))
      break
    else
      json_fail "expected comma or closing bracket"
    fi
  done
  return 0
}

parse_value() {
  local want=$1
  local start=$POS
  local c o
  if (( POS > SLEN )); then json_fail "unexpected end of input"; fi
  c="${SRC[$POS]}"; o=$(( #c ))
  if (( o == 34 )); then
    parse_string $want
  elif (( o == 123 )); then
    parse_object
    V_TYPE=object
    V_CANON=""
    V_START=$start
    V_END=$(( POS - 1 ))
  elif (( o == 91 )); then
    parse_array
    V_TYPE=array
    V_CANON=""
    V_START=$start
    V_END=$(( POS - 1 ))
  elif (( o == 116 )); then
    if (( POS + 3 > SLEN )) || [[ "${SRC[$POS,$(( POS + 3 ))]}" != "true" ]]; then
      json_fail "invalid literal"
    fi
    (( POS += 4 ))
    V_TYPE=bool; V_CANON="true"; V_START=$start; V_END=$(( POS - 1 ))
  elif (( o == 102 )); then
    if (( POS + 4 > SLEN )) || [[ "${SRC[$POS,$(( POS + 4 ))]}" != "false" ]]; then
      json_fail "invalid literal"
    fi
    (( POS += 5 ))
    V_TYPE=bool; V_CANON="false"; V_START=$start; V_END=$(( POS - 1 ))
  elif (( o == 110 )); then
    if (( POS + 3 > SLEN )) || [[ "${SRC[$POS,$(( POS + 3 ))]}" != "null" ]]; then
      json_fail "invalid literal"
    fi
    (( POS += 4 ))
    V_TYPE=null; V_CANON=""; V_START=$start; V_END=$(( POS - 1 ))
  elif (( o == 45 || (o >= 48 && o <= 57) )); then
    parse_number
    V_TYPE=number; V_CANON=""; V_START=$start; V_END=$(( POS - 1 ))
  else
    json_fail "unexpected value"
  fi
}

parse_top_object() {
  local c o key want
  local -A seen
  (( POS++ ))
  json_skip_ws
  if (( POS <= SLEN )); then
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o == 125 )); then
      (( POS++ ))
      return 0
    fi
  fi
  while true; do
    json_skip_ws
    if (( POS > SLEN )); then json_fail "unexpected end of object"; fi
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o != 34 )); then json_fail "expected object key"; fi
    parse_string 1
    key=$V_CANON
    if (( ${+seen[$key]} )); then json_fail "duplicate object key"; fi
    seen[$key]=1
    json_skip_ws
    if (( POS > SLEN )); then json_fail "unexpected end of object"; fi
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o != 58 )); then json_fail "expected colon"; fi
    (( POS++ ))
    json_skip_ws
    want=0
    if [[ $key == $PHASE_KEY ]]; then want=1; fi
    parse_value $want
    F_TYPE[$key]=$V_TYPE
    F_CANON[$key]=$V_CANON
    F_START[$key]=$V_START
    F_END[$key]=$V_END
    json_skip_ws
    if (( POS > SLEN )); then json_fail "unexpected end of object"; fi
    c="${SRC[$POS]}"; o=$(( #c ))
    if (( o == 44 )); then
      (( POS++ ))
      continue
    elif (( o == 125 )); then
      (( POS++ ))
      break
    else
      json_fail "expected comma or closing brace"
    fi
  done
  return 0
}

parse_document() {
  SRC="$1"
  SLEN=${#SRC}
  POS=1
  F_TYPE=()
  F_CANON=()
  F_START=()
  F_END=()
  local c o
  json_skip_ws
  if (( POS > SLEN )); then json_fail "empty JSON document"; fi
  c="${SRC[$POS]}"; o=$(( #c ))
  if (( o != 123 )); then json_fail "top-level JSON value is not an object"; fi
  parse_top_object
  json_skip_ws
  if (( POS <= SLEN )); then json_fail "trailing data after JSON object"; fi
}

read_json_file() {
  local file="$1"
  if [[ -L "$file" || ! -f "$file" ]]; then
    json_fail "not a regular file: $file"
  fi
  local raw
  raw=$(cat -- "$file"; local rc=$?; printf x; exit $rc) || json_fail "cannot read file: $file"
  raw=${raw%x}
  RAW=$raw
  parse_document "$raw"
}

require_bool_field() {
  local key="$1" label="$2"
  if (( ! ${+F_TYPE[$key]} )); then json_fail "missing field: $label"; fi
  if [[ ${F_TYPE[$key]} != bool ]]; then json_fail "field is not boolean: $label"; fi
}

main() {
  if (( $# < 1 )); then json_fail "missing ROOT argument"; fi
  local root="$1"
  if [[ -z "$root" || -L "$root" || ! -d "$root" ]]; then
    json_fail "ROOT is not a regular directory: $root"
  fi

  local PHASE_KEY ACK_KEY CRIT_KEY MUTED_KEY DOWN_KEY OPEN_CANON PAGED_CANON CLOSED_CANON
  canon_ascii "phase"; PHASE_KEY=$REPLY
  canon_ascii "acknowledged"; ACK_KEY=$REPLY
  canon_ascii "critical"; CRIT_KEY=$REPLY
  canon_ascii "muted"; MUTED_KEY=$REPLY
  canon_ascii "down"; DOWN_KEY=$REPLY
  canon_ascii "open"; OPEN_CANON=$REPLY
  canon_ascii "paged"; PAGED_CANON=$REPLY
  canon_ascii "closed"; CLOSED_CANON=$REPLY

  local ticket_file="$root/ticket.json"
  read_json_file "$ticket_file"

  if (( ! ${+F_TYPE[$PHASE_KEY]} )); then json_fail "missing ticket phase"; fi
  if [[ ${F_TYPE[$PHASE_KEY]} != string ]]; then json_fail "ticket phase is not a string"; fi
  local phase_canon=${F_CANON[$PHASE_KEY]}
  if [[ $phase_canon == $CLOSED_CANON ]]; then
    exit 0
  fi
  if [[ $phase_canon != $OPEN_CANON && $phase_canon != $PAGED_CANON ]]; then
    json_fail "invalid ticket phase"
  fi

  local phase_start=${F_START[$PHASE_KEY]}
  local phase_end=${F_END[$PHASE_KEY]}
  local ticket_raw=$RAW
  local ack_type="" ack_canon=""
  if (( ${+F_TYPE[$ACK_KEY]} )); then
    ack_type=${F_TYPE[$ACK_KEY]}
    ack_canon=${F_CANON[$ACK_KEY]}
  fi

  read_json_file "$root/signals.json"
  require_bool_field "$CRIT_KEY" "signals.critical"
  local critical=${F_CANON[$CRIT_KEY]}
  require_bool_field "$MUTED_KEY" "signals.muted"
  local muted=${F_CANON[$MUTED_KEY]}

  local target
  if [[ $muted == "true" ]]; then
    target="open"
  elif [[ $critical == "true" ]]; then
    target="paged"
  else
    read_json_file "$root/east.json"
    require_bool_field "$DOWN_KEY" "east.down"
    local east_down=${F_CANON[$DOWN_KEY]}
    read_json_file "$root/west.json"
    require_bool_field "$DOWN_KEY" "west.down"
    local west_down=${F_CANON[$DOWN_KEY]}
    if [[ $east_down == "true" && $west_down == "true" ]]; then
      target="paged"
    else
      target="open"
    fi
  fi

  local target_canon
  if [[ $target == "open" ]]; then
    target_canon=$OPEN_CANON
  else
    target_canon=$PAGED_CANON
  fi

  if [[ $phase_canon == $target_canon ]]; then
    exit 0
  fi

  if [[ $phase_canon == $PAGED_CANON && $target == "open" ]]; then
    if [[ $ack_type != bool || $ack_canon != "true" ]]; then
      json_fail "paged to open requires acknowledged boolean true"
    fi
  fi

  local len=${#ticket_raw}
  local prefix="" suffix=""
  if (( phase_start > 1 )); then
    prefix="${ticket_raw[1,$(( phase_start - 1 ))]}"
  fi
  if (( phase_end < len )); then
    suffix="${ticket_raw[$(( phase_end + 1 )),$len]}"
  fi
  local new_raw="${prefix}\"${target}\"${suffix}"
  if ! printf '%s' "$new_raw" > "$ticket_file"; then
    json_fail "failed to write ticket"
  fi
  exit 0
}

main "$@"

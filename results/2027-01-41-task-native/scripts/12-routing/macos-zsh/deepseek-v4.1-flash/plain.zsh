#!/bin/zsh -f
# Standalone macOS Zsh JSON route builder.
# Uses only zsh builtins and standard shell utilities available on PATH.
export LC_ALL=C
setopt extended_glob

J_DATA=""
integer J_POS=1
integer J_LEN=0
integer J_HAS_NUL=0
J_SAFE_PAT=$'[^"\\\x01-\x1f\x80-\xff]'
P_TYPE=""
P_STR=""
J_HEX=0
J_CHAR=""
ESC_OUT=""

F_ENABLED_TYPE=""
F_ENABLED_STR=""
F_HEALTHY_TYPE=""
F_HEALTHY_STR=""
F_LIVE_TYPE=""
F_LIVE_STR=""
F_NAME_TYPE=""
F_NAME_STR=""

die() {
  print -u2 -r -- "$1"
  exit 1
}

# Convert code point $1 into UTF-8 bytes in J_CHAR.
_j_cp_to_utf8() {
  local cp=$1 b1 b2 b3 b4 h c2
  if (( cp <= 0x7F )); then
    printf -v h '%02x' "$cp"
    printf -v J_CHAR '%b' "\\x$h"
  elif (( cp <= 0x7FF )); then
    b1=$(( 0xC0 | (cp >> 6) ))
    b2=$(( 0x80 | (cp & 0x3F) ))
    printf -v h '%02x' "$b1"
    printf -v J_CHAR '%b' "\\x$h"
    printf -v h '%02x' "$b2"
    printf -v c2 '%b' "\\x$h"
    J_CHAR=${J_CHAR}$c2
  elif (( cp <= 0xFFFF )); then
    b1=$(( 0xE0 | (cp >> 12) ))
    b2=$(( 0x80 | ((cp >> 6) & 0x3F) ))
    b3=$(( 0x80 | (cp & 0x3F) ))
    printf -v h '%02x' "$b1"
    printf -v J_CHAR '%b' "\\x$h"
    printf -v h '%02x' "$b2"
    printf -v c2 '%b' "\\x$h"
    J_CHAR=${J_CHAR}$c2
    printf -v h '%02x' "$b3"
    printf -v c2 '%b' "\\x$h"
    J_CHAR=${J_CHAR}$c2
  else
    b1=$(( 0xF0 | (cp >> 18) ))
    b2=$(( 0x80 | ((cp >> 12) & 0x3F) ))
    b3=$(( 0x80 | ((cp >> 6) & 0x3F) ))
    b4=$(( 0x80 | (cp & 0x3F) ))
    printf -v h '%02x' "$b1"
    printf -v J_CHAR '%b' "\\x$h"
    printf -v h '%02x' "$b2"
    printf -v c2 '%b' "\\x$h"
    J_CHAR=${J_CHAR}$c2
    printf -v h '%02x' "$b3"
    printf -v c2 '%b' "\\x$h"
    J_CHAR=${J_CHAR}$c2
    printf -v h '%02x' "$b4"
    printf -v c2 '%b' "\\x$h"
    J_CHAR=${J_CHAR}$c2
  fi
  return 0
}

_j_skip_ws() {
  local ch by
  while (( J_POS <= J_LEN )); do
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by == 32 || by == 9 || by == 10 || by == 13 )); then
      J_POS=$(( J_POS + 1 ))
    else
      return 0
    fi
  done
  return 0
}

_j_parse_hex4() {
  local i=1 ch by digit code=0
  while (( i <= 4 )); do
    if (( J_POS > J_LEN )); then
      return 1
    fi
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by >= 48 && by <= 57 )); then
      digit=$(( by - 48 ))
    elif (( by >= 65 && by <= 70 )); then
      digit=$(( by - 55 ))
    elif (( by >= 97 && by <= 102 )); then
      digit=$(( by - 87 ))
    else
      return 1
    fi
    code=$(( (code << 4) | digit ))
    J_POS=$(( J_POS + 1 ))
    i=$(( i + 1 ))
  done
  J_HEX=$code
  return 0
}

_j_parse_string() {
  if (( J_POS > J_LEN )); then
    return 1
  fi
  local ch by
  ch=${J_DATA[J_POS]}
  by=$(( #ch ))
  if (( by != 34 )); then
    return 1
  fi
  J_POS=$(( J_POS + 1 ))
  local out="" cp high low lowcp
  local b2 b3 b4 c2 c3 c4 t rest run
  while (( J_POS <= J_LEN )); do
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by == 34 )); then
      J_POS=$(( J_POS + 1 ))
      P_STR=$out
      return 0
    elif (( by == 92 )); then
      J_POS=$(( J_POS + 1 ))
      if (( J_POS > J_LEN )); then
        return 1
      fi
      ch=${J_DATA[J_POS]}
      by=$(( #ch ))
      if (( by == 34 )); then
        out+='"'
        J_POS=$(( J_POS + 1 ))
      elif (( by == 92 )); then
        out+='\'
        J_POS=$(( J_POS + 1 ))
      elif (( by == 47 )); then
        out+='/'
        J_POS=$(( J_POS + 1 ))
      elif (( by == 98 )); then
        out+=$'\b'
        J_POS=$(( J_POS + 1 ))
      elif (( by == 102 )); then
        out+=$'\f'
        J_POS=$(( J_POS + 1 ))
      elif (( by == 110 )); then
        out+=$'\n'
        J_POS=$(( J_POS + 1 ))
      elif (( by == 114 )); then
        out+=$'\r'
        J_POS=$(( J_POS + 1 ))
      elif (( by == 116 )); then
        out+=$'\t'
        J_POS=$(( J_POS + 1 ))
      elif (( by == 117 )); then
        J_POS=$(( J_POS + 1 ))
        if ! _j_parse_hex4; then
          return 1
        fi
        cp=$J_HEX
        if (( cp >= 0xD800 && cp <= 0xDBFF )); then
          high=$cp
          if (( J_POS + 1 > J_LEN )); then
            return 1
          fi
          t=${J_DATA[J_POS]}
          b2=$(( #t ))
          t=${J_DATA[$((J_POS + 1))]}
          b3=$(( #t ))
          if (( b2 != 92 || b3 != 117 )); then
            return 1
          fi
          J_POS=$(( J_POS + 2 ))
          if ! _j_parse_hex4; then
            return 1
          fi
          low=$J_HEX
          if (( low < 0xDC00 || low > 0xDFFF )); then
            return 1
          fi
          cp=$(( 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00) ))
        elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
          return 1
        fi
        _j_cp_to_utf8 "$cp"
        out+=$J_CHAR
      else
        return 1
      fi
    else
      if (( by < 0x20 )); then
        return 1
      elif (( by < 0x80 )); then
        if (( J_HAS_NUL == 0 && by >= 0x20 )); then
          rest=${J_DATA[J_POS,-1]}
          if [[ $rest == (#b)(${~J_SAFE_PAT}#)* ]]; then
            run=${#match[1]}
          else
            run=0
          fi
          if (( run > 0 )); then
            out+=${J_DATA[J_POS,J_POS + run - 1]}
            J_POS=$(( J_POS + run ))
          else
            out+=$ch
            J_POS=$(( J_POS + 1 ))
          fi
        else
          out+=$ch
          J_POS=$(( J_POS + 1 ))
        fi
      elif (( by >= 0xC2 && by <= 0xDF )); then
        if (( J_POS + 1 > J_LEN )); then
          return 1
        fi
        c2=${J_DATA[$((J_POS + 1))]}
        b2=$(( #c2 ))
        if (( b2 < 0x80 || b2 > 0xBF )); then
          return 1
        fi
        out+=${J_DATA[J_POS,J_POS + 1]}
        J_POS=$(( J_POS + 2 ))
      elif (( by == 0xE0 )); then
        if (( J_POS + 2 > J_LEN )); then
          return 1
        fi
        c2=${J_DATA[$((J_POS + 1))]}
        c3=${J_DATA[$((J_POS + 2))]}
        b2=$(( #c2 ))
        b3=$(( #c3 ))
        if (( b2 < 0xA0 || b2 > 0xBF || b3 < 0x80 || b3 > 0xBF )); then
          return 1
        fi
        out+=${J_DATA[J_POS,J_POS + 2]}
        J_POS=$(( J_POS + 3 ))
      elif (( (by >= 0xE1 && by <= 0xEC) || (by >= 0xEE && by <= 0xEF) )); then
        if (( J_POS + 2 > J_LEN )); then
          return 1
        fi
        c2=${J_DATA[$((J_POS + 1))]}
        c3=${J_DATA[$((J_POS + 2))]}
        b2=$(( #c2 ))
        b3=$(( #c3 ))
        if (( b2 < 0x80 || b2 > 0xBF || b3 < 0x80 || b3 > 0xBF )); then
          return 1
        fi
        out+=${J_DATA[J_POS,J_POS + 2]}
        J_POS=$(( J_POS + 3 ))
      elif (( by == 0xED )); then
        if (( J_POS + 2 > J_LEN )); then
          return 1
        fi
        c2=${J_DATA[$((J_POS + 1))]}
        c3=${J_DATA[$((J_POS + 2))]}
        b2=$(( #c2 ))
        b3=$(( #c3 ))
        if (( b2 < 0x80 || b2 > 0x9F || b3 < 0x80 || b3 > 0xBF )); then
          return 1
        fi
        out+=${J_DATA[J_POS,J_POS + 2]}
        J_POS=$(( J_POS + 3 ))
      elif (( by == 0xF0 )); then
        if (( J_POS + 3 > J_LEN )); then
          return 1
        fi
        c2=${J_DATA[$((J_POS + 1))]}
        c3=${J_DATA[$((J_POS + 2))]}
        c4=${J_DATA[$((J_POS + 3))]}
        b2=$(( #c2 ))
        b3=$(( #c3 ))
        b4=$(( #c4 ))
        if (( b2 < 0x90 || b2 > 0xBF || b3 < 0x80 || b3 > 0xBF || b4 < 0x80 || b4 > 0xBF )); then
          return 1
        fi
        out+=${J_DATA[J_POS,J_POS + 3]}
        J_POS=$(( J_POS + 4 ))
      elif (( by >= 0xF1 && by <= 0xF3 )); then
        if (( J_POS + 3 > J_LEN )); then
          return 1
        fi
        c2=${J_DATA[$((J_POS + 1))]}
        c3=${J_DATA[$((J_POS + 2))]}
        c4=${J_DATA[$((J_POS + 3))]}
        b2=$(( #c2 ))
        b3=$(( #c3 ))
        b4=$(( #c4 ))
        if (( b2 < 0x80 || b2 > 0xBF || b3 < 0x80 || b3 > 0xBF || b4 < 0x80 || b4 > 0xBF )); then
          return 1
        fi
        out+=${J_DATA[J_POS,J_POS + 3]}
        J_POS=$(( J_POS + 4 ))
      elif (( by == 0xF4 )); then
        if (( J_POS + 3 > J_LEN )); then
          return 1
        fi
        c2=${J_DATA[$((J_POS + 1))]}
        c3=${J_DATA[$((J_POS + 2))]}
        c4=${J_DATA[$((J_POS + 3))]}
        b2=$(( #c2 ))
        b3=$(( #c3 ))
        b4=$(( #c4 ))
        if (( b2 < 0x80 || b2 > 0x8F || b3 < 0x80 || b3 > 0xBF || b4 < 0x80 || b4 > 0xBF )); then
          return 1
        fi
        out+=${J_DATA[J_POS,J_POS + 3]}
        J_POS=$(( J_POS + 4 ))
      else
        return 1
      fi
    fi
  done
  return 1
}

_j_parse_number() {
  local p=$J_POS ch by
  if (( p <= J_LEN )); then
    ch=${J_DATA[p]}
    by=$(( #ch ))
    if (( by == 45 )); then
      p=$(( p + 1 ))
    fi
  fi
  if (( p > J_LEN )); then
    return 1
  fi
  ch=${J_DATA[p]}
  by=$(( #ch ))
  if (( by == 48 )); then
    p=$(( p + 1 ))
    if (( p <= J_LEN )); then
      ch=${J_DATA[p]}
      by=$(( #ch ))
      if (( by >= 48 && by <= 57 )); then
        return 1
      fi
    fi
  elif (( by >= 49 && by <= 57 )); then
    p=$(( p + 1 ))
    while (( p <= J_LEN )); do
      ch=${J_DATA[p]}
      by=$(( #ch ))
      if (( by >= 48 && by <= 57 )); then
        p=$(( p + 1 ))
      else
        break
      fi
    done
  else
    return 1
  fi
  if (( p <= J_LEN )); then
    ch=${J_DATA[p]}
    by=$(( #ch ))
    if (( by == 46 )); then
      p=$(( p + 1 ))
      if (( p > J_LEN )); then
        return 1
      fi
      ch=${J_DATA[p]}
      by=$(( #ch ))
      if (( by < 48 || by > 57 )); then
        return 1
      fi
      p=$(( p + 1 ))
      while (( p <= J_LEN )); do
        ch=${J_DATA[p]}
        by=$(( #ch ))
        if (( by >= 48 && by <= 57 )); then
          p=$(( p + 1 ))
        else
          break
        fi
      done
    fi
  fi
  if (( p <= J_LEN )); then
    ch=${J_DATA[p]}
    by=$(( #ch ))
    if (( by == 101 || by == 69 )); then
      p=$(( p + 1 ))
      if (( p <= J_LEN )); then
        ch=${J_DATA[p]}
        by=$(( #ch ))
        if (( by == 43 || by == 45 )); then
          p=$(( p + 1 ))
        fi
      fi
      if (( p > J_LEN )); then
        return 1
      fi
      ch=${J_DATA[p]}
      by=$(( #ch ))
      if (( by < 48 || by > 57 )); then
        return 1
      fi
      p=$(( p + 1 ))
      while (( p <= J_LEN )); do
        ch=${J_DATA[p]}
        by=$(( #ch ))
        if (( by >= 48 && by <= 57 )); then
          p=$(( p + 1 ))
        else
          break
        fi
      done
    fi
  fi
  J_POS=$p
  return 0
}

_j_parse_value() {
  _j_skip_ws
  if (( J_POS > J_LEN )); then
    return 1
  fi
  local ch by
  ch=${J_DATA[J_POS]}
  by=$(( #ch ))
  if (( by == 34 )); then
    if ! _j_parse_string; then
      return 1
    fi
    P_TYPE="string"
    return 0
  elif (( by == 123 )); then
    if ! _j_parse_object; then
      return 1
    fi
    P_TYPE="object"
    P_STR=""
    return 0
  elif (( by == 91 )); then
    if ! _j_parse_array; then
      return 1
    fi
    P_TYPE="array"
    P_STR=""
    return 0
  elif (( by == 116 )); then
    if (( J_POS + 3 <= J_LEN )) && [[ ${J_DATA[J_POS,J_POS + 3]} == 'true' ]]; then
      J_POS=$(( J_POS + 4 ))
      P_TYPE="true"
      P_STR=""
      return 0
    fi
    return 1
  elif (( by == 102 )); then
    if (( J_POS + 4 <= J_LEN )) && [[ ${J_DATA[J_POS,J_POS + 4]} == 'false' ]]; then
      J_POS=$(( J_POS + 5 ))
      P_TYPE="false"
      P_STR=""
      return 0
    fi
    return 1
  elif (( by == 110 )); then
    if (( J_POS + 3 <= J_LEN )) && [[ ${J_DATA[J_POS,J_POS + 3]} == 'null' ]]; then
      J_POS=$(( J_POS + 4 ))
      P_TYPE="null"
      P_STR=""
      return 0
    fi
    return 1
  elif (( by == 45 || (by >= 48 && by <= 57) )); then
    if ! _j_parse_number; then
      return 1
    fi
    P_TYPE="number"
    P_STR=""
    return 0
  else
    return 1
  fi
}

_j_parse_array() {
  local ch by
  if (( J_POS > J_LEN )); then
    return 1
  fi
  ch=${J_DATA[J_POS]}
  by=$(( #ch ))
  if (( by != 91 )); then
    return 1
  fi
  J_POS=$(( J_POS + 1 ))
  _j_skip_ws
  if (( J_POS > J_LEN )); then
    return 1
  fi
  ch=${J_DATA[J_POS]}
  by=$(( #ch ))
  if (( by == 93 )); then
    J_POS=$(( J_POS + 1 ))
    return 0
  fi
  while :; do
    if ! _j_parse_value; then
      return 1
    fi
    _j_skip_ws
    if (( J_POS > J_LEN )); then
      return 1
    fi
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by == 44 )); then
      J_POS=$(( J_POS + 1 ))
      continue
    elif (( by == 93 )); then
      J_POS=$(( J_POS + 1 ))
      return 0
    else
      return 1
    fi
  done
}

_j_parse_object() {
  local ch by
  if (( J_POS > J_LEN )); then
    return 1
  fi
  ch=${J_DATA[J_POS]}
  by=$(( #ch ))
  if (( by != 123 )); then
    return 1
  fi
  J_POS=$(( J_POS + 1 ))
  _j_skip_ws
  if (( J_POS > J_LEN )); then
    return 1
  fi
  ch=${J_DATA[J_POS]}
  by=$(( #ch ))
  if (( by == 125 )); then
    J_POS=$(( J_POS + 1 ))
    return 0
  fi
  while :; do
    _j_skip_ws
    if (( J_POS > J_LEN )); then
      return 1
    fi
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by != 34 )); then
      return 1
    fi
    if ! _j_parse_string; then
      return 1
    fi
    _j_skip_ws
    if (( J_POS > J_LEN )); then
      return 1
    fi
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by != 58 )); then
      return 1
    fi
    J_POS=$(( J_POS + 1 ))
    if ! _j_parse_value; then
      return 1
    fi
    _j_skip_ws
    if (( J_POS > J_LEN )); then
      return 1
    fi
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by == 44 )); then
      J_POS=$(( J_POS + 1 ))
      continue
    elif (( by == 125 )); then
      J_POS=$(( J_POS + 1 ))
      return 0
    else
      return 1
    fi
  done
}

_j_clear_fields() {
  F_ENABLED_TYPE=""
  F_ENABLED_STR=""
  F_HEALTHY_TYPE=""
  F_HEALTHY_STR=""
  F_LIVE_TYPE=""
  F_LIVE_STR=""
  F_NAME_TYPE=""
  F_NAME_STR=""
}

_j_parse_root() {
  _j_clear_fields
  _j_skip_ws
  if (( J_POS > J_LEN )); then
    return 1
  fi
  local ch by key
  ch=${J_DATA[J_POS]}
  by=$(( #ch ))
  if (( by != 123 )); then
    return 1
  fi
  J_POS=$(( J_POS + 1 ))
  _j_skip_ws
  if (( J_POS > J_LEN )); then
    return 1
  fi
  ch=${J_DATA[J_POS]}
  by=$(( #ch ))
  if (( by == 125 )); then
    J_POS=$(( J_POS + 1 ))
    return 0
  fi
  local -a seen
  seen=()
  local s duplicate
  while :; do
    _j_skip_ws
    if (( J_POS > J_LEN )); then
      return 1
    fi
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by != 34 )); then
      return 1
    fi
    if ! _j_parse_string; then
      return 1
    fi
    key=$P_STR
    duplicate=0
    for s in "${seen[@]}"; do
      if [[ $key == "$s" ]]; then
        duplicate=1
        break
      fi
    done
    if (( duplicate )); then
      return 1
    fi
    seen+=("$key")
    _j_skip_ws
    if (( J_POS > J_LEN )); then
      return 1
    fi
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by != 58 )); then
      return 1
    fi
    J_POS=$(( J_POS + 1 ))
    if ! _j_parse_value; then
      return 1
    fi
    if [[ $key == 'enabled' ]]; then
      F_ENABLED_TYPE=$P_TYPE
      F_ENABLED_STR=$P_STR
    elif [[ $key == 'healthy' ]]; then
      F_HEALTHY_TYPE=$P_TYPE
      F_HEALTHY_STR=$P_STR
    elif [[ $key == 'live' ]]; then
      F_LIVE_TYPE=$P_TYPE
      F_LIVE_STR=$P_STR
    elif [[ $key == 'name' ]]; then
      F_NAME_TYPE=$P_TYPE
      F_NAME_STR=$P_STR
    fi
    _j_skip_ws
    if (( J_POS > J_LEN )); then
      return 1
    fi
    ch=${J_DATA[J_POS]}
    by=$(( #ch ))
    if (( by == 44 )); then
      J_POS=$(( J_POS + 1 ))
      continue
    elif (( by == 125 )); then
      J_POS=$(( J_POS + 1 ))
      return 0
    else
      return 1
    fi
  done
}

read_file_contents() {
  local file=$1
  if [[ ! -f $file || -L $file ]]; then
    return 1
  fi
  local content
  if ! content=$( { cat < "$file" && print -n x; } ); then
    return 1
  fi
  content=${content%x}
  FILE_DATA=$content
  return 0
}

load_json_file() {
  local file=$1
  local FILE_DATA
  if ! read_file_contents "$file"; then
    return 1
  fi
  J_DATA=$FILE_DATA
  J_LEN=${#J_DATA}
  J_POS=1
  if [[ $J_DATA == *$'\x00'* ]]; then
    J_HAS_NUL=1
  else
    J_HAS_NUL=0
  fi
  P_TYPE=""
  P_STR=""
  if ! _j_parse_root; then
    return 1
  fi
  _j_skip_ws
  if (( J_POS != J_LEN + 1 )); then
    return 1
  fi
  return 0
}

_j_escape_string() {
  local s=$1
  local out="" i=1 n ch by
  n=${#s}
  local hex='0123456789abcdef'
  while (( i <= n )); do
    ch=${s[i]}
    by=$(( #ch ))
    if (( by == 34 )); then
      out+='\"'
    elif (( by == 92 )); then
      out+='\\'
    elif (( by < 0x20 )); then
      out+='\u00'
      out+=${hex[$(( by / 16 + 1 ))]}
      out+=${hex[$(( by % 16 + 1 ))]}
    else
      out+=$ch
    fi
    i=$(( i + 1 ))
  done
  ESC_OUT=$out
  return 0
}

if (( $# < 1 )); then
  die "missing ROOT argument"
fi
ROOT=$1
if [[ -z $ROOT || ! -d $ROOT ]]; then
  die "ROOT is not a directory"
fi

POLICY_FILE=$ROOT/policy.json
PRIMARY_FILE=$ROOT/primary.json
BACKUP_FILE=$ROOT/backup.json
PRIMARY_DIR=$ROOT/primary
BACKUP_DIR=$ROOT/backup
ROUTES_FILE=$ROOT/routes.json

if ! load_json_file "$POLICY_FILE"; then
  die "invalid or missing policy.json"
fi
if [[ $F_ENABLED_TYPE != 'true' && $F_ENABLED_TYPE != 'false' ]]; then
  die "enabled must be a boolean"
fi
if [[ $F_ENABLED_TYPE == 'false' ]]; then
  exit 0
fi

if ! load_json_file "$PRIMARY_FILE"; then
  die "invalid or missing primary.json"
fi
if [[ $F_HEALTHY_TYPE != 'true' && $F_HEALTHY_TYPE != 'false' ]]; then
  die "primary healthy must be a boolean"
fi
if [[ $F_HEALTHY_TYPE == 'true' ]]; then
  SELECTED_DIR=$PRIMARY_DIR
else
  if ! load_json_file "$BACKUP_FILE"; then
    die "invalid or missing backup.json"
  fi
  if [[ $F_HEALTHY_TYPE != 'true' && $F_HEALTHY_TYPE != 'false' ]]; then
    die "backup healthy must be a boolean"
  fi
  if [[ $F_HEALTHY_TYPE != 'true' ]]; then
    die "neither primary nor backup is healthy"
  fi
  SELECTED_DIR=$BACKUP_DIR
fi

if [[ ! -d $SELECTED_DIR || -L $SELECTED_DIR ]]; then
  die "selected directory is missing"
fi
if [[ ! -r $SELECTED_DIR || ! -x $SELECTED_DIR ]]; then
  die "selected directory is not readable"
fi

local -a files names sorted uniq_names
files=("$SELECTED_DIR"/*.json(DN.))
names=()
for f in "${files[@]}"; do
  if ! load_json_file "$f"; then
    die "invalid JSON file in selected directory"
  fi
  if [[ $F_LIVE_TYPE != 'true' && $F_LIVE_TYPE != 'false' ]]; then
    die "live must be a boolean"
  fi
  if [[ $F_NAME_TYPE != 'string' ]]; then
    die "name must be a string"
  fi
  if (( ${#F_NAME_STR} == 0 )); then
    die "name must be nonempty"
  fi
  if [[ $F_LIVE_TYPE == 'true' ]]; then
    names+=("$F_NAME_STR")
  fi
done

sorted=()
uniq_names=()
if (( ${#names[@]} > 0 )); then
  sorted=("${(@o)names}")
  local prev="" n seen_any=0
  for n in "${sorted[@]}"; do
    if (( seen_any == 0 )) || [[ $n != "$prev" ]]; then
      uniq_names+=("$n")
      prev=$n
      seen_any=1
    fi
  done
fi

out='['
first=1
for n in "${uniq_names[@]}"; do
  if (( first )); then
    first=0
  else
    out+=','
  fi
  _j_escape_string "$n"
  out+='"'
  out+=$ESC_OUT
  out+='"'
done
out+=']'
out+=$'\n'

if [[ -L $ROUTES_FILE || ( -e $ROUTES_FILE && ! -f $ROUTES_FILE ) ]]; then
  die "routes.json is not a regular file"
fi
if ! print -rn -- "$out" > "$ROUTES_FILE"; then
  die "failed to write routes.json"
fi
exit 0

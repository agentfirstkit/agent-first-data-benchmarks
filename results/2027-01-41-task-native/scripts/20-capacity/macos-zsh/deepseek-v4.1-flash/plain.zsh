#!/bin/zsh
# Standalone JSON queue updater.  All parsing is done with zsh builtins.

export LC_ALL=C

# Canonical decoded-string prefixes for the names we inspect.
# Each decoded character is represented by its Unicode code point plus a comma.
C_STATE="115,116,97,116,101,"
C_OPEN="111,112,101,110,"
C_FULL="102,117,108,108,"
C_CLOSED="99,108,111,115,101,100,"
C_LEFT="108,101,102,116,"
C_RIGHT="114,105,103,104,116,"
C_LIMIT="108,105,109,105,116,"

json=""
jpos=0
jlen=0

# Result of the most recently parsed value.
VAL_TYPE=""
VAL_STR=""
VAL_RAW=""
VAL_IS_INT=0
STR_CANON=""
HEXVAL=0

skip_ws() {
  local c
  while (( jpos < jlen )); do
    c=${json:$jpos:1}
    if [[ $c == ' ' || $c == $'\t' || $c == $'\n' || $c == $'\r' ]]; then
      (( jpos += 1 ))
    else
      break
    fi
  done
}

read_hex4() {
  (( jpos + 4 <= jlen )) || return 1
  local h=${json:$jpos:4}
  local i ch v val=0
  for (( i = 0; i < 4; i++ )); do
    ch=${h:$i:1}
    case $ch in
      [0-9]) v=$(( #ch - 48 )) ;;
      [A-F]) v=$(( #ch - 55 )) ;;
      [a-f]) v=$(( #ch - 87 )) ;;
      *) return 1 ;;
    esac
    (( val = val * 16 + v ))
  done
  (( jpos += 4 ))
  HEXVAL=$val
  return 0
}

parse_string() {
  (( jpos < jlen )) || return 1
  local c=${json:$jpos:1}
  [[ $c == '"' ]] || return 1
  (( jpos += 1 ))

  local canon="" b b2 b3 b4 cp c2 c3 c4 save
  while (( jpos < jlen )); do
    c=${json:$jpos:1}
    if [[ $c == '"' ]]; then
      (( jpos += 1 ))
      STR_CANON=$canon
      return 0
    fi
    if [[ $c == '\' ]]; then
      (( jpos += 1 ))
      (( jpos < jlen )) || return 1
      c=${json:$jpos:1}
      case $c in
        '"') canon+="34,"; (( jpos += 1 )) ;;
        '\') canon+="92,"; (( jpos += 1 )) ;;
        '/') canon+="47,"; (( jpos += 1 )) ;;
        b) canon+="8,"; (( jpos += 1 )) ;;
        f) canon+="12,"; (( jpos += 1 )) ;;
        n) canon+="10,"; (( jpos += 1 )) ;;
        r) canon+="13,"; (( jpos += 1 )) ;;
        t) canon+="9,"; (( jpos += 1 )) ;;
        u)
          (( jpos += 1 ))
          read_hex4 || return 1
          cp=$HEXVAL
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            if (( jpos + 2 <= jlen )) && [[ ${json:$jpos:2} == '\u' ]]; then
              save=$jpos
              (( jpos += 2 ))
              if read_hex4 && (( HEXVAL >= 0xDC00 && HEXVAL <= 0xDFFF )); then
                (( cp = 0x10000 + ((cp - 0xD800) << 10) + (HEXVAL - 0xDC00) ))
              else
                jpos=$save
              fi
            fi
          fi
          canon+="${cp},"
          ;;
        *) return 1 ;;
      esac
    else
      b=$(( #c ))
      if (( b < 0x20 )); then
        return 1
      elif (( b < 0x80 )); then
        canon+="${b},"
        (( jpos += 1 ))
      elif (( b >= 0xC2 && b <= 0xDF )); then
        (( jpos + 1 < jlen )) || return 1
        c2=${json:$(( jpos + 1 )):1}
        b2=$(( #c2 ))
        (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
        (( cp = ((b & 0x1F) << 6) | (b2 & 0x3F) ))
        canon+="${cp},"
        (( jpos += 2 ))
      elif (( b >= 0xE0 && b <= 0xEF )); then
        (( jpos + 2 < jlen )) || return 1
        c2=${json:$(( jpos + 1 )):1}
        c3=${json:$(( jpos + 2 )):1}
        b2=$(( #c2 ))
        b3=$(( #c3 ))
        if (( b == 0xE0 )); then
          (( b2 >= 0xA0 && b2 <= 0xBF )) || return 1
        elif (( b == 0xED )); then
          (( b2 >= 0x80 && b2 <= 0x9F )) || return 1
        else
          (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
        fi
        (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
        (( cp = ((b & 0x0F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F) ))
        canon+="${cp},"
        (( jpos += 3 ))
      elif (( b >= 0xF0 && b <= 0xF4 )); then
        (( jpos + 3 < jlen )) || return 1
        c2=${json:$(( jpos + 1 )):1}
        c3=${json:$(( jpos + 2 )):1}
        c4=${json:$(( jpos + 3 )):1}
        b2=$(( #c2 ))
        b3=$(( #c3 ))
        b4=$(( #c4 ))
        if (( b == 0xF0 )); then
          (( b2 >= 0x90 && b2 <= 0xBF )) || return 1
        elif (( b == 0xF4 )); then
          (( b2 >= 0x80 && b2 <= 0x8F )) || return 1
        else
          (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
        fi
        (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
        (( b4 >= 0x80 && b4 <= 0xBF )) || return 1
        (( cp = ((b & 0x07) << 18) | ((b2 & 0x3F) << 12) | ((b3 & 0x3F) << 6) | (b4 & 0x3F) ))
        canon+="${cp},"
        (( jpos += 4 ))
      else
        return 1
      fi
    fi
  done
  return 1
}

parse_number() {
  local start=$jpos
  local c
  (( jpos < jlen )) || return 1
  c=${json:$jpos:1}
  if [[ $c == '-' ]]; then
    (( jpos += 1 ))
    (( jpos < jlen )) || return 1
  fi
  c=${json:$jpos:1}
  if [[ $c == '0' ]]; then
    (( jpos += 1 ))
    if (( jpos < jlen )); then
      c=${json:$jpos:1}
      [[ $c == [0-9] ]] && return 1
    fi
  elif [[ $c == [1-9] ]]; then
    (( jpos += 1 ))
    while (( jpos < jlen )); do
      c=${json:$jpos:1}
      [[ $c == [0-9] ]] || break
      (( jpos += 1 ))
    done
  else
    return 1
  fi

  local isint=1
  if (( jpos < jlen )); then
    c=${json:$jpos:1}
    if [[ $c == '.' ]]; then
      isint=0
      (( jpos += 1 ))
      (( jpos < jlen )) && [[ ${json:$jpos:1} == [0-9] ]] || return 1
      while (( jpos < jlen )); do
        c=${json:$jpos:1}
        [[ $c == [0-9] ]] || break
        (( jpos += 1 ))
      done
    fi
  fi
  if (( jpos < jlen )); then
    c=${json:$jpos:1}
    if [[ $c == [eE] ]]; then
      isint=0
      (( jpos += 1 ))
      if (( jpos < jlen )); then
        c=${json:$jpos:1}
        if [[ $c == '+' || $c == '-' ]]; then
          (( jpos += 1 ))
        fi
      fi
      (( jpos < jlen )) && [[ ${json:$jpos:1} == [0-9] ]] || return 1
      while (( jpos < jlen )); do
        c=${json:$jpos:1}
        [[ $c == [0-9] ]] || break
        (( jpos += 1 ))
      done
    fi
  fi

  VAL_TYPE="number"
  VAL_RAW=${json:$start:$(( jpos - start ))}
  VAL_IS_INT=$isint
  return 0
}

parse_literal() {
  local lit=$1
  local n=${#lit}
  (( jpos + n <= jlen )) || return 1
  [[ ${json:$jpos:$n} == "$lit" ]] || return 1
  (( jpos += n ))
  return 0
}

parse_value() {
  skip_ws
  (( jpos < jlen )) || return 1
  local c=${json:$jpos:1}
  case $c in
    '"')
      parse_string || return 1
      VAL_TYPE="string"
      VAL_STR=$STR_CANON
      return 0
      ;;
    '{')
      parse_object || return 1
      VAL_TYPE="object"
      return 0
      ;;
    '[')
      parse_array || return 1
      VAL_TYPE="array"
      return 0
      ;;
    t)
      parse_literal "true" || return 1
      VAL_TYPE="bool"
      return 0
      ;;
    f)
      parse_literal "false" || return 1
      VAL_TYPE="bool"
      return 0
      ;;
    n)
      parse_literal "null" || return 1
      VAL_TYPE="null"
      return 0
      ;;
    -|0|1|2|3|4|5|6|7|8|9)
      parse_number || return 1
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

parse_object() {
  (( jpos < jlen )) && [[ ${json:$jpos:1} == '{' ]] || return 1
  (( jpos += 1 ))
  local -A seen
  local key skey c cnext
  skip_ws
  if (( jpos < jlen )) && [[ ${json:$jpos:1} == '}' ]]; then
    (( jpos += 1 ))
    return 0
  fi
  while true; do
    skip_ws
    (( jpos < jlen )) || return 1
    [[ ${json:$jpos:1} == '"' ]] || return 1
    parse_string || return 1
    key=$STR_CANON
    skey="K${key}"
    if [[ -n ${seen[$skey]-} ]]; then
      return 1
    fi
    seen[$skey]=1
    skip_ws
    (( jpos < jlen )) || return 1
    [[ ${json:$jpos:1} == ':' ]] || return 1
    (( jpos += 1 ))
    parse_value || return 1
    skip_ws
    (( jpos < jlen )) || return 1
    c=${json:$jpos:1}
    if [[ $c == ',' ]]; then
      (( jpos += 1 ))
      continue
    elif [[ $c == '}' ]]; then
      (( jpos += 1 ))
      break
    else
      return 1
    fi
  done
  return 0
}

parse_array() {
  (( jpos < jlen )) && [[ ${json:$jpos:1} == '[' ]] || return 1
  (( jpos += 1 ))
  local c
  skip_ws
  if (( jpos < jlen )) && [[ ${json:$jpos:1} == ']' ]]; then
    (( jpos += 1 ))
    return 0
  fi
  while true; do
    skip_ws
    (( jpos < jlen )) || return 1
    parse_value || return 1
    skip_ws
    (( jpos < jlen )) || return 1
    c=${json:$jpos:1}
    if [[ $c == ',' ]]; then
      (( jpos += 1 ))
      continue
    elif [[ $c == ']' ]]; then
      (( jpos += 1 ))
      break
    else
      return 1
    fi
  done
  return 0
}

# Parse a complete top-level JSON object.  Captures only top-level fields
# needed by the caller; all nested values are fully validated.
CAP_STATE_CANON=""
CAP_STATE_START=0
CAP_STATE_END=0
CAP_LEFT=""
CAP_RIGHT=""
CAP_LIMIT=""

parse_top() {
  local mode=$1
  local -A seen
  local key skey c vstart vend have_state=0 have_left=0 have_right=0 have_limit=0
  skip_ws
  (( jpos < jlen )) && [[ ${json:$jpos:1} == '{' ]] || return 1
  (( jpos += 1 ))
  skip_ws
  if (( jpos < jlen )) && [[ ${json:$jpos:1} == '}' ]]; then
    (( jpos += 1 ))
  else
    while true; do
      skip_ws
      (( jpos < jlen )) || return 1
      [[ ${json:$jpos:1} == '"' ]] || return 1
      parse_string || return 1
      key=$STR_CANON
      skey="K${key}"
      if [[ -n ${seen[$skey]-} ]]; then
        return 1
      fi
      seen[$skey]=1
      skip_ws
      (( jpos < jlen )) || return 1
      [[ ${json:$jpos:1} == ':' ]] || return 1
      (( jpos += 1 ))
      skip_ws
      (( jpos < jlen )) || return 1
      vstart=$jpos
      parse_value || return 1
      vend=$jpos

      if [[ $mode == "queue" ]]; then
        if [[ $key == "$C_STATE" ]]; then
          [[ $VAL_TYPE == "string" ]] || return 1
          CAP_STATE_CANON=$VAL_STR
          CAP_STATE_START=$vstart
          CAP_STATE_END=$vend
          have_state=1
        fi
      else
        if [[ $key == "$C_LEFT" || $key == "$C_RIGHT" || $key == "$C_LIMIT" ]]; then
          [[ $VAL_TYPE == "number" && $VAL_IS_INT == 1 ]] || return 1
          [[ $VAL_RAW == -* ]] && return 1
          (( ${#VAL_RAW} <= 4 )) || return 1
          [[ $VAL_RAW == [0-9]* ]] || return 1
          if [[ $key == "$C_LEFT" ]]; then
            CAP_LEFT=$VAL_RAW
            have_left=1
          elif [[ $key == "$C_RIGHT" ]]; then
            CAP_RIGHT=$VAL_RAW
            have_right=1
          else
            CAP_LIMIT=$VAL_RAW
            have_limit=1
          fi
        fi
      fi

      skip_ws
      (( jpos < jlen )) || return 1
      c=${json:$jpos:1}
      if [[ $c == ',' ]]; then
        (( jpos += 1 ))
        continue
      elif [[ $c == '}' ]]; then
        (( jpos += 1 ))
        break
      else
        return 1
      fi
    done
  fi

  skip_ws
  (( jpos == jlen )) || return 1

  if [[ $mode == "queue" ]]; then
    (( have_state )) || return 1
  else
    (( have_left && have_right && have_limit )) || return 1
  fi
  return 0
}

read_file_exact() {
  local f=$1
  local data
  data=$(cat -- "$f" && print -rn x) || return 1
  [[ $data == *x ]] || return 1
  REPLY=${data%x}
  return 0
}

(( $# >= 1 )) || exit 1
root=$1
[[ -n $root && -d $root ]] || exit 1

qfile="${root%/}/queue.json"
[[ -f $qfile && ! -L $qfile ]] || exit 1

read_file_exact "$qfile" || exit 1
json=$REPLY
jpos=0
jlen=${#json}

parse_top "queue" || exit 1

if [[ $CAP_STATE_CANON == "$C_CLOSED" ]]; then
  exit 0
fi
if [[ $CAP_STATE_CANON != "$C_OPEN" && $CAP_STATE_CANON != "$C_FULL" ]]; then
  exit 1
fi

queue_text=$json
old_state_canon=$CAP_STATE_CANON
state_start=$CAP_STATE_START
state_end=$CAP_STATE_END

lfile="${root%/}/loads.json"
[[ -f $lfile && ! -L $lfile ]] || exit 1

read_file_exact "$lfile" || exit 1
json=$REPLY
jpos=0
jlen=${#json}

parse_top "loads" || exit 1

if (( CAP_LEFT + CAP_RIGHT >= CAP_LIMIT )); then
  newcanon=$C_FULL
  newtoken='"full"'
else
  newcanon=$C_OPEN
  newtoken='"open"'
fi

if [[ $newcanon == "$old_state_canon" ]]; then
  exit 0
fi

# Re-check the original file immediately before updating it.
read_file_exact "$qfile" || exit 1
[[ $REPLY == "$queue_text" ]] || exit 1

newcontent="${queue_text:0:$state_start}${newtoken}${queue_text:$state_end}"

if ! print -rn -- "$newcontent" >| "$qfile"; then
  exit 1
fi
exit 0

#!/bin/zsh
# Standalone TOML monitor.toml editor for delivery.alerts.enabled.
LC_ALL=C

fail() {
  print -ru2 -- "solution.zsh: invalid input: $*"
  exit 1
}

# ---------- basic byte helpers ----------
typeset -a BYTECHAR
init_bytechars() {
  local b ch
  BYTECHAR=()
  for (( b = 0; b < 256; b++ )); do
    printf -v ch "\\$(printf '%03o' "$b")"
    BYTECHAR[$((b + 1))]=$ch
  done
}

append_utf8() {
  # $1: code point, appends to OUT
  local cp=$1 b
  if (( cp < 0x80 )); then
    b=$cp
    OUT+="${BYTECHAR[$((b+1))]}"
  elif (( cp < 0x800 )); then
    b=$((0xC0 | (cp >> 6))); OUT+="${BYTECHAR[$((b+1))]}"
    b=$((0x80 | (cp & 0x3F))); OUT+="${BYTECHAR[$((b+1))]}"
  elif (( cp < 0x10000 )); then
    b=$((0xE0 | (cp >> 12))); OUT+="${BYTECHAR[$((b+1))]}"
    b=$((0x80 | ((cp >> 6) & 0x3F))); OUT+="${BYTECHAR[$((b+1))]}"
    b=$((0x80 | (cp & 0x3F))); OUT+="${BYTECHAR[$((b+1))]}"
  else
    b=$((0xF0 | (cp >> 18))); OUT+="${BYTECHAR[$((b+1))]}"
    b=$((0x80 | ((cp >> 12) & 0x3F))); OUT+="${BYTECHAR[$((b+1))]}"
    b=$((0x80 | ((cp >> 6) & 0x3F))); OUT+="${BYTECHAR[$((b+1))]}"
    b=$((0x80 | (cp & 0x3F))); OUT+="${BYTECHAR[$((b+1))]}"
  fi
}

validate_control() {
  # $1 byte char, $2 allow_newline (0/1)
  local c=$1 allow_nl=$2 code
  code=$(( #c ))
  if (( code == 9 )); then
    return 0
  fi
  if (( code == 10 )); then
    (( allow_nl )) && return 0
    return 1
  fi
  if (( code == 13 )); then
    return 1
  fi
  if (( code < 32 || code == 127 )); then
    return 1
  fi
  return 0
}

# ---------- parser globals ----------
typeset DOC="" LEN=0 POS=1
typeset CUR_TABLE="" KEY_SERIAL="" KEY_COUNT=0 ARRAY_SERIAL=0
typeset -a KEY_PART
typeset -A KIND
typeset PARSED_STRING OUT="" DECODE_NOW=0
typeset PRIM_KIND="" PRIM_BOOL=""
typeset TARGET_COUNT=0 TARGET_KIND="" TARGET_START=0 TARGET_END=0 TARGET_BOOL=""
TARGET_PATH='8:delivery6:alerts7:enabled'

in_delim() {
  local c=$1
  [[ -z $c || $c == ' ' || $c == $'\t' || $c == $'\n' || $c == $'\r' || $c == '#' || $c == ',' || $c == ']' || $c == '}' ]]
}

skip_ws() {
  local c
  while (( POS <= LEN )); do
    c=${DOC[$POS]}
    if [[ $c == ' ' || $c == $'\t' ]]; then
      ((POS++))
    else
      break
    fi
  done
}

skip_ws_nl_comments() {
  # Used in arrays (newlines and comments are whitespace there)
  local c
  while (( POS <= LEN )); do
    c=${DOC[$POS]}
    if [[ $c == ' ' || $c == $'\t' ]]; then
      ((POS++))
    elif [[ $c == $'\n' ]]; then
      ((POS++))
    elif [[ $c == $'\r' ]]; then
      if (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; then
        ((POS+=2))
      else
        fail "bare CR"
      fi
    elif [[ $c == '#' ]]; then
      parse_comment
    else
      break
    fi
  done
}

parse_comment() {
  local c code
  ((POS++)) # #
  while (( POS <= LEN )); do
    c=${DOC[$POS]}
    if [[ $c == $'\n' ]]; then
      break
    elif [[ $c == $'\r' ]]; then
      if (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; then
        break
      else
        fail "bare CR in comment"
      fi
    fi
    code=$(( #c ))
    if (( (code < 32 && code != 9) || code == 127 )); then
      fail "control character in comment"
    fi
    ((POS++))
  done
}

consume_newline() {
  local c
  if (( POS > LEN )); then
    return 1
  fi
  c=${DOC[$POS]}
  if [[ $c == $'\n' ]]; then
    ((POS++))
    return 0
  fi
  if [[ $c == $'\r' ]]; then
    if (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; then
      ((POS+=2))
      return 0
    fi
  fi
  return 1
}

# ---------- escapes / strings ----------
hexval() {
  local c=$1 code
  code=$(( #c ))
  if (( code >= 48 && code <= 57 )); then
    REPLY=$((code - 48))
  elif (( code >= 65 && code <= 70 )); then
    REPLY=$((code - 55))
  elif (( code >= 97 && code <= 102 )); then
    REPLY=$((code - 87))
  else
    return 1
  fi
  return 0
}

parse_escape() {
  # POS is just after backslash. Handles normal basic-string escapes.
  local c cp h i d
  if (( POS > LEN )); then fail "unterminated escape"; fi
  c=${DOC[$POS]}
  case $c in
    b) ((NO_DECODE)) || OUT+=$'\b'; ((POS++));;
    t) ((NO_DECODE)) || OUT+=$'\t'; ((POS++));;
    n) ((NO_DECODE)) || OUT+=$'\n'; ((POS++));;
    f) ((NO_DECODE)) || OUT+=$'\f'; ((POS++));;
    r) ((NO_DECODE)) || OUT+=$'\r'; ((POS++));;
    '"') ((NO_DECODE)) || OUT+='"'; ((POS++));;
    '\') ((NO_DECODE)) || OUT+='\'; ((POS++));;
    u|U)
      if [[ $c == u ]]; then
        if (( POS + 4 > LEN )); then fail "short unicode escape"; fi
        ((POS++))
        cp=0
        for (( i = 0; i < 4; i++ )); do
          if ! hexval "${DOC[$POS]}"; then fail "bad unicode escape"; fi
          d=$REPLY
          cp=$(( (cp << 4) | d ))
          ((POS++))
        done
      else
        if (( POS + 8 > LEN )); then fail "short unicode escape"; fi
        ((POS++))
        cp=0
        for (( i = 0; i < 8; i++ )); do
          if ! hexval "${DOC[$POS]}"; then fail "bad unicode escape"; fi
          d=$REPLY
          cp=$(( (cp << 4) | d ))
          ((POS++))
        done
      fi
      if (( cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) )); then
        fail "invalid unicode scalar"
      fi
      if (( ! NO_DECODE )); then append_utf8 "$cp"; fi
      ;;
    *) fail "invalid escape" ;;
  esac
}

parse_basic_single() {
  # POS at opening ". Sets PARSED_STRING; OUT gets decoded if !NO_DECODE.
  local c code
  ((POS++)) # opening
  OUT=""
  while (( POS <= LEN )); do
    c=${DOC[$POS]}
    if [[ $c == '"' ]]; then
      ((POS++))
      PARSED_STRING=$OUT
      return 0
    elif [[ $c == '\' ]]; then
      ((POS++))
      parse_escape
    elif [[ $c == $'\n' || $c == $'\r' ]]; then
      fail "newline in basic string"
    else
      code=$(( #c ))
      if (( (code < 32 && code != 9) || code == 127 )); then
        fail "control in basic string"
      fi
      if (( ! NO_DECODE )); then OUT+=$c; fi
      ((POS++))
    fi
  done
  fail "unterminated basic string"
}

parse_literal_single() {
  # POS at opening '. Sets PARSED_STRING.
  local c code start
  ((POS++))
  if (( NO_DECODE )); then
    start=$POS
    while (( POS <= LEN )); do
      c=${DOC[$POS]}
      if [[ $c == "'" ]]; then
        PARSED_STRING=""
        ((POS++))
        return 0
      elif [[ $c == $'\n' || $c == $'\r' ]]; then
        fail "newline in literal string"
      else
        code=$(( #c ))
        if (( (code < 32 && code != 9) || code == 127 )); then
          fail "control in literal string"
        fi
        ((POS++))
      fi
    done
  else
    OUT=""
    while (( POS <= LEN )); do
      c=${DOC[$POS]}
      if [[ $c == "'" ]]; then
        PARSED_STRING=$OUT
        ((POS++))
        return 0
      elif [[ $c == $'\n' || $c == $'\r' ]]; then
        fail "newline in literal string"
      else
        code=$(( #c ))
        if (( (code < 32 && code != 9) || code == 127 )); then
          fail "control in literal string"
        fi
        OUT+=$c
        ((POS++))
      fi
    done
  fi
  fail "unterminated literal string"
}

parse_basic_multiline() {
  # POS at first of three opening quotes; value only (NO_DECODE must be 1).
  local c code qcount
  ((POS+=3))
  # trim immediately following newline
  if (( POS <= LEN )); then
    if [[ ${DOC[$POS]} == $'\n' ]]; then
      ((POS++))
    elif [[ ${DOC[$POS]} == $'\r' ]]; then
      if (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; then
        ((POS+=2))
      else
        fail "bare CR in multiline string"
      fi
    fi
  fi
  while (( POS <= LEN )); do
    c=${DOC[$POS]}
    if [[ $c == '"' ]]; then
      qcount=0
      while (( POS + qcount <= LEN )) && [[ ${DOC[$((POS+qcount))]} == '"' ]]; do
        ((qcount++))
      done
      if (( qcount >= 3 )); then
        if (( qcount > 5 )); then fail "too many quotes in multiline string"; fi
        ((POS += qcount))
        return 0
      fi
      ((POS += qcount))
    elif [[ $c == '\' ]]; then
      ((POS++))
      if (( POS > LEN )); then fail "unterminated multiline escape"; fi
      # line-ending backslash may have optional spaces/tabs before newline
      local p save
      save=$POS
      while (( POS <= LEN )); do
        c=${DOC[$POS]}
        if [[ $c == ' ' || $c == $'\t' ]]; then ((POS++)); else break; fi
      done
      if (( POS <= LEN )) && { [[ ${DOC[$POS]} == $'\n' ]] || { [[ ${DOC[$POS]} == $'\r' ]] && (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; }; }; then
        consume_newline || fail "newline trim"
        # trim all following whitespace and newlines
        while (( POS <= LEN )); do
          c=${DOC[$POS]}
          if [[ $c == ' ' || $c == $'\t' || $c == $'\n' ]]; then
            ((POS++))
          elif [[ $c == $'\r' ]]; then
            if (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; then
              ((POS+=2))
            else
              fail "bare CR in multiline string"
            fi
          else
            break
          fi
        done
      else
        POS=$save
        parse_escape
      fi
    elif [[ $c == $'\n' ]]; then
      ((POS++))
    elif [[ $c == $'\r' ]]; then
      if (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; then
        ((POS+=2))
      else
        fail "bare CR in multiline string"
      fi
    else
      code=$(( #c ))
      if (( (code < 32 && code != 9) || code == 127 )); then
        fail "control in multiline string"
      fi
      ((POS++))
    fi
  done
  fail "unterminated multiline basic string"
}

parse_literal_multiline() {
  # POS at first of three opening single quotes; value only.
  local c code qcount
  ((POS+=3))
  if (( POS <= LEN )); then
    if [[ ${DOC[$POS]} == $'\n' ]]; then
      ((POS++))
    elif [[ ${DOC[$POS]} == $'\r' ]]; then
      if (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; then
        ((POS+=2))
      else
        fail "bare CR in multiline literal string"
      fi
    fi
  fi
  while (( POS <= LEN )); do
    c=${DOC[$POS]}
    if [[ $c == "'" ]]; then
      qcount=0
      while (( POS + qcount <= LEN )) && [[ ${DOC[$((POS+qcount))]} == "'" ]]; do
        ((qcount++))
      done
      if (( qcount >= 3 )); then
        if (( qcount > 5 )); then fail "too many quotes in multiline literal"; fi
        ((POS += qcount))
        return 0
      fi
      ((POS += qcount))
    elif [[ $c == $'\n' ]]; then
      ((POS++))
    elif [[ $c == $'\r' ]]; then
      if (( POS < LEN )) && [[ ${DOC[$((POS+1))]} == $'\n' ]]; then
        ((POS+=2))
      else
        fail "bare CR in multiline literal"
      fi
    else
      code=$(( #c ))
      if (( (code < 32 && code != 9) || code == 127 )); then
        fail "control in multiline literal"
      fi
      ((POS++))
    fi
  done
  fail "unterminated multiline literal string"
}

# ---------- keys ----------
parse_key() {
  local c start seg ser
  KEY_SERIAL=""
  KEY_COUNT=0
  KEY_PART=()
  skip_ws
  while :; do
    if (( POS > LEN )); then fail "missing key"; fi
    c=${DOC[$POS]}
    if [[ $c == '"' ]]; then
      # multiline not allowed for keys
      if (( POS + 2 <= LEN )) && [[ ${DOC[$POS,$((POS+2))]} == '"""' ]]; then
        fail "multiline key"
      fi
      NO_DECODE=0
      parse_basic_single
      seg=$PARSED_STRING
    elif [[ $c == "'" ]]; then
      if (( POS + 2 <= LEN )) && [[ ${DOC[$POS,$((POS+2))]} == "'''" ]]; then
        fail "multiline key"
      fi
      NO_DECODE=0
      parse_literal_single
      seg=$PARSED_STRING
    else
      start=$POS
      while (( POS <= LEN )); do
        c=${DOC[$POS]}
        if [[ $c == [A-Za-z0-9_-] ]]; then
          ((POS++))
        else
          break
        fi
      done
      if (( POS == start )); then fail "invalid key"; fi
      seg=${DOC[$start,$((POS-1))]}
    fi
    ser="${#seg}:${seg}"
    ((KEY_COUNT++))
    KEY_PART[$KEY_COUNT]=$ser
    KEY_SERIAL+=$ser
    skip_ws
    if (( POS <= LEN )) && [[ ${DOC[$POS]} == '.' ]]; then
      ((POS++))
      skip_ws
      if (( POS > LEN )); then fail "trailing dot in key"; fi
    else
      break
    fi
  done
}

# ---------- semantic symbol tracking ----------
define_keyval() {
  # $1 base serialized path
  local base=$1 full p prefix="" j k
  for (( j = 1; j < KEY_COUNT; j++ )); do
    prefix+="${KEY_PART[$j]}"
    p="${base}${prefix}"
    if (( ${+KIND[$p]} )); then
      k=${KIND[$p]}
      if [[ $k != DOTTED && $k != IMPLICIT ]]; then
        fail "key path traverses non-table"
      fi
    else
      KIND[$p]=DOTTED
    fi
  done
  full="${base}${KEY_SERIAL}"
  if (( ${+KIND[$full]} )); then
    fail "duplicate key"
  fi
  KIND[$full]=VALUE
  REPLY=$full
}

define_table_header() {
  # Uses KEY_PART/KEY_COUNT. $1 is 1 for array table, 0 otherwise.
  local is_arr=$1 p="" j k has_arr=0
  for (( j = 1; j < KEY_COUNT; j++ )); do
    p+="${KEY_PART[$j]}"
    if (( ${+KIND[$p]} )); then
      k=${KIND[$p]}
      if [[ $k == ARRAY ]]; then
        has_arr=1
      elif [[ $k == VALUE || $k == INLINE ]]; then
        fail "table path traverses value"
      fi
    else
      KIND[$p]=IMPLICIT
    fi
  done
  p+="${KEY_PART[$KEY_COUNT]}"
  if (( is_arr )); then
    if (( ${+KIND[$p]} )); then
      k=${KIND[$p]}
      if [[ $k != ARRAY ]]; then
        fail "array table redefines existing key"
      fi
    else
      KIND[$p]=ARRAY
    fi
    has_arr=1
  else
    if (( ${+KIND[$p]} )); then
      k=${KIND[$p]}
      if [[ $k == VALUE || $k == ARRAY || $k == INLINE ]]; then
        fail "table redefinition"
      elif [[ $k == IMPLICIT ]]; then
        KIND[$p]=EXPLICIT
      elif (( has_arr )); then
        : # subtables under distinct array-of-table elements may repeat
      else
        fail "table redefinition"
      fi
    else
      KIND[$p]=EXPLICIT
    fi
  fi
  if (( has_arr )); then
    ((ARRAY_SERIAL++))
    CUR_TABLE="${p}#${ARRAY_SERIAL}#"
  else
    CUR_TABLE=$p
  fi
}

# ---------- numbers and dates ----------
validate_number() {
  local t=$1 re
  case $t in
    inf|+inf|-inf|nan|+nan|-nan)
      PRIM_KIND=number
      return 0
      ;;
  esac
  if [[ $t == 0x* ]]; then
    re='^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$'
    [[ $t =~ $re ]] || fail "invalid hex integer"
    PRIM_KIND=number
    return 0
  elif [[ $t == 0o* ]]; then
    re='^0o[0-7](_?[0-7])*$'
    [[ $t =~ $re ]] || fail "invalid octal integer"
    PRIM_KIND=number
    return 0
  elif [[ $t == 0b* ]]; then
    re='^0b[01](_?[01])*$'
    [[ $t =~ $re ]] || fail "invalid binary integer"
    PRIM_KIND=number
    return 0
  fi
  re='^[+-]?(0|[1-9](_?[0-9])*)$'
  if [[ $t =~ $re ]]; then
    PRIM_KIND=number
    return 0
  fi
  re='^[+-]?(0|[1-9](_?[0-9])*)(\.[0-9](_?[0-9])*)?([eE][+-]?[0-9](_?[0-9])*)?$'
  if [[ $t =~ $re ]]; then
    if [[ $t == *.* || $t == *e* || $t == *E* ]]; then
      PRIM_KIND=number
      return 0
    fi
  fi
  fail "invalid number or token"
}

days_in_month() {
  local y=$1 m=$2
  case $m in
    1|3|5|7|8|10|12) REPLY=31;;
    4|6|9|11) REPLY=30;;
    2)
      if (( (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 )); then
        REPLY=29
      else
        REPLY=28
      fi
      ;;
    *) REPLY=0;;
  esac
}

validate_date_part() {
  local y=$1 m=$2 d=$3 max
  (( y >= 1 && y <= 9999 )) || fail "invalid year"
  (( m >= 1 && m <= 12 )) || fail "invalid month"
  days_in_month "$y" "$m"
  max=$REPLY
  (( d >= 1 && d <= max )) || fail "invalid day"
}

validate_time_part() {
  local h=$1 mi=$2 se=$3
  (( h <= 23 && mi <= 59 && se <= 59 )) || fail "invalid time"
}

try_parse_datetime() {
  # Returns 0 if consumed a date/time token; otherwise 1 with POS unchanged.
  local save=$POS s y m d h mi se c p sep rest
  (( POS + 9 <= LEN )) || return 1
  s=${DOC[$POS,$((POS+9))]}
  if [[ $s == [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] ]]; then
    y=${s[1,4]}; m=${s[6,7]}; d=${s[9,10]}
    validate_date_part "$((10#$y))" "$((10#$m))" "$((10#$d))"
    ((POS+=10))
    # possible date-time
    if (( POS <= LEN )); then
      c=${DOC[$POS]}
      if [[ $c == 'T' || $c == 't' ]]; then
        ((POS++))
        sep=1
      elif [[ $c == ' ' ]]; then
        # space is a datetime separator only if a valid-looking time follows immediately
        if (( POS + 8 <= LEN )); then
          s=${DOC[$((POS+1)),$((POS+8))]}
          if [[ $s == [0-9][0-9]:[0-9][0-9]:[0-9][0-9] ]]; then
            ((POS++))
            sep=1
          else
            sep=0
          fi
        else
          sep=0
        fi
      else
        sep=0
      fi
      if (( sep )); then
        (( POS + 7 <= LEN )) || fail "short datetime time"
        s=${DOC[$POS,$((POS+7))]}
        [[ $s == [0-9][0-9]:[0-9][0-9]:[0-9][0-9] ]] || fail "invalid datetime time"
        h=$((10#${s[1,2]})); mi=$((10#${s[4,5]})); se=$((10#${s[7,8]}))
        validate_time_part "$h" "$mi" "$se"
        ((POS+=8))
        if (( POS <= LEN )) && [[ ${DOC[$POS]} == '.' ]]; then
          ((POS++))
          p=$POS
          while (( POS <= LEN )); do
            c=${DOC[$POS]}
            if [[ $c == [0-9] ]]; then ((POS++)); else break; fi
          done
          (( POS > p )) || fail "empty fractional seconds"
        fi
        # optional offset
        if (( POS <= LEN )); then
          c=${DOC[$POS]}
          if [[ $c == 'Z' || $c == 'z' ]]; then
            ((POS++))
          elif [[ $c == '+' || $c == '-' ]]; then
            (( POS + 5 <= LEN )) || fail "short timezone offset"
            s=${DOC[$((POS+1)),$((POS+5))]}
            [[ $s == [0-9][0-9]:[0-9][0-9] ]] || fail "invalid timezone offset"
            h=$((10#${s[1,2]})); mi=$((10#${s[4,5]}))
            (( h <= 23 && mi <= 59 )) || fail "timezone out of range"
            ((POS+=6))
          fi
        fi
      fi
    fi
    c=""
    (( POS <= LEN )) && c=${DOC[$POS]}
    in_delim "$c" || fail "trailing characters after date/time"
    PRIM_KIND=datetime
    return 0
  fi
  # local time
  (( POS + 7 <= LEN )) || return 1
  s=${DOC[$POS,$((POS+7))]}
  if [[ $s == [0-9][0-9]:[0-9][0-9]:[0-9][0-9] ]]; then
    h=$((10#${s[1,2]})); mi=$((10#${s[4,5]})); se=$((10#${s[7,8]}))
    validate_time_part "$h" "$mi" "$se"
    ((POS+=8))
    if (( POS <= LEN )) && [[ ${DOC[$POS]} == '.' ]]; then
      ((POS++))
      p=$POS
      while (( POS <= LEN )); do
        c=${DOC[$POS]}
        if [[ $c == [0-9] ]]; then ((POS++)); else break; fi
      done
      (( POS > p )) || fail "empty fractional seconds"
    fi
    c=""
    (( POS <= LEN )) && c=${DOC[$POS]}
    in_delim "$c" || fail "trailing characters after local time"
    PRIM_KIND=datetime
    return 0
  fi
  POS=$save
  return 1
}

parse_primitive() {
  local start c tok p
  start=$POS
  if try_parse_datetime; then
    return 0
  fi
  POS=$start
  while (( POS <= LEN )); do
    c=${DOC[$POS]}
    if in_delim "$c"; then break; fi
    ((POS++))
  done
  (( POS > start )) || fail "missing value"
  tok=${DOC[$start,$((POS-1))]}
  if [[ $tok == true || $tok == false ]]; then
    PRIM_KIND=bool
    PRIM_BOOL=$tok
    return 0
  fi
  PRIM_BOOL=""
  validate_number "$tok"
}

# ---------- values ----------
parse_value() {
  # $1 = base path key for inline table values; $2 = 1 if this value is target
  local base=$1 is_target=$2 start kind boolv c next2 next3
  start=$POS
  if (( POS > LEN )); then fail "missing value"; fi
  c=${DOC[$POS]}
  boolv=""
  case $c in
    '"')
      if (( POS + 2 <= LEN )) && [[ ${DOC[$POS,$((POS+2))]} == '"""' ]]; then
        NO_DECODE=1
        parse_basic_multiline
      else
        NO_DECODE=1
        parse_basic_single
      fi
      kind=string
      ;;
    "'")
      if (( POS + 2 <= LEN )) && [[ ${DOC[$POS,$((POS+2))]} == "'''" ]]; then
        parse_literal_multiline
      else
        NO_DECODE=1
        parse_literal_single
      fi
      kind=string
      ;;
    '[')
      parse_array "${base}#"
      kind=array
      ;;
    '{')
      parse_inline_table "$base"
      kind=inline
      ;;
    *)
      parse_primitive
      kind=$PRIM_KIND
      if [[ $kind == bool ]]; then boolv=$PRIM_BOOL; fi
      ;;
  esac
  if (( is_target )); then
    (( TARGET_COUNT++ ))
    TARGET_KIND=$kind
    TARGET_START=$start
    TARGET_END=$((POS-1))
    TARGET_BOOL=$boolv
  fi
}

parse_array() {
  local base=$1 c
  ((POS++)) # [
  skip_ws_nl_comments
  if (( POS <= LEN )) && [[ ${DOC[$POS]} == ']' ]]; then
    ((POS++))
    return 0
  fi
  while :; do
    skip_ws_nl_comments
    if (( POS > LEN )); then fail "unterminated array"; fi
    if [[ ${DOC[$POS]} == ']' ]]; then fail "trailing comma handling"; fi
    parse_value "$base" 0
    skip_ws_nl_comments
    if (( POS > LEN )); then fail "unterminated array"; fi
    c=${DOC[$POS]}
    if [[ $c == ',' ]]; then
      ((POS++))
      skip_ws_nl_comments
      if (( POS <= LEN )) && [[ ${DOC[$POS]} == ']' ]]; then
        ((POS++))
        return 0
      fi
    elif [[ $c == ']' ]]; then
      ((POS++))
      return 0
    else
      fail "invalid array separator"
    fi
  done
}

parse_inline_table() {
  local base=$1 c
  ((POS++)) # {
  skip_ws
  if (( POS <= LEN )) && [[ ${DOC[$POS]} == '}' ]]; then
    ((POS++))
    return 0
  fi
  while :; do
    skip_ws
    if (( POS > LEN )); then fail "unterminated inline table"; fi
    c=${DOC[$POS]}
    if [[ $c == $'\n' || $c == $'\r' || $c == '#' ]]; then
      fail "newline/comment in inline table"
    fi
    parse_key
    skip_ws
    if (( POS > LEN )) || [[ ${DOC[$POS]} != '=' ]]; then
      fail "missing = in inline table"
    fi
    ((POS++))
    skip_ws
    define_keyval "$base"
    local full=$REPLY
    local is_t=0
    if [[ $full == $TARGET_PATH ]]; then is_t=1; fi
    parse_value "$full" "$is_t"
    skip_ws
    if (( POS > LEN )); then fail "unterminated inline table"; fi
    c=${DOC[$POS]}
    if [[ $c == ',' ]]; then
      ((POS++))
      skip_ws
      if (( POS <= LEN )) && [[ ${DOC[$POS]} == '}' ]]; then
        fail "trailing comma in inline table"
      fi
    elif [[ $c == '}' ]]; then
      ((POS++))
      return 0
    elif [[ $c == $'\n' || $c == $'\r' || $c == '#' ]]; then
      fail "newline/comment in inline table"
    else
      fail "invalid inline table separator"
    fi
  done
}

# ---------- document ----------
parse_table_header() {
  local is_arr=0 c
  ((POS++)) # [
  if (( POS <= LEN )) && [[ ${DOC[$POS]} == '[' ]]; then
    is_arr=1
    ((POS++))
  fi
  skip_ws
  parse_key
  skip_ws
  if (( POS > LEN )) || [[ ${DOC[$POS]} != ']' ]]; then
    fail "unterminated table header"
  fi
  ((POS++))
  if (( is_arr )); then
    if (( POS > LEN )) || [[ ${DOC[$POS]} != ']' ]]; then
      fail "unterminated array table header"
    fi
    ((POS++))
  fi
  define_table_header "$is_arr"
}

parse_keyval_document() {
  local full is_t=0
  parse_key
  skip_ws
  if (( POS > LEN )) || [[ ${DOC[$POS]} != '=' ]]; then
    fail "missing ="
  fi
  ((POS++))
  skip_ws
  define_keyval "$CUR_TABLE"
  full=$REPLY
  if [[ $full == $TARGET_PATH ]]; then is_t=1; fi
  parse_value "$full" "$is_t"
}

validate_utf8_doc() {
  local i=1 c b1 b n code j
  while (( i <= LEN )); do
    c=${DOC[$i]}
    b1=$(( #c ))
    if (( b1 == 0 )); then
      fail "NUL byte"
    fi
    if (( b1 < 0x80 )); then
      ((i++))
      continue
    fi
    if (( b1 >= 0xC2 && b1 <= 0xDF )); then
      n=1; code=$((b1 & 0x1F))
    elif (( b1 >= 0xE0 && b1 <= 0xEF )); then
      n=2; code=$((b1 & 0x0F))
    elif (( b1 >= 0xF0 && b1 <= 0xF4 )); then
      n=3; code=$((b1 & 0x07))
    else
      fail "invalid UTF-8"
    fi
    (( i + n <= LEN )) || fail "truncated UTF-8"
    for (( j = 1; j <= n; j++ )); do
      c=${DOC[$((i + j))]}
      b=$(( #c ))
      (( b >= 0x80 && b <= 0xBF )) || fail "invalid UTF-8"
      code=$(( (code << 6) | (b & 0x3F) ))
    done
    if (( n == 2 )); then
      (( code >= 0x800 )) || fail "overlong UTF-8"
    elif (( n == 3 )); then
      (( code >= 0x10000 && code <= 0x10FFFF )) || fail "invalid UTF-8 scalar"
    fi
    if (( code >= 0xD800 && code <= 0xDFFF )); then
      fail "UTF-8 surrogate"
    fi
    i=$((i + n + 1))
  done
}

parse_document() {
  local c
  POS=1
  CUR_TABLE=""
  ARRAY_SERIAL=0
  KIND=()
  LEN=${#DOC}
  validate_utf8_doc
  while (( POS <= LEN )); do
    skip_ws
    if (( POS > LEN )); then break; fi
    c=${DOC[$POS]}
    if [[ $c == $'\n' || $c == $'\r' ]]; then
      consume_newline || fail "bare CR"
      continue
    fi
    if [[ $c == '#' ]]; then
      parse_comment
      if (( POS <= LEN )); then consume_newline || fail "bare CR"; fi
      continue
    fi
    if [[ $c == '[' ]]; then
      parse_table_header
    else
      parse_keyval_document
    fi
    skip_ws
    if (( POS <= LEN )) && [[ ${DOC[$POS]} == '#' ]]; then
      parse_comment
    fi
    if (( POS <= LEN )); then
      consume_newline || fail "expected newline"
    fi
  done
}

# ---------- main ----------
if (( $# != 1 )); then
  fail "usage: solution.zsh ROOT"
fi
root=$1
if [[ -z "$root" || ! -d "$root" || -L "$root" ]]; then
  fail "ROOT is not a directory"
fi
if [[ $root == / ]]; then
  file=/monitor.toml
else
  if [[ $root == */ ]]; then
    file="${root}monitor.toml"
  else
    file="$root/monitor.toml"
  fi
fi
if [[ ! -f "$file" || -L "$file" || ! -r "$file" ]]; then
  fail "monitor.toml is not a readable regular file"
fi

content=$( { cat -- "$file"; __cat_rc=$?; print -n 'X'; exit $__cat_rc; } )
__read_rc=$?
if (( __read_rc != 0 )); then
  fail "could not read monitor.toml"
fi
# Strip exactly the sentinel appended after the file bytes.
content=${content%X}
DOC=$content

init_bytechars
parse_document

if (( TARGET_COUNT == 0 )); then
  fail "delivery.alerts.enabled is missing"
fi
if (( TARGET_COUNT > 1 )); then
  fail "duplicate delivery.alerts.enabled"
fi
if [[ $TARGET_KIND != bool ]]; then
  fail "delivery.alerts.enabled is not a boolean"
fi
if [[ $TARGET_BOOL == true ]]; then
  exit 0
fi
if [[ $TARGET_BOOL != false ]]; then
  fail "delivery.alerts.enabled has invalid boolean"
fi
if [[ ${DOC[$TARGET_START,$TARGET_END]} != false ]]; then
  fail "internal span mismatch"
fi

prefix=""
if (( TARGET_START > 1 )); then
  prefix=${DOC[1,$((TARGET_START - 1))]}
fi
suffix=""
if (( TARGET_END < LEN )); then
  suffix=${DOC[$((TARGET_END + 1)),-1]}
fi
newdoc="${prefix}true${suffix}"

if ! print -rn -- "$newdoc" > "$file"; then
  fail "could not write monitor.toml"
fi
exit 0

#!/bin/zsh -f
# Enable delivery.alerts.enabled in ROOT/monitor.toml, preserving all other bytes.

emulate -L zsh
setopt no_unset
LC_ALL=C
export LC_ALL

typeset -g CONTENT=""
typeset -gi P=1 N=0
typeset -ga CUR_TABLE KEY_SEGS PATH_STACK
typeset -gA NODE_TYPES
typeset -gi GLOBAL_TRACK=1
typeset -g VAL_TYPE=""
typeset -gi VAL_BOOL_S=0 VAL_BOOL_E=0
typeset -g STR_DECODED=""
typeset -g BARE_TYPE=""
typeset -gi TARGET_FOUND=0 TARGET_BLOCKED=0
typeset -g TARGET_TYPE=""
typeset -gi TARGET_S=0 TARGET_E=0
typeset -g TARGET_BOOL=""
typeset -g TARGET_ID="8:delivery6:alerts7:enabled"

_append_byte() {
  local v=$1 h b
  printf -v h '%02x' "$v"
  printf -v b "\\x$h"
  STR_DECODED+="$b"
}

_append_codepoint() {
  local cp=$1 b1 b2 b3 b4
  if (( cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) )); then
    return 1
  fi
  if (( cp == 0 )); then
    STR_DECODED+=$'\x01'
  elif (( cp <= 0x7F )); then
    _append_byte "$cp" || return 1
  elif (( cp <= 0x7FF )); then
    b1=$(( 0xC0 | (cp >> 6) ))
    b2=$(( 0x80 | (cp & 0x3F) ))
    _append_byte "$b1" || return 1
    _append_byte "$b2" || return 1
  elif (( cp <= 0xFFFF )); then
    b1=$(( 0xE0 | (cp >> 12) ))
    b2=$(( 0x80 | ((cp >> 6) & 0x3F) ))
    b3=$(( 0x80 | (cp & 0x3F) ))
    _append_byte "$b1" || return 1
    _append_byte "$b2" || return 1
    _append_byte "$b3" || return 1
  else
    b1=$(( 0xF0 | (cp >> 18) ))
    b2=$(( 0x80 | ((cp >> 12) & 0x3F) ))
    b3=$(( 0x80 | ((cp >> 6) & 0x3F) ))
    b4=$(( 0x80 | (cp & 0x3F) ))
    _append_byte "$b1" || return 1
    _append_byte "$b2" || return 1
    _append_byte "$b3" || return 1
    _append_byte "$b4" || return 1
  fi
  return 0
}

_validate_utf8() {
  local i=1 c c2 c3 c4
  local -i n=$N
  while (( i <= n )); do
    c=${CONTENT[i]}
    (( c = #c ))
    if (( c < 0x80 )); then
      (( i++ ))
    elif (( c >= 0xC2 && c <= 0xDF )); then
      (( i + 1 <= n )) || return 1
      c2=${CONTENT[i+1]}; (( c2 = #c2 ))
      (( c2 >= 0x80 && c2 <= 0xBF )) || return 1
      (( i += 2 ))
    elif (( c == 0xE0 )); then
      (( i + 2 <= n )) || return 1
      c2=${CONTENT[i+1]}; (( c2 = #c2 ))
      c3=${CONTENT[i+2]}; (( c3 = #c3 ))
      (( c2 >= 0xA0 && c2 <= 0xBF && c3 >= 0x80 && c3 <= 0xBF )) || return 1
      (( i += 3 ))
    elif (( (c >= 0xE1 && c <= 0xEC) || (c >= 0xEE && c <= 0xEF) )); then
      (( i + 2 <= n )) || return 1
      c2=${CONTENT[i+1]}; (( c2 = #c2 ))
      c3=${CONTENT[i+2]}; (( c3 = #c3 ))
      (( c2 >= 0x80 && c2 <= 0xBF && c3 >= 0x80 && c3 <= 0xBF )) || return 1
      (( i += 3 ))
    elif (( c == 0xED )); then
      (( i + 2 <= n )) || return 1
      c2=${CONTENT[i+1]}; (( c2 = #c2 ))
      c3=${CONTENT[i+2]}; (( c3 = #c3 ))
      (( c2 >= 0x80 && c2 <= 0x9F && c3 >= 0x80 && c3 <= 0xBF )) || return 1
      (( i += 3 ))
    elif (( c == 0xF0 )); then
      (( i + 3 <= n )) || return 1
      c2=${CONTENT[i+1]}; (( c2 = #c2 ))
      c3=${CONTENT[i+2]}; (( c3 = #c3 ))
      c4=${CONTENT[i+3]}; (( c4 = #c4 ))
      (( c2 >= 0x90 && c2 <= 0xBF && c3 >= 0x80 && c3 <= 0xBF && c4 >= 0x80 && c4 <= 0xBF )) || return 1
      (( i += 4 ))
    elif (( c >= 0xF1 && c <= 0xF3 )); then
      (( i + 3 <= n )) || return 1
      c2=${CONTENT[i+1]}; (( c2 = #c2 ))
      c3=${CONTENT[i+2]}; (( c3 = #c3 ))
      c4=${CONTENT[i+3]}; (( c4 = #c4 ))
      (( c2 >= 0x80 && c2 <= 0xBF && c3 >= 0x80 && c3 <= 0xBF && c4 >= 0x80 && c4 <= 0xBF )) || return 1
      (( i += 4 ))
    elif (( c == 0xF4 )); then
      (( i + 3 <= n )) || return 1
      c2=${CONTENT[i+1]}; (( c2 = #c2 ))
      c3=${CONTENT[i+2]}; (( c3 = #c3 ))
      c4=${CONTENT[i+3]}; (( c4 = #c4 ))
      (( c2 >= 0x80 && c2 <= 0x8F && c3 >= 0x80 && c3 <= 0xBF && c4 >= 0x80 && c4 <= 0xBF )) || return 1
      (( i += 4 ))
    else
      return 1
    fi
  done
  return 0
}

_skip_ws() {
  local ch code
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 32 || code == 9 )); then
      (( P++ ))
    else
      break
    fi
  done
  return 0
}

_parse_comment_body() {
  local ch code
  if (( P > N )) || [[ ${CONTENT[P]} != '#' ]]; then
    return 1
  fi
  (( P++ ))
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 10 || code == 13 )); then
      break
    elif (( code == 9 || code >= 0x20 && code != 0x7F )); then
      (( P++ ))
    else
      return 1
    fi
  done
  return 0
}

_consume_line_end() {
  local ch
  if (( P > N )); then
    return 0
  fi
  ch=${CONTENT[P]}
  if [[ $ch == $'\n' ]]; then
    (( P++ ))
    return 0
  elif [[ $ch == $'\r' ]]; then
    (( P + 1 <= N )) || return 1
    if [[ ${CONTENT[P+1]} == $'\n' ]]; then
      (( P += 2 ))
      return 0
    fi
    return 1
  fi
  return 1
}

_finish_statement_line() {
  _skip_ws || return 1
  if (( P <= N )) && [[ ${CONTENT[P]} == '#' ]]; then
    _parse_comment_body || return 1
  fi
  if (( P > N )); then
    return 0
  fi
  _consume_line_end || return 1
  return 0
}

_parse_escape_single() {
  # P points just after backslash
  local ch h1 h2 cp
  local -i code
  if (( P > N )); then
    return 1
  fi
  ch=${CONTENT[P]}
  case "$ch" in
    b) _append_codepoint 8 || return 1; (( P++ )); return 0 ;;
    t) _append_codepoint 9 || return 1; (( P++ )); return 0 ;;
    n) _append_codepoint 10 || return 1; (( P++ )); return 0 ;;
    f) _append_codepoint 12 || return 1; (( P++ )); return 0 ;;
    r) _append_codepoint 13 || return 1; (( P++ )); return 0 ;;
    '"') _append_codepoint 34 || return 1; (( P++ )); return 0 ;;
    '\') _append_codepoint 92 || return 1; (( P++ )); return 0 ;;
    u)
      (( P + 4 <= N )) || return 1
      h1=${CONTENT[P+1,P+4]}
      if [[ ! $h1 =~ '^[0-9A-Fa-f]{4}$' ]]; then return 1; fi
      cp=$(( 16#$h1 ))
      _append_codepoint "$cp" || return 1
      (( P += 5 ))
      return 0
      ;;
    U)
      (( P + 8 <= N )) || return 1
      h1=${CONTENT[P+1,P+8]}
      if [[ ! $h1 =~ '^[0-9A-Fa-f]{8}$' ]]; then return 1; fi
      cp=$(( 16#$h1 ))
      _append_codepoint "$cp" || return 1
      (( P += 9 ))
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

_parse_basic_string() {
  # P at opening quote; single-line basic string
  local ch code
  local -i c
  if (( P > N )) || [[ ${CONTENT[P]} != '"' ]]; then
    return 1
  fi
  STR_DECODED=""
  (( P++ ))
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 34 )); then
      (( P++ ))
      return 0
    elif (( code == 92 )); then
      (( P++ ))
      _parse_escape_single || return 1
    elif (( code == 9 || code >= 0x20 && code != 0x7F )); then
      STR_DECODED+="$ch"
      (( P++ ))
    else
      return 1
    fi
  done
  return 1
}

_parse_literal_string() {
  # P at opening single quote; single-line literal string
  local ch code
  if (( P > N )) || [[ ${CONTENT[P]} != "'" ]]; then
    return 1
  fi
  STR_DECODED=""
  (( P++ ))
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 39 )); then
      (( P++ ))
      return 0
    elif (( code == 9 || code >= 0x20 && code != 0x7F )); then
      STR_DECODED+="$ch"
      (( P++ ))
    else
      return 1
    fi
  done
  return 1
}

_parse_ml_basic_string() {
  # P at first quote of """
  local ch ch2 ch3
  local -i code j cnt
  if (( P + 2 > N )); then return 1; fi
  if [[ ${CONTENT[P,P+2]} != '"""' ]]; then return 1; fi
  (( P += 3 ))
  # Trim an immediately following newline.
  if (( P <= N )); then
    if [[ ${CONTENT[P]} == $'\n' ]]; then
      (( P++ ))
    elif [[ ${CONTENT[P]} == $'\r' ]]; then
      (( P + 1 <= N )) || return 1
      if [[ ${CONTENT[P+1]} == $'\n' ]]; then
        (( P += 2 ))
      else
        return 1
      fi
    fi
  fi
  STR_DECODED=""
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 34 )); then
      j=$P
      cnt=0
      while (( j <= N )) && [[ ${CONTENT[j]} == '"' ]]; do
        (( cnt++ ))
        (( j++ ))
      done
      if (( cnt >= 3 )); then
        if (( cnt > 5 )); then return 1; fi
        (( P = j ))
        return 0
      fi
      # One or two embedded quotes are content.
      (( P += cnt ))
      continue
    elif (( code == 92 )); then
      (( P++ ))
      if (( P > N )); then return 1; fi
      # Check line-ending backslash: optional spaces/tabs then newline.
      j=$P
      while (( j <= N )); do
        ch2=${CONTENT[j]}
        if [[ $ch2 == $' ' || $ch2 == $'\t' ]]; then
          (( j++ ))
        else
          break
        fi
      done
      local -i is_nl=0
      if (( j <= N )); then
        if [[ ${CONTENT[j]} == $'\n' ]]; then
          is_nl=1
        elif [[ ${CONTENT[j]} == $'\r' ]] && (( j + 1 <= N )) && [[ ${CONTENT[j+1]} == $'\n' ]]; then
          is_nl=1
        fi
      fi
      if (( is_nl )); then
        P=$j
        if [[ ${CONTENT[P]} == $'\r' ]]; then
          (( P += 2 ))
        else
          (( P++ ))
        fi
        # Trim all following whitespace and newlines.
        while (( P <= N )); do
          ch2=${CONTENT[P]}
          if [[ $ch2 == $' ' || $ch2 == $'\t' || $ch2 == $'\n' ]]; then
            (( P++ ))
          elif [[ $ch2 == $'\r' ]]; then
            (( P + 1 <= N )) || return 1
            [[ ${CONTENT[P+1]} == $'\n' ]] || return 1
            (( P += 2 ))
          else
            break
          fi
        done
        continue
      else
        # If spaces/tabs followed a non-newline, that is not a valid escape.
        if (( j != P )); then
          return 1
        fi
        _parse_escape_single || return 1
      fi
    elif (( code == 10 )); then
      (( P++ ))
    elif (( code == 13 )); then
      (( P + 1 <= N )) || return 1
      [[ ${CONTENT[P+1]} == $'\n' ]] || return 1
      (( P += 2 ))
    elif (( code == 9 || code >= 0x20 && code != 0x7F )); then
      (( P++ ))
    else
      return 1
    fi
  done
  return 1
}

_parse_ml_literal_string() {
  # P at first quote of '''
  local ch
  local -i code j cnt
  if (( P + 2 > N )); then return 1; fi
  if [[ ${CONTENT[P,P+2]} != "'''" ]]; then return 1; fi
  (( P += 3 ))
  if (( P <= N )); then
    if [[ ${CONTENT[P]} == $'\n' ]]; then
      (( P++ ))
    elif [[ ${CONTENT[P]} == $'\r' ]]; then
      (( P + 1 <= N )) || return 1
      if [[ ${CONTENT[P+1]} == $'\n' ]]; then
        (( P += 2 ))
      else
        return 1
      fi
    fi
  fi
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 39 )); then
      j=$P
      cnt=0
      while (( j <= N )) && [[ ${CONTENT[j]} == "'" ]]; do
        (( cnt++ ))
        (( j++ ))
      done
      if (( cnt >= 3 )); then
        if (( cnt > 5 )); then return 1; fi
        (( P = j ))
        return 0
      fi
      (( P += cnt ))
      continue
    elif (( code == 10 )); then
      (( P++ ))
    elif (( code == 13 )); then
      (( P + 1 <= N )) || return 1
      [[ ${CONTENT[P+1]} == $'\n' ]] || return 1
      (( P += 2 ))
    elif (( code == 9 || code >= 0x20 && code != 0x7F )); then
      (( P++ ))
    else
      return 1
    fi
  done
  return 1
}

_parse_simple_key() {
  local ch code start
  local -i c
  if (( P > N )); then return 1; fi
  ch=${CONTENT[P]}
  (( code = #ch ))
  if (( code == 34 )); then
    _parse_basic_string || return 1
    KEY_SEGS+=("$STR_DECODED")
    return 0
  elif (( code == 39 )); then
    _parse_literal_string || return 1
    KEY_SEGS+=("$STR_DECODED")
    return 0
  fi
  start=$P
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code >= 48 && code <= 57 )) || (( code >= 65 && code <= 90 )) || (( code >= 97 && code <= 122 )) || (( code == 95 )) || (( code == 45 )); then
      (( P++ ))
    else
      break
    fi
  done
  if (( P == start )); then return 1; fi
  KEY_SEGS+=("${CONTENT[$start,$((P-1))]}")
  return 0
}

_parse_key() {
  KEY_SEGS=()
  _skip_ws || return 1
  _parse_simple_key || return 1
  _skip_ws || return 1
  while (( P <= N )) && [[ ${CONTENT[P]} == '.' ]]; do
    (( P++ ))
    _skip_ws || return 1
    _parse_simple_key || return 1
    _skip_ws || return 1
  done
  return 0
}

_valid_date_nums() {
  local -i y=$1 m=$2 d=$3 dim
  local -a mdays=(31 28 31 30 31 30 31 31 30 31 30 31)
  if (( m < 1 || m > 12 || d < 1 )); then return 1; fi
  dim=${mdays[m]}
  if (( m == 2 && (( y % 4 == 0 && y % 100 != 0 ) || y % 400 == 0) )); then
    dim=29
  fi
  (( d <= dim )) || return 1
  return 0
}

_valid_time_nums() {
  local -i hh=$1 mm=$2 ss=$3
  (( hh >= 0 && hh <= 23 && mm >= 0 && mm <= 59 && ss >= 0 && ss <= 60 )) || return 1
  return 0
}

_valid_offset() {
  local off=$1 oh om
  if [[ $off == 'Z' || $off == 'z' ]]; then return 0; fi
  if [[ $off == [+-][0-9][0-9]:[0-9][0-9] ]]; then
    oh=${off[2,3]}
    om=${off[5,6]}
    (( 10#$oh >= 0 && 10#$oh <= 23 && 10#$om >= 0 && 10#$om <= 59 )) || return 1
    return 0
  fi
  return 1
}

_validate_bare() {
  local tok=$1 off
  local -i y m d hh mm ss
  local re_dec re_hex re_oct re_bin re_float re_special
  local re_date re_time re_dt
  re_dec='^[+-]?(0|[1-9](_?[0-9])*)$'
  re_hex='^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$'
  re_oct='^0o[0-7](_?[0-7])*$'
  re_bin='^0b[01](_?[01])*$'
  re_float='^[+-]?(0|[1-9](_?[0-9])*)((\.[0-9](_?[0-9])*)([eE][+-]?[0-9](_?[0-9])*)?|([eE][+-]?[0-9](_?[0-9])*))$'
  re_special='^[+-]?(inf|nan)$'
  re_date='^([0-9][0-9][0-9][0-9])-([0-9][0-9])-([0-9][0-9])$'
  re_time='^([0-9][0-9]):([0-9][0-9]):([0-9][0-9])(\.[0-9]+)?$'
  re_dt='^([0-9][0-9][0-9][0-9])-([0-9][0-9])-([0-9][0-9])[Tt ]([0-9][0-9]):([0-9][0-9]):([0-9][0-9])(\.[0-9]+)?([Zz]|[+-][0-9][0-9]:[0-9][0-9])$'

  BARE_TYPE=""
  if [[ $tok == 'true' || $tok == 'false' ]]; then
    BARE_TYPE="boolean"
    return 0
  fi
  if [[ $tok =~ $re_dec || $tok =~ $re_hex || $tok =~ $re_oct || $tok =~ $re_bin ]]; then
    BARE_TYPE="integer"
    return 0
  fi
  if [[ $tok =~ $re_float || $tok =~ $re_special ]]; then
    BARE_TYPE="float"
    return 0
  fi
  if [[ $tok =~ $re_date ]]; then
    y=$(( 10#${match[1]} ))
    m=$(( 10#${match[2]} ))
    d=$(( 10#${match[3]} ))
    _valid_date_nums "$y" "$m" "$d" || return 1
    BARE_TYPE="datetime"
    return 0
  fi
  if [[ $tok =~ $re_time ]]; then
    hh=$(( 10#${match[1]} ))
    mm=$(( 10#${match[2]} ))
    ss=$(( 10#${match[3]} ))
    _valid_time_nums "$hh" "$mm" "$ss" || return 1
    BARE_TYPE="datetime"
    return 0
  fi
  if [[ $tok =~ $re_dt ]]; then
    y=$(( 10#${match[1]} ))
    m=$(( 10#${match[2]} ))
    d=$(( 10#${match[3]} ))
    hh=$(( 10#${match[4]} ))
    mm=$(( 10#${match[5]} ))
    ss=$(( 10#${match[6]} ))
    off=${match[8]}
    _valid_date_nums "$y" "$m" "$d" || return 1
    _valid_time_nums "$hh" "$mm" "$ss" || return 1
    _valid_offset "$off" || return 1
    BARE_TYPE="datetime"
    return 0
  fi
  # Local date-time without an offset.
  re_dt='^([0-9][0-9][0-9][0-9])-([0-9][0-9])-([0-9][0-9])[Tt ]([0-9][0-9]):([0-9][0-9]):([0-9][0-9])(\.[0-9]+)?$'
  if [[ $tok =~ $re_dt ]]; then
    y=$(( 10#${match[1]} ))
    m=$(( 10#${match[2]} ))
    d=$(( 10#${match[3]} ))
    hh=$(( 10#${match[4]} ))
    mm=$(( 10#${match[5]} ))
    ss=$(( 10#${match[6]} ))
    _valid_date_nums "$y" "$m" "$d" || return 1
    _valid_time_nums "$hh" "$mm" "$ss" || return 1
    BARE_TYPE="datetime"
    return 0
  fi
  return 1
}

_parse_bare_value() {
  local ch tok tok2
  local -i code s start end
  start=$P
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 32 || code == 9 || code == 10 || code == 13 || code == 44 || code == 93 || code == 125 || code == 35 )); then
      break
    fi
    (( P++ ))
  done
  if (( P == start )); then return 1; fi
  end=$(( P - 1 ))
  tok=${CONTENT[$start,$end]}

  # TOML permits a single space between a date and a time.
  local re_date_only='^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$'
  if [[ $tok =~ $re_date_only ]] && (( P < N )) && [[ ${CONTENT[P]} == ' ' && ${CONTENT[P+1]} == [0-9] ]]; then
    (( P++ ))
    local t2s=$P
    while (( P <= N )); do
      ch=${CONTENT[P]}
      (( code = #ch ))
      if (( code == 32 || code == 9 || code == 10 || code == 13 || code == 44 || code == 93 || code == 125 || code == 35 )); then
        break
      fi
      (( P++ ))
    done
    if (( P == t2s )); then return 1; fi
    tok2=${CONTENT[$t2s,$((P-1))]}
    tok="$tok $tok2"
    end=$(( P - 1 ))
  fi

  _validate_bare "$tok" || return 1
  VAL_TYPE=$BARE_TYPE
  if [[ $VAL_TYPE == "boolean" ]]; then
    VAL_BOOL_S=$start
    VAL_BOOL_E=$end
  else
    VAL_BOOL_S=0
    VAL_BOOL_E=0
  fi
  return 0
}

_skip_array_ws() {
  local ch code
  while (( P <= N )); do
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 32 || code == 9 || code == 10 )); then
      (( P++ ))
    elif (( code == 13 )); then
      (( P + 1 <= N )) || return 1
      [[ ${CONTENT[P+1]} == $'\n' ]] || return 1
      (( P += 2 ))
    elif (( code == 35 )); then
      _parse_comment_body || return 1
    else
      break
    fi
  done
  return 0
}

_parse_array() {
  local ch
  local -i restore_track
  if (( P > N )) || [[ ${CONTENT[P]} != '[' ]]; then return 1; fi
  (( P++ ))
  restore_track=$GLOBAL_TRACK
  GLOBAL_TRACK=0
  _skip_array_ws || return 1
  if (( P > N )); then return 1; fi
  if [[ ${CONTENT[P]} == ']' ]]; then
    (( P++ ))
    GLOBAL_TRACK=$restore_track
    VAL_TYPE="array"
    return 0
  fi
  while true; do
    _parse_value || return 1
    _skip_array_ws || return 1
    if (( P > N )); then return 1; fi
    ch=${CONTENT[P]}
    if [[ $ch == ']' ]]; then
      (( P++ ))
      break
    elif [[ $ch == ',' ]]; then
      (( P++ ))
      _skip_array_ws || return 1
      if (( P > N )); then return 1; fi
      if [[ ${CONTENT[P]} == ']' ]]; then
        (( P++ ))
        break
      fi
    else
      return 1
    fi
  done
  GLOBAL_TRACK=$restore_track
  VAL_TYPE="array"
  return 0
}

_encode_stack() {
  local id="" seg
  for seg in "${PATH_STACK[@]}"; do
    id+="${#seg}:${seg}"
  done
  REPLY="$id"
}

_mark_target() {
  local id=$1 typ=$2 bs=$3 be=$4
  if [[ $id == "$TARGET_ID" ]]; then
    if (( TARGET_FOUND == 0 )); then
      TARGET_FOUND=1
      TARGET_TYPE=$typ
      TARGET_S=$bs
      TARGET_E=$be
      if [[ $typ == "boolean" ]] && (( bs > 0 )) && (( be >= bs )); then
        TARGET_BOOL=${CONTENT[$bs,$be]}
      else
        TARGET_BOOL=""
      fi
    fi
  fi
}

_is_container_type() {
  local t=$1
  case "$t" in
    table_header|table_implicit|table_dotted|array_table) return 0 ;;
    *) return 1 ;;
  esac
}

_parse_inline_table() {
  local ch id base_id fullid kid seg vtype bs be old_type
  local -i i rel_total base_len restore_track
  local -a base_ksegs ksegs
  local -A seen
  if (( P > N )) || [[ ${CONTENT[P]} != '{' ]]; then return 1; fi
  (( P++ ))
  base_ksegs=("${PATH_STACK[@]}")
  base_len=${#PATH_STACK}
  _encode_stack
  base_id=$REPLY
  _skip_ws || return 1
  if (( P > N )); then return 1; fi
  if [[ ${CONTENT[P]} == '}' ]]; then
    (( P++ ))
    VAL_TYPE="inline"
    return 0
  fi
  while true; do
    _parse_key || return 1
    ksegs=("${KEY_SEGS[@]}")
    _skip_ws || return 1
    if (( P > N )) || [[ ${CONTENT[P]} != '=' ]]; then return 1; fi
    (( P++ ))
    _skip_ws || return 1
    if (( P > N )); then return 1; fi

    kid=""
    rel_total=${#ksegs}
    for (( i=1; i<=rel_total; i++ )); do
      seg=${ksegs[i]}
      kid+="${#seg}:${seg}"
      if (( i < rel_total )); then
        if (( ${+seen[$kid]} )); then
          old_type=${seen[$kid]}
          if [[ $old_type != "table_dotted" ]]; then return 1; fi
        else
          seen[$kid]="table_dotted"
        fi
        fullid="${base_id}${kid}"
        if (( GLOBAL_TRACK )); then
          if (( ${+NODE_TYPES[$fullid]} )); then
            old_type=${NODE_TYPES[$fullid]}
            if ! _is_container_type "$old_type"; then return 1; fi
          else
            NODE_TYPES[$fullid]="table_dotted"
            _mark_target "$fullid" "table_dotted" 0 0
          fi
        fi
      else
        if (( ${+seen[$kid]} )); then return 1; fi
        fullid="${base_id}${kid}"
        if (( GLOBAL_TRACK )) && (( ${+NODE_TYPES[$fullid]} )); then
          return 1
        fi
      fi
    done

    PATH_STACK=("${base_ksegs[@]}" "${ksegs[@]}")
    _parse_value || return 1
    vtype=$VAL_TYPE
    bs=$VAL_BOOL_S
    be=$VAL_BOOL_E
    seen[$kid]="$vtype"
    if (( GLOBAL_TRACK )); then
      NODE_TYPES[$fullid]="$vtype"
      _mark_target "$fullid" "$vtype" "$bs" "$be"
    fi
    PATH_STACK=("${base_ksegs[@]}")

    _skip_ws || return 1
    if (( P > N )); then return 1; fi
    ch=${CONTENT[P]}
    if [[ $ch == '}' ]]; then
      (( P++ ))
      break
    elif [[ $ch == ',' ]]; then
      (( P++ ))
      _skip_ws || return 1
      if (( P > N )); then return 1; fi
      if [[ ${CONTENT[P]} == '}' ]]; then return 1; fi
    else
      return 1
    fi
  done
  VAL_TYPE="inline"
  return 0
}

_parse_value() {
  local ch
  local -i code
  VAL_BOOL_S=0
  VAL_BOOL_E=0
  if (( P > N )); then return 1; fi
  ch=${CONTENT[P]}
  (( code = #ch ))
  if (( code == 34 )); then
    if (( P + 2 <= N )) && [[ ${CONTENT[P,P+2]} == '"""' ]]; then
      _parse_ml_basic_string || return 1
    else
      _parse_basic_string || return 1
    fi
    VAL_TYPE="string"
    return 0
  elif (( code == 39 )); then
    if (( P + 2 <= N )) && [[ ${CONTENT[P,P+2]} == "'''" ]]; then
      _parse_ml_literal_string || return 1
    else
      _parse_literal_string || return 1
    fi
    VAL_TYPE="string"
    return 0
  elif (( code == 91 )); then
    _parse_array || return 1
    return 0
  elif (( code == 123 )); then
    _parse_inline_table || return 1
    return 0
  else
    _parse_bare_value || return 1
    return 0
  fi
}

_register_header() {
  local is_array=$1
  local id="" seg typ
  local -i total i
  local -a pathcopy=("${KEY_SEGS[@]}")
  total=${#pathcopy}
  if (( total < 1 )); then return 1; fi
  for (( i=1; i<=total; i++ )); do
    seg=${pathcopy[i]}
    id+="${#seg}:${seg}"
    if (( i < total )); then
      if (( ${+NODE_TYPES[$id]} )); then
        typ=${NODE_TYPES[$id]}
        if ! _is_container_type "$typ"; then return 1; fi
        if [[ $typ == "array_table" ]] && [[ $TARGET_ID == "$id"* ]]; then
          TARGET_BLOCKED=1
        fi
      else
        NODE_TYPES[$id]="table_implicit"
        _mark_target "$id" "table_implicit" 0 0
      fi
    else
      if (( is_array )); then
        if (( ${+NODE_TYPES[$id]} )); then
          typ=${NODE_TYPES[$id]}
          if [[ $typ != "array_table" ]]; then return 1; fi
          # New element of an array of tables: descendants start fresh.
          local -a keys
          keys=("${(@k)NODE_TYPES}")
          local k
          for k in "${keys[@]}"; do
            if [[ $k == "$id"* && $k != "$id" ]]; then
              unset "NODE_TYPES[$k]"
            fi
          done
        else
          NODE_TYPES[$id]="array_table"
        fi
        _mark_target "$id" "array_table" 0 0
      else
        if (( ${+NODE_TYPES[$id]} )); then
          typ=${NODE_TYPES[$id]}
          if [[ $typ == "table_implicit" ]]; then
            NODE_TYPES[$id]="table_header"
          else
            return 1
          fi
        else
          NODE_TYPES[$id]="table_header"
        fi
        _mark_target "$id" "table_header" 0 0
      fi
    fi
  done
  CUR_TABLE=("${pathcopy[@]}")
  return 0
}

_parse_document_assignment() {
  local id="" seg typ vtype
  local -i total i bs be
  local -a ksegs
  _parse_key || return 1
  ksegs=("${KEY_SEGS[@]}")
  _skip_ws || return 1
  if (( P > N )) || [[ ${CONTENT[P]} != '=' ]]; then return 1; fi
  (( P++ ))
  _skip_ws || return 1
  if (( P > N )); then return 1; fi

  PATH_STACK=("${CUR_TABLE[@]}" "${ksegs[@]}")
  total=${#PATH_STACK}
  if (( total < 1 )); then return 1; fi
  id=""
  for (( i=1; i<=total; i++ )); do
    seg=${PATH_STACK[i]}
    id+="${#seg}:${seg}"
    if (( i < total )); then
      if (( ${+NODE_TYPES[$id]} )); then
        typ=${NODE_TYPES[$id]}
        if ! _is_container_type "$typ"; then return 1; fi
        if [[ $typ == "array_table" ]] && [[ $TARGET_ID == "$id"* ]]; then
          TARGET_BLOCKED=1
        fi
      else
        NODE_TYPES[$id]="table_dotted"
        _mark_target "$id" "table_dotted" 0 0
      fi
    else
      if (( ${+NODE_TYPES[$id]} )); then return 1; fi
    fi
  done

  _parse_value || return 1
  vtype=$VAL_TYPE
  bs=$VAL_BOOL_S
  be=$VAL_BOOL_E
  NODE_TYPES[$id]="$vtype"
  _mark_target "$id" "$vtype" "$bs" "$be"
  return 0
}

_parse_document() {
  local ch
  local -i code
  while (( P <= N )); do
    _skip_ws || return 1
    if (( P > N )); then break; fi
    ch=${CONTENT[P]}
    (( code = #ch ))
    if (( code == 10 )); then
      (( P++ ))
    elif (( code == 13 )); then
      _consume_line_end || return 1
    elif (( code == 35 )); then
      _parse_comment_body || return 1
      if (( P > N )); then break; fi
      _consume_line_end || return 1
    elif (( code == 91 )); then
      local -i is_array
      (( P++ ))
      if (( P <= N )) && [[ ${CONTENT[P]} == '[' ]]; then
        is_array=1
        (( P++ ))
      else
        is_array=0
      fi
      _skip_ws || return 1
      _parse_key || return 1
      _skip_ws || return 1
      if (( P > N )); then return 1; fi
      if (( is_array )); then
        if [[ ${CONTENT[P]} != ']' ]]; then return 1; fi
        (( P++ ))
        if (( P > N )) || [[ ${CONTENT[P]} != ']' ]]; then return 1; fi
        (( P++ ))
      else
        if [[ ${CONTENT[P]} != ']' ]]; then return 1; fi
        (( P++ ))
      fi
      _register_header "$is_array" || return 1
      _finish_statement_line || return 1
    else
      _parse_document_assignment || return 1
      _finish_statement_line || return 1
    fi
  done
  return 0
}

# -------- Entry point --------
if (( $# != 1 )); then
  exit 2
fi
ROOT_ARG=$1
if [[ -z $ROOT_ARG ]]; then
  exit 2
fi
if [[ -L $ROOT_ARG || ! -d $ROOT_ARG ]]; then
  exit 2
fi
FILE="$ROOT_ARG/monitor.toml"
if [[ -L $FILE || ! -f $FILE || ! -r $FILE ]]; then
  exit 2
fi

# Read without stripping trailing newlines.
if IFS= read -r -d '' CONTENT < "$FILE"; then
  # A NUL byte terminated the read, which cannot be valid TOML.
  exit 2
fi
N=${#CONTENT}

if ! _validate_utf8; then
  exit 2
fi
P=1
if ! _parse_document; then
  exit 2
fi
if (( TARGET_FOUND != 1 )); then
  exit 2
fi
if [[ $TARGET_TYPE != "boolean" ]]; then
  exit 2
fi
if [[ $TARGET_BOOL == "true" ]]; then
  exit 2
fi
if [[ $TARGET_BOOL != "false" ]] || (( TARGET_S < 1 || TARGET_E != TARGET_S + 4 )); then
  exit 2
fi
if [[ -z $TARGET_BOOL ]] || (( TARGET_BLOCKED )); then
  exit 2
fi

typeset -g NEW_CONTENT=""
typeset -g LOCAL_PRE="" LOCAL_POST=""
if (( TARGET_S > 1 )); then
  LOCAL_PRE=${CONTENT[1,$((TARGET_S-1))]}
fi
if (( TARGET_E < N )); then
  LOCAL_POST=${CONTENT[$((TARGET_E+1)),$N]}
fi
NEW_CONTENT="${LOCAL_PRE}true${LOCAL_POST}"

if [[ ! -w $FILE ]]; then
  exit 2
fi
if ! print -rn -- "$NEW_CONTENT" > "$FILE"; then
  exit 2
fi
exit 0

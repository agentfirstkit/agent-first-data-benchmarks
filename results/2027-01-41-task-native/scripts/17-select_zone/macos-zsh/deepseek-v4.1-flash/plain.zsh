#!/bin/zsh

LC_ALL=C
export LC_ALL

J=""
N=0
p=1
STR_DECODED=""
VAL_START=0
VAL_END=0
VAL_TYPE=""
VAL_DECODED=""

ws() {
  local c
  while (( p <= N )); do
    c=${J[p]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r')
        (( p++ ))
        ;;
      *)
        break
        ;;
    esac
  done
  return 0
}

parse_string() {
  (( p <= N )) || return 1
  [[ ${J[p]} == '"' ]] || return 1
  (( p++ ))
  local out=""
  local c e d ch oct val code i c2 c3 c4 b2 b3 b4 need
  while (( p <= N )); do
    c=${J[p]}
    if [[ $c == '"' ]]; then
      (( p++ ))
      STR_DECODED=$out
      return 0
    fi
    if [[ $c == '\' ]]; then
      (( p++ ))
      (( p <= N )) || return 1
      e=${J[p]}
      (( p++ ))
      case $e in
        '"') out+='"' ;;
        '\') out+='\' ;;
        '/') out+='/' ;;
        'b') out+=$'\b' ;;
        'f') out+=$'\f' ;;
        'n') out+=$'\n' ;;
        'r') out+=$'\r' ;;
        't') out+=$'\t' ;;
        'u')
          (( p + 3 <= N )) || return 1
          val=0
          i=0
          while (( i < 4 )); do
            d=${J[p]}
            (( p++ ))
            case $d in
              [0-9]) val=$(( val * 16 + ( #d - 48 ) )) ;;
              [a-f]) val=$(( val * 16 + ( #d - 87 ) )) ;;
              [A-F]) val=$(( val * 16 + ( #d - 55 ) )) ;;
              *) return 1 ;;
            esac
            (( i++ ))
          done
          if (( val > 0 && val < 128 )); then
            printf -v oct '%03o' "$val"
            printf -v ch '%b' "\\0$oct"
            out+=$ch
          else
            # NUL and non-ASCII cannot match any required ASCII name.
            out+=$'\xff'
          fi
          ;;
        *)
          return 1
          ;;
      esac
    else
      code=$(( #c ))
      if (( code < 32 )); then
        return 1
      fi
      if (( code < 128 )); then
        out+=$c
        (( p++ ))
      else
        if (( code >= 0xC2 && code <= 0xDF )); then
          need=2
        elif (( code >= 0xE0 && code <= 0xEF )); then
          need=3
        elif (( code >= 0xF0 && code <= 0xF4 )); then
          need=4
        else
          return 1
        fi
        (( p + need - 1 <= N )) || return 1
        c2=${J[$(( p + 1 ))]}
        b2=$(( #c2 ))
        if (( b2 < 0x80 || b2 > 0xBF )); then
          return 1
        fi
        if (( code == 0xE0 )); then
          (( b2 >= 0xA0 )) || return 1
        elif (( code == 0xED )); then
          (( b2 <= 0x9F )) || return 1
        elif (( code == 0xF0 )); then
          (( b2 >= 0x90 )) || return 1
        elif (( code == 0xF4 )); then
          (( b2 <= 0x8F )) || return 1
        fi
        if (( need >= 3 )); then
          c3=${J[$(( p + 2 ))]}
          b3=$(( #c3 ))
          if (( b3 < 0x80 || b3 > 0xBF )); then
            return 1
          fi
        fi
        if (( need == 4 )); then
          c4=${J[$(( p + 3 ))]}
          b4=$(( #c4 ))
          if (( b4 < 0x80 || b4 > 0xBF )); then
            return 1
          fi
          out+=$c$c2$c3$c4
        elif (( need == 3 )); then
          out+=$c$c2$c3
        else
          out+=$c$c2
        fi
        (( p += need ))
      fi
    fi
  done
  return 1
}

parse_number() {
  local c
  (( p <= N )) || return 1
  if [[ ${J[p]} == '-' ]]; then
    (( p++ ))
    (( p <= N )) || return 1
  fi
  c=${J[p]}
  if [[ $c == '0' ]]; then
    (( p++ ))
  elif [[ $c == [1-9] ]]; then
    (( p++ ))
    while (( p <= N )); do
      c=${J[p]}
      if [[ $c == [0-9] ]]; then
        (( p++ ))
      else
        break
      fi
    done
  else
    return 1
  fi
  if (( p <= N )) && [[ ${J[p]} == '.' ]]; then
    (( p++ ))
    (( p <= N )) || return 1
    [[ ${J[p]} == [0-9] ]] || return 1
    while (( p <= N )); do
      c=${J[p]}
      if [[ $c == [0-9] ]]; then
        (( p++ ))
      else
        break
      fi
    done
  fi
  if (( p <= N )) && [[ ${J[p]} == [eE] ]]; then
    (( p++ ))
    (( p <= N )) || return 1
    if [[ ${J[p]} == [+-] ]]; then
      (( p++ ))
      (( p <= N )) || return 1
    fi
    [[ ${J[p]} == [0-9] ]] || return 1
    while (( p <= N )); do
      c=${J[p]}
      if [[ $c == [0-9] ]]; then
        (( p++ ))
      else
        break
      fi
    done
  fi
  return 0
}

parse_literal() {
  local lit=$1
  local len=${#lit}
  local end=$(( p + len - 1 ))
  (( end <= N )) || return 1
  [[ ${J[$p,$end]} == "$lit" ]] || return 1
  (( p = end + 1 ))
  return 0
}

parse_value_generic() {
  local start
  ws
  (( p <= N )) || return 1
  start=$p
  case ${J[p]} in
    '"')
      parse_string || return 1
      VAL_TYPE=string
      VAL_DECODED=$STR_DECODED
      ;;
    '{')
      parse_object_generic || return 1
      VAL_TYPE=object
      VAL_DECODED=""
      ;;
    '[')
      parse_array_generic || return 1
      VAL_TYPE=array
      VAL_DECODED=""
      ;;
    't')
      parse_literal 'true' || return 1
      VAL_TYPE=boolean
      VAL_DECODED=""
      ;;
    'f')
      parse_literal 'false' || return 1
      VAL_TYPE=boolean
      VAL_DECODED=""
      ;;
    'n')
      parse_literal 'null' || return 1
      VAL_TYPE=null
      VAL_DECODED=""
      ;;
    '-'|[0-9])
      parse_number || return 1
      VAL_TYPE=number
      VAL_DECODED=""
      ;;
    *)
      return 1
      ;;
  esac
  VAL_START=$start
  VAL_END=$(( p - 1 ))
  return 0
}

parse_array_generic() {
  (( p <= N )) || return 1
  [[ ${J[p]} == '[' ]] || return 1
  (( p++ ))
  ws
  if (( p <= N )) && [[ ${J[p]} == ']' ]]; then
    (( p++ ))
    return 0
  fi
  local c
  while true; do
    parse_value_generic || return 1
    ws
    (( p <= N )) || return 1
    c=${J[p]}
    if [[ $c == ',' ]]; then
      (( p++ ))
      ws
    elif [[ $c == ']' ]]; then
      (( p++ ))
      break
    else
      return 1
    fi
  done
  return 0
}

parse_object_generic() {
  (( p <= N )) || return 1
  [[ ${J[p]} == '{' ]] || return 1
  (( p++ ))
  ws
  if (( p <= N )) && [[ ${J[p]} == '}' ]]; then
    (( p++ ))
    return 0
  fi
  local c
  while true; do
    ws
    (( p <= N )) || return 1
    [[ ${J[p]} == '"' ]] || return 1
    parse_string || return 1
    ws
    (( p <= N )) || return 1
    [[ ${J[p]} == ':' ]] || return 1
    (( p++ ))
    parse_value_generic || return 1
    ws
    (( p <= N )) || return 1
    c=${J[p]}
    if [[ $c == ',' ]]; then
      (( p++ ))
      ws
    elif [[ $c == '}' ]]; then
      (( p++ ))
      break
    else
      return 1
    fi
  done
  return 0
}

PROFILE_FOUND=0
PROFILE_TYPE=""
PROFILE_VALUE=""

parse_context_document() {
  PROFILE_FOUND=0
  PROFILE_TYPE=""
  PROFILE_VALUE=""
  ws
  (( p <= N )) || return 1
  [[ ${J[p]} == '{' ]] || return 1
  (( p++ ))
  ws
  local c key
  if (( p <= N )) && [[ ${J[p]} == '}' ]]; then
    (( p++ ))
  else
    while true; do
      ws
      (( p <= N )) || return 1
      [[ ${J[p]} == '"' ]] || return 1
      parse_string || return 1
      key=$STR_DECODED
      ws
      (( p <= N )) || return 1
      [[ ${J[p]} == ':' ]] || return 1
      (( p++ ))
      parse_value_generic || return 1
      if [[ $key == 'profile' ]]; then
        (( PROFILE_FOUND++ ))
        PROFILE_TYPE=$VAL_TYPE
        if [[ $VAL_TYPE == 'string' ]]; then
          PROFILE_VALUE=$VAL_DECODED
        else
          PROFILE_VALUE=""
        fi
      fi
      ws
      (( p <= N )) || return 1
      c=${J[p]}
      if [[ $c == ',' ]]; then
        (( p++ ))
        ws
      elif [[ $c == '}' ]]; then
        (( p++ ))
        break
      else
        return 1
      fi
    done
  fi
  ws
  (( p == N + 1 )) || return 1
  return 0
}

NETWORK_FOUND=0
NETWORK_TYPE=""
ZONE_FOUND=0
ZONE_TYPE=""
ZONE_VALUE=""
ZONE_START=0
ZONE_END=0

parse_network_object() {
  (( p <= N )) || return 1
  [[ ${J[p]} == '{' ]] || return 1
  (( p++ ))
  ws
  local c key
  if (( p <= N )) && [[ ${J[p]} == '}' ]]; then
    (( p++ ))
    return 0
  fi
  while true; do
    ws
    (( p <= N )) || return 1
    [[ ${J[p]} == '"' ]] || return 1
    parse_string || return 1
    key=$STR_DECODED
    ws
    (( p <= N )) || return 1
    [[ ${J[p]} == ':' ]] || return 1
    (( p++ ))
    parse_value_generic || return 1
    if [[ $key == 'zone' ]]; then
      (( ZONE_FOUND++ ))
      ZONE_TYPE=$VAL_TYPE
      if [[ $VAL_TYPE == 'string' ]]; then
        ZONE_VALUE=$VAL_DECODED
        ZONE_START=$VAL_START
        ZONE_END=$VAL_END
      else
        ZONE_VALUE=""
        ZONE_START=0
        ZONE_END=0
      fi
    fi
    ws
    (( p <= N )) || return 1
    c=${J[p]}
    if [[ $c == ',' ]]; then
      (( p++ ))
      ws
    elif [[ $c == '}' ]]; then
      (( p++ ))
      break
    else
      return 1
    fi
  done
  return 0
}

parse_client_document() {
  NETWORK_FOUND=0
  NETWORK_TYPE=""
  ZONE_FOUND=0
  ZONE_TYPE=""
  ZONE_VALUE=""
  ZONE_START=0
  ZONE_END=0
  ws
  (( p <= N )) || return 1
  [[ ${J[p]} == '{' ]] || return 1
  (( p++ ))
  ws
  local c key
  if (( p <= N )) && [[ ${J[p]} == '}' ]]; then
    (( p++ ))
  else
    while true; do
      ws
      (( p <= N )) || return 1
      [[ ${J[p]} == '"' ]] || return 1
      parse_string || return 1
      key=$STR_DECODED
      ws
      (( p <= N )) || return 1
      [[ ${J[p]} == ':' ]] || return 1
      (( p++ ))
      ws
      (( p <= N )) || return 1
      if [[ $key == 'network' && ${J[p]} == '{' ]]; then
        (( NETWORK_FOUND++ ))
        NETWORK_TYPE=object
        parse_network_object || return 1
      else
        parse_value_generic || return 1
        if [[ $key == 'network' ]]; then
          (( NETWORK_FOUND++ ))
          NETWORK_TYPE=$VAL_TYPE
        fi
      fi
      ws
      (( p <= N )) || return 1
      c=${J[p]}
      if [[ $c == ',' ]]; then
        (( p++ ))
        ws
      elif [[ $c == '}' ]]; then
        (( p++ ))
        break
      else
        return 1
      fi
    done
  fi
  ws
  (( p == N + 1 )) || return 1
  return 0
}

fail() {
  print -u2 -r -- "invalid input"
  exit 1
}

load_json_file() {
  local file=$1
  [[ -f $file && ! -L $file ]] || return 1
  J=""
  N=0
  p=1
  local rc=0
  IFS= read -r -d '' J < "$file" || rc=$?
  # read returns 1 at clean EOF; 0 means a NUL byte (invalid JSON) was hit.
  if (( rc != 1 )); then
    J=""
    N=0
    return 1
  fi
  N=${#J}
  p=1
  return 0
}

if (( $# != 1 )); then
  fail
fi
root=$1
if [[ -z $root ]]; then
  fail
fi
while [[ $root == */ && $root != / ]]; do
  root=${root%/}
done
if [[ ! -d $root || -L $root ]]; then
  fail
fi
if [[ $root == "/" ]]; then
  context_path="/context.json"
else
  context_path="$root/context.json"
fi

load_json_file "$context_path" || fail
parse_context_document || fail
if (( PROFILE_FOUND != 1 )); then
  fail
fi
if [[ $PROFILE_TYPE != 'string' ]]; then
  fail
fi

case $PROFILE_VALUE in
  hold)
    exit 0
    ;;
  home)
    target_zone="local"
    ;;
  away)
    target_zone="edge"
    ;;
  *)
    fail
    ;;
esac

if [[ $root == "/" ]]; then
  client_path="/client.json"
else
  client_path="$root/client.json"
fi

load_json_file "$client_path" || fail
parse_client_document || fail
if (( NETWORK_FOUND != 1 )); then
  fail
fi
if [[ $NETWORK_TYPE != 'object' ]]; then
  fail
fi
if (( ZONE_FOUND != 1 )); then
  fail
fi
if [[ $ZONE_TYPE != 'string' ]]; then
  fail
fi

if [[ $ZONE_VALUE == "$target_zone" ]]; then
  exit 0
fi

prefix=${J:0:$(( ZONE_START - 1 ))}
suffix=${J:$ZONE_END:$(( N - ZONE_END ))}
new_content="${prefix}\"${target_zone}\"${suffix}"

if ! printf '%s' "$new_content" >| "$client_path"; then
  fail
fi
exit 0

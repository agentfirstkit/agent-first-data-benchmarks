#!/bin/zsh -f
# Set limits.workers in ROOT/engine.json to the JSON integer 12.

emulate -LR zsh
setopt localoptions no_unset

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# < 1 )); then
  fail 'usage: solution.zsh ROOT'
fi
root=$1
if [[ ! -d "$root" || -L "$root" ]]; then
  fail 'ROOT must be an existing directory without a symlink'
fi
if [[ $root != /* ]]; then
  root="./$root"
fi
file="$root/engine.json"
if [[ ! -f "$file" || -L "$file" ]]; then
  fail 'engine.json must be an existing regular file without a symlink'
fi

# Read through NUL so trailing newlines are retained; NUL is invalid JSON.
data=''
if IFS= read -r -d '' data < "$file"; then
  fail 'engine.json contains a NUL byte'
else
  read_rc=$?
  (( read_rc == 1 )) || fail 'could not read engine.json'
fi

# All indices below are byte indices, making the eventual splice byte-exact.
export LC_ALL=C
n=${#data}
p=1
limits_found=0
workers_found=0
worker_start=0
worker_end=0
worker_raw=''

skip_ws() {
  while (( p <= n )); do
    case ${data[$p]} in
      ' '|$'\t'|$'\r'|$'\n') (( p++ )) ;;
      *) return 0 ;;
    esac
  done
  return 0
}

byte_at() {
  local ch=${data[$1]}
  printf -v byte '%d' "'$ch"
}

hex_value() {
  local h=$1 digit
  cp=0
  local i
  for (( i=1; i<=${#h}; i++ )); do
    case ${h[$i]} in
      0) digit=0 ;; 1) digit=1 ;; 2) digit=2 ;; 3) digit=3 ;; 4) digit=4 ;;
      5) digit=5 ;; 6) digit=6 ;; 7) digit=7 ;; 8) digit=8 ;; 9) digit=9 ;;
      a|A) digit=10 ;; b|B) digit=11 ;; c|C) digit=12 ;; d|D) digit=13 ;;
      e|E) digit=14 ;; f|F) digit=15 ;;
      *) return 1 ;;
    esac
    (( cp = cp * 16 + digit ))
  done
  return 0
}

# Parse a JSON string at p. For keys, return its decoded ASCII name in str_value;
# keys decoding to non-ASCII are rejected by the caller.
parse_string() {
  local for_key=$1 ch esc h h2 cp1 cp2 seq second third fourth char
  str_value=''
  str_nonascii=0
  [[ ${data[$p]} == '"' ]] || return 1
  (( p++ ))
  while (( p <= n )); do
    ch=${data[$p]}
    if [[ $ch == '"' ]]; then
      (( p++ ))
      return 0
    fi
    if [[ $ch == $'\\' ]]; then
      (( p++ ))
      (( p <= n )) || return 1
      esc=${data[$p]}
      case $esc in
        '"'|$'\\'|'/') char=$esc; (( p++ )) ;;
        b) char=$'\b'; (( p++ )) ;;
        f) char=$'\f'; (( p++ )) ;;
        n) char=$'\n'; (( p++ )) ;;
        r) char=$'\r'; (( p++ )) ;;
        t) char=$'\t'; (( p++ )) ;;
        u)
          (( p++ ))
          (( p + 3 <= n )) || return 1
          h=${data[$p,$((p+3))]}
          hex_value "$h" || return 1
          cp1=$cp
          (( p += 4 ))
          if (( cp1 >= 0xd800 && cp1 <= 0xdbff )); then
            (( p + 5 <= n )) || return 1
            [[ ${data[$p]} == $'\\' && ${data[$((p+1))]} == u ]] || return 1
            h2=${data[$((p+2)),$((p+5))]}
            hex_value "$h2" || return 1
            cp2=$cp
            (( cp2 >= 0xdc00 && cp2 <= 0xdfff )) || return 1
            (( p += 6 ))
            cp1=$(( 0x10000 + ((cp1 - 0xd800) * 0x400) + cp2 - 0xdc00 ))
          elif (( cp1 >= 0xdc00 && cp1 <= 0xdfff )); then
            return 1
          fi
          if (( cp1 > 127 )); then
            str_nonascii=1
            char=''
          elif (( cp1 == 0 )); then
            # NUL cannot be represented in a shell variable; it cannot match a target name.
            char=$'\001'
          else
            printf -v h '%02x' "$cp1"
            printf -v char '%b' "\\x$h"
          fi
          ;;
        *) return 1 ;;
      esac
      if (( for_key && str_nonascii )); then
        :
      elif (( for_key )); then
        str_value+=$char
      fi
      continue
    fi
    byte_at $p
    if (( byte < 32 )); then
      return 1
    elif (( byte < 128 )); then
      (( for_key )) && str_value+=$ch
      (( p++ ))
      continue
    fi

    # Validate one complete UTF-8 scalar, excluding overlong encodings,
    # surrogate code points, and values above U+10FFFF.
    if (( byte >= 194 && byte <= 223 )); then
      seq=2
    elif (( byte >= 224 && byte <= 239 )); then
      seq=3
    elif (( byte >= 240 && byte <= 244 )); then
      seq=4
    else
      return 1
    fi
    (( p + seq - 1 <= n )) || return 1
    byte_at $((p+1)); second=$byte
    (( second >= 128 && second <= 191 )) || return 1
    if (( seq >= 3 )); then
      if (( byte == 224 )); then (( second >= 160 )) || return 1; fi
      if (( byte == 237 )); then (( second <= 159 )) || return 1; fi
      byte_at $((p+2)); third=$byte
      (( third >= 128 && third <= 191 )) || return 1
    fi
    if (( seq == 4 )); then
      if (( byte == 240 )); then (( second >= 144 )) || return 1; fi
      if (( byte == 244 )); then (( second <= 143 )) || return 1; fi
      byte_at $((p+3)); fourth=$byte
      (( fourth >= 128 && fourth <= 191 )) || return 1
    fi
    (( for_key )) && str_nonascii=1
    (( p += seq ))
  done
  return 1
}

parse_number() {
  num_integer=1
  [[ ${data[$p]} == '-' ]] && (( p++ ))
  (( p <= n )) || return 1
  case ${data[$p]} in
    0) (( p++ ));;
    [1-9])
      (( p++ ))
      while (( p <= n )) && [[ ${data[$p]} == [0-9] ]]; do (( p++ )); done
      ;;
    *) return 1 ;;
  esac
  if [[ ${data[$p]} == '.' ]]; then
    num_integer=0
    (( p++ ))
    (( p <= n )) && [[ ${data[$p]} == [0-9] ]] || return 1
    while (( p <= n )) && [[ ${data[$p]} == [0-9] ]]; do (( p++ )); done
  fi
  if [[ ${data[$p]} == [eE] ]]; then
    num_integer=0
    (( p++ ))
    if [[ ${data[$p]} == [+-] ]]; then (( p++ )); fi
    (( p <= n )) && [[ ${data[$p]} == [0-9] ]] || return 1
    while (( p <= n )) && [[ ${data[$p]} == [0-9] ]]; do (( p++ )); done
  fi
  return 0
}

parse_value() {
  local context=$1 start
  skip_ws
  (( p <= n )) || return 1
  if [[ $context == limits ]]; then
    [[ ${data[$p]} == '{' ]] || return 1
    parse_object limits
    return $?
  elif [[ $context == worker ]]; then
    start=$p
    [[ ${data[$p]} == '-' || ${data[$p]} == [0-9] ]] || return 1
    parse_number || return 1
    (( num_integer )) || return 1
    worker_start=$start
    worker_end=$((p-1))
    worker_raw=${data[$worker_start,$worker_end]}
    workers_found=1
    return 0
  elif [[ $context == root ]]; then
    [[ ${data[$p]} == '{' ]] || return 1
    parse_object root
    return $?
  fi

  case ${data[$p]} in
    '{') parse_object generic; return $? ;;
    '[') parse_array; return $? ;;
    '"') parse_string 0; return $? ;;
    t)
      [[ ${data[$p,$((p+3))]} == true ]] || return 1
      (( p += 4 ));;
    f)
      [[ ${data[$p,$((p+4))]} == false ]] || return 1
      (( p += 5 ));;
    n)
      [[ ${data[$p,$((p+3))]} == null ]] || return 1
      (( p += 4 ));;
    '-'|[0-9]) parse_number || return 1 ;;
    *) return 1 ;;
  esac
  return 0
}

parse_object() {
  local context=$1 key child
  (( p++ ))
  skip_ws
  if [[ ${data[$p]} == '}' ]]; then (( p++ )); return 0; fi
  while (( p <= n )); do
    parse_string 1 || return 1
    (( str_nonascii == 0 )) || return 1
    key=$str_value
    skip_ws
    [[ ${data[$p]} == ':' ]] || return 1
    (( p++ ))
    child=generic
    if [[ $context == root && $key == limits ]]; then
      limits_found=1
      child=limits
    elif [[ $context == limits && $key == workers ]]; then
      workers_found=1
      child=worker
    fi
    parse_value "$child" || return 1
    skip_ws
    if [[ ${data[$p]} == '}' ]]; then (( p++ )); return 0; fi
    [[ ${data[$p]} == ',' ]] || return 1
    (( p++ ))
    skip_ws
  done
  return 1
}

parse_array() {
  (( p++ ))
  skip_ws
  if [[ ${data[$p]} == ']' ]]; then (( p++ )); return 0; fi
  while (( p <= n )); do
    parse_value generic || return 1
    skip_ws
    if [[ ${data[$p]} == ']' ]]; then (( p++ )); return 0; fi
    [[ ${data[$p]} == ',' ]] || return 1
    (( p++ ))
    skip_ws
  done
  return 1
}

parse_value root || fail 'engine.json is malformed or limits.workers is not an integer'
skip_ws
(( p == n + 1 )) || fail 'engine.json has trailing data'
(( limits_found && workers_found )) || fail 'limits.workers is missing'

if [[ $worker_raw == 12 ]]; then
  exit 0
fi

newdata="${data[1,$((worker_start-1))]}12${data[$((worker_end+1)),-1]}"
tmp=''
cleanup() {
  if [[ -n $tmp ]]; then
    rm -f -- "$tmp" || print -u2 -r -- 'solution.zsh: could not remove temporary file'
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp "$root/.engine.json.XXXXXXXX") || fail 'could not create temporary file'
print -rn -- "$newdata" > "$tmp" || fail 'could not write temporary file'
mv -f -- "$tmp" "$file" || fail 'could not replace engine.json'
tmp=''
exit 0

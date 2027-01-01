#!/bin/zsh
emulate -L zsh
setopt extendedglob

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

tmp=''
cleanup() {
  if [[ -n $tmp ]]; then
    rm -f "$tmp" 2>/dev/null
  fi
}
trap cleanup EXIT HUP INT TERM

(( $# == 1 )) || fail 'usage: solution.zsh ROOT'
root=$1
[[ -d "$root" && ! -L "$root" ]] || fail 'ROOT must be an existing directory'
builtin cd -P -- "$root" 2>/dev/null || fail 'cannot access ROOT'
root_abs=$PWD
ticket="${root_abs%/}/ticket.json"
[[ -f "$ticket" && ! -L "$ticket" ]] || fail 'ticket.json must be a regular file'
iconv -f UTF-8 -t UTF-8 "$ticket" >/dev/null 2>&1 || fail 'ticket.json is not valid UTF-8'
input=$(< "$ticket") || fail 'cannot read ticket.json'

# Parser state. Positions and slices count Unicode characters in zsh.
length=${#input}
pos=1
value_type=''
value_string=''
value_start=0
value_end=0
value_array_count=0
string_result=''
array_result_count=0

json_error() { fail 'ticket.json is malformed or invalid'; }

skip_ws() {
  while (( pos <= length )); do
    ch=${input[$pos]}
    case "$ch" in
      ' '|$'\t'|$'\r'|$'\n') (( pos++ )) ;;
      *) break ;;
    esac
  done
}

append_codepoint() {
  # arg is a hexadecimal Unicode scalar value
  local hex=$1
  printf -v cp '%b' "\\U${hex}"
  string_result+=$cp
}

parse_string() {
  local ch esc hex hex2 code next
  [[ ${input[$pos]} == '"' ]] || json_error
  (( pos++ ))
  string_result=''
  while (( pos <= length )); do
    ch=${input[$pos]}
    (( pos++ ))
    if [[ $ch == '"' ]]; then
      return 0
    elif [[ $ch == $'\\' ]]; then
      (( pos <= length )) || json_error
      esc=${input[$pos]}
      (( pos++ ))
      case "$esc" in
        '"'|$'\\'|'/') string_result+=$esc ;;
        b) string_result+=$'\b' ;;
        f) string_result+=$'\f' ;;
        n) string_result+=$'\n' ;;
        r) string_result+=$'\r' ;;
        t) string_result+=$'\t' ;;
        u)
          (( pos + 3 <= length )) || json_error
          hex=${input[$pos,$((pos + 3))]}
          [[ $hex == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || json_error
          (( pos += 4 ))
          code=$(( 16#$hex ))
          if (( code >= 0xD800 && code <= 0xDBFF )); then
            (( pos + 5 <= length )) || json_error
            [[ ${input[$pos]} == $'\\' && ${input[$((pos + 1))]} == u ]] || json_error
            hex2=${input[$((pos + 2)),$((pos + 5))]}
            [[ $hex2 == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || json_error
            (( pos += 6 ))
            next=$(( 16#$hex2 ))
            (( next >= 0xDC00 && next <= 0xDFFF )) || json_error
            code=$(( 0x10000 + ((code - 0xD800) * 0x400) + (next - 0xDC00) ))
          elif (( code >= 0xDC00 && code <= 0xDFFF )); then
            json_error
          fi
          printf -v hex '%08X' "$code"
          append_codepoint "$hex"
          ;;
        *) json_error ;;
      esac
    else
      printf -v code '%d' "'${ch}"
      (( code >= 32 )) || json_error
      string_result+=$ch
    fi
  done
  json_error
}

parse_array() {
  local count=0
  (( pos++ ))
  skip_ws
  if [[ ${input[$pos]} == ']' ]]; then
    (( pos++ ))
    array_result_count=0
    return 0
  fi
  while true; do
    parse_value
    (( count++ ))
    skip_ws
    if [[ ${input[$pos]} == ']' ]]; then
      (( pos++ ))
      array_result_count=$count
      return 0
    fi
    [[ ${input[$pos]} == ',' ]] || json_error
    (( pos++ ))
    skip_ws
    [[ ${input[$pos]} != ']' ]] || json_error
  done
}

parse_object() {
  local key
  (( pos++ ))
  skip_ws
  if [[ ${input[$pos]} == '}' ]]; then
    (( pos++ ))
    return 0
  fi
  while true; do
    [[ ${input[$pos]} == '"' ]] || json_error
    parse_string
    key=$string_result
    skip_ws
    [[ ${input[$pos]} == ':' ]] || json_error
    (( pos++ ))
    skip_ws
    parse_value
    skip_ws
    if [[ ${input[$pos]} == '}' ]]; then
      (( pos++ ))
      return 0
    fi
    [[ ${input[$pos]} == ',' ]] || json_error
    (( pos++ ))
    skip_ws
  done
}

parse_value() {
  local start=$pos c token
  (( pos <= length )) || json_error
  c=${input[$pos]}
  value_start=$pos
  value_string=''
  value_array_count=0
  case "$c" in
    '"')
      parse_string
      value_type=string
      value_string=$string_result
      ;;
    '{')
      parse_object
      value_type=object
      ;;
    '[')
      parse_array
      value_type=array
      value_array_count=$array_result_count
      ;;
    t)
      token=${input[$pos,$((pos + 3))]}
      [[ $token == true ]] || json_error
      (( pos += 4 ))
      value_type=boolean
      value_string=true
      ;;
    f)
      token=${input[$pos,$((pos + 4))]}
      [[ $token == false ]] || json_error
      (( pos += 5 ))
      value_type=boolean
      value_string=false
      ;;
    n)
      token=${input[$pos,$((pos + 3))]}
      [[ $token == null ]] || json_error
      (( pos += 4 ))
      value_type=null
      ;;
    '-'|[0-9])
      while (( pos <= length )); do
        c=${input[$pos]}
        [[ $c == [0-9] || $c == [eE] || $c == '+' || $c == '-' || $c == '.' ]] || break
        (( pos++ ))
      done
      token=${input[$start,$((pos - 1))]}
      [[ $token =~ '^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$' ]] || json_error
      value_type=number
      ;;
    *) json_error ;;
  esac
  value_start=$start
  value_end=$((pos - 1))
}

# Parse the root object separately so its original member spellings and values
# can be retained while the two required fields are changed.
(( length > 0 )) || json_error
[[ ${input[$pos]} == '{' ]] || json_error
(( pos++ ))
skip_ws
typeset -a key_raw key_dec member_raw
approved_seen=0
state_seen=0
history_seen=0
history_count=0
if [[ ${input[$pos]} != '}' ]]; then
  while true; do
    [[ ${input[$pos]} == '"' ]] || json_error
    key_start=$pos
    parse_string
    decoded_key=$string_result
    key_finish=$((pos - 1))
    raw_key=${input[$key_start,$key_finish]}
    skip_ws
    [[ ${input[$pos]} == ':' ]] || json_error
    (( pos++ ))
    skip_ws
    parse_value
    raw_value=${input[$value_start,$value_end]}
    key_raw+=("$raw_key")
    key_dec+=("$decoded_key")
    member_raw+=("$raw_value")
    case "$decoded_key" in
      approved)
        (( approved_seen == 0 )) || json_error
        approved_seen=1
        [[ $value_type == boolean && $value_string == true ]] || json_error
        ;;
      state)
        (( state_seen == 0 )) || json_error
        state_seen=1
        [[ $value_type == string && $value_string == ready ]] || json_error
        ;;
      history)
        (( history_seen == 0 )) || json_error
        history_seen=1
        [[ $value_type == array ]] || json_error
        history_count=$value_array_count
        ;;
    esac
    skip_ws
    if [[ ${input[$pos]} == '}' ]]; then
      (( pos++ ))
      break
    fi
    [[ ${input[$pos]} == ',' ]] || json_error
    (( pos++ ))
    skip_ws
  done
else
  (( pos++ ))
fi
(( approved_seen == 1 && state_seen == 1 && history_seen == 1 )) || json_error
skip_ws
(( pos > length )) || json_error

# Build the replacement entirely in memory before creating any file.
output='{'
first=1
for (( i=1; i <= ${#key_raw}; i++ )); do
  [[ ${key_dec[$i]} == draft ]] && continue
  (( first )) || output+=','
  first=0
  output+=${key_raw[$i]}
  output+=':'
  case "${key_dec[$i]}" in
    state) output+='"active"' ;;
    history)
      original=${member_raw[$i]}
      prefix=${original[1,$(( ${#original} - 1 ))]}
      if (( history_count == 0 )); then
        output+="${prefix}\"active\"]"
      else
        output+="${prefix},\"active\"]"
      fi
      ;;
    *) output+=${member_raw[$i]} ;;
  esac
done
output+='}'

# Stage beside the target, then atomically replace it.
tmp=$(mktemp "${root_abs%/}/.ticket.json.XXXXXXXX" 2>/dev/null) || fail 'cannot create temporary file'
print -rn -- "$output" > "$tmp" || fail 'cannot write temporary file'
mv -f "$tmp" "$ticket" || fail 'cannot replace ticket.json'
tmp=''
exit 0

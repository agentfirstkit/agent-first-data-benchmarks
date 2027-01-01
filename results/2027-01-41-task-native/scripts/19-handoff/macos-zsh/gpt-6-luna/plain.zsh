#!/bin/zsh
# Stage a validated fast/slow handoff pair.
emulate -L zsh
setopt no_unset

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# < 1 )) || [[ -z $1 ]]; then
  fail 'ROOT is required'
fi
root=$1
case $root in
  /*) ;;
  *) root="./$root" ;;
esac

# JSON parser state. It validates complete JSON values and captures only
# selected fields from the top-level object.
J_TEXT=''
J_LEN=0
J_POS=1
J_DEPTH=0
J_STRING=''
J_TOP_SEND_TYPE=''; J_TOP_SEND_VALUE=''
J_TOP_LANE_TYPE=''; J_TOP_LANE_VALUE=''
J_TOP_APPROVED_TYPE=''; J_TOP_APPROVED_VALUE=''
J_TOP_READY_TYPE=''; J_TOP_READY_VALUE=''
J_CONTEXT=''
typeset -a J_KIND J_VALUE

json_ws() {
  while (( J_POS <= J_LEN )); do
    local ch=${J_TEXT[J_POS]}
    case $ch in
      ' '|$'\t'|$'\r'|$'\n') (( J_POS++ )) ;;
      *) break ;;
    esac
  done
}

json_string() {
  local ch esc hex cp ch2
  [[ ${J_TEXT[J_POS]} == '"' ]] || return 1
  (( J_POS++ ))
  J_STRING=''
  while (( J_POS <= J_LEN )); do
    ch=${J_TEXT[J_POS]}
    (( J_POS++ ))
    if [[ $ch == '"' ]]; then
      return 0
    fi
    if [[ $ch == $'\\' ]]; then
      (( J_POS <= J_LEN )) || return 1
      esc=${J_TEXT[J_POS]}
      (( J_POS++ ))
      case $esc in
        '"'|$'\\'|'/') J_STRING+=$esc ;;
        b|f|n|r|t) J_STRING+=$'\x01' ;;
        u)
          (( J_POS + 3 <= J_LEN )) || return 1
          hex=${J_TEXT[J_POS,$((J_POS+3))]}
          [[ $hex == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
          (( J_POS += 4 ))
          cp=$(( 16#$hex ))
          if (( cp >= 0xd800 && cp <= 0xdbff )); then
            (( J_POS + 5 <= J_LEN )) || return 1
            [[ ${J_TEXT[J_POS]} == $'\\' && ${J_TEXT[$((J_POS+1))]} == u ]] || return 1
            hex=${J_TEXT[$((J_POS+2)),$((J_POS+5))]}
            [[ $hex == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
            (( J_POS += 6 ))
            local low=$(( 16#$hex ))
            (( low >= 0xdc00 && low <= 0xdfff )) || return 1
            J_STRING+=$'\x01'
          elif (( cp >= 0xdc00 && cp <= 0xdfff )); then
            return 1
          elif (( cp <= 0x7f )); then
            if (( cp == 0 )); then
              J_STRING+=$'\x01'
            else
              printf -v ch '%b' "\\x${hex[3,4]}"
              J_STRING+=$ch
            fi
          else
            J_STRING+=$'\x01'
          fi
          ;;
        *) return 1 ;;
      esac
    else
      # Unescaped JSON strings may not contain U+0000..U+001F.
      [[ $ch == [$'\x01'-$'\x1f'] ]] && return 1
      J_STRING+=$ch
    fi
  done
  return 1
}

json_value() {
  local d ch start token key child_type child_value
  (( J_DEPTH++ ))
  d=$J_DEPTH
  json_ws
  (( J_POS <= J_LEN )) || return 1
  ch=${J_TEXT[J_POS]}
  case $ch in
    '"')
      json_string || return 1
      J_KIND[d]=string
      J_VALUE[d]=$J_STRING
      ;;
    '{')
      (( J_POS++ )); json_ws
      if [[ ${J_TEXT[J_POS]} == '}' ]]; then
        (( J_POS++ ))
      else
        while true; do
          json_ws
          json_string || return 1
          key=$J_STRING
          json_ws
          [[ ${J_TEXT[J_POS]} == ':' ]] || return 1
          (( J_POS++ ))
          json_value || return 1
          child_type=${J_KIND[$((d+1))]}
          child_value=${J_VALUE[$((d+1))]}
          if (( d == 1 )); then
            case "$J_CONTEXT:$key" in
              request:send) J_TOP_SEND_TYPE=$child_type; J_TOP_SEND_VALUE=$child_value ;;
              request:lane) J_TOP_LANE_TYPE=$child_type; J_TOP_LANE_VALUE=$child_value ;;
              approval:approved) J_TOP_APPROVED_TYPE=$child_type; J_TOP_APPROVED_VALUE=$child_value ;;
              info:ready) J_TOP_READY_TYPE=$child_type; J_TOP_READY_VALUE=$child_value ;;
            esac
          fi
          json_ws
          ch=${J_TEXT[J_POS]}
          if [[ $ch == '}' ]]; then
            (( J_POS++ )); break
          elif [[ $ch == ',' ]]; then
            (( J_POS++ ))
          else
            return 1
          fi
        done
      fi
      J_KIND[d]=object; J_VALUE[d]=''
      ;;
    '[')
      (( J_POS++ )); json_ws
      if [[ ${J_TEXT[J_POS]} == ']' ]]; then
        (( J_POS++ ))
      else
        while true; do
          json_value || return 1
          json_ws
          ch=${J_TEXT[J_POS]}
          if [[ $ch == ']' ]]; then
            (( J_POS++ )); break
          elif [[ $ch == ',' ]]; then
            (( J_POS++ ))
          else
            return 1
          fi
        done
      fi
      J_KIND[d]=array; J_VALUE[d]=''
      ;;
    t)
      token=${J_TEXT[$J_POS,$((J_POS+3))]}
      [[ $token == true ]] || return 1
      (( J_POS += 4 )); J_KIND[d]=boolean; J_VALUE[d]=true
      ;;
    f)
      token=${J_TEXT[$J_POS,$((J_POS+4))]}
      [[ $token == false ]] || return 1
      (( J_POS += 5 )); J_KIND[d]=boolean; J_VALUE[d]=false
      ;;
    n)
      token=${J_TEXT[$J_POS,$((J_POS+3))]}
      [[ $token == null ]] || return 1
      (( J_POS += 4 )); J_KIND[d]=null; J_VALUE[d]=''
      ;;
    '-'|[0-9])
      start=$J_POS
      [[ ${J_TEXT[J_POS]} == '-' ]] && (( J_POS++ ))
      (( J_POS <= J_LEN )) || return 1
      if [[ ${J_TEXT[J_POS]} == '0' ]]; then
        (( J_POS++ ))
        if [[ ${J_TEXT[J_POS]} == [0-9] ]]; then return 1; fi
      elif [[ ${J_TEXT[J_POS]} == [1-9] ]]; then
        while [[ ${J_TEXT[J_POS]} == [0-9] ]]; do (( J_POS++ )); done
      else
        return 1
      fi
      if [[ ${J_TEXT[J_POS]} == '.' ]]; then
        (( J_POS++ )); [[ ${J_TEXT[J_POS]} == [0-9] ]] || return 1
        while [[ ${J_TEXT[J_POS]} == [0-9] ]]; do (( J_POS++ )); done
      fi
      if [[ ${J_TEXT[J_POS]} == [eE] ]]; then
        (( J_POS++ ))
        [[ ${J_TEXT[J_POS]} == '+' || ${J_TEXT[J_POS]} == '-' ]] && (( J_POS++ ))
        [[ ${J_TEXT[J_POS]} == [0-9] ]] || return 1
        while [[ ${J_TEXT[J_POS]} == [0-9] ]]; do (( J_POS++ )); done
      fi
      J_KIND[d]=number; J_VALUE[d]=${J_TEXT[$start,$((J_POS-1))]}
      ;;
    *) return 1 ;;
  esac
  (( J_DEPTH-- ))
  return 0
}

read_json_object() {
  local file=$1 nul_scan byte
  J_CONTEXT=$2
  J_TOP_SEND_TYPE=''; J_TOP_SEND_VALUE=''
  J_TOP_LANE_TYPE=''; J_TOP_LANE_VALUE=''
  J_TOP_APPROVED_TYPE=''; J_TOP_APPROVED_VALUE=''
  J_TOP_READY_TYPE=''; J_TOP_READY_VALUE=''
  J_POS=1; J_DEPTH=0; J_KIND=(); J_VALUE=()
  # JSON text is UTF-8. Validate encoding and reject raw NUL before reading
  # into a shell variable; encoded \\u0000 remains valid JSON.
  iconv -f UTF-8 -t UTF-8 "$file" >/dev/null 2>&1 || return 1
  nul_scan=$(od -An -v -tu1 "$file") || return 1
  for byte in $=nul_scan; do
    [[ $byte == 0 ]] && return 1
  done
  # Trailing LF bytes are JSON whitespace, so command substitution's normal
  # newline removal does not alter the parsed document.
  J_TEXT=$(< "$file") || return 1
  J_LEN=${#J_TEXT}
  json_ws
  [[ ${J_TEXT[J_POS]} == '{' ]] || return 1
  json_value || return 1
  json_ws
  (( J_POS > J_LEN )) || return 1
  return 0
}

[[ -f "$root/request.json" ]] || fail 'request.json is missing or not a regular file'
read_json_object "$root/request.json" request || fail 'request.json is invalid'
[[ $J_TOP_SEND_TYPE == boolean ]] || fail 'request.json.send must be a boolean'
if [[ $J_TOP_SEND_VALUE == false ]]; then
  exit 0
fi
[[ -d "$root/out" ]] || fail 'out/ must already exist'
[[ $J_TOP_LANE_TYPE == string ]] || fail 'request.json.lane must be a string'
lane=$J_TOP_LANE_VALUE
[[ $lane == fast || $lane == slow ]] || fail 'request.json.lane must be exactly fast or slow'

if [[ $lane == fast ]]; then
  [[ -f "$root/approval.json" ]] || fail 'approval.json is missing or not a regular file'
  read_json_object "$root/approval.json" approval || fail 'approval.json is invalid'
  [[ $J_TOP_APPROVED_TYPE == boolean && $J_TOP_APPROVED_VALUE == true ]] || fail 'approval.json.approved must be true'
fi

source_dir="$root/$lane"
[[ -d "$source_dir" ]] || fail "$lane/ must be a directory"
[[ -f "$source_dir/info.json" ]] || fail "$lane/info.json is missing or not a regular file"
read_json_object "$source_dir/info.json" info || fail "$lane/info.json is invalid"
[[ $J_TOP_READY_TYPE == boolean && $J_TOP_READY_VALUE == true ]] || fail "$lane/info.json.ready must be true"

for name in payload.bin receipt.txt; do
  [[ -f "$source_dir/$name" ]] || fail "$lane/$name is missing or not a regular file"
done
[[ ! -e "$root/out/payload.bin" && ! -L "$root/out/payload.bin" ]] || fail 'out/payload.bin already exists'
[[ ! -e "$root/out/receipt.txt" && ! -L "$root/out/receipt.txt" ]] || fail 'out/receipt.txt already exists'

cp "$source_dir/payload.bin" "$root/out/payload.bin" || fail 'copy of payload.bin failed'
cp "$source_dir/receipt.txt" "$root/out/receipt.txt" || fail 'copy of receipt.txt failed'
exit 0

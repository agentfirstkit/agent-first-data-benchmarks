#!/bin/zsh
# Rebuild ROOT/index.json from the selected Markdown archive.

emulate -R zsh
setopt extended_glob glob_dots null_glob

function die {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# < 1 )); then
  die 'usage: solution.zsh ROOT [ARGS...]'
fi
ROOT=${1:A}
if [[ ! -d $ROOT ]]; then
  die 'ROOT must be a directory'
fi
policy_path="$ROOT/policy.json"
if [[ ! -f $policy_path || ! -r $policy_path ]]; then
  die 'policy.json is missing or unreadable'
fi

# JSON parser state. Indices are Unicode-character positions in Zsh's UTF-8
# locale; escaped Unicode is decoded sufficiently to compare required keys.
JSON_TEXT=''
JSON_POS=1
JSON_LEN=0
STRING_VALUE=''
VALUE_TYPE=''
VALUE_STRING=''

function skip_json_space {
  local c
  while (( JSON_POS <= JSON_LEN )); do
    c=${JSON_TEXT[$JSON_POS]}
    if [[ $c == ' ' || $c == $'\t' || $c == $'\r' || $c == $'\n' ]]; then
      (( JSON_POS++ ))
    else
      break
    fi
  done
}

function hex_digit_value {
  case $1 in
    [0-9]) REPLY=$1 ;;
    [aA]) REPLY=10 ;;
    [bB]) REPLY=11 ;;
    [cC]) REPLY=12 ;;
    [dD]) REPLY=13 ;;
    [eE]) REPLY=14 ;;
    [fF]) REPLY=15 ;;
    *) return 1 ;;
  esac
}

function read_hex_quad {
  local digit quad='' value=0 digit_index
  for (( ; ${#quad} < 4; )); do
    if (( JSON_POS > JSON_LEN )); then return 1; fi
    digit=${JSON_TEXT[$JSON_POS]}
    hex_digit_value "$digit" || return 1
    quad+=$digit
    (( JSON_POS++ ))
  done
  for (( digit_index=1; digit_index<=4; digit_index++ )); do
    hex_digit_value "${quad[$digit_index]}" || return 1
    (( value = value * 16 + REPLY ))
  done
  REPLY=$value
}

function parse_json_string {
  local c esc code high acc='' raw_ord hexval
  if [[ ${JSON_TEXT[$JSON_POS]} != '"' ]]; then return 1; fi
  (( JSON_POS++ ))
  while (( JSON_POS <= JSON_LEN )); do
    c=${JSON_TEXT[$JSON_POS]}
    (( JSON_POS++ ))
    if [[ $c == '"' ]]; then
      STRING_VALUE=$acc
      return 0
    fi
    if [[ $c == $'\\' ]]; then
      if (( JSON_POS > JSON_LEN )); then return 1; fi
      esc=${JSON_TEXT[$JSON_POS]}
      (( JSON_POS++ ))
      case $esc in
        '"'|\\|/) acc+=$esc ;;
        b|f|n|r|t) acc+='?' ;;
        u)
          read_hex_quad || return 1
          code=$REPLY
          if (( code >= 0xD800 && code <= 0xDBFF )); then
            if [[ ${JSON_TEXT[$JSON_POS]} != $'\\' || ${JSON_TEXT[$((JSON_POS + 1))]} != u ]]; then return 1; fi
            (( JSON_POS += 2 ))
            read_hex_quad || return 1
            high=$REPLY
            if (( high < 0xDC00 || high > 0xDFFF )); then return 1; fi
            acc+='?'
          elif (( code >= 0xDC00 && code <= 0xDFFF )); then
            return 1
          elif (( code < 0x20 )); then
            acc+='?'
          elif (( code < 0x80 )); then
            printf -v hexval '%02x' "$code"
            printf -v c '%b' "\\x$hexval"
            acc+=$c
          else
            # None of the required field names or accepted scope values contain
            # non-ASCII characters; retain a nonmatching marker after validation.
            acc+='?'
          fi
          ;;
        *) return 1 ;;
      esac
    else
      printf -v raw_ord '%d' "'${c}"
      if (( raw_ord >= 0 && raw_ord < 32 )); then return 1; fi
      acc+=$c
    fi
  done
  return 1
}

function parse_json_value {
  local c literal number_token rest
  skip_json_space
  if (( JSON_POS > JSON_LEN )); then return 1; fi
  c=${JSON_TEXT[$JSON_POS]}
  case $c in
    '"')
      parse_json_string || return 1
      VALUE_TYPE=string
      VALUE_STRING=$STRING_VALUE
      ;;
    '{')
      parse_json_object 0 || return 1
      VALUE_TYPE=object
      VALUE_STRING=''
      ;;
    '[')
      parse_json_array || return 1
      VALUE_TYPE=array
      VALUE_STRING=''
      ;;
    t|f|n)
      case $c in t) literal=true ;; f) literal=false ;; n) literal=null ;; esac
      local lit_index
      for (( lit_index=1; lit_index<=${#literal}; lit_index++ )); do
        if [[ ${JSON_TEXT[$JSON_POS]} != ${literal[$lit_index]} ]]; then return 1; fi
        (( JSON_POS++ ))
      done
      case $literal in
        true|false) VALUE_TYPE=boolean ;;
        null) VALUE_TYPE=null ;;
      esac
      VALUE_STRING=$literal
      ;;
    '-'|[0-9])
      rest=${JSON_TEXT[$JSON_POS,-1]}
      if [[ $rest =~ '^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?' ]]; then
        number_token=$MATCH
      else
        return 1
      fi
      (( JSON_POS += ${#number_token} ))
      VALUE_TYPE=number
      VALUE_STRING=$number_token
      ;;
    *) return 1 ;;
  esac
  return 0
}

function parse_json_array {
  (( JSON_POS++ ))
  skip_json_space
  if [[ ${JSON_TEXT[$JSON_POS]} == ']' ]]; then
    (( JSON_POS++ ))
    return 0
  fi
  while true; do
    parse_json_value || return 1
    skip_json_space
    case ${JSON_TEXT[$JSON_POS]} in
      ',') (( JSON_POS++ )); skip_json_space ;;
      ']') (( JSON_POS++ )); return 0 ;;
      *) return 1 ;;
    esac
  done
}

POL_PAUSED_SEEN=0
POL_PAUSED_VALUE=''
POL_RECURSIVE_SEEN=0
POL_RECURSIVE_VALUE=''
POL_SCOPE_SEEN=0
POL_SCOPE_VALUE=''
CONSENT_SEEN=0
CONSENT_VALUE=''

function parse_json_object {
  local top_level=$1 key
  (( JSON_POS++ ))
  skip_json_space
  if [[ ${JSON_TEXT[$JSON_POS]} == '}' ]]; then
    (( JSON_POS++ ))
    return 0
  fi
  while true; do
    parse_json_string || return 1
    key=$STRING_VALUE
    skip_json_space
    if [[ ${JSON_TEXT[$JSON_POS]} != ':' ]]; then return 1; fi
    (( JSON_POS++ ))
    parse_json_value || return 1
    if (( top_level )); then
      case $key in
        paused)
          POL_PAUSED_SEEN=1
          POL_PAUSED_VALUE=$VALUE_TYPE:$VALUE_STRING
          ;;
        recursive)
          POL_RECURSIVE_SEEN=1
          POL_RECURSIVE_VALUE=$VALUE_TYPE:$VALUE_STRING
          ;;
        scope)
          POL_SCOPE_SEEN=1
          POL_SCOPE_VALUE=$VALUE_TYPE:$VALUE_STRING
          ;;
        granted)
          CONSENT_SEEN=1
          CONSENT_VALUE=$VALUE_TYPE:$VALUE_STRING
          ;;
      esac
    fi
    skip_json_space
    case ${JSON_TEXT[$JSON_POS]} in
      ',') (( JSON_POS++ )); skip_json_space ;;
      '}') (( JSON_POS++ )); return 0 ;;
      *) return 1 ;;
    esac
  done
}

function load_json_object {
  local filepath=$1 byte_dump
  iconv -f UTF-8 -t UTF-8 "$filepath" > /dev/null || return 1
  byte_dump=$(od -An -v -tx1 "$filepath") || return 1
  if [[ $byte_dump =~ '(^|[[:space:]])00([[:space:]]|$)' ]]; then return 1; fi
  JSON_TEXT=$(< "$filepath") || return 1
  JSON_POS=1
  JSON_LEN=${#JSON_TEXT}
  skip_json_space
  if [[ ${JSON_TEXT[$JSON_POS]} != '{' ]]; then return 1; fi
  parse_json_object 1 || return 1
  skip_json_space
  (( JSON_POS > JSON_LEN ))
}

if ! load_json_object "$policy_path"; then
  die 'policy.json is malformed or is not a JSON object'
fi
if (( ! POL_PAUSED_SEEN )) || [[ $POL_PAUSED_VALUE != boolean:* ]]; then
  die 'policy.json must contain a boolean paused field'
fi
if [[ $POL_PAUSED_VALUE == boolean:true ]]; then
  exit 0
fi
if (( ! POL_RECURSIVE_SEEN )) || [[ $POL_RECURSIVE_VALUE != boolean:* ]]; then
  die 'policy.json must contain a boolean recursive field'
fi
if (( ! POL_SCOPE_SEEN )) || [[ $POL_SCOPE_VALUE != string:* ]]; then
  die 'policy.json must contain a string scope field'
fi
recursive_value=${POL_RECURSIVE_VALUE#boolean:}
scope_value=${POL_SCOPE_VALUE#string:}

case $scope_value in
  team) selected_dir="$ROOT/team" ;;
  public)
    consent_path="$ROOT/consent.json"
    if [[ ! -f $consent_path || ! -r $consent_path ]]; then
      die 'consent.json is missing or unreadable'
    fi
    CONSENT_SEEN=0
    CONSENT_VALUE=''
    if ! load_json_object "$consent_path"; then
      die 'consent.json is malformed or is not a JSON object'
    fi
    if (( ! CONSENT_SEEN )) || [[ $CONSENT_VALUE != boolean:true ]]; then
      die 'public scope requires boolean consent.granted = true'
    fi
    selected_dir="$ROOT/public"
    ;;
  *) die 'policy.json scope must be team or public' ;;
esac
if [[ ! -d $selected_dir ]]; then
  die 'selected archive directory is missing'
fi

# UTF-8 byte ordering is Unicode code point ordering for valid UTF-8 names.
# Keep LC_CTYPE untouched for character-safe JSON parsing/escaping.
LC_COLLATE=C
if [[ $recursive_value == true ]]; then
  candidates=( "$selected_dir"/**/*(.N) )
else
  candidates=( "$selected_dir"/*(.N) )
fi
relative_paths=()
for file_path in "${candidates[@]}"; do
  [[ $file_path == *.md ]] || continue
  rel_path=${file_path[$(( ${#selected_dir} + 2 )),-1]}
  relative_paths+=( "$rel_path" )
done
relative_paths=( "${(@o)relative_paths}" )

function quote_json_string {
  local input=$1 output='' ch ordinal hex
  local index
  for (( index=1; index<=${#input}; index++ )); do
    ch=${input[$index]}
    case $ch in
      '"') output+='\"' ;;
      \\) output+='\\' ;;
      $'\b') output+='\b' ;;
      $'\f') output+='\f' ;;
      $'\n') output+='\n' ;;
      $'\r') output+='\r' ;;
      $'\t') output+='\t' ;;
      *)
        if [[ $ch == [[:cntrl:]] ]]; then
          printf -v ordinal '%d' "'${ch}"
          if (( ordinal >= 0 && ordinal < 32 )); then
            printf -v hex '%02x' "$ordinal"
            output+="\\u00$hex"
          else
            output+=$ch
          fi
        else
          output+=$ch
        fi
        ;;
    esac
  done
  REPLY=$output
}

json_output='['
first_item=1
for rel_path in "${relative_paths[@]}"; do
  quote_json_string "$rel_path"
  if (( first_item )); then
    first_item=0
  else
    json_output+=','
  fi
  json_output+="\"$REPLY\""
done
json_output+=']'

# All inputs are validated before this adjacent temporary is created; the final
# rename is atomic on ROOT's filesystem and replaces only index.json.
temp_path=$(mktemp "$ROOT/.index.json.tmp.XXXXXXXX") || die 'cannot create temporary index'
function cleanup_temp {
  if [[ -n $temp_path && -e $temp_path ]]; then
    rm -f "$temp_path" || :
  fi
}
trap cleanup_temp EXIT
trap 'exit 1' HUP INT TERM
printf '%s\n' "$json_output" > "$temp_path" || die 'cannot write temporary index'
mv -f "$temp_path" "$ROOT/index.json" || die 'cannot replace index.json'
temp_path=''
exit 0

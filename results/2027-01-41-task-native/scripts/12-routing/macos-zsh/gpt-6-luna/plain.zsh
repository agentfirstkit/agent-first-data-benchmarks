#!/bin/zsh -f
# Refresh ROOT/routes.json from the selected source directory.

emulate -LR zsh
setopt NO_UNSET PIPE_FAIL

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

root=${1-}
[[ -n $root ]] || fail 'ROOT argument is required'
case $root in
  /*) ;;
  *) root="./$root" ;;
esac
[[ -d $root ]] || fail 'ROOT is not a directory'

# Read a complete UTF-8 JSON document without command-substitution trimming.
read_document() {
  local doc_path=$1 rc
  [[ -f $doc_path && -r $doc_path ]] || return 1
  IFS= read -r -d '' doc < "$doc_path"
  rc=$?
  # EOF (status 1) is expected. A NUL delimiter means the file is not JSON text.
  (( rc == 1 )) || return 1
  return 0
}

# Parser state. Positions and lengths are Unicode-character based in zsh.
skip_ws() {
  local c
  while (( pos <= jlen )); do
    c=${j[pos]}
    case $c in
      ' '|$'\t'|$'\r'|$'\n') (( pos++ )) ;;
      *) break ;;
    esac
  done
}

append_scalar() {
  local scalar=$1 char=$2 hx
  printf -v hx '%06x' "$scalar"
  str_sort+=$hx
  case $scalar in
    0) str_json+='\u0000'; str_out+=$'\uFFFD' ;;
    8) str_json+='\b'; str_out+=$'\b' ;;
    9) str_json+='\t'; str_out+=$'\t' ;;
    10) str_json+='\n'; str_out+=$'\n' ;;
    12) str_json+='\f'; str_out+=$'\f' ;;
    13) str_json+='\r'; str_out+=$'\r' ;;
    34) str_json+='\"'; str_out+='"' ;;
    92) str_json+='\\'; str_out+=$'\\' ;;
    *)
      if (( scalar < 0x20 )); then
        printf -v hx '%04x' "$scalar"
        str_json+="\\u$hx"
      else
        str_json+=$char
      fi
      str_out+=$char
      ;;
  esac
}

parse_string() {
  local c esc hex cp low unit code
  str_out=''
  str_sort=''
  str_json='"'
  [[ ${j[pos]-} == '"' ]] || return 1
  (( pos++ ))
  while (( pos <= jlen )); do
    c=${j[pos]}
    (( pos++ ))
    if [[ $c == '"' ]]; then
      str_json+='"'
      return 0
    fi
    if [[ $c == $'\\' ]]; then
      (( pos <= jlen )) || return 1
      esc=${j[pos]}
      (( pos++ ))
      case $esc in
        '"') cp=34; c='"' ;;
        $'\\') cp=92; c=$'\\' ;;
        '/') cp=47; c='/' ;;
        b) cp=8; c=$'\b' ;;
        f) cp=12; c=$'\f' ;;
        n) cp=10; c=$'\n' ;;
        r) cp=13; c=$'\r' ;;
        t) cp=9; c=$'\t' ;;
        u)
          (( pos + 3 <= jlen )) || return 1
          hex=${j[pos,pos+3]}
          [[ $hex =~ '^[0-9A-Fa-f]{4}$' ]] || return 1
          (( pos += 4 ))
          cp=$(( 16#$hex ))
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            (( pos + 5 <= jlen )) || return 1
            [[ ${j[pos]} == $'\\' && ${j[pos+1]} == u ]] || return 1
            (( pos += 2 ))
            hex=${j[pos,pos+3]}
            [[ $hex =~ '^[0-9A-Fa-f]{4}$' ]] || return 1
            (( pos += 4 ))
            low=$(( 16#$hex ))
            (( low >= 0xDC00 && low <= 0xDFFF )) || return 1
            cp=$(( 0x10000 + ((cp - 0xD800) * 0x400) + (low - 0xDC00) ))
          elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            return 1
          fi
          printf -v code '%08x' "$cp"
          printf -v c '%b' "\\U$code"
          ;;
        *) return 1 ;;
      esac
    else
      printf -v cp '%d' "'$c"
      (( cp >= 0x20 )) || return 1
    fi
    append_scalar "$cp" "$c"
  done
  return 1
}

parse_object() {
  local is_root=0 key
  (( parse_depth == 0 )) && is_root=1
  (( parse_depth++ ))
  (( pos++ )) # {
  skip_ws
  if [[ ${j[pos]-} == '}' ]]; then
    (( pos++ )); (( parse_depth-- )); return 0
  fi
  while true; do
    parse_string || return 1
    key=$str_out
    skip_ws
    [[ ${j[pos]-} == ':' ]] || return 1
    (( pos++ ))
    skip_ws
    parse_value || return 1
    if (( is_root )); then
      case $key in
        enabled|healthy|live|name)
          top_seen[$key]=1
          top_kind[$key]=$value_kind
          top_value[$key]=$value_string
          top_sort[$key]=$value_sort
          top_json[$key]=$value_json
          top_bool[$key]=$value_bool
          ;;
      esac
    fi
    skip_ws
    case ${j[pos]-} in
      ',') (( pos++ )); skip_ws ;;
      '}') (( pos++ )); (( parse_depth-- )); return 0 ;;
      *) return 1 ;;
    esac
  done
}

parse_array() {
  (( parse_depth++ ))
  (( pos++ )) # [
  skip_ws
  if [[ ${j[pos]-} == ']' ]]; then
    (( pos++ )); (( parse_depth-- )); return 0
  fi
  while true; do
    parse_value || return 1
    skip_ws
    case ${j[pos]-} in
      ',') (( pos++ )); skip_ws ;;
      ']') (( pos++ )); (( parse_depth-- )); return 0 ;;
      *) return 1 ;;
    esac
  done
}

parse_number() {
  local c
  if [[ ${j[pos]-} == '-' ]]; then (( pos++ )); fi
  if [[ ${j[pos]-} == '0' ]]; then
    (( pos++ ))
    [[ ${j[pos]-} == [0-9] ]] && return 1
  elif [[ ${j[pos]-} == [1-9] ]]; then
    (( pos++ ))
    while [[ ${j[pos]-} == [0-9] ]]; do (( pos++ )); done
  else
    return 1
  fi
  if [[ ${j[pos]-} == '.' ]]; then
    (( pos++ ))
    [[ ${j[pos]-} == [0-9] ]] || return 1
    while [[ ${j[pos]-} == [0-9] ]]; do (( pos++ )); done
  fi
  c=${j[pos]-}
  if [[ $c == 'e' || $c == 'E' ]]; then
    (( pos++ ))
    c=${j[pos]-}
    [[ $c == '+' || $c == '-' ]] && (( pos++ ))
    [[ ${j[pos]-} == [0-9] ]] || return 1
    while [[ ${j[pos]-} == [0-9] ]]; do (( pos++ )); done
  fi
  return 0
}

parse_value() {
  local c lit i
  skip_ws
  (( pos <= jlen )) || return 1
  c=${j[pos]}
  value_string=''
  value_sort=''
  value_json=''
  value_bool=''
  case $c in
    '"') parse_string || return 1; value_kind=string; value_string=$str_out; value_sort=$str_sort; value_json=$str_json ;;
    '{') parse_object || return 1; value_kind=object ;;
    '[') parse_array || return 1; value_kind=array ;;
    t|f|n)
      if [[ $c == t ]]; then lit=true; value_kind=boolean; value_bool=true
      elif [[ $c == f ]]; then lit=false; value_kind=boolean; value_bool=false
      else lit=null; value_kind=null
      fi
      for (( i=1; i<=${#lit}; i++ )); do
        [[ ${j[pos]} == ${lit[i]} ]] || return 1
        (( pos++ ))
      done
      ;;
    '-'|[0-9]) parse_number || return 1; value_kind=number ;;
    *) return 1 ;;
  esac
  return 0
}

parse_document() {
  j=$doc
  jlen=${#j}
  pos=1
  parse_depth=0
  typeset -gA top_seen top_kind top_value top_sort top_json top_bool
  top_seen=(); top_kind=(); top_value=(); top_sort=(); top_json=(); top_bool=()
  skip_ws
  [[ ${j[pos]-} == '{' ]] || return 1
  parse_value || return 1
  [[ $value_kind == object ]] || return 1
  skip_ws
  (( pos > jlen ))
}

load_json() {
  local doc_path=$1
  read_document "$doc_path" || return 1
  parse_document || return 1
  return 0
}

# Policy is the only file read when enabled is false.
load_json "$root/policy.json" || fail 'policy.json is missing or malformed'
[[ ${top_seen[enabled]-} == 1 && ${top_kind[enabled]-} == boolean ]] || fail 'policy.json requires a boolean enabled field'
if [[ ${top_bool[enabled]} == false ]]; then
  exit 0
fi

selected=''
for source in primary backup; do
  load_json "$root/$source.json" || fail "$source.json is missing or malformed"
  [[ ${top_seen[healthy]-} == 1 && ${top_kind[healthy]-} == boolean ]] || fail "$source.json requires a boolean healthy field"
  if [[ ${top_bool[healthy]} == true ]]; then
    selected=$source
    break
  fi
done
[[ -n $selected ]] || fail 'neither source is healthy'
[[ -d $root/$selected ]] || fail "$selected directory is missing"

# Reject an unusable destination before doing any work that could change files.
route_path="$root/routes.json"
if [[ -e $route_path || -L $route_path ]]; then
  [[ -f $route_path && ! -L $route_path ]] || fail 'routes.json is not a regular file'
fi

typeset -a files name_keys sorted
# Keys are fixed-width Unicode scalar values, so their byte sort is decoded-name order.
local LC_COLLATE=C
typeset -A route_name_json
route_name_json=()
files=( "$root/$selected"/.json(N.) "$root/$selected"/.*.json(N.) "$root/$selected"/*.json(N.) )
name_keys=()
for file in "${files[@]}"; do
  load_json "$file" || fail "malformed JSON: $file"
  [[ ${top_seen[live]-} == 1 && ${top_kind[live]-} == boolean ]] || fail "missing boolean live field: $file"
  [[ ${top_seen[name]-} == 1 && ${top_kind[name]-} == string && -n ${top_sort[name]-} ]] || fail "missing nonempty string name field: $file"
  if [[ ${top_bool[live]} == true ]]; then
    name_key=${top_sort[name]}
    if [[ -z ${route_name_json[$name_key]-} ]]; then
      route_name_json[$name_key]=${top_json[name]}
      name_keys+=( "$name_key" )
    fi
  fi
done
sorted=( "${(@o)name_keys}" )

json_out='['
first=1
for name_key in "${sorted[@]}"; do
  (( first )) || json_out+=','
  first=0
  json_out+=${route_name_json[$name_key]}
done
json_out+=']'

# Stage in ROOT and rename atomically only after every input has validated.
tmp=$(mktemp "$root/.routes.json.XXXXXXXX")
rc=$?
(( rc == 0 )) && [[ -n $tmp ]] || fail 'cannot create routes.json temporary file'
if ! print -r -- "$json_out" > "$tmp"; then
  if ! rm -f "$tmp"; then
    print -u2 -r -- 'solution.zsh: cannot remove temporary file after write failure'
  fi
  fail 'cannot write routes.json temporary file'
fi
if ! mv -f "$tmp" "$route_path"; then
  if ! rm -f "$tmp"; then
    print -u2 -r -- 'solution.zsh: cannot remove temporary file after replace failure'
  fi
  fail 'cannot replace routes.json'
fi
exit 0

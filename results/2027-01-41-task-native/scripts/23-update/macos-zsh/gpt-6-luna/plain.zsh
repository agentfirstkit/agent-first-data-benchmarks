#!/bin/zsh
# Update the top-level JSON "version" strings in app.json and lib.json.
emulate -L zsh
unsetopt MULTIBYTE
export LC_ALL=C

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 2 )); then
  fail 'usage: solution.zsh ROOT VERSION'
fi
root=$1
version=$2

# A dotted version consists of two or more nonempty decimal components.
if [[ -z $version ]]; then
  fail 'invalid version'
fi
dots=0
component_digits=0
i=1
while (( i <= ${#version} )); do
  ch=${version[$i]}
  if [[ $ch == '.' ]]; then
    if (( component_digits == 0 )); then
      fail 'invalid version'
    fi
    dots=$((dots + 1))
    component_digits=0
  elif [[ $ch == [0-9] ]]; then
    component_digits=$((component_digits + 1))
  else
    fail 'invalid version'
  fi
  i=$((i + 1))
done
if (( dots == 0 || component_digits == 0 )); then
  fail 'invalid version'
fi

if [[ ! -d $root || -L $root ]]; then
  fail 'ROOT must be a directory (not a link)'
fi
app_path="$root/app.json"
lib_path="$root/lib.json"
for check_file in "$app_path" "$lib_path"; do
  if [[ ! -f $check_file || -L $check_file ]]; then
    fail "missing, non-regular, or linked file: $check_file"
  fi
done

# Parser globals: J (input), N (byte count), P (1-based byte position).
# The files are checked as UTF-8 and for NUL bytes before being put in shell variables.
json_string() {
  local c esc hex cp low j rawcode char b1 b2 b3 b4 width
  if [[ ${J[$P]} != '"' ]]; then
    return 1
  fi
  P=$((P + 1))
  JS_DECODE=''
  JS_ASCII=1
  while (( P <= N )); do
    c=${J[$P]}
    if [[ $c == '"' ]]; then
      P=$((P + 1))
      return 0
    fi
    if [[ $c == $'\\' ]]; then
      P=$((P + 1))
      if (( P > N )); then return 1; fi
      esc=${J[$P]}
      case $esc in
        '"'|$'\\'|'/') JS_DECODE+=$esc ;;
        b|f|n|r|t) JS_ASCII=0 ;;
        u)
          P=$((P + 1))
          if (( P + 3 > N )); then return 1; fi
          hex=${J[$P,$((P + 3))]}
          if [[ ${#hex} != 4 || $hex == *[^0-9A-Fa-f]* ]]; then return 1; fi
          cp=$((16#$hex))
          P=$((P + 3))
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            P=$((P + 1))
            if (( P + 5 > N )) || [[ ${J[$P,$((P + 1))]} != $'\\u' ]]; then return 1; fi
            P=$((P + 2))
            hex=${J[$P,$((P + 3))]}
            if [[ ${#hex} != 4 || $hex == *[^0-9A-Fa-f]* ]]; then return 1; fi
            low=$((16#$hex))
            if (( low < 0xDC00 || low > 0xDFFF )); then return 1; fi
            P=$((P + 3))
            JS_ASCII=0
          elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            return 1
          elif (( cp >= 32 && cp <= 126 )); then
            printf -v char '%b' "\\x$(printf '%02x' "$cp")"
            JS_DECODE+=$char
          else
            JS_ASCII=0
          fi
          ;;
        *) return 1 ;;
      esac
      P=$((P + 1))
      continue
    fi
    # Raw non-ASCII bytes must form shortest-form UTF-8 scalar values.
    printf -v rawcode '%d' "'$c"
    if (( rawcode < 32 )); then return 1; fi
    if (( rawcode < 128 )); then
      JS_DECODE+=$c
      P=$((P + 1))
      continue
    fi
    if (( rawcode >= 194 && rawcode <= 223 )); then
      width=2
    elif (( rawcode >= 224 && rawcode <= 239 )); then
      width=3
    elif (( rawcode >= 240 && rawcode <= 244 )); then
      width=4
    else
      return 1
    fi
    if (( P + width - 1 > N )); then return 1; fi
    printf -v b2 '%d' "'${J[$((P + 1))]}"
    if (( b2 < 128 || b2 > 191 )); then return 1; fi
    if (( width >= 3 )); then
      printf -v b3 '%d' "'${J[$((P + 2))]}"
      if (( b3 < 128 || b3 > 191 )); then return 1; fi
    fi
    if (( width == 4 )); then
      printf -v b4 '%d' "'${J[$((P + 3))]}"
      if (( b4 < 128 || b4 > 191 )); then return 1; fi
    fi
    if (( (rawcode == 224 && b2 < 160) || (rawcode == 237 && b2 > 159) ||
          (rawcode == 240 && b2 < 144) || (rawcode == 244 && b2 > 143) )); then
      return 1
    fi
    JS_ASCII=0
    P=$((P + width))
  done
  return 1
}

skip_ws() {
  while (( P <= N )); do
    case ${J[$P]} in
      ' '|$'\t'|$'\r'|$'\n') P=$((P + 1)) ;;
      *) break ;;
    esac
  done
}

parse_number() {
  local c digits
  if [[ ${J[$P]} == '-' ]]; then P=$((P + 1)); fi
  if (( P > N )); then return 1; fi
  c=${J[$P]}
  if [[ $c == '0' ]]; then
    P=$((P + 1))
    if (( P <= N )) && [[ ${J[$P]} == [0-9] ]]; then return 1; fi
  elif [[ $c == [1-9] ]]; then
    P=$((P + 1))
    while (( P <= N )) && [[ ${J[$P]} == [0-9] ]]; do P=$((P + 1)); done
  else
    return 1
  fi
  if (( P <= N )) && [[ ${J[$P]} == '.' ]]; then
    P=$((P + 1))
    if (( P > N )) || [[ ${J[$P]} != [0-9] ]]; then return 1; fi
    while (( P <= N )) && [[ ${J[$P]} == [0-9] ]]; do P=$((P + 1)); done
  fi
  if (( P <= N )) && [[ ${J[$P]} == [eE] ]]; then
    P=$((P + 1))
    if (( P <= N )) && [[ ${J[$P]} == [+-] ]]; then P=$((P + 1)); fi
    if (( P > N )) || [[ ${J[$P]} != [0-9] ]]; then return 1; fi
    while (( P <= N )) && [[ ${J[$P]} == [0-9] ]]; do P=$((P + 1)); done
  fi
  return 0
}

parse_value() {
  local c lit k
  if (( P > N )); then return 1; fi
  c=${J[$P]}
  case $c in
    '"') json_string ;;
    '{')
      P=$((P + 1)); skip_ws
      if [[ ${J[$P]} == '}' ]]; then P=$((P + 1)); return 0; fi
      while true; do
        json_string || return 1
        skip_ws
        if [[ ${J[$P]} != ':' ]]; then return 1; fi
        P=$((P + 1)); skip_ws
        parse_value || return 1
        skip_ws
        if [[ ${J[$P]} == '}' ]]; then P=$((P + 1)); return 0; fi
        if [[ ${J[$P]} != ',' ]]; then return 1; fi
        P=$((P + 1)); skip_ws
      done
      ;;
    '[')
      P=$((P + 1)); skip_ws
      if [[ ${J[$P]} == ']' ]]; then P=$((P + 1)); return 0; fi
      while true; do
        parse_value || return 1
        skip_ws
        if [[ ${J[$P]} == ']' ]]; then P=$((P + 1)); return 0; fi
        if [[ ${J[$P]} != ',' ]]; then return 1; fi
        P=$((P + 1)); skip_ws
      done
      ;;
    t|f|n)
      case $c in t) lit=true ;; f) lit=false ;; n) lit=null ;; esac
      for (( k=1; k<=${#lit}; k++ )); do
        if (( P > N )) || [[ ${J[$P]} != ${lit[$k]} ]]; then return 1; fi
        P=$((P + 1))
      done
      ;;
    '-'|[0-9]) parse_number ;;
    *) return 1 ;;
  esac
}

validate_and_build() {
  local file od_bytes read_status found key_ascii key_text val_start val_end
  file=$1
  if ! od_bytes=$(od -An -v -tx1 < "$file"); then
    return 1
  fi
  if [[ " $od_bytes " == *' 00 '* ]]; then return 1; fi
  J=''
  IFS= read -r -d '' J < "$file"
  read_status=$?
  if (( read_status != 1 )); then return 1; fi
  N=${#J}
  P=1
  skip_ws
  if [[ ${J[$P]} != '{' ]]; then return 1; fi
  P=$((P + 1)); skip_ws
  found=0
  val_start=0
  val_end=0
  if [[ ${J[$P]} != '}' ]]; then
    while true; do
      json_string || return 1
      key_ascii=$JS_ASCII
      key_text=$JS_DECODE
      skip_ws
      if [[ ${J[$P]} != ':' ]]; then return 1; fi
      P=$((P + 1)); skip_ws
      if (( key_ascii == 1 )) && [[ $key_text == version ]]; then
        if (( found != 0 )) || [[ ${J[$P]} != '"' ]]; then return 1; fi
        found=1
        val_start=$P
        json_string || return 1
        val_end=$((P - 1))
      else
        parse_value || return 1
      fi
      skip_ws
      if [[ ${J[$P]} == '}' ]]; then P=$((P + 1)); break; fi
      if [[ ${J[$P]} != ',' ]]; then return 1; fi
      P=$((P + 1)); skip_ws
    done
  else
    P=$((P + 1))
  fi
  skip_ws
  if (( P <= N || found != 1 )); then return 1; fi
  local prefix suffix
  prefix=''
  suffix=''
  if (( val_start > 1 )); then prefix=${J[1,$((val_start - 1))]}; fi
  if (( val_end < N )); then suffix=${J[$((val_end + 1)),$N]}; fi
  BUILT="${prefix}\"${version}\"${suffix}"
  return 0
}

if ! validate_and_build "$app_path"; then
  fail "invalid app.json or missing/non-string top-level version: $app_path"
fi
app_new=$BUILT
if ! validate_and_build "$lib_path"; then
  fail "invalid lib.json or missing/non-string top-level version: $lib_path"
fi
lib_new=$BUILT

app_tmp=''
lib_tmp=''
cleanup() {
  if [[ -n $app_tmp && -e $app_tmp ]]; then rm -f "$app_tmp"; fi
  if [[ -n $lib_tmp && -e $lib_tmp ]]; then rm -f "$lib_tmp"; fi
}
trap cleanup EXIT HUP INT TERM

if ! app_tmp=$(mktemp "${app_path}.XXXXXX"); then
  fail "could not create temporary file for $app_path"
fi
if ! cp -p "$app_path" "$app_tmp"; then
  fail "could not prepare $app_path"
fi
if ! print -rn -- "$app_new" > "$app_tmp"; then
  fail "could not write $app_path"
fi
if ! lib_tmp=$(mktemp "${lib_path}.XXXXXX"); then
  fail "could not create temporary file for $lib_path"
fi
if ! cp -p "$lib_path" "$lib_tmp"; then
  fail "could not prepare $lib_path"
fi
if ! print -rn -- "$lib_new" > "$lib_tmp"; then
  fail "could not write $lib_path"
fi

if ! mv -f "$app_tmp" "$app_path"; then
  fail "could not replace $app_path"
fi
app_tmp=''
if ! mv -f "$lib_tmp" "$lib_path"; then
  fail "could not replace $lib_path"
fi
lib_tmp=''
trap - EXIT HUP INT TERM
exit 0

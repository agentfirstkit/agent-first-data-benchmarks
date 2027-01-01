#!/bin/zsh -f
# Migrate the single documented command example under ROOT.

emulate -LR zsh
setopt extended_glob
unset LC_ALL
export LC_CTYPE=en_US.UTF-8

fail() {
  print -u2 -r -- "solution.zsh: $*"
  exit 1
}

stage=''
cleanup() {
  if [[ -n $stage && -e $stage ]]; then
    rm -f -- "$stage" 2>/dev/null
  fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM

[[ $# -eq 1 ]] || fail 'usage: solution.zsh ROOT'
root=$1
[[ -n $root ]] || fail 'ROOT must not be empty'
if [[ $root != /* ]]; then
  root="$PWD/$root"
fi
while [[ $root != '/' && $root == */ ]]; do
  root=${root%/}
done
[[ -d $root && ! -L $root ]] || fail 'ROOT must be a directory and not a link'

config="$root/config.json"
docs_dir="$root/docs"
doc="$docs_dir/quick start.md"
[[ -d $docs_dir && ! -L $docs_dir ]] || fail 'missing or invalid docs directory'
[[ -f $config && ! -L $config && -r $config ]] || fail 'config.json must be a readable regular file'
[[ -f $doc && ! -L $doc && -r $doc ]] || fail 'quick start.md must be a readable regular file'

# JSON cannot contain raw NUL bytes; Markdown may, so document processing below
# treats NUL as a delimiter and writes it back verbatim.
byte_dump=$(od -An -v -tx1 "$config" 2>/dev/null) || fail 'cannot inspect config.json'
[[ $byte_dump != *00* ]] || fail 'raw NUL byte in config.json'
for input_file in "$config" "$doc"; do
  iconv -f UTF-8 -t UTF-8 "$input_file" >/dev/null 2>&1 || fail "invalid UTF-8 in $input_file"
done

# Parse JSON without normalizing or rewriting its source bytes.
jdata=$(<"$config") || fail 'cannot read config.json'
jpos=1
jlen=${#jdata}
json_string_hex=''
json_mode_seen=0
json_mode_ok=0

json_error() {
  fail "malformed config.json: $1"
}

json_skip_ws() {
  local ch
  while (( jpos <= jlen )); do
    ch=${jdata[jpos]}
    case $ch in
      ' '|$'\t'|$'\r'|$'\n') jpos=$((jpos + 1));;
      *) return 0;;
    esac
  done
  return 0
}

json_read_hex4() {
  local ch digit
  integer n=0 k
  for (( k=0; k<4; k++ )); do
    (( jpos <= jlen )) || json_error 'incomplete Unicode escape'
    ch=${jdata[jpos]}
    case $ch in
      [0-9]) digit=$(( 10#${ch} ));;
      [a-f]) digit=$(( 10 + $(printf '%d' "'${ch}") - 97 ));;
      [A-F]) digit=$(( 10 + $(printf '%d' "'${ch}") - 65 ));;
      *) json_error 'invalid Unicode escape';;
    esac
    n=$(( n * 16 + digit ))
    jpos=$((jpos + 1))
  done
  REPLY=$n
}

json_parse_string() {
  local ch esc codehex
  integer cp low
  [[ ${jdata[jpos]} == '"' ]] || json_error 'expected string'
  jpos=$((jpos + 1))
  json_string_hex=''
  while (( jpos <= jlen )); do
    ch=${jdata[jpos]}
    jpos=$((jpos + 1))
    if [[ $ch == '"' ]]; then
      return 0
    elif [[ $ch == $'\\' ]]; then
      (( jpos <= jlen )) || json_error 'incomplete escape'
      esc=${jdata[jpos]}
      jpos=$((jpos + 1))
      case $esc in
        '"') cp=34;;
        $'\\') cp=92;;
        '/') cp=47;;
        b) cp=8;;
        f) cp=12;;
        n) cp=10;;
        r) cp=13;;
        t) cp=9;;
        u)
          json_read_hex4
          cp=$REPLY
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            (( jpos + 1 <= jlen )) || json_error 'unpaired high surrogate'
            [[ ${jdata[jpos]} == $'\\' && ${jdata[jpos + 1]} == u ]] || json_error 'unpaired high surrogate'
            jpos=$((jpos + 2))
            json_read_hex4
            low=$REPLY
            (( low >= 0xDC00 && low <= 0xDFFF )) || json_error 'invalid low surrogate'
            cp=$(( 0x10000 + ((cp - 0xD800) * 0x400) + low - 0xDC00 ))
          elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            json_error 'unpaired low surrogate'
          fi
          ;;
        *) json_error 'invalid string escape';;
      esac
    else
      printf -v cp '%d' "'${ch}" || json_error 'cannot decode string character'
      (( cp >= 0x20 )) || json_error 'unescaped control character'
    fi
    printf -v codehex '%06x' "$cp"
    json_string_hex+=$codehex
  done
  json_error 'unterminated string'
}

json_parse_number() {
  local ch
  if [[ ${jdata[jpos]} == '-' ]]; then
    jpos=$((jpos + 1))
  fi
  (( jpos <= jlen )) || json_error 'incomplete number'
  ch=${jdata[jpos]}
  if [[ $ch == '0' ]]; then
    jpos=$((jpos + 1))
    if (( jpos <= jlen )) && [[ ${jdata[jpos]} == [0-9] ]]; then
      json_error 'leading zero in number'
    fi
  elif [[ $ch == [1-9] ]]; then
    while (( jpos <= jlen )) && [[ ${jdata[jpos]} == [0-9] ]]; do
      jpos=$((jpos + 1))
    done
  else
    json_error 'invalid number'
  fi
  if (( jpos <= jlen )) && [[ ${jdata[jpos]} == '.' ]]; then
    jpos=$((jpos + 1))
    (( jpos <= jlen )) && [[ ${jdata[jpos]} == [0-9] ]] || json_error 'invalid fraction'
    while (( jpos <= jlen )) && [[ ${jdata[jpos]} == [0-9] ]]; do
      jpos=$((jpos + 1))
    done
  fi
  if (( jpos <= jlen )) && [[ ${jdata[jpos]} == [eE] ]]; then
    jpos=$((jpos + 1))
    if (( jpos <= jlen )) && [[ ${jdata[jpos]} == [+-] ]]; then
      jpos=$((jpos + 1))
    fi
    (( jpos <= jlen )) && [[ ${jdata[jpos]} == [0-9] ]] || json_error 'invalid exponent'
    while (( jpos <= jlen )) && [[ ${jdata[jpos]} == [0-9] ]]; do
      jpos=$((jpos + 1))
    done
  fi
}

json_parse_literal() {
  local wanted=$1 ch
  integer i
  for (( i=1; i<=${#wanted}; i++ )); do
    (( jpos <= jlen )) || json_error 'incomplete literal'
    ch=${jdata[jpos]}
    [[ $ch == ${wanted[i]} ]] || json_error 'invalid literal'
    jpos=$((jpos + 1))
  done
}

json_parse_array() {
  local ch
  jpos=$((jpos + 1))
  json_skip_ws
  if [[ ${jdata[jpos]} == ']' ]]; then
    jpos=$((jpos + 1))
    return 0
  fi
  while true; do
    json_parse_value
    json_skip_ws
    ch=${jdata[jpos]}
    if [[ $ch == ']' ]]; then
      jpos=$((jpos + 1))
      return 0
    elif [[ $ch == ',' ]]; then
      jpos=$((jpos + 1))
      json_skip_ws
      [[ ${jdata[jpos]} != ']' ]] || json_error 'trailing comma in array'
    else
      json_error 'expected comma or closing bracket'
    fi
  done
}

json_parse_object() {
  local top=$1 ch key prior
  local -a seen_keys
  jpos=$((jpos + 1))
  json_skip_ws
  if [[ ${jdata[jpos]} == '}' ]]; then
    jpos=$((jpos + 1))
    return 0
  fi
  while true; do
    [[ ${jdata[jpos]} == '"' ]] || json_error 'object key must be a string'
    json_parse_string
    key=$json_string_hex
    for prior in "${seen_keys[@]}"; do
      [[ $prior != $key ]] || json_error 'duplicate object key'
    done
    seen_keys+=("$key")
    json_skip_ws
    [[ ${jdata[jpos]} == ':' ]] || json_error 'expected colon after object key'
    jpos=$((jpos + 1))
    json_skip_ws
    if [[ $top == 1 && $key == 00006d00006f000064000065 ]]; then
      json_mode_seen=1
      if [[ ${jdata[jpos]} == '"' ]]; then
        json_parse_string
        [[ $json_string_hex == 00006c00006f00006300006100006c ]] && json_mode_ok=1 || json_mode_ok=0
      else
        json_mode_ok=0
        json_parse_value
      fi
    else
      json_parse_value
    fi
    json_skip_ws
    ch=${jdata[jpos]}
    if [[ $ch == '}' ]]; then
      jpos=$((jpos + 1))
      return 0
    elif [[ $ch == ',' ]]; then
      jpos=$((jpos + 1))
      json_skip_ws
      [[ ${jdata[jpos]} != '}' ]] || json_error 'trailing comma in object'
    else
      json_error 'expected comma or closing brace'
    fi
  done
}

json_parse_value() {
  json_skip_ws
  case ${jdata[jpos]} in
    '"') json_parse_string;;
    '{') json_parse_object 0;;
    '[') json_parse_array;;
    t) json_parse_literal true;;
    f) json_parse_literal false;;
    n) json_parse_literal null;;
    '-'|[0-9]) json_parse_number;;
    *) json_error 'expected JSON value';;
  esac
}

json_skip_ws
if [[ ${jdata[jpos]} == '{' ]]; then
  json_parse_object 1
else
  json_parse_value
fi
json_skip_ws
(( jpos > jlen )) || json_error 'trailing data after JSON value'
[[ $json_mode_seen -eq 1 && $json_mode_ok -eq 1 ]] || fail 'config.json must have top-level string mode equal to local'

needle='--color=auto'
replacement='--color=always'
occurrences=0

process_doc_line() {
  local line=$1 had_lf=$2 rest updated
  if [[ -z $stage ]]; then
    rest=$line
    while [[ $rest == *"$needle"* ]]; do
      occurrences=$((occurrences + 1))
      rest=${rest#*"$needle"}
    done
  else
    updated=${line//--color=auto/--color=always}
    print -rn -- "$updated" >> "$stage" || return 1
    if (( had_lf )); then
      print -rn -- $'\n' >> "$stage" || return 1
    fi
  fi
  return 0
}

process_doc_segment() {
  local remaining=$1 line
  while [[ $remaining == *$'\n'* ]]; do
    line=${remaining%%$'\n'*}
    remaining=${remaining#*$'\n'}
    process_doc_line "$line" 1 || return 1
  done
  if [[ -n $remaining ]]; then
    process_doc_line "$remaining" 0 || return 1
  fi
  return 0
}

fd=0
exec {fd}< "$doc" || fail 'cannot read quick start.md'
while true; do
  segment=''
  if IFS= read -r -d '' -u $fd segment; then
    had_nul=1
  else
    had_nul=0
    [[ -n $segment ]] || break
  fi
  process_doc_segment "$segment" || fail 'cannot scan quick start.md'
  (( had_nul )) || break
done
exec {fd}<&- || fail 'cannot close quick start.md'
[[ $occurrences -eq 1 ]] || fail 'quick start.md must contain exactly one unmigrated example'

# Build a metadata-preserving replacement beside the original, then atomically rename it.
stage=$(mktemp "$docs_dir/.quick-start.XXXXXXXX") || fail 'cannot create temporary file'
cp -p -- "$doc" "$stage" || fail 'cannot stage quick start.md'
: > "$stage" || fail 'cannot prepare staged quick start.md'
exec {fd}< "$doc" || fail 'cannot reopen quick start.md'
while true; do
  segment=''
  if IFS= read -r -d '' -u $fd segment; then
    had_nul=1
  else
    had_nul=0
    [[ -n $segment ]] || break
  fi
  process_doc_segment "$segment" || fail 'cannot write staged quick start.md'
  if (( had_nul )); then
    printf '\0' >> "$stage" || fail 'cannot write staged quick start.md'
  else
    break
  fi
done
exec {fd}<&- || fail 'cannot close quick start.md'

mv -f -- "$stage" "$doc" || fail 'cannot atomically replace quick start.md'
stage=''
exit 0

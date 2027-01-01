#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Ensures limits.workers in ROOT/engine.json is the integer 12, editing only
# the value token so all other bytes are preserved.
export LC_ALL=C

die() { printf '%s\n' "$*" >&2; exit 1; }

[[ $# -ge 1 ]] || die "usage: $0 ROOT [ARGS...]"
ROOT=$1
[[ -d $ROOT ]] || die "ROOT is not a directory: $ROOT"
FILE=$ROOT/engine.json
[[ -f $FILE && ! -L $FILE && -r $FILE ]] || die "missing or unreadable engine.json"

# Reject NUL bytes and invalid UTF-8 before parsing.
nul=$(tr -cd '\000' < "$FILE" | wc -c) || die "read error"
[[ $nul == 0 ]] || die "file contains NUL bytes"
iconv -f UTF-8 -t UTF-8 < "$FILE" >/dev/null 2>&1 || die "invalid UTF-8"

IFS= read -r -d '' S < "$FILE"
N=${#S}
P=0
STR=""
NUMINT=0
WSTART=-1
WEND=-1
SEEN_LIMITS=0
SEEN_WORKERS=0

ws() {
  while :; do
    case ${S:P:1} in
      ' '|$'\t'|$'\n'|$'\r') P=$((P+1));;
      *) return 0;;
    esac
  done
}

lit() {
  if [[ ${S:P:${#1}} == "$1" ]]; then P=$((P+${#1})); return 0; fi
  return 1
}

parse_string() {
  local c e hex cp out="" 
  [[ ${S:P:1} == '"' ]] || return 1
  P=$((P+1))
  while :; do
    c=${S:P:1}
    case $c in
      '') return 1;;
      '"') P=$((P+1)); STR=$out; return 0;;
      '\')
        e=${S:P+1:1}
        case $e in
          '"'|'\'|/) out+=$e; P=$((P+2));;
          b) out+=$'\b'; P=$((P+2));;
          f) out+=$'\f'; P=$((P+2));;
          n) out+=$'\n'; P=$((P+2));;
          r) out+=$'\r'; P=$((P+2));;
          t) out+=$'\t'; P=$((P+2));;
          u)
            hex=${S:P+2:4}
            [[ $hex =~ ^[0-9a-fA-F]{4}$ ]] || return 1
            cp=$((16#$hex))
            P=$((P+6))
            if (( cp >= 0xD800 && cp <= 0xDBFF )); then
              [[ ${S:P:2} == '\u' ]] || return 1
              hex=${S:P+2:4}
              [[ $hex =~ ^[dD][c-fC-F][0-9a-fA-F]{2}$ ]] || return 1
              P=$((P+6))
              out+=$'\x01'
            elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
              return 1
            elif (( cp == 0 || cp >= 0x80 )); then
              out+=$'\x01'   # non-ASCII: can never equal an ASCII name
            else
              printf -v e '\\x%02x' "$cp"
              printf -v e "$e"
              out+=$e
            fi;;
          *) return 1;;
        esac;;
      *)
        if [[ $c == [[:cntrl:]] && $c != $'\x7f' ]]; then return 1; fi
        out+=$c; P=$((P+1));;
    esac
  done
}

parse_number() {
  local st=$P
  if [[ ${S:P:1} == '-' ]]; then P=$((P+1)); fi
  if [[ ${S:P:1} == 0 ]]; then
    P=$((P+1))
  elif [[ ${S:P:1} == [1-9] ]]; then
    while [[ ${S:P:1} == [0-9] ]]; do P=$((P+1)); done
  else
    return 1
  fi
  NUMINT=1
  if [[ ${S:P:1} == '.' ]]; then
    NUMINT=0; P=$((P+1))
    [[ ${S:P:1} == [0-9] ]] || return 1
    while [[ ${S:P:1} == [0-9] ]]; do P=$((P+1)); done
  fi
  if [[ ${S:P:1} == [eE] ]]; then
    NUMINT=0; P=$((P+1))
    if [[ ${S:P:1} == [+-] ]]; then P=$((P+1)); fi
    [[ ${S:P:1} == [0-9] ]] || return 1
    while [[ ${S:P:1} == [0-9] ]]; do P=$((P+1)); done
  fi
  return 0
}

# parse_value CTX ; CTX: none | root | limits | workers
parse_value() {
  local ctx=$1 c=""
  ws
  c=${S:P:1}
  if [[ $ctx == root || $ctx == limits ]]; then
    [[ $c == '{' ]] || return 1
  fi
  if [[ $ctx == workers ]]; then
    [[ $c == - || $c == [0-9] ]] || return 1
    WSTART=$P
    parse_number || return 1
    (( NUMINT )) || return 1
    WEND=$P
    return 0
  fi
  case $c in
    '{') parse_object "$ctx";;
    '[') parse_array;;
    '"') parse_string;;
    t) lit true;;
    f) lit false;;
    n) lit null;;
    -|[0-9]) parse_number;;
    *) return 1;;
  esac
}

parse_object() {
  local ctx=$1 key child
  P=$((P+1))
  ws
  if [[ ${S:P:1} == '}' ]]; then P=$((P+1)); return 0; fi
  while :; do
    ws
    parse_string || return 1
    key=$STR
    ws
    [[ ${S:P:1} == ':' ]] || return 1
    P=$((P+1))
    child=none
    if [[ $ctx == root && $key == limits ]]; then
      child=limits; SEEN_LIMITS=$((SEEN_LIMITS+1))
    fi
    if [[ $ctx == limits && $key == workers ]]; then
      child=workers; SEEN_WORKERS=$((SEEN_WORKERS+1))
    fi
    parse_value "$child" || return 1
    ws
    case ${S:P:1} in
      ,) P=$((P+1));;
      '}') P=$((P+1)); return 0;;
      *) return 1;;
    esac
  done
}

parse_array() {
  P=$((P+1))
  ws
  if [[ ${S:P:1} == ']' ]]; then P=$((P+1)); return 0; fi
  while :; do
    parse_value none || return 1
    ws
    case ${S:P:1} in
      ,) P=$((P+1));;
      ']') P=$((P+1)); return 0;;
      *) return 1;;
    esac
  done
}

parse_value root || die "malformed JSON"
ws
(( P == N )) || die "malformed JSON: trailing data"
(( SEEN_LIMITS == 1 )) || die "limits missing, duplicated or not an object"
(( SEEN_WORKERS == 1 && WSTART >= 0 )) || die "limits.workers missing, duplicated or not an integer"

CUR=${S:WSTART:WEND-WSTART}
if [[ $CUR == 12 ]]; then
  exit 0
fi

NEW=${S:0:WSTART}12${S:WEND}
printf '%s' "$NEW" > "$FILE" || die "write failed"
exit 0

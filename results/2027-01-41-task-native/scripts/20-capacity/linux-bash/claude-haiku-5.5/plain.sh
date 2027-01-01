#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads ROOT/queue.json (state) and ROOT/loads.json (left, right, limit) and
# updates queue.json's state to 'full' or 'open'. Pure bash; no external interpreters.
LC_ALL=C
export LC_ALL

die() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

if [ "$#" -lt 1 ]; then
  die "usage: solution.sh ROOT [ARGS...]"
fi
ROOT=$1
[[ -d $ROOT ]] || die "ROOT is not a directory: $ROOT"

# Parser state (byte based, LC_ALL=C)
declare -gA SEEN T V SP EP
s=""
n=0
p=0
C=""
VT=""
VS=0
VE=0
VSTR=""
STR=""
TOK=""

ws() {
  while :; do
    C=${s:p:1}
    case $C in
      ' '|$'\t'|$'\n'|$'\r') p=$((p+1)) ;;
      *) return 0 ;;
    esac
  done
}

parse_string() {
  local buf="" ch e h code
  [[ ${s:p:1} == '"' ]] || die "expected string at offset $p"
  p=$((p+1))
  while :; do
    (( p < n )) || die "unterminated string"
    C=${s:p:1}
    if [[ $C == '"' ]]; then
      p=$((p+1))
      STR=$buf
      return 0
    fi
    if [[ $C == '\' ]]; then
      e=${s:p+1:1}
      case $e in
        '"'|'\'|/|b|f|n|r|t)
          buf+="\\$e"
          p=$((p+2))
          ;;
        u)
          h=${s:p+2:4}
          [[ $h =~ ^[0-9a-fA-F]{4}$ ]] || die "bad \\u escape at offset $p"
          code=$((16#$h))
          if (( (code >= 65 && code <= 90) || (code >= 97 && code <= 122) )); then
            # ASCII letters decode to themselves so key/value names compare exactly
            printf -v ch '\\%03o' "$code"
            printf -v ch '%b' "$ch"
            buf+=$ch
          else
            # Non-letter escapes can never equal a required name; keep a marker
            buf+="\\u$h"
          fi
          p=$((p+6))
          ;;
        *) die "bad escape at offset $p" ;;
      esac
    else
      if [[ $C == [[:cntrl:]] && $C != $'\177' ]]; then
        die "control character in string at offset $p"
      fi
      buf+=$C
      p=$((p+1))
    fi
  done
}

parse_number() {
  local rest=${s:p:4097}
  local re='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?'
  [[ $rest =~ $re ]] || die "bad number at offset $p"
  TOK=${BASH_REMATCH[0]}
  (( ${#TOK} < 4096 )) || die "number too long"
}

parse_array() {
  local d=$1
  p=$((p+1))
  ws
  if [[ ${s:p:1} == ']' ]]; then
    p=$((p+1))
    return 0
  fi
  while :; do
    parse_value $((d+1))
    ws
    case ${s:p:1} in
      ,) p=$((p+1)) ;;
      ']') p=$((p+1)); return 0 ;;
      *) die "expected , or ] at offset $p" ;;
    esac
  done
}

record() {
  case $1 in
    state|left|right|limit)
      [[ -z ${SEEN[$1]+x} ]] || die "duplicate key $1"
      SEEN[$1]=1
      T[$1]=$VT
      V[$1]=$VSTR
      SP[$1]=$VS
      EP[$1]=$VE
      ;;
  esac
}

parse_object() {
  local d=$1 key
  p=$((p+1))
  ws
  if [[ ${s:p:1} == '}' ]]; then
    p=$((p+1))
    return 0
  fi
  while :; do
    ws
    [[ ${s:p:1} == '"' ]] || die "expected key at offset $p"
    parse_string
    key=$STR
    ws
    [[ ${s:p:1} == ':' ]] || die "expected colon at offset $p"
    p=$((p+1))
    parse_value $((d+1))
    if (( d == 0 )); then
      record "$key"
    fi
    ws
    case ${s:p:1} in
      ,) p=$((p+1)) ;;
      '}') p=$((p+1)); return 0 ;;
      *) die "expected , or } at offset $p" ;;
    esac
  done
}

parse_value() {
  local d=$1 st
  ws
  st=$p
  C=${s:p:1}
  case $C in
    '{') parse_object "$d"; VT=o; VSTR="" ;;
    '[') parse_array "$d"; VT=a; VSTR="" ;;
    '"') parse_string; VT=s; VSTR=$STR ;;
    t) [[ ${s:p:4} == true ]] || die "bad literal at offset $p"; p=$((p+4)); VT=t; VSTR="" ;;
    f) [[ ${s:p:5} == false ]] || die "bad literal at offset $p"; p=$((p+5)); VT=f; VSTR="" ;;
    n) [[ ${s:p:4} == null ]] || die "bad literal at offset $p"; p=$((p+4)); VT=z; VSTR="" ;;
    -|0|1|2|3|4|5|6|7|8|9)
      parse_number
      p=$((p+${#TOK}))
      VT=n
      VSTR=$TOK
      ;;
    *) die "unexpected character at offset $p" ;;
  esac
  VS=$st
  VE=$p
}

# load_doc PATH: read, validate and parse a whole JSON object file.
# Sets s, n and the SEEN/T/V/SP/EP tables for the required top-level keys.
load_doc() {
  local f=$1 data size
  [[ -f $f && ! -L $f && -r $f ]] || die "not a readable regular file: $f"
  data=$(cat -- "$f" && printf x) || die "cannot read $f"
  data=${data%x}
  size=$(wc -c < "$f") || die "cannot stat $f"
  size=${size//[!0-9]/}
  s=$data
  n=${#s}
  [[ -n $size && $n == "$size" ]] || die "$f contains NUL bytes or changed while reading"
  SEEN=(); T=(); V=(); SP=(); EP=()
  p=0
  ws
  [[ ${s:p:1} == '{' ]] || die "$f: top-level value is not an object"
  parse_object 0
  ws
  (( p == n )) || die "$f: trailing data at offset $p"
}

Q=$ROOT/queue.json
L=$ROOT/loads.json

load_doc "$Q"
[[ -n ${SEEN[state]+x} ]] || die "queue.json has no state key"
[[ ${T[state]} == s ]] || die "queue.json state is not a string"
QDATA=$s
QS=${SP[state]}
QE=${EP[state]}
QVAL=${V[state]}

case $QVAL in
  closed) exit 0 ;;
  open|full) ;;
  *) die "queue.json state must be open, full or closed" ;;
esac

load_doc "$L"
for k in left right limit; do
  [[ -n ${SEEN[$k]+x} ]] || die "loads.json has no $k key"
  [[ ${T[$k]} == n ]] || die "loads.json $k is not an integer"
  [[ ${V[$k]} =~ ^(0|[1-9][0-9]{0,3})$ ]] || die "loads.json $k is not an integer in 0..9999"
done
LEFT=${V[left]}
RIGHT=${V[right]}
LIMIT=${V[limit]}

if (( LEFT + RIGHT >= LIMIT )); then
  NEW=full
else
  NEW=open
fi

NEWDATA="${QDATA:0:QS}\"$NEW\"${QDATA:QE}"

if [[ $NEWDATA == "$QDATA" ]]; then
  exit 0
fi

[[ -w $Q ]] || die "queue.json is not writable"

# Check that the old state is unchanged right before writing
data2=$(cat -- "$Q" && printf x) || die "cannot re-read queue.json"
[[ ${data2%x} == "$QDATA" ]] || die "queue.json changed concurrently"

printf '%s' "$NEWDATA" > "$Q" || die "failed to write queue.json"
exit 0

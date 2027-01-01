#!/bin/bash
# Reconcile one alert ticket: /bin/bash solution.sh ROOT
# Reads ROOT/ticket.json, ROOT/signals.json and (when needed) ROOT/east.json,
# ROOT/west.json. Rewrites only the top-level "phase" string value when needed.
export LC_ALL=C

TMP=""
cleanup() {
  if [[ -n $TMP ]]; then rm -f -- "$TMP"; fi
}
trap cleanup EXIT

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

if (( $# < 1 )); then fail "usage: solution.sh ROOT"; fi
ROOT=$1
if [[ ! -d $ROOT ]]; then fail "ROOT is not a directory: $ROOT"; fi

CTRL=$'\001-\037'
STRRE='^"([^"\\'"$CTRL"']|\\["\\/bfnrt]|\\u[0-9a-fA-F]{4})*"'
NUMRE='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?'

# Parser state
S=""          # current file content (bytes)
POS=0
LEN=0
K=()          # top-level decoded keys
T=()          # top-level value types
B=()          # top-level value start offsets
E=()          # top-level value end offsets
V=()          # top-level decoded string values
VT=""         # type of last parsed value
VS=0          # start offset of last parsed value
VE=0          # end offset of last parsed value
SV=""         # decoded value of last parsed string
DEC=""

read_file() {
  local f=$1 n
  if [[ ! -f $f || -L $f || ! -r $f ]]; then fail "not a readable regular file: $f"; fi
  S=""
  IFS= read -r -d '' S < "$f" || :
  n=$(wc -c < "$f") || fail "cannot size $f"
  n=${n//[[:space:]]/}
  LEN=${#S}
  if [[ $n != "$LEN" ]]; then fail "file has NUL or unreadable bytes: $f"; fi
  iconv -f UTF-8 -t UTF-8 < "$f" >/dev/null 2>&1 || fail "not valid UTF-8: $f"
}

skip_ws() {
  local c
  while :; do
    c=${S:POS:1}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') POS=$((POS+1)) ;;
      *) break ;;
    esac
  done
}

decode() {
  local raw=$1 out='' ch hex code esc
  while [[ -n $raw ]]; do
    if [[ $raw == \\u* ]]; then
      hex=${raw:2:4}
      raw=${raw:6}
      code=$((16#$hex))
      if (( code > 0 && code < 128 )); then
        printf -v ch "\\x${hex:2:2}"
      else
        ch=$'\x01'
      fi
    elif [[ $raw == \\* ]]; then
      esc=${raw:1:1}
      raw=${raw:2}
      case $esc in
        '"') ch='"' ;;
        '\') ch='\' ;;
        /) ch=/ ;;
        b) ch=$'\b' ;;
        f) ch=$'\f' ;;
        n) ch=$'\n' ;;
        r) ch=$'\r' ;;
        t) ch=$'\t' ;;
        *) fail "bad escape" ;;
      esac
    else
      ch=${raw:0:1}
      raw=${raw:1}
    fi
    out+=$ch
  done
  DEC=$out
}

# Parses a JSON string at POS; sets SV (decoded), advances POS.
parse_string() {
  local rest m raw
  rest=${S:POS}
  if [[ ! $rest =~ $STRRE ]]; then fail "malformed string at offset $POS"; fi
  m=${BASH_REMATCH[0]}
  raw=${m:1:${#m}-2}
  POS=$((POS + ${#m}))
  decode "$raw"
  SV=$DEC
}

# Parses any JSON value at POS (after whitespace); sets VT, VS, VE, SV.
parse_value() {
  local c rest
  skip_ws
  VS=$POS
  c=${S:POS:1}
  case $c in
    '{') parse_object 0; VT=object ;;
    '[') parse_array; VT=array ;;
    '"') parse_string; VT=string ;;
    t) [[ ${S:POS:4} == true ]] || fail "bad literal at $POS"; POS=$((POS+4)); VT=true; SV="" ;;
    f) [[ ${S:POS:5} == false ]] || fail "bad literal at $POS"; POS=$((POS+5)); VT=false; SV="" ;;
    n) [[ ${S:POS:4} == null ]] || fail "bad literal at $POS"; POS=$((POS+4)); VT=null; SV="" ;;
    -|0|1|2|3|4|5|6|7|8|9)
      rest=${S:POS}
      if [[ ! $rest =~ $NUMRE ]]; then fail "bad number at $POS"; fi
      POS=$((POS + ${#BASH_REMATCH[0]}))
      VT=number; SV="" ;;
    *) fail "unexpected character at offset $POS" ;;
  esac
  VE=$POS
}

# parse_object TOP: TOP=1 records top-level members.
parse_object() {
  local top=$1 key
  POS=$((POS+1))
  skip_ws
  if [[ ${S:POS:1} == '}' ]]; then POS=$((POS+1)); return 0; fi
  while :; do
    skip_ws
    [[ ${S:POS:1} == '"' ]] || fail "expected key at offset $POS"
    parse_string
    key=$SV
    skip_ws
    [[ ${S:POS:1} == ':' ]] || fail "expected colon at offset $POS"
    POS=$((POS+1))
    parse_value
    if (( top == 1 )); then
      K+=("$key"); T+=("$VT"); B+=("$VS"); E+=("$VE")
      if [[ $VT == string ]]; then V+=("$SV"); else V+=(""); fi
    fi
    skip_ws
    case ${S:POS:1} in
      ,) POS=$((POS+1)) ;;
      '}') POS=$((POS+1)); return 0 ;;
      *) fail "expected , or } at offset $POS" ;;
    esac
  done
}

parse_array() {
  POS=$((POS+1))
  skip_ws
  if [[ ${S:POS:1} == ']' ]]; then POS=$((POS+1)); return 0; fi
  while :; do
    parse_value
    skip_ws
    case ${S:POS:1} in
      ,) POS=$((POS+1)) ;;
      ']') POS=$((POS+1)); return 0 ;;
      *) fail "expected , or ] at offset $POS" ;;
    esac
  done
}

# parse_file FILE: reads and fully validates a top-level JSON object.
parse_file() {
  read_file "$1"
  K=(); T=(); B=(); E=(); V=()
  POS=0
  skip_ws
  [[ ${S:POS:1} == '{' ]] || fail "not a JSON object: $1"
  parse_object 1
  skip_ws
  (( POS == LEN )) || fail "trailing data in $1"
}

# Sets IDX to the index of top-level member named $1.
find_member() {
  local i
  for i in "${!K[@]}"; do
    if [[ ${K[i]} == "$1" ]]; then IDX=$i; return 0; fi
  done
  return 1
}

need_string() {
  find_member "$1" || fail "missing field: $1"
  [[ ${T[IDX]} == string ]] || fail "field not a string: $1"
  GS=${V[IDX]}
  GSTART=${B[IDX]}
  GEND=${E[IDX]}
}

need_bool() {
  find_member "$1" || fail "missing field: $1"
  case ${T[IDX]} in
    true|false) GB=${T[IDX]} ;;
    *) fail "field not a boolean: $1" ;;
  esac
}

# ---- ticket ----
TICKET="$ROOT/ticket.json"
parse_file "$TICKET"
need_string phase
PHASE=$GS
PS=$GSTART
PE=$GEND
if [[ $PHASE == closed ]]; then exit 0; fi
case $PHASE in
  open|paged) ;;
  *) fail "unsupported phase: $PHASE" ;;
esac
ACK=false
if find_member acknowledged && [[ ${T[IDX]} == true ]]; then ACK=true; fi

# ---- signals ----
parse_file "$ROOT/signals.json"
need_bool critical; CRIT=$GB
need_bool muted; MUTED=$GB

if [[ $MUTED == true ]]; then
  TARGET=open
elif [[ $CRIT == true ]]; then
  TARGET=paged
else
  parse_file "$ROOT/east.json"
  need_bool down; EAST=$GB
  parse_file "$ROOT/west.json"
  need_bool down; WEST=$GB
  if [[ $EAST == true && $WEST == true ]]; then TARGET=paged; else TARGET=open; fi
fi

if [[ $TARGET == "$PHASE" ]]; then exit 0; fi

if [[ $PHASE == paged && $TARGET == open ]]; then
  [[ $ACK == true ]] || fail "paged to open requires acknowledged true"
fi

# ---- rewrite only the phase value token ----
read_file "$TICKET"
if [[ ${S:PS:1} != '"' || ${S:PE-1:1} != '"' ]]; then fail "phase token not a string span"; fi
PREFIX=${S:0:PS}
SUFFIX=${S:PE}
TMP=$(mktemp) || fail "cannot create temp file"
printf '%s%s%s' "$PREFIX" "\"$TARGET\"" "$SUFFIX" > "$TMP" || fail "cannot write temp file"
cat -- "$TMP" > "$TICKET" || fail "cannot update $TICKET"
exit 0

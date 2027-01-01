#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Migrates the single "--color=auto" in ROOT/docs/quick start.md to
# "--color=always", only if ROOT/config.json has top-level "mode": "local".
LC_ALL=C
export LC_ALL

TMPF=''
cleanup() {
  if [[ -n $TMPF ]]; then rm -f -- "$TMPF"; fi
}
trap cleanup EXIT

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

if (( $# < 1 )); then
  printf 'usage: %s ROOT [ARGS...]\n' "$0" >&2
  exit 2
fi
ROOT=$1

# ---------- path checks ----------
[[ -n $ROOT ]] || fail "empty ROOT"
[[ ! -L $ROOT && -d $ROOT ]] || fail "ROOT must be a directory and not a link"
CFG=$ROOT/config.json
DOCDIR=$ROOT/docs
DOCPATH="$ROOT/docs/quick start.md"
[[ ! -L $CFG && -f $CFG && -r $CFG ]] || fail "config.json missing, unreadable or a link"
[[ ! -L $DOCDIR && -d $DOCDIR ]] || fail "docs directory missing or a link"
[[ ! -L $DOCPATH && -f $DOCPATH && -r $DOCPATH && -w $DOCPATH ]] \
  || fail "quick start.md missing, unwritable or a link"

# clean_utf8 FILE: valid UTF-8 and no NUL bytes
clean_utf8() {
  iconv -f UTF-8 -t UTF-8 < "$1" >/dev/null 2>&1 || return 1
  tr -d '\000' < "$1" | cmp -s - "$1"
}
clean_utf8 "$CFG" || fail "config.json is not clean UTF-8"
clean_utf8 "$DOCPATH" || fail "quick start.md is not clean UTF-8"

# ---------- JSON parser (byte based, LC_ALL=C) ----------
S=''
P=0
DEPTH=0
MAXDEPTH=512
VT=''
R=''
MODE_SEEN=0
MODE_OK=0
RE_CHUNK=$'^[^"\\\001-\037]+'
RE_NUM='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?'
RE_HEX='^[0-9a-fA-F]{4}$'

skip_ws() {
  while :; do
    case ${S:P:1} in
      ' '|$'\t'|$'\n'|$'\r') P=$((P+1)) ;;
      *) return 0 ;;
    esac
  done
}

# utf8_append CODEPOINT -> appends bytes to R
utf8_append() {
  local cp=$1 b
  if (( cp < 0x80 )); then
    printf -v b '\\x%02x' "$cp"
  elif (( cp < 0x800 )); then
    printf -v b '\\x%02x\\x%02x' $((0xC0 | (cp >> 6))) $((0x80 | (cp & 0x3F)))
  elif (( cp < 0x10000 )); then
    printf -v b '\\x%02x\\x%02x\\x%02x' $((0xE0 | (cp >> 12))) \
      $((0x80 | ((cp >> 6) & 0x3F))) $((0x80 | (cp & 0x3F)))
  else
    printf -v b '\\x%02x\\x%02x\\x%02x\\x%02x' $((0xF0 | (cp >> 18))) \
      $((0x80 | ((cp >> 12) & 0x3F))) $((0x80 | ((cp >> 6) & 0x3F))) \
      $((0x80 | (cp & 0x3F)))
  fi
  printf -v b "$b"
  R+=$b
}

# read_hex4 OFFSET -> sets H to code point, fails if not 4 hex digits
read_hex4() {
  local h=${S:$1:4}
  [[ $h =~ $RE_HEX ]] || fail "bad \\u escape at byte $P"
  H=$((16#$h))
}

# parse_string: S[P] must be '"'; sets R to decoded bytes
parse_string() {
  local rest c e chunk cp lo
  R=''
  P=$((P+1))
  while :; do
    rest=${S:P}
    if [[ $rest =~ $RE_CHUNK ]]; then
      chunk=${BASH_REMATCH[0]}
      R+=$chunk
      P=$((P+${#chunk}))
      continue
    fi
    c=${rest:0:1}
    if [[ $c == '"' ]]; then
      P=$((P+1))
      return 0
    fi
    [[ $c == '\' ]] || fail "invalid character in string at byte $P"
    e=${S:P+1:1}
    case $e in
      '"') R+='"'; P=$((P+2)) ;;
      '\') R+='\'; P=$((P+2)) ;;
      '/') R+='/'; P=$((P+2)) ;;
      b) R+=$'\b'; P=$((P+2)) ;;
      f) R+=$'\f'; P=$((P+2)) ;;
      n) R+=$'\n'; P=$((P+2)) ;;
      r) R+=$'\r'; P=$((P+2)) ;;
      t) R+=$'\t'; P=$((P+2)) ;;
      u)
        read_hex4 $((P+2)); cp=$H
        P=$((P+6))
        if (( cp >= 0xD800 && cp <= 0xDBFF )); then
          [[ ${S:P:2} == '\u' ]] || fail "lone surrogate at byte $P"
          read_hex4 $((P+2)); lo=$H
          (( lo >= 0xDC00 && lo <= 0xDFFF )) || fail "bad surrogate pair"
          cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) ))
          P=$((P+6))
        elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
          fail "lone low surrogate at byte $P"
        fi
        (( cp != 0 )) || fail "\\u0000 is not supported"
        utf8_append "$cp"
        ;;
      *) fail "bad escape at byte $P" ;;
    esac
  done
}

# parse_number: sets VT=number
parse_number() {
  local rest=${S:P}
  [[ $rest =~ $RE_NUM && -n ${BASH_REMATCH[0]} ]] || fail "bad number at byte $P"
  P=$((P+${#BASH_REMATCH[0]}))
  VT=number
}

# lit WORD: literal true/false/null
lit() {
  local w=$1
  [[ ${S:P:${#w}} == "$w" ]] || fail "bad literal at byte $P"
  P=$((P+${#w}))
  VT=$w
}

parse_value() {
  skip_ws
  local c=${S:P:1}
  case $c in
    '{') parse_object ;;
    '[') parse_array ;;
    '"') parse_string; VT=string ;;
    t) lit true ;;
    f) lit false ;;
    n) lit null ;;
    -|[0-9]) parse_number ;;
    *) fail "unexpected character at byte $P" ;;
  esac
}

parse_object() {
  DEPTH=$((DEPTH+1))
  (( DEPTH <= MAXDEPTH )) || fail "nesting too deep"
  local -A seen=()
  local key kk
  P=$((P+1))
  skip_ws
  if [[ ${S:P:1} == '}' ]]; then
    P=$((P+1))
    VT=object
    DEPTH=$((DEPTH-1))
    return 0
  fi
  while :; do
    skip_ws
    [[ ${S:P:1} == '"' ]] || fail "expected key at byte $P"
    parse_string
    key=$R
    kk="k:$key"
    [[ -z ${seen[$kk]+x} ]] || fail "duplicate key"
    seen[$kk]=1
    skip_ws
    [[ ${S:P:1} == ':' ]] || fail "expected ':' at byte $P"
    P=$((P+1))
    parse_value
    if (( DEPTH == 1 )) && [[ $key == mode ]]; then
      MODE_SEEN=1
      if [[ $VT == string && $R == local ]]; then MODE_OK=1; fi
    fi
    skip_ws
    case ${S:P:1} in
      ',') P=$((P+1)) ;;
      '}') P=$((P+1)); break ;;
      *) fail "expected ',' or '}' at byte $P" ;;
    esac
  done
  VT=object
  DEPTH=$((DEPTH-1))
}

parse_array() {
  DEPTH=$((DEPTH+1))
  (( DEPTH <= MAXDEPTH )) || fail "nesting too deep"
  P=$((P+1))
  skip_ws
  if [[ ${S:P:1} == ']' ]]; then
    P=$((P+1))
    VT=array
    DEPTH=$((DEPTH-1))
    return 0
  fi
  while :; do
    parse_value
    skip_ws
    case ${S:P:1} in
      ',') P=$((P+1)) ;;
      ']') P=$((P+1)); break ;;
      *) fail "expected ',' or ']' at byte $P" ;;
    esac
  done
  VT=array
  DEPTH=$((DEPTH-1))
}

# ---------- config check ----------
IFS= read -r -d '' S < "$CFG" || true
skip_ws
[[ ${S:P:1} == '{' ]] || fail "config.json top level must be an object"
parse_value
skip_ws
(( P == ${#S} )) || fail "trailing data in config.json"
(( MODE_SEEN )) || fail "config.json has no top-level mode"
(( MODE_OK )) || fail "config.json mode is not \"local\""
S=''

# ---------- document migration ----------
pat='--color=auto'
rep='--color=always'
IFS= read -r -d '' DOCTEXT < "$DOCPATH" || true
stripped=${DOCTEXT//"$pat"/}
cnt=$(( (${#DOCTEXT} - ${#stripped}) / ${#pat} ))
if (( cnt == 0 )); then
  fail "no --color=auto found (already migrated?)"
fi
(( cnt == 1 )) || fail "expected exactly one --color=auto, found $cnt"
NEWTEXT=${DOCTEXT//"$pat"/"$rep"}
(( ${#NEWTEXT} == ${#DOCTEXT} + ${#rep} - ${#pat} )) || fail "length check failed"

TMPF=$(mktemp) || fail "mktemp failed"
printf '%s' "$NEWTEXT" > "$TMPF" || fail "cannot write temporary file"
cat -- "$TMPF" > "$DOCPATH" || fail "cannot write quick start.md"
cmp -s -- "$TMPF" "$DOCPATH" || fail "verification failed"
exit 0

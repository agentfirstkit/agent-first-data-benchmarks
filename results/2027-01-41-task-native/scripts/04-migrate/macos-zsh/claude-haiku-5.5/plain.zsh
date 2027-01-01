#!/bin/zsh -f
# Migrate one command example in ROOT/docs/quick start.md from --color=auto
# to --color=always. Only runs when ROOT/config.json is a valid JSON object
# whose top-level "mode" (decoded key) is the string "local" (decoded value).
#
# Usage: /bin/zsh -f solution.zsh ROOT
# Uses only zsh builtins and iconv, grep, head, tail, cmp, tr, cat, wc, mktemp, rm.

export LC_ALL=C

die() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

TMPFILE=""
cleanup() {
  if [[ -n $TMPFILE ]]; then
    rm -f -- "$TMPFILE"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# ---------------------------------------------------------------------------
# Strict JSON validator (byte-based, LC_ALL=C). Keys and string values are
# compared after decoding: each decoded string becomes a canonical "|cp,cp,..."
# list of Unicode code points, so escapes and raw UTF-8 compare equal.
# ---------------------------------------------------------------------------
J=""
JLEN=0
P=1
VT=""
SVAL=""
MODE_OK=0
MODE_C="|109,111,100,101,"
LOCAL_C="|108,111,99,97,108,"

json_ws() {
  local c
  while (( P <= JLEN )); do
    c=${J[P]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( P += 1 )) ;;
      *) break ;;
    esac
  done
}

json_string() {
  local acc="|" c esc sub lo lov cp b n i adv
  (( P += 1 ))
  while :; do
    (( P <= JLEN )) || die "unterminated JSON string"
    c=${J[P]}
    if [[ $c == '"' ]]; then
      (( P += 1 ))
      break
    fi
    if [[ $c == '\' ]]; then
      esc=${J[P+1]}
      adv=2
      case $esc in
        '"') cp=34 ;;
        '\') cp=92 ;;
        /) cp=47 ;;
        b) cp=8 ;;
        f) cp=12 ;;
        n) cp=10 ;;
        r) cp=13 ;;
        t) cp=9 ;;
        u)
          sub=${J[P+2,P+5]}
          [[ $sub == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || die "bad \\u escape in JSON string"
          cp=$(( 16#$sub ))
          adv=6
          if (( cp >= 0xD800 && cp <= 0xDBFF )) && [[ ${J[P+6,P+7]} == '\u' ]]; then
            lo=${J[P+8,P+11]}
            [[ $lo == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || die "bad \\u escape in JSON string"
            lov=$(( 16#$lo ))
            if (( lov >= 0xDC00 && lov <= 0xDFFF )); then
              cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lov - 0xDC00) ))
              adv=12
            fi
          fi
          ;;
        *) die "bad escape in JSON string" ;;
      esac
      acc+="$cp,"
      (( P += adv ))
    else
      printf -v b '%d' "'$c"
      (( b >= 32 )) || die "control character in JSON string"
      adv=1
      if (( b < 128 )); then
        cp=$b
      else
        if (( b >= 240 && b < 248 )); then
          n=3; cp=$(( b & 7 ))
        elif (( b >= 224 )); then
          n=2; cp=$(( b & 15 ))
        elif (( b >= 192 )); then
          n=1; cp=$(( b & 31 ))
        else
          die "invalid UTF-8 in JSON string"
        fi
        for (( i = 1; i <= n; i += 1 )); do
          (( P + adv <= JLEN )) || die "truncated UTF-8 in JSON string"
          printf -v b '%d' "'${J[P+adv]}"
          cp=$(( (cp << 6) | (b & 63) ))
          (( adv += 1 ))
        done
      fi
      acc+="$cp,"
      (( P += adv ))
    fi
  done
  SVAL=$acc
  VT=string
}

json_number() {
  local tok="" c re='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$'
  while (( P <= JLEN )); do
    c=${J[P]}
    case $c in
      [0-9]|'+'|'-'|.|e|E) tok+=$c; (( P += 1 )) ;;
      *) break ;;
    esac
  done
  [[ $tok =~ $re ]] || die "malformed JSON number"
  VT=number
}

json_literal() {
  case ${J[P]} in
    t) [[ ${J[P,P+3]} == true ]] || die "malformed JSON literal"; (( P += 4 )) ;;
    f) [[ ${J[P,P+4]} == false ]] || die "malformed JSON literal"; (( P += 5 )) ;;
    n) [[ ${J[P,P+3]} == null ]] || die "malformed JSON literal"; (( P += 4 )) ;;
  esac
  VT=literal
}

json_object() {
  local d=$1 c key
  local -a seen
  seen=()
  (( P += 1 ))
  json_ws
  c=${J[P]}
  if [[ $c == '}' ]]; then
    (( P += 1 ))
    VT=object
    return
  fi
  while :; do
    json_ws
    [[ ${J[P]} == '"' ]] || die "expected JSON object key"
    json_string
    key=$SVAL
    if (( ${seen[(Ie)$key]} > 0 )); then
      die "duplicate JSON key after decoding"
    fi
    seen+=("$key")
    json_ws
    [[ ${J[P]} == ':' ]] || die "expected ':' in JSON object"
    (( P += 1 ))
    json_value $(( d + 1 ))
    if (( d == 0 )) && [[ $key == "$MODE_C" ]]; then
      [[ $VT == string && $SVAL == "$LOCAL_C" ]] || die "top-level mode must be the string \"local\""
      MODE_OK=1
    fi
    json_ws
    c=${J[P]}
    if [[ $c == ',' ]]; then
      (( P += 1 ))
    elif [[ $c == '}' ]]; then
      (( P += 1 ))
      VT=object
      return
    else
      die "expected ',' or '}' in JSON object"
    fi
  done
}

json_array() {
  local d=$1 c
  (( P += 1 ))
  json_ws
  c=${J[P]}
  if [[ $c == ']' ]]; then
    (( P += 1 ))
    VT=array
    return
  fi
  while :; do
    json_value $(( d + 1 ))
    json_ws
    c=${J[P]}
    if [[ $c == ',' ]]; then
      (( P += 1 ))
    elif [[ $c == ']' ]]; then
      (( P += 1 ))
      VT=array
      return
    else
      die "expected ',' or ']' in JSON array"
    fi
  done
}

json_value() {
  local d=$1 c
  json_ws
  (( P <= JLEN )) || die "unexpected end of JSON"
  c=${J[P]}
  case $c in
    '{') json_object "$d" ;;
    '[') json_array "$d" ;;
    '"') json_string ;;
    t|f|n) json_literal ;;
    -|[0-9]) json_number ;;
    *) die "unexpected character in JSON" ;;
  esac
}

json_check() {
  J=$1
  JLEN=${#J}
  P=1
  MODE_OK=0
  json_value 0
  json_ws
  (( P > JLEN )) || die "trailing data after JSON value"
  [[ $VT == object ]] || die "top-level JSON value must be an object"
  (( MODE_OK )) || die "config.json top-level mode is not \"local\""
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
(( $# == 1 )) || die "usage: solution.zsh ROOT"
ROOT=$1
[[ -n $ROOT ]] || die "ROOT is empty"
case $ROOT in
  /*) ;;
  *) ROOT=./$ROOT ;;
esac
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT is not a real directory"

DOCS=$ROOT/docs
CFG=$ROOT/config.json
QS="$DOCS/quick start.md"

[[ -d $DOCS && ! -L $DOCS ]] || die "docs is missing or not a real directory"
[[ -f $CFG && ! -L $CFG && -r $CFG ]] || die "config.json is missing or not a readable regular file"
[[ -f $QS && ! -L $QS && -r $QS && -w $QS ]] || die "quick start.md is missing or not a readable writable regular file"

# config.json: UTF-8, no NUL bytes, valid JSON with top-level mode "local"
iconv -f UTF-8 -t UTF-8 < "$CFG" >/dev/null 2>&1 || die "config.json is not valid UTF-8"
LC_ALL=C tr -d '\000' < "$CFG" | cmp -s - "$CFG" || die "config.json contains NUL bytes"
CFG_TEXT=$(cat -- "$CFG"; printf x)
CFG_TEXT=${CFG_TEXT%x}
json_check "$CFG_TEXT" || die "config.json validation failed"
unset CFG_TEXT

# quick start.md: UTF-8 and exactly one --color=auto
iconv -f UTF-8 -t UTF-8 < "$QS" >/dev/null 2>&1 || die "quick start.md is not valid UTF-8"
HITS=$(LC_ALL=C grep -a -o -b -F -e '--color=auto' -- "$QS" 2>/dev/null)
GREP_RC=$?
if (( GREP_RC == 0 )); then
  HIT_LINES=("${(@f)HITS}")
elif (( GREP_RC == 1 )); then
  HIT_LINES=()
else
  die "failed to search quick start.md"
fi
(( ${#HIT_LINES[@]} == 1 )) || die "expected exactly one --color=auto in quick start.md, found ${#HIT_LINES[@]}"
OFFSET=${HIT_LINES[1]%%:*}
case $OFFSET in
  ''|*[!0-9]*) die "could not determine match offset" ;;
esac
ORIG_SIZE=$(wc -c < "$QS")
ORIG_SIZE=$(( ORIG_SIZE ))

# Build the migrated file in a temp file inside docs, then copy it over
TMPFILE=$(mktemp "$DOCS/.quick-start.XXXXXX") || die "cannot create temporary file"
{
  head -c "$OFFSET" -- "$QS" &&
  printf '%s' '--color=always' &&
  tail -c "+$(( OFFSET + 13 ))" -- "$QS"
} > "$TMPFILE" || die "failed to build migrated file"

NEW_SIZE=$(wc -c < "$TMPFILE")
NEW_SIZE=$(( NEW_SIZE ))
(( NEW_SIZE == ORIG_SIZE + 2 )) || die "unexpected migrated size"

cat -- "$TMPFILE" > "$QS" || die "failed to write quick start.md"

print -r -- "migrated one --color=auto to --color=always in $QS"
exit 0

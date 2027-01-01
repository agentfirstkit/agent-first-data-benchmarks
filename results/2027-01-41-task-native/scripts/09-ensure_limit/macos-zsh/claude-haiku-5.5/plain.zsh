#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT
# Ensures ROOT/engine.json has limits.workers == 12. The field must already be
# a JSON integer. The whole document is validated (RFC 8259 syntax, UTF-8,
# no duplicate keys after decoding, ASCII-only decoded keys) before any write.
# Only the integer token is replaced; every other byte is preserved.

emulate -L zsh
export LC_ALL=C

typeset -gi P=1 N=0 NEXTID=0 V_S=0 V_E=0 V_ID=0
typeset -g V_T="" STR="" STRBAD=0
typeset -ga C=()
typeset -gA MEM
typeset -gA SAFE=()

# Printable ASCII allowed verbatim in strings (excluding '"' and '\').
_safe_set=$' !#$%&\'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[]^_`abcdefghijklmnopqrstuvwxyz{|}~'
for _ch in ${(s::)_safe_set}; do
  SAFE[$_ch]=1
done
unset _ch

die() {
  print -u2 -- "solution.zsh: error: $*"
  exit 1
}

# ---------- JSON parser over byte array C (C locale) ----------

_skip_ws() {
  local c
  while true; do
    c=$C[P]
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( P++ )) ;;
      *) return 0 ;;
    esac
  done
}

_parse_string() {
  # P is at the opening quote. Sets STR (decoded) and STRBAD (1 if the
  # decoded content contains anything but printable ASCII).
  local c e hex code ch tmp
  STR=""
  STRBAD=0
  (( P++ ))
  while true; do
    (( P <= N )) || die "unterminated string"
    c=$C[P]
    if [[ $c == '"' ]]; then
      (( P++ ))
      return 0
    elif [[ $c == '\' ]]; then
      (( P++ ))
      (( P <= N )) || die "unterminated escape"
      e=$C[P]
      case $e in
        '"'|'\'|/) STR+=$e ;;
        b|f|n|r|t) STRBAD=1 ;;
        u)
          hex=${(j::)C[P+1,P+4]}
          [[ $hex == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] \
            || die "invalid \\u escape at byte $P"
          code=$(( 16#$hex ))
          P=P+4
          if (( code >= 32 && code < 127 )); then
            printf -v tmp '\\x%02x' $code
            printf -v ch "$tmp"
            STR+=$ch
          else
            STRBAD=1
          fi
          ;;
        *) die "invalid escape at byte $P" ;;
      esac
      (( P++ ))
    else
      if (( ${+SAFE[$c]} )); then
        STR+=$c
      else
        # Slow path: classify by byte value.
        printf -v code '%d' "'$c"
        (( code >= 32 )) || die "control character in string at byte $P"
        (( code < 127 )) || STRBAD=1
        STR+=$c
      fi
      (( P++ ))
    fi
  done
}

_parse_number() {
  local s=$P c
  V_T=int
  if [[ $C[P] == '-' ]]; then (( P++ )); fi
  c=$C[P]
  if [[ $c == 0 ]]; then
    (( P++ ))
  elif [[ $c == [1-9] ]]; then
    (( P++ ))
    while [[ $C[P] == [0-9] ]]; do (( P++ )); done
  else
    die "invalid number at byte $P"
  fi
  if [[ $C[P] == '.' ]]; then
    V_T=number
    (( P++ ))
    [[ $C[P] == [0-9] ]] || die "invalid fraction at byte $P"
    while [[ $C[P] == [0-9] ]]; do (( P++ )); done
  fi
  if [[ $C[P] == [eE] ]]; then
    V_T=number
    (( P++ ))
    if [[ $C[P] == [+-] ]]; then (( P++ )); fi
    [[ $C[P] == [0-9] ]] || die "invalid exponent at byte $P"
    while [[ $C[P] == [0-9] ]]; do (( P++ )); done
  fi
  V_S=$s
  V_E=$(( P - 1 ))
}

_parse_literal() {
  local word=$1 n=${#1}
  [[ ${(j::)C[P,P+n-1]} == $word ]] || die "invalid literal at byte $P"
  V_S=$P
  P=P+n
  V_E=$(( P - 1 ))
  V_T=literal
}

_parse_object() {
  local myid=$(( ++NEXTID )) s=$P key mk
  (( P++ ))
  _skip_ws
  if [[ $C[P] == '}' ]]; then
    (( P++ ))
  else
    while true; do
      _skip_ws
      [[ $C[P] == '"' ]] || die "expected object key at byte $P"
      _parse_string
      (( STRBAD == 0 )) || die "non-ASCII or control character in key at byte $P"
      key=$STR
      _skip_ws
      [[ $C[P] == ':' ]] || die "expected ':' at byte $P"
      (( P++ ))
      _parse_value
      mk="$myid $key"
      (( ${+MEM[$mk]} == 0 )) || die "duplicate key '$key'"
      MEM[$mk]="$V_T $V_S $V_E $V_ID"
      _skip_ws
      if [[ $C[P] == ',' ]]; then
        (( P++ ))
      elif [[ $C[P] == '}' ]]; then
        (( P++ ))
        break
      else
        die "expected ',' or '}' at byte $P"
      fi
    done
  fi
  V_T=object
  V_S=$s
  V_E=$(( P - 1 ))
  V_ID=$myid
}

_parse_array() {
  local s=$P
  (( P++ ))
  _skip_ws
  if [[ $C[P] == ']' ]]; then
    (( P++ ))
  else
    while true; do
      _parse_value
      _skip_ws
      if [[ $C[P] == ',' ]]; then
        (( P++ ))
      elif [[ $C[P] == ']' ]]; then
        (( P++ ))
        break
      else
        die "expected ',' or ']' at byte $P"
      fi
    done
  fi
  V_T=array
  V_S=$s
  V_E=$(( P - 1 ))
}

_parse_value() {
  _skip_ws
  V_S=$P
  case $C[P] in
    '{') _parse_object ;;
    '[') _parse_array ;;
    '"')
      _parse_string
      V_T=string
      V_E=$(( P - 1 ))
      ;;
    t) _parse_literal true ;;
    f) _parse_literal false ;;
    n) _parse_literal null ;;
    '-'|[0-9]) _parse_number ;;
    *) die "unexpected character at byte $P" ;;
  esac
}

# ---------- main ----------

(( $# == 1 )) || { print -u2 -- "usage: solution.zsh ROOT"; exit 2 }
ROOT=$1
[[ -n $ROOT ]] || die "empty ROOT"
[[ ! -L $ROOT && -d $ROOT ]] || die "ROOT is not a real directory: $ROOT"

FILE="$ROOT/engine.json"
[[ ! -L $FILE && -f $FILE ]] || die "engine.json missing or not a regular file"
[[ -r $FILE ]] || die "engine.json not readable"

# NUL bytes cannot be represented in zsh strings; they are invalid JSON anyway.
if ! tr -d '\000' < "$FILE" 2>/dev/null | cmp -s - "$FILE"; then
  die "engine.json contains NUL bytes or cannot be read"
fi
# Must be valid UTF-8.
iconv -f UTF-8 -t UTF-8 < "$FILE" >/dev/null 2>&1 \
  || die "engine.json is not valid UTF-8"

# Read bytes exactly (command substitution would strip trailing newlines).
SRC=$(cat -- "$FILE" && printf x) || die "cannot read engine.json"
SRC=${SRC%x}
C=(${(s::)SRC})
N=${#C}
unset SRC

_parse_value
_skip_ws
(( P > N )) || die "trailing data after JSON value at byte $P"

[[ $V_T == object ]] || die "top-level value is not an object"

(( ${+MEM[1 limits]} )) || die "missing field limits"
local -a lim
lim=( ${=MEM[1 limits]} )
[[ ${lim[1]} == object ]] || die "limits is not an object"
LIMID=${lim[4]}

(( ${+MEM[$LIMID workers]} )) || die "missing field limits.workers"
local -a wk
wk=( ${=MEM[$LIMID workers]} )
[[ ${wk[1]} == int ]] || die "limits.workers is not a JSON integer"
WS=${wk[2]}
WE=${wk[3]}

TOKEN=${(j::)C[WS,WE]}
if [[ $TOKEN == 12 ]]; then
  exit 0
fi

OUT="${(j::)C[1,WS-1]}12${(j::)C[WE+1,N]}"
printf '%s' "$OUT" > "$FILE" || die "cannot write engine.json"
exit 0

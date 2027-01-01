#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT VERSION
# Sets the top-level "version" string of ROOT/app.json and ROOT/lib.json to VERSION.
# Every other byte is preserved. All input is validated before any file is written.

export LC_ALL=C

typeset -g S N P KEY VTYPE VS VE FOUND OUT
typeset -gA CH

die() {
  print -r -- "error: $*" >&2
  exit 1
}

skip_ws() {
  local c
  while (( P <= N )); do
    c=${CH[$P]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( P++ )) ;;
      *) break ;;
    esac
  done
}

parse_string() {
  local c d h ch v
  KEY=""
  (( P++ ))
  while :; do
    (( P <= N )) || die "unterminated string"
    c=${CH[$P]}
    if [[ $c == '"' ]]; then
      (( P++ ))
      VTYPE=string
      return
    elif [[ $c == '\' ]]; then
      (( P++ ))
      (( P <= N )) || die "unterminated escape"
      d=${CH[$P]}
      case $d in
        '"'|'\'|/) KEY+=$d ;;
        b|f|n|r|t) KEY+=$'\x01' ;;
        u)
          h=${CH[$((P+1))]}${CH[$((P+2))]}${CH[$((P+3))]}${CH[$((P+4))]}
          [[ ${#h} -eq 4 && $h == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] \
            || die "bad \\u escape"
          (( v = 0x$h ))
          if (( v >= 32 && v < 127 )); then
            printf -v ch "\\x${h[3,4]}"
          else
            ch=$'\x01'
          fi
          KEY+=$ch
          (( P += 4 ))
          ;;
        *) die "bad escape at byte $P" ;;
      esac
      (( P++ ))
    else
      if [[ $c == [[:cntrl:]] && $c != $'\x7f' ]]; then
        die "control character in string at byte $P"
      fi
      KEY+=$c
      (( P++ ))
    fi
  done
}

digits() {
  local c=${CH[$P]}
  [[ $c == [0-9] ]] || die "digit expected at byte $P"
  while [[ ${CH[$P]} == [0-9] ]]; do (( P++ )); done
}

parse_number() {
  if [[ ${CH[$P]} == '-' ]]; then (( P++ )); fi
  if [[ ${CH[$P]} == 0 ]]; then
    (( P++ ))
  elif [[ ${CH[$P]} == [1-9] ]]; then
    digits
  else
    die "bad number at byte $P"
  fi
  if [[ ${CH[$P]} == '.' ]]; then
    (( P++ ))
    digits
  fi
  if [[ ${CH[$P]} == [eE] ]]; then
    (( P++ ))
    if [[ ${CH[$P]} == [+-] ]]; then (( P++ )); fi
    digits
  fi
  VTYPE=number
}

expect_lit() {
  local w=$1
  [[ ${S[P,P+${#w}-1]} == $w ]] || die "bad literal at byte $P"
  (( P += ${#w} ))
  VTYPE=literal
}

parse_array() {
  (( P++ ))
  skip_ws
  if [[ ${CH[$P]} == ']' ]]; then
    (( P++ ))
    VTYPE=array
    return
  fi
  while :; do
    parse_value
    skip_ws
    case ${CH[$P]} in
      ',') (( P++ )) ;;
      ']') (( P++ )); VTYPE=array; return ;;
      *) die "expected , or ] at byte $P" ;;
    esac
    skip_ws
  done
}

# $1 = 1 for the top-level object, 0 otherwise
parse_object() {
  local top=$1 kk vstart
  local -a seen
  (( P++ ))
  skip_ws
  if [[ ${CH[$P]} == '}' ]]; then
    (( P++ ))
    VTYPE=object
    return
  fi
  while :; do
    skip_ws
    [[ ${CH[$P]} == '"' ]] || die "object key expected at byte $P"
    parse_string
    kk=$KEY
    if (( ${seen[(Ie)$kk]} )); then
      die "duplicate key at byte $P"
    fi
    seen+=("$kk")
    skip_ws
    [[ ${CH[$P]} == ':' ]] || die "colon expected at byte $P"
    (( P++ ))
    skip_ws
    vstart=$P
    parse_value
    if [[ $top == 1 && $kk == version ]]; then
      [[ $VTYPE == string ]] || die "top-level version is not a string"
      VS=$vstart
      VE=$(( P - 1 ))
      FOUND=1
    fi
    skip_ws
    case ${CH[$P]} in
      ',') (( P++ )) ;;
      '}') (( P++ )); VTYPE=object; return ;;
      *) die "expected , or } at byte $P" ;;
    esac
  done
}

parse_value() {
  skip_ws
  (( P <= N )) || die "value expected at end of input"
  case ${CH[$P]} in
    '{') parse_object 0 ;;
    '[') parse_array ;;
    '"') parse_string ;;
    t) expect_lit true ;;
    f) expect_lit false ;;
    n) expect_lit null ;;
    '-'|[0-9]) parse_number ;;
    *) die "bad value at byte $P" ;;
  esac
}

# Validates $1 and sets OUT to its content with the top-level version replaced.
process_file() {
  local f=$1 raw
  [[ -f $f && ! -L $f ]] || die "missing or non-regular file: $f"
  [[ -r $f && -w $f ]] || die "file not readable or writable: $f"

  # NUL bytes cannot be held in zsh strings: reject them explicitly.
  if ! tr -d '\000' < "$f" | cmp -s - "$f"; then
    die "NUL byte in $f"
  fi
  iconv -f UTF-8 -t UTF-8 < "$f" >/dev/null 2>&1 || die "invalid UTF-8 in $f"

  raw=$(cat -- "$f" && printf x) || die "cannot read $f"
  S=${raw%x}
  N=${#S}
  (( N > 0 )) || die "empty file $f"
  CH=()
  local ch_i=0 ch_c
  for ch_c in "${(@s::)S}"; do
    (( ch_i++ ))
    CH[$ch_i]=$ch_c
  done
  (( ch_i == N )) || die "internal length mismatch for $f"
  [[ ${S[1,3]} != $'\xef\xbb\xbf' ]] || die "byte order mark in $f"

  P=1
  FOUND=0
  VS=0
  VE=0
  skip_ws
  [[ ${CH[$P]} == '{' ]] || die "top-level object expected in $f"
  parse_object 1
  skip_ws
  (( P > N )) || die "trailing data in $f"
  (( FOUND )) || die "top-level version missing in $f"

  OUT="${S[1,VS-1]}\"${VER}\"${S[VE+1,N]}"
}

[[ $# -eq 2 ]] || die "usage: solution.zsh ROOT VERSION"
ROOT=$1
VER=$2

re='^[0-9]+(\.[0-9]+)*$'
[[ $VER =~ $re ]] || die "malformed version: $VER"
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT is not a directory: $ROOT"

APP="$ROOT/app.json"
LIB="$ROOT/lib.json"

process_file "$APP"
NEW_APP=$OUT
process_file "$LIB"
NEW_LIB=$OUT

printf '%s' "$NEW_APP" > "$APP" || die "write failed: $APP"
printf '%s' "$NEW_LIB" > "$LIB" || die "write failed: $LIB"
exit 0

#!/bin/zsh -f
# Usage: solution.zsh ROOT
# Copies 'cover art.bin' and 'index.txt' from ROOT/bundle to ROOT/shelf when
# ROOT/release.json has publish=true and ROOT/approval.json has signed=true.
# Pure zsh + listed macOS utilities (cat, cmp, tr, rm). No temp files.

LC_ALL=C
export LC_ALL

die() {
  print -u2 -- "error: $*"
  exit 1
}

# ---------------------------------------------------------------- JSON parser
# Validates one JSON document (RFC 8259) held in $J and records the kind of
# each top-level member in the associative array TOPK ("k:<decoded key>").
# Kinds: true, false, null, number, string, array, object.
typeset -g J="" P=1 N=0 S="" SASCII=1 VKIND=""
typeset -gA TOPK

byte_of() {
  # sets BYTE to the numeric value of the single byte $1
  printf -v BYTE '%d' "'$1"
}

skip_ws() {
  local c
  while (( P <= N )); do
    c=${J[P]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( P++ )) ;;
      *) break ;;
    esac
  done
}

parse_string() {
  local c hex v ch hx
  S=""
  SASCII=1
  (( P <= N )) && [[ ${J[P]} == '"' ]] || return 1
  (( P++ ))
  while true; do
    (( P <= N )) || return 1
    c=${J[P]}
    if [[ $c == '"' ]]; then
      (( P++ ))
      return 0
    elif [[ $c == '\' ]]; then
      (( P++ ))
      (( P <= N )) || return 1
      c=${J[P]}
      case $c in
        '"'|'\'|/) ch=$c ;;
        b) ch=$'\b' ;;
        f) ch=$'\f' ;;
        n) ch=$'\n' ;;
        r) ch=$'\r' ;;
        t) ch=$'\t' ;;
        u)
          hex=${J[P+1,P+4]}
          [[ ${#hex} -eq 4 ]] || return 1
          [[ $hex == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
          (( P += 4 ))
          (( v = 0x$hex ))
          if (( v == 0 || v >= 128 )); then
            SASCII=0
            ch="?"
          else
            printf -v hx '%02x' $v
            printf -v ch '%b' "\\x$hx"
          fi
          ;;
        *) return 1 ;;
      esac
      S+=$ch
      (( P++ ))
    else
      byte_of "$c"
      if (( BYTE < 32 )); then
        return 1
      elif (( BYTE >= 128 )); then
        SASCII=0
      fi
      S+=$c
      (( P++ ))
    fi
  done
}

parse_number() {
  local re='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?'
  [[ ${J[P,N]} =~ $re ]] || return 1
  (( P += ${#MATCH} ))
  VKIND=number
  return 0
}

parse_literal() {
  # $1 = literal text, $2 = kind
  local len=${#1}
  [[ ${J[P,P+len-1]} == $1 ]] || return 1
  (( P += len ))
  VKIND=$2
  return 0
}

parse_value() {
  # $1 = depth of this value (0 for the top-level value)
  local c d=$1
  (( P <= N )) || return 1
  c=${J[P]}
  case $c in
    '{') parse_object $d || return 1; VKIND=object ;;
    '[') parse_array $d || return 1; VKIND=array ;;
    '"') parse_string || return 1; VKIND=string ;;
    t) parse_literal true true || return 1 ;;
    f) parse_literal false false || return 1 ;;
    n) parse_literal null null || return 1 ;;
    -|[0-9]) parse_number || return 1 ;;
    *) return 1 ;;
  esac
  return 0
}

parse_object() {
  local d=$1 key kasc c
  (( P++ ))
  skip_ws
  if (( P <= N )) && [[ ${J[P]} == '}' ]]; then
    (( P++ ))
    return 0
  fi
  while true; do
    skip_ws
    parse_string || return 1
    key=$S
    kasc=$SASCII
    skip_ws
    (( P <= N )) && [[ ${J[P]} == ':' ]] || return 1
    (( P++ ))
    skip_ws
    parse_value $(( d + 1 )) || return 1
    if (( d == 0 )); then
      (( kasc )) || return 1
      [[ -z ${TOPK[k:$key]+x} ]] || return 1
      TOPK[k:$key]=$VKIND
    fi
    skip_ws
    (( P <= N )) || return 1
    c=${J[P]}
    if [[ $c == ',' ]]; then
      (( P++ ))
    elif [[ $c == '}' ]]; then
      (( P++ ))
      return 0
    else
      return 1
    fi
  done
}

parse_array() {
  local d=$1 c
  (( P++ ))
  skip_ws
  if (( P <= N )) && [[ ${J[P]} == ']' ]]; then
    (( P++ ))
    return 0
  fi
  while true; do
    skip_ws
    parse_value $(( d + 1 )) || return 1
    skip_ws
    (( P <= N )) || return 1
    c=${J[P]}
    if [[ $c == ',' ]]; then
      (( P++ ))
    elif [[ $c == ']' ]]; then
      (( P++ ))
      return 0
    else
      return 1
    fi
  done
}

# parse_json_file FILE : sets TOPK; returns 0 only if FILE is a valid
# JSON object.
parse_json_file() {
  local f=$1 out
  TOPK=()
  [[ -f $f && ! -L $f ]] || return 1
  # Reject NUL bytes (zsh strings cannot hold them and would drop them).
  LC_ALL=C tr -d '\000' < "$f" | cmp -s -- - "$f" || return 1
  J=$(cat -- "$f") || return 1
  N=${#J}
  P=1
  parse_value 0 || return 1
  skip_ws
  (( P == N + 1 )) || return 1
  [[ $VKIND == object ]] || return 1
  return 0
}

# --------------------------------------------------------------- main logic
(( $# == 1 )) || die "usage: solution.zsh ROOT"

ROOT=$1
case $ROOT in
  -*) ROOT=./$ROOT ;;
esac
[[ -n $ROOT ]] || die "empty ROOT"
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT is not a plain directory"

# release.json
REL=$ROOT/release.json
parse_json_file "$REL" || die "invalid or missing release.json"
case ${TOPK[k:publish]-} in
  true) ;;
  false) exit 0 ;;
  *) die "release.json publish must be a boolean" ;;
esac

# approval.json (only when publishing)
APP=$ROOT/approval.json
parse_json_file "$APP" || die "invalid or missing approval.json"
[[ ${TOPK[k:signed]-} == true ]] || die "approval.json signed is not true"

# directories
BUNDLE=$ROOT/bundle
SHELF=$ROOT/shelf
[[ -d $BUNDLE && ! -L $BUNDLE ]] || die "bundle is not a plain directory"
[[ -d $SHELF && ! -L $SHELF ]] || die "shelf is not a plain directory"

NAMES=('cover art.bin' 'index.txt')

# sources must be regular files; targets must not exist at all
for name in $NAMES; do
  src=$BUNDLE/$name
  dst=$SHELF/$name
  [[ -f $src && ! -L $src ]] || die "missing source: $name"
  [[ ! -e $dst && ! -L $dst ]] || die "target already exists: $name"
done

# copy with rollback on any failure
created=()
rollback() {
  local f
  for f in $created; do
    rm -f -- "$f"
  done
}

set -C
for name in $NAMES; do
  src=$BUNDLE/$name
  dst=$SHELF/$name
  created+=("$dst")
  if ! cat -- "$src" > "$dst"; then
    rollback
    die "copy failed: $name"
  fi
  if ! cmp -s -- "$src" "$dst"; then
    rollback
    die "verification failed: $name"
  fi
done
set +C

exit 0

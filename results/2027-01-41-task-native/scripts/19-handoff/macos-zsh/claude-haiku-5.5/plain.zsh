#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Stages payload.bin and receipt.txt from ROOT/<lane>/ into ROOT/out/.
# Pure Zsh: no external interpreters. All checks run before any write.

emulate -L zsh
export LC_ALL=C
setopt noclobber

die() {
  print -u2 -r -- "solution.zsh: error: $*"
  exit 1
}

# ---------------------------------------------------------------------------
# Strict JSON reader (RFC 8259 grammar). Globals:
#   J      input text (bytes, C locale)
#   N      length of J
#   P      1-based cursor
#   VT     type of last parsed value: object array string number true false null
#   VS     decoded value of last parsed string
#   TOPT   top-level member name (decoded) -> type
#   TOPV   top-level member name (decoded) -> decoded string value
#   TOPFLAG set to 1 by caller so that the next object is the root object
# ---------------------------------------------------------------------------

jp_ws() {
  local c
  while (( P <= N )); do
    c=${J[P]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( P++ )) ;;
      *) break ;;
    esac
  done
}

jp_digits() {
  local n=0
  while (( P <= N )) && [[ ${J[P]} == [0-9] ]]; do
    (( P++ ))
    (( n++ ))
  done
  (( n > 0 ))
}

jp_hex4() {
  # $1 = 4 hex characters; sets REPLY to the code point
  local h=$1
  [[ $h == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
  REPLY=$(( 0x$h ))
}

jp_string() {
  local c e out="" cp ch
  [[ ${J[P]} == '"' ]] || return 1
  (( P++ ))
  while true; do
    (( P <= N )) || return 1
    c=${J[P]}
    if [[ $c == '"' ]]; then
      (( P++ ))
      VS=$out
      return 0
    fi
    if [[ $c == '\' ]]; then
      (( P++ ))
      (( P <= N )) || return 1
      e=${J[P]}
      case $e in
        '"') out+='"' ;;
        '\') out+='\' ;;
        /) out+='/' ;;
        b) out+=$'\b' ;;
        f) out+=$'\f' ;;
        n) out+=$'\n' ;;
        r) out+=$'\r' ;;
        t) out+=$'\t' ;;
        u)
          jp_hex4 "${J[P+1,P+4]}" || return 1
          cp=$REPLY
          (( P += 4 ))
          if (( cp >= 1 && cp < 128 )); then
            printf -v ch '\\x%02x' "$cp"
            printf -v ch '%b' "$ch"
            out+=$ch
          else
            # Non-ASCII or NUL: cannot equal any ASCII name we compare with.
            out+=$'\x7f'
          fi
          ;;
        *) return 1 ;;
      esac
      (( P++ ))
      continue
    fi
    # Raw control characters (0x00-0x1f) are not allowed in strings.
    if [[ $c == [[:cntrl:]] && $c != $'\x7f' ]]; then
      return 1
    fi
    out+=$c
    (( P++ ))
  done
}

jp_number() {
  [[ ${J[P]} == '-' ]] && (( P++ ))
  if [[ ${J[P]} == 0 ]]; then
    (( P++ ))
  elif [[ ${J[P]} == [1-9] ]]; then
    jp_digits || return 1
  else
    return 1
  fi
  if [[ ${J[P]} == '.' ]]; then
    (( P++ ))
    jp_digits || return 1
  fi
  if [[ ${J[P]} == [eE] ]]; then
    (( P++ ))
    [[ ${J[P]} == [+-] ]] && (( P++ ))
    jp_digits || return 1
  fi
  VT=number
  return 0
}

jp_lit() {
  local w=$1 n=${#1}
  if (( P + n - 1 <= N )) && [[ ${J[P,P+n-1]} == $w ]]; then
    (( P += n ))
    VT=$w
    return 0
  fi
  return 1
}

jp_value() {
  local c
  jp_ws
  (( P <= N )) || return 1
  c=${J[P]}
  case $c in
    '{') jp_object ;;
    '[') jp_array ;;
    '"') jp_string || return 1; VT=string ;;
    t) jp_lit true ;;
    f) jp_lit false ;;
    n) jp_lit null ;;
    -|[0-9]) jp_number ;;
    *) return 1 ;;
  esac
}

jp_object() {
  local is_top=$TOPFLAG key c
  TOPFLAG=0
  typeset -A seen
  (( P++ ))
  jp_ws
  if [[ ${J[P]} == '}' ]]; then
    (( P++ ))
    VT=object
    return 0
  fi
  while true; do
    jp_ws
    [[ ${J[P]} == '"' ]] || return 1
    jp_string || return 1
    key=$VS
    (( ${+seen[$key]} )) && return 1
    seen[$key]=1
    jp_ws
    [[ ${J[P]} == ':' ]] || return 1
    (( P++ ))
    jp_value || return 1
    if (( is_top )); then
      TOPT[$key]=$VT
      TOPV[$key]=$VS
    fi
    jp_ws
    case ${J[P]} in
      ',') (( P++ )) ;;
      '}') (( P++ )); VT=object; return 0 ;;
      *) return 1 ;;
    esac
  done
}

jp_array() {
  (( P++ ))
  jp_ws
  if [[ ${J[P]} == ']' ]]; then
    (( P++ ))
    VT=array
    return 0
  fi
  while true; do
    jp_value || return 1
    jp_ws
    case ${J[P]} in
      ',') (( P++ )) ;;
      ']') (( P++ )); VT=array; return 0 ;;
      *) return 1 ;;
    esac
  done
}

# jp_load FILE: succeeds only if FILE is a regular, non-link, valid UTF-8,
# NUL-free strict JSON text whose root is an object. Sets TOPT and TOPV.
jp_load() {
  local f=$1
  [[ -f $f && ! -L $f ]] || return 1
  # Reject NUL bytes (they would be silently dropped by $(<file)).
  LC_ALL=C tr -d '\000' < "$f" | cmp -s - "$f" || return 1
  iconv -f UTF-8 -t UTF-8 < "$f" >/dev/null 2>&1 || return 1
  J=$(<"$f") || return 1
  P=1
  N=${#J}
  TOPT=()
  TOPV=()
  TOPFLAG=0
  jp_ws
  [[ ${J[P]} == '{' ]] || return 1
  TOPFLAG=1
  jp_object || return 1
  jp_ws
  (( P > N )) || return 1
  return 0
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

typeset -gA TOPT TOPV
typeset -g J="" P=1 N=0 VT="" VS="" TOPFLAG=0

[[ $# -ge 1 ]] || die "usage: solution.zsh ROOT [ARGS...]"
ROOT=$1
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT is not a directory"

jp_load "$ROOT/request.json" || die "invalid request.json"
if [[ ${TOPT[send]-} == false ]]; then
  exit 0
fi
[[ ${TOPT[send]-} == true ]] || die "send must be a boolean"

[[ ${TOPT[lane]-} == string ]] || die "lane must be a string"
LANE=${TOPV[lane]}
case $LANE in
  fast|slow) ;;
  *) die "lane must be fast or slow" ;;
esac

if [[ $LANE == fast ]]; then
  jp_load "$ROOT/approval.json" || die "invalid approval.json"
  [[ ${TOPT[approved]-} == true ]] || die "fast lane not approved"
fi

SRC="$ROOT/$LANE"
[[ -d $SRC && ! -L $SRC ]] || die "lane directory missing: $LANE"
jp_load "$SRC/info.json" || die "invalid info.json"
[[ ${TOPT[ready]-} == true ]] || die "lane not ready"

NAMES=(payload.bin receipt.txt)
OUT="$ROOT/out"
[[ -d $OUT && ! -L $OUT ]] || die "out directory missing"

for name in $NAMES; do
  f="$SRC/$name"
  [[ -f $f && ! -L $f ]] || die "source is not a regular file: $name"
  d="$OUT/$name"
  [[ ! -e $d && ! -L $d ]] || die "destination already exists: $name"
done

if ! cp -- "$SRC/payload.bin" "$OUT/payload.bin"; then
  rm -f -- "$OUT/payload.bin"
  die "copy failed: payload.bin"
fi
if ! cp -- "$SRC/receipt.txt" "$OUT/receipt.txt"; then
  rm -f -- "$OUT/payload.bin" "$OUT/receipt.txt"
  die "copy failed: receipt.txt"
fi
exit 0

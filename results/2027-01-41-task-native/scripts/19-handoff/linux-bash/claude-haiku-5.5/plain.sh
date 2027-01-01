#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Stages payload.bin and receipt.txt from fast/ or slow/ into ROOT/out/.
LC_ALL=C
export LC_ALL

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# ---------- minimal strict JSON parser (pure bash) ----------
J=''; JN=0; JI=0; JS=''; VT=''; VS=''
declare -A TOPT=() TOPV=()
RE_NUM='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][-+]?[0-9]+)?'

jws() {
  while (( JI < JN )); do
    case ${J:JI:1} in
      ' '|$'\t'|$'\n'|$'\r') JI=$((JI+1)) ;;
      *) break ;;
    esac
  done
}

# Decode string at J[JI]=='"' into JS; advances JI past closing quote.
jstr() {
  local i=$((JI+1)) c n hex code out=''
  while :; do
    (( i < JN )) || return 1
    c=${J:i:1}
    if [[ $c == '"' ]]; then break; fi
    if [[ $c < ' ' ]]; then return 1; fi
    if [[ $c == '\' ]]; then
      (( i+1 < JN )) || return 1
      n=${J:i+1:1}
      case $n in
        '"'|'\'|/) out+=$n; i=$((i+2)) ;;
        b) out+=$'\b'; i=$((i+2)) ;;
        f) out+=$'\f'; i=$((i+2)) ;;
        n) out+=$'\n'; i=$((i+2)) ;;
        r) out+=$'\r'; i=$((i+2)) ;;
        t) out+=$'\t'; i=$((i+2)) ;;
        u)
          hex=${J:i+2:4}
          [[ $hex =~ ^[0-9a-fA-F]{4}$ ]] || return 1
          code=$((16#$hex))
          if (( code >= 1 && code < 128 )); then
            printf -v c "\\$(printf '%03o' "$code")"
            out+=$c
          else
            out+=$'\x01'   # non-ASCII/NUL marker: never equals an ASCII name
          fi
          i=$((i+6)) ;;
        *) return 1 ;;
      esac
    else
      out+=$c
      i=$((i+1))
    fi
  done
  JS=$out
  JI=$((i+1))
}

jnum() {
  local rest=${J:JI}
  [[ $rest =~ $RE_NUM ]] || return 1
  JI=$((JI+${#BASH_REMATCH[0]}))
}

jlit() {
  [[ ${J:JI:${#1}} == "$1" ]] || return 1
  JI=$((JI+${#1}))
}

# Parse any value; sets VT (type) and VS (decoded string value).
jvalue() {
  jws
  (( JI < JN )) || return 1
  VT=''; VS=''
  case ${J:JI:1} in
    '{') jobject 0 || return 1; VT=object ;;
    '[') jarray || return 1; VT=array ;;
    '"') jstr || return 1; VS=$JS; VT=string ;;
    t) jlit true || return 1; VT=true ;;
    f) jlit false || return 1; VT=false ;;
    n) jlit null || return 1; VT=null ;;
    -|[0-9]) jnum || return 1; VT=number ;;
    *) return 1 ;;
  esac
}

jarray() {
  JI=$((JI+1)); jws
  if (( JI < JN )) && [[ ${J:JI:1} == ']' ]]; then JI=$((JI+1)); return 0; fi
  while :; do
    jvalue || return 1
    jws
    (( JI < JN )) || return 1
    case ${J:JI:1} in
      ,) JI=$((JI+1)) ;;
      ']') JI=$((JI+1)); return 0 ;;
      *) return 1 ;;
    esac
  done
}

# jobject TOP: TOP=1 records decoded top-level members in TOPT/TOPV.
jobject() {
  local top=$1 key
  JI=$((JI+1)); jws
  if (( JI < JN )) && [[ ${J:JI:1} == '}' ]]; then JI=$((JI+1)); return 0; fi
  while :; do
    jws
    (( JI < JN )) && [[ ${J:JI:1} == '"' ]] || return 1
    jstr || return 1
    key=$JS
    jws
    (( JI < JN )) && [[ ${J:JI:1} == ':' ]] || return 1
    JI=$((JI+1))
    jvalue || return 1
    if (( top )); then
      [[ -z ${TOPT[k$key]+x} ]] || return 1
      TOPT[k$key]=$VT
      TOPV[k$key]=$VS
    fi
    jws
    (( JI < JN )) || return 1
    case ${J:JI:1} in
      ,) JI=$((JI+1)) ;;
      '}') JI=$((JI+1)); return 0 ;;
      *) return 1 ;;
    esac
  done
}

# load_json FILE: strictly parse FILE as one JSON object into TOPT/TOPV.
load_json() {
  local f=$1
  TOPT=(); TOPV=()
  [[ -f $f && ! -L $f && -r $f ]] || return 1
  tr -d '\000' <"$f" | cmp -s - "$f" || return 1
  IFS= read -r -d '' J <"$f"
  JN=${#J}; JI=0
  jws
  (( JI < JN )) && [[ ${J:JI:1} == '{' ]] || return 1
  jobject 1 || return 1
  jws
  (( JI == JN )) || return 1
}

# tget NAME: sets TT (type) and TV (decoded string) for a top-level member.
tget() { TT=${TOPT[k$1]-missing}; TV=${TOPV[k$1]-}; }

# ---------- main ----------
[[ $# -ge 1 ]] || die "usage: $0 ROOT"
ROOT=$1
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT is not a directory"

load_json "$ROOT/request.json" || die "invalid request.json"
tget send
case $TT in
  true) ;;
  false) exit 0 ;;
  *) die "send must be boolean" ;;
esac

tget lane
[[ $TT == string ]] || die "lane must be a string"
case $TV in
  fast|slow) LANE=$TV ;;
  *) die "lane must be fast or slow" ;;
esac

if [[ $LANE == fast ]]; then
  load_json "$ROOT/approval.json" || die "invalid approval.json"
  tget approved
  [[ $TT == true ]] || die "fast request is not approved"
fi

SRC_DIR=$ROOT/$LANE
load_json "$SRC_DIR/info.json" || die "invalid $LANE/info.json"
tget ready
[[ $TT == true ]] || die "$LANE is not ready"

OUT=$ROOT/out
[[ -d $OUT && ! -L $OUT ]] || die "out/ must be an existing directory"

for name in payload.bin receipt.txt; do
  src=$SRC_DIR/$name
  dst=$OUT/$name
  [[ -f $src && ! -L $src ]] || die "$LANE/$name must be a regular file"
  [[ ! -e $dst && ! -L $dst ]] || die "out/$name already exists"
done

cp -- "$SRC_DIR/payload.bin" "$OUT/payload.bin" || die "copy failed"
if ! cp -- "$SRC_DIR/receipt.txt" "$OUT/receipt.txt"; then
  rm -f -- "$OUT/payload.bin"
  die "copy failed"
fi
exit 0

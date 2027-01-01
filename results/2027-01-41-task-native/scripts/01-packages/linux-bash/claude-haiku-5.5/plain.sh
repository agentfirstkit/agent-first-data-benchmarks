#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Reads every src/**/pyproject.toml under ROOT, validates project.name as a
# nonempty TOML string, and writes ROOT/names.json (sorted by bytes, duplicates kept).
LC_ALL=C
export LC_ALL
set -u

TMPS=()
cleanup() {
  local t
  for t in "${TMPS[@]}"; do
    if [[ -n $t && -e $t ]]; then rm -f -- "$t"; fi
  done
  return 0
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# new_tmp TEMPLATE -> sets REPLY to a new temp file path (tracked for cleanup)
new_tmp() {
  local t
  if [[ -n ${1-} ]]; then t=$(mktemp "$1"); else t=$(mktemp); fi
  [[ -n $t ]] || die "cannot create temporary file"
  TMPS+=("$t")
  REPLY=$t
}

# ---- hex helpers: decoded strings are kept as lowercase hex of their bytes ----
_hex() {  # $1 string -> HX
  local i ch
  HX=""
  for ((i = 0; i < ${#1}; i++)); do
    printf -v ch '%02x' "'${1:i:1}"
    HX+=$ch
  done
}

_utf8() {  # $1 code point -> UH (hex of UTF-8 bytes)
  local c=$1
  if (( c < 0x80 )); then
    printf -v UH '%02x' "$c"
  elif (( c < 0x800 )); then
    printf -v UH '%02x%02x' $((0xC0 | c >> 6)) $((0x80 | (c & 0x3F)))
  elif (( c < 0x10000 )); then
    printf -v UH '%02x%02x%02x' $((0xE0 | c >> 12)) $((0x80 | ((c >> 6) & 0x3F))) $((0x80 | (c & 0x3F)))
  else
    printf -v UH '%02x%02x%02x%02x' $((0xF0 | c >> 18)) $((0x80 | ((c >> 12) & 0x3F))) \
      $((0x80 | ((c >> 6) & 0x3F))) $((0x80 | (c & 0x3F)))
  fi
}

# json_hex HEX -> JS (JSON string literal body with raw UTF-8 bytes)
json_hex() {
  local h=$1 i b v c out=""
  for ((i = 0; i < ${#h}; i += 2)); do
    b=${h:i:2}
    v=$((16#$b))
    case $v in
      34) out+='\"' ;;
      92) out+='\\' ;;
      8) out+='\b' ;;
      9) out+='\t' ;;
      10) out+='\n' ;;
      12) out+='\f' ;;
      13) out+='\r' ;;
      *)
        if (( v < 32 )); then
          printf -v c '\\u%04x' "$v"
        else
          printf -v c "\\x$b"
        fi
        out+=$c ;;
    esac
  done
  JS="\"$out\""
}

# ---- parser state: S = file content, P = byte position ----
skip_sp() {
  while [[ ${S:P:1} == [[:blank:]] ]]; do P=$((P + 1)); done
}

skip_comment() {
  while [[ -n ${S:P:1} && ${S:P:1} != $'\n' ]]; do P=$((P + 1)); done
}

skip_ws_nl() {
  local c
  while :; do
    c=${S:P:1}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') P=$((P + 1)) ;;
      '#') skip_comment ;;
      *) return 0 ;;
    esac
  done
}

eol_after() {
  skip_sp
  if [[ ${S:P:1} == '#' ]]; then skip_comment; fi
  case ${S:P:1} in
    ''|$'\n'|$'\r') return 0 ;;
    *) return 1 ;;
  esac
}

# do_escape ML: P at backslash; appends decoded bytes to SH
do_escape() {
  local ml=$1 e=${S:P+1:1} h cp k
  case $e in
    b) SH+=08 ;;
    t) SH+=09 ;;
    n) SH+=0a ;;
    f) SH+=0c ;;
    r) SH+=0d ;;
    '"') SH+=22 ;;
    '\') SH+=5c ;;
    u|U)
      if [[ $e == u ]]; then k=4; else k=8; fi
      h=${S:P+2:k}
      [[ ${#h} == "$k" && $h =~ ^[0-9a-fA-F]+$ ]] || return 1
      cp=$((16#$h))
      (( cp <= 0x10FFFF && (cp < 0xD800 || cp > 0xDFFF) )) || return 1
      _utf8 "$cp"
      SH+=$UH
      P=$((P + 2 + k))
      return 0 ;;
    *)
      if [[ $ml == 1 && ( $e == [[:blank:]] || $e == $'\n' || $e == $'\r' ) ]]; then
        P=$((P + 1))
        while [[ ${S:P:1} == [[:blank:]] ]]; do P=$((P + 1)); done
        [[ ${S:P:1} == $'\n' || ${S:P:1} == $'\r' ]] || return 1
        while [[ ${S:P:1} == [[:space:]] ]]; do P=$((P + 1)); done
        return 0
      fi
      return 1 ;;
  esac
  P=$((P + 2))
  return 0
}

# parse_string: P at quote; sets SH (hex of decoded value)
parse_string() {
  local q=${S:P:1} c r k QH
  SH=""
  _hex "$q"; QH=$HX
  if [[ ${S:P:3} == "$q$q$q" ]]; then
    P=$((P + 3))
    if [[ ${S:P:1} == $'\n' ]]; then
      P=$((P + 1))
    elif [[ ${S:P:2} == $'\r\n' ]]; then
      P=$((P + 2))
    fi
    while :; do
      c=${S:P:1}
      case $c in
        '') return 1 ;;
        "$q")
          r=0
          while [[ ${S:P+r:1} == "$q" ]]; do r=$((r + 1)); done
          if (( r < 3 )); then
            SH+=$QH
            P=$((P + 1))
            continue
          fi
          (( r <= 5 )) || return 1
          for ((k = 3; k < r; k++)); do SH+=$QH; done
          P=$((P + r))
          return 0 ;;
        '\')
          if [[ $q == '"' ]]; then
            do_escape 1 || return 1
          else
            SH+=5c
            P=$((P + 1))
          fi ;;
        *)
          _hex "$c"; SH+=$HX
          P=$((P + 1)) ;;
      esac
    done
  fi
  P=$((P + 1))
  while :; do
    c=${S:P:1}
    case $c in
      '') return 1 ;;
      $'\n'|$'\r') return 1 ;;
      "$q") P=$((P + 1)); return 0 ;;
      '\')
        if [[ $q == '"' ]]; then
          do_escape 0 || return 1
        else
          SH+=5c
          P=$((P + 1))
        fi ;;
      *)
        _hex "$c"; SH+=$HX
        P=$((P + 1)) ;;
    esac
  done
}

# _tok: collects a bare scalar token into TOK
_tok() {
  local c
  TOK=""
  while :; do
    c=${S:P:1}
    case $c in
      ''|' '|$'\t'|$'\n'|$'\r'|','|']'|'}'|'#') break ;;
    esac
    TOK+=$c
    P=$((P + 1))
  done
}

RE_BOOL='^(true|false)$'
RE_INT='^[+-]?(0|[1-9]([_]?[0-9])*)$'
RE_HEX='^0x[0-9a-fA-F]([_]?[0-9a-fA-F])*$'
RE_OCT='^0o[0-7]([_]?[0-7])*$'
RE_BIN='^0b[01]([_]?[01])*$'
RE_FLT='^[+-]?(0|[1-9]([_]?[0-9])*)(\.[0-9]([_]?[0-9])*([eE][+-]?[0-9]([_]?[0-9])*)?|[eE][+-]?[0-9]([_]?[0-9])*)$'
RE_SPC='^[+-]?(inf|nan)$'
RE_DT='^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$'
RE_TM='^[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?$'

parse_scalar() {
  local t re
  _tok
  t=$TOK
  if [[ $t =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ && ${S:P:1} == ' ' && ${S:P+1:1} == [0-9] ]]; then
    P=$((P + 1))
    _tok
    t+=" $TOK"
  fi
  for re in "$RE_BOOL" "$RE_INT" "$RE_HEX" "$RE_OCT" "$RE_BIN" "$RE_FLT" "$RE_SPC" "$RE_DT" "$RE_TM"; do
    if [[ $t =~ $re ]]; then return 0; fi
  done
  return 1
}

# parse_array: P at '['
parse_array() {
  P=$((P + 1))
  while :; do
    skip_ws_nl
    if [[ ${S:P:1} == ']' ]]; then P=$((P + 1)); return 0; fi
    parse_value "A:" || return 1
    skip_ws_nl
    case ${S:P:1} in
      ',') P=$((P + 1)) ;;
      ']') P=$((P + 1)); return 0 ;;
      *) return 1 ;;
    esac
  done
}

# parse_inline BASE: P at '{'
parse_inline() {
  local base=$1
  P=$((P + 1))
  skip_sp
  if [[ ${S:P:1} == '}' ]]; then P=$((P + 1)); return 0; fi
  while :; do
    parse_kv "$base" || return 1
    skip_sp
    case ${S:P:1} in
      ',') P=$((P + 1)); skip_sp ;;
      '}') P=$((P + 1)); return 0 ;;
      *) return 1 ;;
    esac
  done
}

# parse_value BASE: sets VT (str|tbl|arr|other) and VH (hex when str)
parse_value() {
  local c=${S:P:1}
  VT=other
  VH=""
  case $c in
    '"'|"'")
      parse_string || return 1
      VT=str
      VH=$SH ;;
    '[')
      parse_array || return 1
      VT=arr ;;
    '{')
      parse_inline "$1" || return 1
      VT=tbl ;;
    *)
      parse_scalar || return 1 ;;
  esac
  return 0
}

# parse_key_seg: sets KSEG ("k" + hex of decoded key)
parse_key_seg() {
  local c=${S:P:1} t
  case $c in
    '"'|"'")
      if [[ ${S:P:3} == "$c$c$c" ]]; then return 1; fi
      parse_string || return 1
      KSEG="k$SH" ;;
    *)
      t=""
      while [[ ${S:P:1} == [A-Za-z0-9_-] ]]; do
        t+=${S:P:1}
        P=$((P + 1))
      done
      [[ -n $t ]] || return 1
      _hex "$t"
      KSEG="k$HX" ;;
  esac
  return 0
}

# parse_key_path: sets KP (dot-joined KSEG values)
parse_key_path() {
  KP=""
  while :; do
    parse_key_seg || return 1
    KP+=${KP:+.}$KSEG
    skip_sp
    if [[ ${S:P:1} == '.' ]]; then
      P=$((P + 1))
      skip_sp
    else
      return 0
    fi
  done
}

# parse_kv BASE: key = value; records project.name and checks duplicates
parse_kv() {
  local base=$1 full
  parse_key_path || return 1
  if [[ -n $base ]]; then full="$base.$KP"; else full=$KP; fi
  skip_sp
  [[ ${S:P:1} == '=' ]] || return 1
  P=$((P + 1))
  skip_sp
  parse_value "$full" || return 1
  if [[ $full != A:* ]]; then
    if [[ $SEEN == *"|$full|"* ]]; then return 1; fi
    SEEN+="|$full|"
    if [[ $full == "$NAMEPATH" ]]; then
      [[ $VT == str && -n $VH ]] || return 1
      NAMECOUNT=$((NAMECOUNT + 1))
      NAMEH=$VH
    fi
  fi
  return 0
}

parse_header() {
  local arr=0
  P=$((P + 1))
  if [[ ${S:P:1} == '[' ]]; then
    arr=1
    P=$((P + 1))
  fi
  skip_sp
  parse_key_path || return 1
  skip_sp
  if (( arr )); then
    [[ ${S:P:2} == ']]' ]] || return 1
    P=$((P + 2))
    CUR="A:$KP"
  else
    [[ ${S:P:1} == ']' ]] || return 1
    P=$((P + 1))
    if [[ $SEEN == *"|H:$KP|"* ]]; then return 1; fi
    SEEN+="|H:$KP|"
    CUR=$KP
  fi
  eol_after
}

parse_doc() {
  local c
  while :; do
    skip_ws_nl
    c=${S:P:1}
    if [[ -z $c ]]; then return 0; fi
    if [[ $c == '[' ]]; then
      parse_header || return 1
    else
      parse_kv "$CUR" || return 1
      eol_after || return 1
    fi
  done
}

# parse_file FILE: sets NAMEH on success
parse_file() {
  local f=$1 n
  [[ -f $f && ! -L $f ]] || return 1
  iconv -f UTF-8 -t UTF-8 < "$f" >/dev/null 2>&1 || return 1
  n=$(tr -d '\011\012\015\040-\176\200-\377' < "$f" | wc -c) || return 1
  n=${n//[!0-9]/}
  [[ $n == 0 ]] || return 1
  S=$(cat -- "$f" && printf x) || return 1
  S=${S%x}
  if [[ ${S//$'\r\n'/} == *$'\r'* ]]; then return 1; fi
  P=0
  SEEN=""
  CUR=""
  NAMECOUNT=0
  NAMEH=""
  parse_doc || return 1
  (( NAMECOUNT == 1 )) || return 1
  [[ -n $NAMEH ]] || return 1
  return 0
}

# ---------------- main ----------------
[[ $# -ge 1 ]] || die "usage: $0 ROOT"
ROOT=$1
[[ -d $ROOT ]] || die "ROOT is not a directory: $ROOT"
SRC=$ROOT/src
[[ -d $SRC ]] || die "missing src directory: $SRC"

_hex project; NAMEPATH="k$HX"
_hex name; NAMEPATH="$NAMEPATH.k$HX"

new_tmp; LIST=$REPLY
find "$SRC" -type f -name pyproject.toml -print0 > "$LIST" || die "find failed"

FILES=()
while IFS= read -r -d '' f; do
  FILES+=("$f")
done < "$LIST"

NAMES=()
for f in "${FILES[@]}"; do
  parse_file "$f" || die "invalid pyproject.toml: $f"
  NAMES+=("$NAMEH")
done

SORTED=()
if (( ${#NAMES[@]} > 0 )); then
  new_tmp; L2=$REPLY
  printf '%s\n' "${NAMES[@]}" > "$L2" || die "write failed"
  new_tmp; L3=$REPLY
  LC_ALL=C sort "$L2" > "$L3" || die "sort failed"
  mapfile -t SORTED < "$L3" || die "read failed"
fi

new_tmp "$ROOT/.names.json.XXXXXX"; OUT=$REPLY
chmod 0644 "$OUT" || die "chmod failed"
{
  printf '['
  first=1
  for h in "${SORTED[@]}"; do
    json_hex "$h"
    if (( first )); then first=0; else printf ','; fi
    printf '%s' "$JS"
  done
  printf ']\n'
} > "$OUT" || die "write failed"

mv -f -- "$OUT" "$ROOT/names.json" || die "rename failed"
exit 0

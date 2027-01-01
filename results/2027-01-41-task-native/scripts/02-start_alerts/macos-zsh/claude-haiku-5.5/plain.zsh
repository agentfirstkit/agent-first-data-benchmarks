#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT
# Sets delivery.alerts.enabled from false to true in ROOT/monitor.toml.
# Validates the whole TOML document first; changes only the single 'false' token.
emulate -L zsh
setopt NO_GLOB
export LC_ALL=C

typeset -g SEP=$'\x1f'
typeset -gA ST AI
typeset -g S="" N=0 P=1
typeset -ga TK
typeset -g SV="" VT="" VS=0 VE=0
typeset -g TFOUND=0 TT="" TS=0 TE=0
typeset -g IID=0
typeset -g CTX_LP="" CTX_SP=""
typeset -g RSP=""
typeset -g TARGET=$'\x1f'delivery$'\x1f'alerts$'\x1f'enabled

die() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

# ---------- low level lexing (P is a 1-based byte index into S) ----------

skip_ws() {
  local ch
  while (( P <= N )); do
    ch=${S[P,P]}
    if [[ $ch == ' ' || $ch == $'\t' ]]; then P=$((P+1)); else break; fi
  done
}

skip_comment() {
  while (( P <= N )) && [[ ${S[P,P]} != $'\n' ]]; do P=$((P+1)); done
}

at_newline() {
  if [[ ${S[P,P]} == $'\n' ]]; then P=$((P+1)); return 0; fi
  if [[ ${S[P,P+1]} == $'\r\n' ]]; then P=$((P+2)); return 0; fi
  return 1
}

end_line() {
  skip_ws
  if (( P <= N )) && [[ ${S[P,P]} == '#' ]]; then skip_comment; fi
  if (( P > N )); then return 0; fi
  if at_newline; then return 0; fi
  die "unexpected content at byte $P"
}

# whitespace, newlines and comments (used inside arrays and inline arrays)
skip_all() {
  local ch
  while (( P <= N )); do
    ch=${S[P,P]}
    if [[ $ch == ' ' || $ch == $'\t' ]]; then
      P=$((P+1))
    elif [[ $ch == '#' ]]; then
      skip_comment
    elif at_newline; then
      :
    else
      return 0
    fi
  done
}

is_hex() {  # $1 = text, $2 = expected length
  [[ ${#1} -eq $2 && $1 =~ '^[0-9A-Fa-f]+$' ]]
}

# Append code point $1 to SV in canonical form (decoded UTF-8 bytes;
# control characters become \x01HH\x02 markers so they never clash with separators).
emit_cp() {
  local cp=$1 hx out="" b
  local -a bytes
  if (( cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) )); then
    die "invalid unicode scalar value"
  fi
  if (( cp < 0x20 || cp == 0x7f )); then
    printf -v hx '%02x' $cp
    SV+=$'\x01'"$hx"$'\x02'
    return 0
  elif (( cp < 0x80 )); then
    bytes=( $cp )
  elif (( cp < 0x800 )); then
    bytes=( $(( 0xC0 | (cp >> 6) )) $(( 0x80 | (cp & 0x3F) )) )
  elif (( cp < 0x10000 )); then
    bytes=( $(( 0xE0 | (cp >> 12) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) )) )
  else
    bytes=( $(( 0xF0 | (cp >> 18) )) $(( 0x80 | ((cp >> 12) & 0x3F) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) )) )
  fi
  for b in "${bytes[@]}"; do
    printf -v hx '%02x' $b
    out+="\\x$hx"
  done
  printf -v out '%b' "$out"
  SV+=$out
}

add_raw() {
  if [[ $1 == $'\t' ]]; then emit_cp 9; else SV+=$1; fi
}

# P at a backslash-escape letter (the char after the backslash)
read_escape() {
  local e=${S[P,P]} hx
  case $e in
    b) emit_cp 8;  P=$((P+1));;
    t) emit_cp 9;  P=$((P+1));;
    n) emit_cp 10; P=$((P+1));;
    f) emit_cp 12; P=$((P+1));;
    r) emit_cp 13; P=$((P+1));;
    '"') SV+='"'; P=$((P+1));;
    \\) SV+='\'; P=$((P+1));;
    u) hx=${S[P+1,P+4]}
       is_hex "$hx" 4 || die "invalid \\u escape"
       emit_cp $((16#$hx)); P=$((P+5));;
    U) hx=${S[P+1,P+8]}
       is_hex "$hx" 8 || die "invalid \\U escape"
       emit_cp $((16#$hx)); P=$((P+9));;
    *) die "invalid escape at byte $P";;
  esac
}

# At a backslash inside a multi-line basic string: line-ending backslash?
line_ending_backslash() {
  local j=$((P+1)) ch
  while (( j <= N )); do
    ch=${S[j,j]}
    if [[ $ch == ' ' || $ch == $'\t' ]]; then j=$((j+1)); else break; fi
  done
  if [[ ${S[j,j]} == $'\n' || ${S[j,j+1]} == $'\r\n' ]]; then
    P=$j
    while (( P <= N )); do
      ch=${S[P,P]}
      if [[ $ch == ' ' || $ch == $'\t' || $ch == $'\n' || $ch == $'\r' ]]; then
        P=$((P+1))
      else
        break
      fi
    done
    return 0
  fi
  return 1
}

# P at opening '"' (single) or '"""' (multi). Sets SV to canonical decoded text.
read_basic() {
  local multi=$1 ch extra
  SV=""
  if (( multi )); then P=$((P+3)); at_newline; else P=$((P+1)); fi
  while true; do
    (( P > N )) && die "unterminated basic string"
    ch=${S[P,P]}
    if [[ $ch == '"' ]]; then
      if (( multi )) && [[ ${S[P,P+2]} == '"""' ]]; then
        P=$((P+3)); extra=0
        while (( extra < 2 && P <= N )) && [[ ${S[P,P]} == '"' ]]; do
          SV+='"'; P=$((P+1)); extra=$((extra+1))
        done
        return 0
      elif (( multi )); then
        SV+='"'; P=$((P+1))
      else
        P=$((P+1)); return 0
      fi
    elif [[ $ch == '\' ]]; then
      if (( multi )) && line_ending_backslash; then
        continue
      fi
      P=$((P+1))
      read_escape
    elif [[ $ch == $'\n' ]]; then
      (( multi )) || die "newline in single-line basic string"
      SV+=$'\n'; P=$((P+1))
    else
      add_raw "$ch"; P=$((P+1))
    fi
  done
}

# P at opening "'" or "'''". Sets SV.
read_literal() {
  local multi=$1 ch extra
  SV=""
  if (( multi )); then P=$((P+3)); at_newline; else P=$((P+1)); fi
  while true; do
    (( P > N )) && die "unterminated literal string"
    ch=${S[P,P]}
    if [[ $ch == "'" ]]; then
      if (( multi )) && [[ ${S[P,P+2]} == "'''" ]]; then
        P=$((P+3)); extra=0
        while (( extra < 2 && P <= N )) && [[ ${S[P,P]} == "'" ]]; do
          SV+="'"; P=$((P+1)); extra=$((extra+1))
        done
        return 0
      elif (( multi )); then
        SV+="'"; P=$((P+1))
      else
        P=$((P+1)); return 0
      fi
    elif [[ $ch == $'\n' ]]; then
      (( multi )) || die "newline in single-line literal string"
      SV+=$'\n'; P=$((P+1))
    else
      add_raw "$ch"; P=$((P+1))
    fi
  done
}

parse_simple_key() {
  local ch=${S[P,P]} start
  if [[ $ch == '"' ]]; then
    [[ ${S[P,P+2]} == '"""' ]] && die "multi-line string used as key at byte $P"
    read_basic 0
  elif [[ $ch == "'" ]]; then
    [[ ${S[P,P+2]} == "'''" ]] && die "multi-line string used as key at byte $P"
    read_literal 0
  else
    start=$P
    while (( P <= N )) && [[ ${S[P,P]} == [A-Za-z0-9_-] ]]; do P=$((P+1)); done
    (( P == start )) && die "expected key at byte $P"
    SV=${S[start,P-1]}
  fi
}

# Dotted key -> TK (decoded components)
parse_key() {
  local part
  TK=()
  while true; do
    skip_ws
    parse_simple_key
    part=$SV
    TK+=("$part")
    skip_ws
    if (( P <= N )) && [[ ${S[P,P]} == '.' ]]; then
      P=$((P+1))
      continue
    fi
    break
  done
}

classify() {
  local t=$1
  VT=""
  case $t in
    true|false) VT=bool; return 0;;
    inf|nan|+inf|-inf|+nan|-nan) VT=float; return 0;;
  esac
  if [[ $t =~ '^[+-]?(0|[1-9](_?[0-9])*)$' ]]; then VT=int
  elif [[ $t =~ '^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$' ]]; then VT=int
  elif [[ $t =~ '^0o[0-7](_?[0-7])*$' ]]; then VT=int
  elif [[ $t =~ '^0b[01](_?[01])*$' ]]; then VT=int
  elif [[ $t =~ '^[+-]?(0|[1-9](_?[0-9])*)(\.[0-9](_?[0-9])*)([eE][+-]?[0-9](_?[0-9])*)?$' ]]; then VT=float
  elif [[ $t =~ '^[+-]?(0|[1-9](_?[0-9])*)[eE][+-]?[0-9](_?[0-9])*$' ]]; then VT=float
  elif [[ $t =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$' ]]; then VT=datetime
  elif [[ $t =~ '^[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?$' ]]; then VT=datetime
  else return 1
  fi
  return 0
}

is_tok_char() {
  [[ $1 == [A-Za-z0-9_+.:-] ]]
}

parse_scalar() {
  local start=$P tok s2 ch
  while (( P <= N )) && is_tok_char "${S[P,P]}"; do P=$((P+1)); done
  (( P == start )) && die "expected value at byte $P"
  tok=${S[start,P-1]}
  if [[ $tok =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' ]] && [[ ${S[P,P]} == ' ' ]] && [[ ${S[P+1,P+1]} == [0-9] ]]; then
    s2=$((P+1)); P=$s2
    while (( P <= N )) && is_tok_char "${S[P,P]}"; do P=$((P+1)); done
    tok="$tok ${S[s2,P-1]}"
  fi
  classify "$tok" || die "invalid value at byte $start"
  VS=$start; VE=$((P-1))
}

parse_array() {
  local ch
  P=$((P+1))
  while true; do
    skip_all
    (( P > N )) && die "unterminated array"
    ch=${S[P,P]}
    if [[ $ch == ']' ]]; then P=$((P+1)); VT=array; return 0; fi
    parse_value "\x05" "\x05"
    skip_all
    (( P > N )) && die "unterminated array"
    ch=${S[P,P]}
    if [[ $ch == ',' ]]; then P=$((P+1)); continue; fi
    if [[ $ch == ']' ]]; then P=$((P+1)); VT=array; return 0; fi
    die "expected , or ] at byte $P"
  done
}

parse_inline() {  # $1 = logical path of this table
  local lp=$1 base ch
  IID=$((IID+1))
  base=$'\x04'"I$IID"
  P=$((P+1))
  skip_ws
  if (( P <= N )) && [[ ${S[P,P]} == '}' ]]; then P=$((P+1)); VT=table; return 0; fi
  while true; do
    parse_kv "$base" "$lp"
    skip_ws
    (( P > N )) && die "unterminated inline table"
    ch=${S[P,P]}
    if [[ $ch == ',' ]]; then P=$((P+1)); skip_ws; continue; fi
    if [[ $ch == '}' ]]; then P=$((P+1)); VT=table; return 0; fi
    die "expected , or } at byte $P"
  done
}

parse_value() {  # $1 = logical path, $2 = state path
  local lp=$1 ch
  (( P > N )) && die "expected value at end of file"
  ch=${S[P,P]}
  case $ch in
    '"')
      if [[ ${S[P,P+2]} == '"""' ]]; then read_basic 1; else read_basic 0; fi
      VT=string;;
    "'")
      if [[ ${S[P,P+2]} == "'''" ]]; then read_literal 1; else read_literal 0; fi
      VT=string;;
    '[') parse_array;;
    '{') parse_inline "$lp";;
    *) parse_scalar;;
  esac
}

# Register dotted key TK under node base $1; sets RSP to the full state path.
register_kv() {
  local base=$1 node st i n=${#TK}
  for (( i=1; i<n; i++ )); do
    node=$base$SEP${TK[i]}
    st=${ST["$node"]}
    if [[ -z $st ]]; then
      ST["$node"]=D
    elif [[ $st != D ]]; then
      die "key conflicts with an existing table or value"
    fi
    base=$node
  done
  node=$base$SEP${TK[n]}
  [[ -n ${ST["$node"]} ]] && die "duplicate key"
  ST["$node"]=V
  RSP=$node
}

# key = value. $1 = state base of the enclosing table, $2 = logical path of it.
parse_kv() {
  local base=$1 lp=$2 l k sp
  parse_key
  skip_ws
  [[ ${S[P,P]} == '=' ]] || die "expected = at byte $P"
  P=$((P+1))
  l=$lp
  for k in "${TK[@]}"; do l+=$SEP$k; done
  register_kv "$base"
  sp=$RSP
  skip_ws
  parse_value "$l" "$sp"
  if [[ $l == $TARGET && $sp != *$'\x03'* ]]; then
    TFOUND=$((TFOUND+1)); TT=$VT; TS=$VS; TE=$VE
  fi
}

# [table] or [[array]]
parse_header() {
  local aot=0 base="" node st i n k
  if [[ ${S[P,P+1]} == '[[' ]]; then aot=1; P=$((P+2)); else P=$((P+1)); fi
  parse_key
  skip_ws
  if (( aot )); then
    [[ ${S[P,P+1]} == ']]' ]] || die "expected ]] at byte $P"
    P=$((P+2))
  else
    [[ ${S[P,P]} == ']' ]] || die "expected ] at byte $P"
    P=$((P+1))
  fi
  n=${#TK}
  for (( i=1; i<n; i++ )); do
    node=$base$SEP${TK[i]}
    st=${ST["$node"]}
    case $st in
      '') ST["$node"]=I; base=$node;;
      I|T|D) base=$node;;
      A) base=$node$SEP$'\x03'${AI["$node"]};;
      *) die "table header conflicts with a value";;
    esac
  done
  node=$base$SEP${TK[n]}
  st=${ST["$node"]}
  if (( aot )); then
    case $st in
      '') ST["$node"]=A; AI["$node"]=1;;
      A)  AI["$node"]=$(( AI["$node"] + 1 ));;
      *)  die "array of tables conflicts with an existing key";;
    esac
    CTX_SP=$node$SEP$'\x03'${AI["$node"]}
  else
    case $st in
      ''|I) ST["$node"]=T;;
      *) die "duplicate table header";;
    esac
    CTX_SP=$node
  fi
  CTX_LP=""
  for k in "${TK[@]}"; do CTX_LP+=$SEP$k; done
}

validate_document() {
  local ch
  CTX_SP=""; CTX_LP=""
  while (( P <= N )); do
    ch=${S[P,P]}
    if [[ $ch == ' ' || $ch == $'\t' ]]; then
      P=$((P+1))
    elif [[ $ch == '#' ]]; then
      skip_comment
    elif at_newline; then
      :
    elif [[ $ch == '[' ]]; then
      parse_header
      end_line
    else
      parse_kv "$CTX_SP" "$CTX_LP"
      end_line
    fi
  done
}

# ---------- main ----------

(( $# == 1 )) || { print -r -- "usage: /bin/zsh -f solution.zsh ROOT" >&2; exit 2; }
ROOT=$1
[[ -n $ROOT ]] || die "empty ROOT"
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT must be a real directory"

F="$ROOT/monitor.toml"
[[ -f $F && ! -L $F ]] || die "monitor.toml must be a regular file without links"
[[ -r $F && -w $F ]] || die "monitor.toml must be readable and writable"

# Byte-level sanity: no NUL or other control bytes except TAB, LF, CR.
ctl=$(tr -d '\011\012\015\040-\176\200-\377' < "$F" | wc -c)
[[ $? -eq 0 ]] || die "cannot scan monitor.toml"
ctl=${ctl//[[:space:]]/}
[[ $ctl == 0 ]] || die "monitor.toml contains control characters"

# Valid UTF-8.
iconv -f UTF-8 -t UTF-8 < "$F" >/dev/null 2>&1 || die "monitor.toml is not valid UTF-8"

# Bare CR is not allowed; CR must be followed by LF.
S=$(cat -- "$F"; printf x)
[[ $? -eq 0 ]] || die "cannot read monitor.toml"
S=${S%x}
tmp=${S//$'\r\n'/}
[[ $tmp != *$'\r'* ]] || die "bare CR in monitor.toml"
unset tmp

N=${#S}
P=1
validate_document

(( TFOUND == 1 )) || die "delivery.alerts.enabled is missing or duplicated"
[[ $TT == bool ]] || die "delivery.alerts.enabled is not a boolean"
case ${S[TS,TE]} in
  true)  die "delivery.alerts.enabled is already true";;
  false) ;;
  *)     die "delivery.alerts.enabled has an unexpected boolean spelling";;
esac

NEW=${S[1,TS-1]}true${S[TE+1,-1]}
print -rn -- "$NEW" >| "$F" || die "write failed"

check=$(cat -- "$F"; printf x)
if [[ $? -ne 0 || $check != "${NEW}x" ]]; then
  print -rn -- "$S" >| "$F"
  die "verification failed; original restored"
fi
exit 0

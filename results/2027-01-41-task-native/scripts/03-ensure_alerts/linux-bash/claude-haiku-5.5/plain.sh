#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Sets delivery.alerts.enabled to true in ROOT/monitor.toml.
# The field must already exist as a boolean. Nothing is written unless
# the whole file validates. Only monitor.toml is ever modified.

LC_ALL=C
export LC_ALL

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

(( $# >= 1 )) || die "usage: solution.sh ROOT [ARGS...]"
root=$1
[[ -n $root ]] || die "ROOT is empty"
[[ -d $root && ! -L $root ]] || die "ROOT is not a plain directory: $root"
file=$root/monitor.toml
[[ -f $file && ! -L $file ]] || die "missing regular file: $file"
[[ -r $file && -w $file ]] || die "file is not readable and writable: $file"

# NUL bytes cannot be held in bash variables.
tr -d '\000' < "$file" | cmp -s - "$file" || die "file contains NUL bytes"
iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>&1 || die "file is not valid UTF-8"

doc=$(cat -- "$file"; printf x) || die "cannot read $file"
doc=${doc%x}

NL=$'\n'
CR=$'\r'
SEP=$'\x1f'
TARGET=$SEP'delivery'$SEP'alerts'$SEP'enabled'

re_bare='^[A-Za-z0-9_-]+'
re_cmt="^#[^${NL}${CR}]*"
re_dt='^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?'
re_tm='^[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?'
re_tok='^[A-Za-z0-9_.+:-]+'
re_int='^[+-]?(0|[1-9](_?[0-9])*)$'
re_nd='^0(x[0-9A-Fa-f](_?[0-9A-Fa-f])*|o[0-7](_?[0-7])*|b[01](_?[01])*)$'
re_flt='^[+-]?(0|[1-9](_?[0-9])*)(\.[0-9](_?[0-9])*([eE][+-]?[0-9](_?[0-9])*)?|[eE][+-]?[0-9](_?[0-9])*)$'
re_spec='^[+-]?(inf|nan)$'

declare -A LEAF=() INL=() TBL=() HDR=() AOT=() DOTT=()
p=0
ARRDEPTH=0
FOUND=0
TPFX=''
KEYS=()
DEC=''
SCALAR_T=''

# ---- helpers -------------------------------------------------------------

skip_ws() {
  while [[ ${doc:p:1} == [' '$'\t'] ]]; do ((p++)); done
  return 0
}

skip_comment() {
  local rem=${doc:p} body t
  [[ $rem =~ $re_cmt ]] || die "bad comment at byte $p"
  body=${BASH_REMATCH[0]}
  t=${body//$'\t'/}
  if [[ $t == *[[:cntrl:]]* ]]; then die "control character in comment at byte $p"; fi
  ((p += ${#body}))
  return 0
}

# Skip whitespace, newlines and comments (used inside arrays).
skip_all() {
  local c
  while :; do
    skip_ws
    c=${doc:p:1}
    if [[ $c == "$NL" ]]; then
      ((p++))
    elif [[ $c == "$CR" && ${doc:p+1:1} == "$NL" ]]; then
      ((p+=2))
    elif [[ $c == '#' ]]; then
      skip_comment
    else
      return 0
    fi
  done
}

# Rest of a key/value or header line: optional comment, then newline or EOF.
end_line() {
  skip_ws
  if [[ ${doc:p:1} == '#' ]]; then skip_comment; fi
  local c=${doc:p:1}
  if [[ -z $c || $c == "$NL" ]]; then return 0; fi
  if [[ $c == "$CR" && ${doc:p+1:1} == "$NL" ]]; then return 0; fi
  die "unexpected text at byte $p"
}

# Append the UTF-8 encoding of code point $1 to DEC.
add_cp() {
  local cp=$1 s
  if (( cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) )); then
    die "invalid unicode scalar value at byte $p"
  fi
  if (( cp == 0 )); then return 0; fi
  if (( cp < 0x80 )); then
    printf -v s '\\x%02x' "$cp"
  elif (( cp < 0x800 )); then
    printf -v s '\\x%02x\\x%02x' $(( 0xC0 | (cp >> 6) )) $(( 0x80 | (cp & 0x3F) ))
  elif (( cp < 0x10000 )); then
    printf -v s '\\x%02x\\x%02x\\x%02x' $(( 0xE0 | (cp >> 12) )) \
      $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) ))
  else
    printf -v s '\\x%02x\\x%02x\\x%02x\\x%02x' $(( 0xF0 | (cp >> 18) )) \
      $(( 0x80 | ((cp >> 12) & 0x3F) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) \
      $(( 0x80 | (cp & 0x3F) ))
  fi
  printf -v s '%b' "$s"
  DEC+=$s
  return 0
}

# Escape sequence at p (p points at the backslash). Appends decoded text to DEC.
parse_escape() {
  local e=${doc:p+1:1} h n=2
  case $e in
    b) DEC+=$'\b' ;;
    t) DEC+=$'\t' ;;
    n) DEC+=$'\n' ;;
    f) DEC+=$'\f' ;;
    r) DEC+=$'\r' ;;
    '"') DEC+='"' ;;
    '\') DEC+='\' ;;
    u)
      h=${doc:p+2:4}
      [[ $h =~ ^[0-9A-Fa-f]{4}$ ]] || die "bad \\u escape at byte $p"
      add_cp $((16#$h)); n=6 ;;
    U)
      h=${doc:p+2:8}
      [[ $h =~ ^[0-9A-Fa-f]{8}$ ]] || die "bad \\U escape at byte $p"
      add_cp $((16#$h)); n=10 ;;
    *) die "bad escape at byte $p" ;;
  esac
  ((p += n))
  return 0
}

# Single-line basic ("...") or literal ('...') string. Decoded into DEC.
parse_single() {
  local q=$1 c
  ((p++)); DEC=''
  while :; do
    c=${doc:p:1}
    if [[ -z $c ]]; then die "unterminated string"; fi
    if [[ $c == "$q" ]]; then ((p++)); return 0; fi
    if [[ $q == '"' && $c == '\' ]]; then parse_escape; continue; fi
    if [[ $c == "$NL" || $c == "$CR" ]]; then die "newline in string at byte $p"; fi
    if [[ $c == [[:cntrl:]] && $c != $'\t' ]]; then die "control character in string at byte $p"; fi
    DEC+=$c; ((p++))
  done
}

# Multi-line """...""" or '''...''' string; validated only.
parse_ml() {
  local q=$1 c k nxt
  ((p += 3))
  c=${doc:p:1}
  if [[ $c == "$NL" ]]; then
    ((p++))
  elif [[ $c == "$CR" && ${doc:p+1:1} == "$NL" ]]; then
    ((p += 2))
  fi
  while :; do
    c=${doc:p:1}
    if [[ -z $c ]]; then die "unterminated multi-line string"; fi
    if [[ $c == "$q" ]]; then
      if [[ ${doc:p:3} == "$q$q$q" ]]; then
        k=3
        while (( k < 5 )) && [[ ${doc:p+k:1} == "$q" ]]; do ((k++)); done
        if [[ ${doc:p+k:1} == "$q" ]]; then die "too many quotes at byte $p"; fi
        ((p += k))
        return 0
      fi
      ((p++)); continue
    fi
    if [[ $q == '"' && $c == '\' ]]; then
      k=1
      while [[ ${doc:p+k:1} == [' '$'\t'] ]]; do ((k++)); done
      nxt=${doc:p+k:1}
      if [[ $nxt == "$NL" ]]; then p=$((p + k + 1)); continue; fi
      if [[ $nxt == "$CR" && ${doc:p+k+1:1} == "$NL" ]]; then p=$((p + k + 2)); continue; fi
      (( k == 1 )) || die "bad line-ending backslash at byte $p"
      parse_escape
      continue
    fi
    if [[ $c == "$CR" ]]; then
      [[ ${doc:p+1:1} == "$NL" ]] || die "stray CR at byte $p"
      ((p += 2)); continue
    fi
    if [[ $c == "$NL" ]]; then ((p++)); continue; fi
    if [[ $c == [[:cntrl:]] && $c != $'\t' ]]; then die "control character at byte $p"; fi
    ((p++))
  done
}

# Arrays (values inside arrays are validated but never registered).
parse_array() {
  local c
  ((p++)); ((ARRDEPTH++))
  while :; do
    skip_all
    c=${doc:p:1}
    if [[ $c == ']' ]]; then ((p++)); break; fi
    parse_value ""
    skip_all
    c=${doc:p:1}
    case $c in
      ',') ((p++)) ;;
      ']') ((p++)); break ;;
      *) die "bad array at byte $p" ;;
    esac
  done
  ((ARRDEPTH--))
  return 0
}

# Bare or quoted dotted key. Fills KEYS with decoded segments.
parse_keypath() {
  local c
  KEYS=()
  while :; do
    skip_ws
    c=${doc:p:1}
    if [[ $c == '"' ]]; then
      parse_single '"'; KEYS+=("$DEC")
    elif [[ $c == "'" ]]; then
      parse_single "'"; KEYS+=("$DEC")
    else
      [[ ${doc:p} =~ $re_bare ]] || die "bad key at byte $p"
      KEYS+=("${BASH_REMATCH[0]}")
      ((p += ${#BASH_REMATCH[0]}))
    fi
    skip_ws
    if [[ ${doc:p:1} == '.' ]]; then ((p++)); continue; fi
    return 0
  done
}

# Bare scalar: datetime, boolean, integer, float.
parse_scalar() {
  local rem=${doc:p} t
  SCALAR_T=''
  if [[ $rem =~ $re_dt ]]; then
    ((p += ${#BASH_REMATCH[0]})); SCALAR_T=datetime; return 0
  fi
  if [[ $rem =~ $re_tm ]]; then
    ((p += ${#BASH_REMATCH[0]})); SCALAR_T=datetime; return 0
  fi
  [[ $rem =~ $re_tok ]] || die "malformed value at byte $p"
  t=${BASH_REMATCH[0]}
  if [[ $t == true || $t == false ]]; then
    SCALAR_T=bool
  elif [[ $t =~ $re_int || $t =~ $re_nd ]]; then
    SCALAR_T=integer
  elif [[ $t =~ $re_flt || $t =~ $re_spec ]]; then
    SCALAR_T=float
  else
    die "malformed value '$t' at byte $p"
  fi
  ((p += ${#t}))
  return 0
}

# Registration: $1 = full path, $2 = inline flag, $3 = leaf|table
reg_path() {
  local P=$1 inl=$2 kind=$3
  if [[ -n ${LEAF[$P]:-} || -n ${INL[$P]:-} || -n ${TBL[$P]:-} || -n ${HDR[$P]:-} || -n ${AOT[$P]:-} ]]; then
    die "duplicate key at byte $p"
  fi
  if (( ! inl )); then prefix_ok "$P"; fi
  mark_prefixes "$P" $(( 1 - inl ))
  if [[ $kind == table ]]; then INL[$P]=1; else LEAF[$P]=1; fi
  return 0
}

# Fail if a proper prefix of $1 is a plain value or an inline table.
prefix_ok() {
  local q=$1
  while [[ $q == *"$SEP"* ]]; do
    q=${q%"$SEP"*}
    [[ -n $q ]] || return 0
    if [[ -n ${LEAF[$q]:-} || -n ${INL[$q]:-} ]]; then die "key conflicts with a value: $q"; fi
  done
  return 0
}

# Mark proper prefixes of $1 as implicit tables. $2 = 1 for dotted keys.
mark_prefixes() {
  local q=$1 d=$2
  while [[ $q == *"$SEP"* ]]; do
    q=${q%"$SEP"*}
    [[ -n $q ]] || return 0
    TBL[$q]=1
    if (( d )); then DOTT[$q]=1; fi
  done
  return 0
}

reg_hdr() {
  local H=$1
  if [[ -n ${DOTT[$H]:-} || -n ${HDR[$H]:-} || -n ${LEAF[$H]:-} || -n ${INL[$H]:-} || -n ${AOT[$H]:-} ]]; then
    die "duplicate or conflicting table: $H"
  fi
  prefix_ok "$H"
  HDR[$H]=1
  mark_prefixes "$H" 0
  return 0
}

reg_aot() {
  local H=$1 k
  if [[ -n ${HDR[$H]:-} || -n ${LEAF[$H]:-} || -n ${INL[$H]:-} ]]; then
    die "array table conflicts with a value: $H"
  fi
  if [[ -z ${AOT[$H]:-} && ( -n ${TBL[$H]:-} || -n ${DOTT[$H]:-} ) ]]; then
    die "array table conflicts with a table: $H"
  fi
  prefix_ok "$H"
  # Each [[H]] element starts a fresh scope for keys beneath H.
  for k in "${!LEAF[@]}"; do [[ $k == "$H$SEP"* ]] && unset "LEAF[$k]"; done
  for k in "${!INL[@]}"; do [[ $k == "$H$SEP"* ]] && unset "INL[$k]"; done
  for k in "${!TBL[@]}"; do [[ $k == "$H$SEP"* || $k == "$H" ]] && unset "TBL[$k]"; done
  for k in "${!HDR[@]}"; do [[ $k == "$H$SEP"* ]] && unset "HDR[$k]"; done
  for k in "${!AOT[@]}"; do [[ $k == "$H$SEP"* ]] && unset "AOT[$k]"; done
  for k in "${!DOTT[@]}"; do [[ $k == "$H$SEP"* || $k == "$H" ]] && unset "DOTT[$k]"; done
  AOT[$H]=1
  mark_prefixes "$H" 0
  return 0
}

# Inline table; $1 = full path of the table.
parse_inline() {
  local path=$1
  ((p++))
  skip_ws
  if [[ ${doc:p:1} == '}' ]]; then ((p++)); return 0; fi
  while :; do
    skip_ws
    parse_kv "$path" 1
    skip_ws
    case ${doc:p:1} in
      ',') ((p++)) ;;
      '}') ((p++)); return 0 ;;
      *) die "bad inline table at byte $p" ;;
    esac
  done
}

# Value at p. $1 = full path of the key (ignored inside arrays).
parse_value() {
  local full=$1 start=$p c=${doc:p:1} vt
  case $c in
    '"')
      if [[ ${doc:p:3} == '"""' ]]; then parse_ml '"'; else parse_single '"'; fi
      vt=string ;;
    "'")
      if [[ ${doc:p:3} == "'''" ]]; then parse_ml "'"; else parse_single "'"; fi
      vt=string ;;
    '[') parse_array; vt=array ;;
    '{') parse_inline "$full"; vt=table ;;
    *) parse_scalar; vt=$SCALAR_T ;;
  esac
  if (( ARRDEPTH == 0 )) && [[ $full == "$TARGET" ]]; then
    FOUND=$((FOUND + 1))
    TGT_T=$vt
    TGT_OFF=$start
    TGT_LEN=$((p - start))
  fi
  return 0
}

# key = value. $1 = table prefix, $2 = 1 when inside an inline table.
parse_kv() {
  local prefix=$1 inl=$2 full s
  parse_keypath
  full=$prefix
  for s in "${KEYS[@]}"; do full+=$SEP$s; done
  skip_ws
  [[ ${doc:p:1} == '=' ]] || die "expected '=' at byte $p"
  ((p++))
  skip_ws
  if (( ARRDEPTH == 0 )); then
    if [[ ${doc:p:1} == '{' ]]; then
      reg_path "$full" "$inl" table
    else
      reg_path "$full" "$inl" leaf
    fi
  fi
  parse_value "$full"
  return 0
}

parse_header() {
  local aot=0 H='' s
  ((p++))
  if [[ ${doc:p:1} == '[' ]]; then aot=1; ((p++)); fi
  parse_keypath
  skip_ws
  if (( aot )); then
    [[ ${doc:p:2} == ']]' ]] || die "bad array table header at byte $p"
    ((p += 2))
  else
    [[ ${doc:p:1} == ']' ]] || die "bad table header at byte $p"
    ((p++))
  fi
  for s in "${KEYS[@]}"; do H+=$SEP$s; done
  if (( aot )); then reg_aot "$H"; else reg_hdr "$H"; fi
  TPFX=$H
  end_line
  return 0
}

# ---- parse the document ---------------------------------------------------

if [[ ${doc:0:3} == $'\xef\xbb\xbf' ]]; then p=3; fi

while :; do
  skip_ws
  c=${doc:p:1}
  case $c in
    '') break ;;
    "$NL") ((p++)) ;;
    "$CR")
      [[ ${doc:p+1:1} == "$NL" ]] || die "stray CR at byte $p"
      ((p += 2)) ;;
    '#') skip_comment ;;
    '[') parse_header ;;
    *) parse_kv "$TPFX" 0; end_line ;;
  esac
done

(( FOUND == 1 )) || die "delivery.alerts.enabled is missing or defined more than once"
[[ $TGT_T == bool ]] || die "delivery.alerts.enabled is not a boolean"

TGT_VAL=${doc:TGT_OFF:TGT_LEN}
case $TGT_VAL in
  true) exit 0 ;;
  false) ;;
  *) die "delivery.alerts.enabled has unexpected value" ;;
esac

end=$((TGT_OFF + TGT_LEN))
new=${doc:0:TGT_OFF}true${doc:end}
printf '%s' "$new" > "$file" || die "cannot write $file"
exit 0

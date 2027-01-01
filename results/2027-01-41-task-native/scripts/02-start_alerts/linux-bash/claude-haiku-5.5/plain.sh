#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Sets delivery.alerts.enabled from false to true in ROOT/monitor.toml.
# Validates the whole TOML document first; changes only the one value token.
export LC_ALL=C

D=$'\x1f'      # path separator (cannot occur in decoded keys)
E=$'\x1e'      # array-of-tables index separator
TAB=$'\t'
CR=$'\r'

RE_NUM='^[+-]?((0|[1-9][0-9_]*)(\.[0-9_]+)?([eE][+-]?[0-9_]+)?|inf|nan|0[xob][0-9A-Fa-f_]+)$'
RE_DATE='^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9:.]+([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$|^[0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]+)?)?$'

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

N=0
LI=0
CO=0
CURPREFIX=''
L=()
Lp=()
KCOMPS=()
tmp=''
trap 'if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi' EXIT
trap 'exit 1' INT TERM HUP

declare -A KVDEF=() DOTTED=() ISTAB=() ISARR=() ARRCUR=() ARRCNT=()
declare -A TYPE_OF=() VAL_OF=() LINE_OF=() COL_OF=()

# ---------- cursor helpers (operate on Lp[LI] at column CO) ----------

skip_ws() {
  local s=${Lp[$LI]} c
  while (( CO < ${#s} )); do
    c=${s:CO:1}
    if [[ $c == ' ' || $c == "$TAB" ]]; then (( CO += 1 )); else break; fi
  done
}

# skip whitespace, newlines and comments (only inside arrays)
skip_ws_nl() {
  local s c
  while :; do
    skip_ws
    s=${Lp[$LI]}
    if (( CO >= ${#s} )); then
      (( LI + 1 < N )) || return 0
      (( LI += 1 )); CO=0
    else
      c=${s:CO:1}
      if [[ $c == '#' ]]; then CO=${#s}; else return 0; fi
    fi
  done
}

check_eol() {
  local c
  skip_ws
  c=${Lp[$LI]:CO:1}
  if [[ -n $c && $c != '#' ]]; then die "unexpected text on line $((LI + 1))"; fi
  CO=${#Lp[$LI]}
}

# ---------- keys ----------

# Parses a dotted key at the cursor into KCOMPS (decoded components).
parse_key() {
  local s c out start e hex want cp fmt ch
  KCOMPS=()
  while :; do
    s=${Lp[$LI]}
    c=${s:CO:1}
    if [[ $c == '"' ]]; then
      (( CO += 1 ))
      out=''
      while :; do
        s=${Lp[$LI]}
        (( CO < ${#s} )) || die "unterminated quoted key on line $((LI + 1))"
        c=${s:CO:1}
        if [[ $c == '"' ]]; then (( CO += 1 )); break; fi
        if [[ $c == '\' ]]; then
          (( CO + 1 < ${#s} )) || die "bad escape in key"
          e=${s:CO+1:1}
          case $e in
            '\'|'"') out+=$e; (( CO += 2 )) ;;
            u|U)
              if [[ $e == u ]]; then want=4; else want=8; fi
              hex=${s:CO+2:want}
              (( ${#hex} == want )) && [[ $hex =~ ^[0-9A-Fa-f]+$ ]] || die "bad unicode escape in key"
              (( CO += 2 + want ))
              cp=$((16#$hex))
              (( cp >= 32 && cp < 127 )) || die "unsupported unicode escape in key"
              fmt=$(printf '\\%03o' "$cp")
              printf -v ch "$fmt"
              out+=$ch
              ;;
            *) die "unsupported escape in key" ;;
          esac
        else
          out+=$c
          (( CO += 1 ))
        fi
      done
    elif [[ $c == "'" ]]; then
      (( CO += 1 ))
      start=$CO
      while :; do
        s=${Lp[$LI]}
        (( CO < ${#s} )) || die "unterminated literal key on line $((LI + 1))"
        [[ ${s:CO:1} == "'" ]] && break
        (( CO += 1 ))
      done
      out=${s:start:CO-start}
      (( CO += 1 ))
    elif [[ $c == [A-Za-z0-9_-] ]]; then
      start=$CO
      while (( CO < ${#s} )) && [[ ${s:CO:1} == [A-Za-z0-9_-] ]]; do (( CO += 1 )); done
      out=${s:start:CO-start}
    else
      die "invalid key on line $((LI + 1))"
    fi
    [[ $out == *[[:cntrl:]]* ]] && die "control character in key"
    KCOMPS+=("$out")
    skip_ws
    if [[ ${Lp[$LI]:CO:1} == '.' ]]; then
      (( CO += 1 ))
      skip_ws
    else
      break
    fi
  done
}

# Registers a key/value path, rejecting duplicates and value/table conflicts.
define_kv() {
  local fp=$1 t=$2 p
  if [[ -n ${KVDEF[$fp]+x} || -n ${DOTTED[$fp]+x} || -n ${ISTAB[$fp]+x} ]]; then
    die "duplicate key"
  fi
  p=$fp
  while [[ $p == *"$D"* ]]; do
    p=${p%"$D"*}
    (( ${#p} > ${#CURPREFIX} )) || break
    [[ ${KVDEF[$p]-} == V ]] && die "key conflicts with a value"
    DOTTED[$p]=1
  done
  KVDEF[$fp]=$t
}

# ---------- values ----------

# parse_value FP REC  -- REC is "rec" (record scalars under FP) or "norec"
parse_value() {
  local fp=$1 rec=$2 s c q start tok t k sub
  s=${Lp[$LI]}
  c=${s:CO:1}
  case $c in
    '"'|"'")
      q=$c
      if [[ ${s:CO:3} == "$q$q$q" ]]; then
        (( CO += 3 ))
        while :; do
          s=${Lp[$LI]}
          if (( CO >= ${#s} )); then
            (( LI + 1 < N )) || die "unterminated multi-line string"
            (( LI += 1 )); CO=0
            continue
          fi
          c=${s:CO:1}
          if [[ $q == '"' && $c == '\' ]]; then
            (( CO += 2 ))
            continue
          fi
          if [[ ${s:CO:3} == "$q$q$q" ]]; then
            (( CO += 3 )); k=0
            while (( k < 2 )) && [[ ${s:CO:1} == "$q" ]]; do (( CO += 1, k += 1 )); done
            break
          fi
          (( CO += 1 ))
        done
      else
        (( CO += 1 ))
        while :; do
          s=${Lp[$LI]}
          (( CO < ${#s} )) || die "unterminated string on line $((LI + 1))"
          c=${s:CO:1}
          if [[ $q == '"' && $c == '\' ]]; then
            (( CO + 1 < ${#s} )) || die "bad escape in string"
            (( CO += 2 ))
          elif [[ $c == "$q" ]]; then
            (( CO += 1 )); break
          else
            (( CO += 1 ))
          fi
        done
      fi
      t=S
      ;;
    '[')
      (( CO += 1 ))
      while :; do
        skip_ws_nl
        c=${Lp[$LI]:CO:1}
        if [[ $c == ']' ]]; then (( CO += 1 )); break; fi
        [[ -n $c ]] || die "unterminated array"
        parse_value "" norec
        skip_ws_nl
        c=${Lp[$LI]:CO:1}
        if [[ $c == ',' ]]; then
          (( CO += 1 ))
        elif [[ $c == ']' ]]; then
          (( CO += 1 )); break
        else
          die "invalid array on line $((LI + 1))"
        fi
      done
      t=A
      ;;
    '{')
      (( CO += 1 ))
      skip_ws
      c=${Lp[$LI]:CO:1}
      if [[ $c == '}' ]]; then
        (( CO += 1 ))
      else
        while :; do
          parse_key
          sub=$fp
          for k in "${KCOMPS[@]}"; do sub+=$D$k; done
          skip_ws
          [[ ${Lp[$LI]:CO:1} == '=' ]] || die "expected = in inline table"
          (( CO += 1 ))
          skip_ws
          if [[ $rec == rec ]]; then
            c=${Lp[$LI]:CO:1}
            if [[ $c == '{' ]]; then define_kv "$sub" T; else define_kv "$sub" V; fi
          fi
          parse_value "$sub" "$rec"
          skip_ws
          c=${Lp[$LI]:CO:1}
          if [[ $c == ',' ]]; then
            (( CO += 1 ))
            skip_ws
          elif [[ $c == '}' ]]; then
            (( CO += 1 )); break
          else
            die "invalid inline table on line $((LI + 1))"
          fi
        done
      fi
      t=I
      ;;
    *)
      start=$CO
      while (( CO < ${#s} )); do
        c=${s:CO:1}
        case $c in ' '|"$TAB"|','|']'|'}'|'#') break ;; esac
        (( CO += 1 ))
      done
      tok=${s:start:CO-start}
      [[ -n $tok ]] || die "missing value on line $((LI + 1))"
      if [[ $tok == true || $tok == false ]]; then
        t=B
      elif [[ $tok =~ $RE_NUM || $tok =~ $RE_DATE ]]; then
        t=O
      else
        die "invalid value on line $((LI + 1))"
      fi
      ;;
  esac
  if [[ $rec == rec && -n $fp && $t != I ]]; then
    TYPE_OF[$fp]=$t
    VAL_OF[$fp]=$tok
    LINE_OF[$fp]=$LI
    COL_OF[$fp]=$start
  fi
}

# ---------- lines ----------

header_line() {
  local arr=0 raw res i n comp
  (( CO += 1 ))
  if [[ ${Lp[$LI]:CO:1} == '[' ]]; then arr=1; (( CO += 1 )); fi
  skip_ws
  parse_key
  skip_ws
  [[ ${Lp[$LI]:CO:1} == ']' ]] || die "invalid table header on line $((LI + 1))"
  (( CO += 1 ))
  if (( arr )); then
    [[ ${Lp[$LI]:CO:1} == ']' ]] || die "invalid array table header on line $((LI + 1))"
    (( CO += 1 ))
  fi
  n=${#KCOMPS[@]}
  raw=''
  res=''
  for (( i = 0; i < n; i++ )); do
    comp=${KCOMPS[i]}
    raw+=$D$comp
    res+=$D$comp
    if (( i < n - 1 )) && [[ -n ${ISARR[$raw]+x} ]]; then
      res+=$E${ARRCUR[$raw]}
    fi
  done
  if (( arr )); then
    [[ -z ${ISTAB[$res]+x} && -z ${KVDEF[$res]+x} && -z ${DOTTED[$res]+x} ]] \
      || die "array of tables conflicts with an existing table or value"
    ISARR[$raw]=1
    ARRCNT[$raw]=$(( ${ARRCNT[$raw]:-0} + 1 ))
    ARRCUR[$raw]=${ARRCNT[$raw]}
    res+=$E${ARRCUR[$raw]}
  else
    [[ -z ${ISARR[$raw]+x} ]] || die "table conflicts with an array of tables"
    [[ -z ${ISTAB[$res]+x} && -z ${KVDEF[$res]+x} && -z ${DOTTED[$res]+x} ]] \
      || die "duplicate table"
    ISTAB[$res]=1
  fi
  CURPREFIX=$res
  check_eol
}

kv_line() {
  local fp k c
  parse_key
  fp=$CURPREFIX
  for k in "${KCOMPS[@]}"; do fp+=$D$k; done
  skip_ws
  [[ ${Lp[$LI]:CO:1} == '=' ]] || die "expected = on line $((LI + 1))"
  (( CO += 1 ))
  skip_ws
  c=${Lp[$LI]:CO:1}
  if [[ $c == '{' ]]; then define_kv "$fp" T; else define_kv "$fp" V; fi
  parse_value "$fp" rec
  check_eol
}

# ================= main =================

[[ $# -ge 1 ]] || die "usage: solution.sh ROOT [ARGS...]"
root=$1
file=$root/monitor.toml

[[ ! -L $root ]] || die "ROOT is a link"
[[ -d $root ]] || die "ROOT is not a directory"
[[ ! -L $file ]] || die "monitor.toml is a link"
[[ -f $file ]] || die "monitor.toml is missing"
[[ -r $file && -w $file ]] || die "monitor.toml is not readable and writable"

iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 || die "monitor.toml is not valid UTF-8"
tr -d '\000' < "$file" | cmp -s -- - "$file" || die "monitor.toml contains NUL bytes"

raw=$(cat -- "$file" && printf x) || die "cannot read monitor.toml"
raw=${raw%x}

# split into lines, keeping the unterminated tail as the last element
L=()
rest=$raw
while [[ $rest == *$'\n'* ]]; do
  L+=("${rest%%$'\n'*}")
  rest=${rest#*$'\n'}
done
L+=("$rest")
N=${#L[@]}

Lp=()
for (( i = 0; i < N; i++ )); do
  Lp[i]=${L[i]%"$CR"}
  t=${Lp[i]//"$TAB"/}
  [[ $t == *[[:cntrl:]]* ]] && die "control character on line $((i + 1))"
done

LI=0
while (( LI < N )); do
  CO=0
  skip_ws
  s=${Lp[$LI]}
  c=${s:CO:1}
  if [[ -z $c || $c == '#' ]]; then
    :
  elif [[ $c == '[' ]]; then
    header_line
  else
    kv_line
  fi
  (( LI += 1 ))
done

TARGET=$D"delivery"$D"alerts"$D"enabled"
[[ -n ${TYPE_OF[$TARGET]+x} ]] || die "missing field delivery.alerts.enabled"
[[ ${TYPE_OF[$TARGET]} == B ]] || die "delivery.alerts.enabled is not a boolean"
[[ ${VAL_OF[$TARGET]} == false ]] || die "delivery.alerts.enabled is already true"

li=${LINE_OF[$TARGET]}
col=${COL_OF[$TARGET]}
p=${L[li]%"$CR"}
cr=${L[li]#"$p"}
L[li]="${p:0:col}true${p:col+5}$cr"

out=''
for (( i = 0; i < N; i++ )); do
  out+=${L[i]}
  if (( i < N - 1 )); then out+=$'\n'; fi
done

tmp=$(mktemp -- "$root/.monitor.toml.XXXXXX") || die "cannot create temporary file"
printf '%s' "$out" > "$tmp" || die "cannot write temporary file"
chmod --reference="$file" -- "$tmp" || die "cannot copy permissions"
mv -f -- "$tmp" "$file" || die "cannot replace monitor.toml"
tmp=''
exit 0

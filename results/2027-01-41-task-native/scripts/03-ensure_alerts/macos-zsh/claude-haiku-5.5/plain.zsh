#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Sets delivery.alerts.enabled to true in ROOT/monitor.toml.
# The file is fully parsed and validated before any byte is written.
# Only the single 'false' token is replaced; all other bytes are preserved.

emulate -L zsh
export LC_ALL=C

typeset -gi P=1 N=0 ZC=0
typeset -g -a C
typeset -g D="" S="" E="" U8="" VT="" BASE=""
typeset -ga KEYS
typeset -gA T_TYPE T_TAB T_AOTN T_OFF

typeset -g RE_HEX='^[0-9A-Fa-f]+$'
typeset -g RE_INT='^[+-]?(0|[1-9](_?[0-9])*)$'
typeset -g RE_XINT='^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$'
typeset -g RE_OINT='^0o[0-7](_?[0-7])*$'
typeset -g RE_BINT='^0b[01](_?[01])*$'
typeset -g RE_FLT='^[+-]?(0|[1-9](_?[0-9])*)((\.[0-9](_?[0-9])*)([eE][+-]?[0-9](_?[0-9])*)?|[eE][+-]?[0-9](_?[0-9])*)$'
typeset -g RE_SPEC='^[+-]?(inf|nan)$'
typeset -g RE_DT='^[0-9]{4}-[0-9]{2}-[0-9]{2}([Tt ][0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]+)?)?([Zz]|[+-][0-9]{2}:[0-9]{2})?)?$'
typeset -g RE_TM='^[0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]+)?)?$'

fail() { print -u2 -- "solution.zsh: error: $*"; exit 1 }

# Encode one key segment unambiguously: <byte-length>:<bytes>
enc() { E="${#1}:$1" }

# Encode code point $1 as UTF-8 into U8 (no subprocesses).
utf8() {
  local cp=$1 x o fmt=""
  local -a b
  if (( cp < 0x80 )); then
    b=($cp)
  elif (( cp < 0x800 )); then
    b=($(( 0xC0 | (cp >> 6) )) $(( 0x80 | (cp & 0x3F) )))
  elif (( cp < 0x10000 )); then
    b=($(( 0xE0 | (cp >> 12) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) )))
  else
    b=($(( 0xF0 | (cp >> 18) )) $(( 0x80 | ((cp >> 12) & 0x3F) )) $(( 0x80 | ((cp >> 6) & 0x3F) )) $(( 0x80 | (cp & 0x3F) )))
  fi
  for x in $b; do printf -v o '\\%03o' $x; fmt+=$o; done
  printf -v U8 "$fmt"
}

skip_sp() {
  while (( P <= N )) && [[ ${C[P]} == (' '|$'\t') ]]; do (( P++ )); done
}

skip_comment() {
  while (( P <= N )); do
    [[ ${C[P]} == ($'\n'|$'\r') ]] && return 0
    (( P++ ))
  done
}

# Whitespace and newlines only (no comments), used for line-ending backslashes.
skip_wsnl() {
  while (( P <= N )); do
    if [[ ${C[P]} == (' '|$'\t'|$'\n') ]]; then (( P++ ))
    elif [[ ${C[P]} == $'\r' && ${C[P+1]} == $'\n' ]]; then (( P += 2 ))
    else break; fi
  done
}

# Whitespace, newlines and comments, used inside arrays.
skip_nl() {
  while (( P <= N )); do
    if [[ ${C[P]} == (' '|$'\t'|$'\n') ]]; then (( P++ ))
    elif [[ ${C[P]} == $'\r' && ${C[P+1]} == $'\n' ]]; then (( P += 2 ))
    elif [[ ${C[P]} == '#' ]]; then skip_comment
    else break; fi
  done
}

# End of a statement: optional comment, then LF / CRLF / EOF.
stmt_end() {
  skip_sp
  [[ ${C[P]} == '#' ]] && skip_comment
  (( P > N )) && return 0
  if [[ ${C[P]} == $'\n' ]]; then (( P++ )); return 0; fi
  if [[ ${C[P]} == $'\r' && ${C[P+1]} == $'\n' ]]; then (( P += 2 )); return 0; fi
  fail "unexpected character at byte $P"
}

# Escape sequence; P is at the backslash. Appends decoded text to S if $1 is 1.
do_esc() {
  local dec=$1 n=${C[P+1]} h cp len
  case $n in
    b) (( dec )) && S+=$'\b'; (( P += 2 )) ;;
    t) (( dec )) && S+=$'\t'; (( P += 2 )) ;;
    n) (( dec )) && S+=$'\n'; (( P += 2 )) ;;
    f) (( dec )) && S+=$'\f'; (( P += 2 )) ;;
    r) (( dec )) && S+=$'\r'; (( P += 2 )) ;;
    '"') (( dec )) && S+='"'; (( P += 2 )) ;;
    \\) (( dec )) && S+='\'; (( P += 2 )) ;;
    u|U)
      len=4; [[ $n == U ]] && len=8
      h=${(j::)C[P+2,P+1+len]}
      [[ ${#h} -eq $len && $h =~ $RE_HEX ]] || fail "invalid unicode escape at byte $P"
      cp=$(( 16#$h ))
      if (( cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) )); then
        fail "invalid unicode scalar at byte $P"
      fi
      if (( dec )); then
        (( cp == 0 )) && fail "NUL character not supported in names"
        utf8 $cp; S+=$U8
      fi
      (( P += 2 + len ))
      ;;
    *) fail "invalid escape at byte $P" ;;
  esac
}

# Multi-line string; P is at the first of three delimiters.
parse_ml() {
  local q=$1 esc=0 run ch j
  [[ $q == '"' ]] && esc=1
  (( P += 3 ))
  if [[ ${C[P]} == $'\n' ]]; then (( P++ ))
  elif [[ ${C[P]} == $'\r' && ${C[P+1]} == $'\n' ]]; then (( P += 2 )); fi
  while true; do
    (( P > N )) && fail "unterminated multi-line string"
    ch=${C[P]}
    if [[ $ch == "$q" ]]; then
      run=0
      while [[ ${C[P+run]} == "$q" ]]; do (( run++ )); done
      if (( run >= 3 )); then
        (( run > 5 )) && fail "invalid multi-line string delimiter at byte $P"
        (( P += run ))
        return 0
      fi
      (( P += run ))
    elif (( esc )) && [[ $ch == \\ ]]; then
      if [[ ${C[P+1]} == (' '|$'\t'|$'\n'|$'\r') ]]; then
        j=$(( P + 1 ))
        while [[ ${C[j]} == (' '|$'\t') ]]; do (( j++ )); done
        [[ ${C[j]} == $'\n' || ${(j::)C[j,j+1]} == $'\r\n' ]] || fail "invalid escape at byte $P"
        P=$j
        skip_wsnl
      else
        do_esc 0
      fi
    else
      (( P++ ))
    fi
  done
}

# Quoted string. $1 = decode flag, $2 = allow multi-line form.
parse_quoted() {
  local dec=$1 ml=$2 q ch
  q=${C[P]}
  if (( ml )) && [[ ${(j::)C[P,P+2]} == "$q$q$q" ]]; then
    parse_ml "$q"
    return 0
  fi
  S=""
  (( P++ ))
  while true; do
    (( P > N )) && fail "unterminated string"
    ch=${C[P]}
    if [[ $ch == "$q" ]]; then (( P++ )); return 0; fi
    if [[ $ch == ($'\n'|$'\r') ]]; then fail "newline in single-line string at byte $P"; fi
    if [[ $q == '"' && $ch == \\ ]]; then
      do_esc $dec
      continue
    fi
    (( dec )) && S+=$ch
    (( P++ ))
  done
}

# Parse a key (possibly dotted) into KEYS (decoded segments).
parse_key() {
  local seg t
  KEYS=()
  while true; do
    skip_sp
    if [[ ${C[P]} == ('"'|"'") ]]; then
      parse_quoted 1 0
      seg=$S
    else
      t=""
      while (( P <= N )) && [[ ${C[P]} == [A-Za-z0-9_-] ]]; do
        t+=${C[P]}; (( P++ ))
      done
      [[ -n $t ]] || fail "expected key at byte $P"
      seg=$t
    fi
    KEYS+=("$seg")
    skip_sp
    if [[ ${C[P]} == '.' ]]; then (( P++ )); continue; fi
    break
  done
}

parse_array() {
  (( P++ ))
  while true; do
    skip_nl
    (( P > N )) && fail "unterminated array"
    if [[ ${C[P]} == ']' ]]; then (( P++ )); return 0; fi
    (( ZC++ ))
    parse_value "Z${ZC}Z"
    skip_nl
    if [[ ${C[P]} == ',' ]]; then (( P++ )); continue; fi
    if [[ ${C[P]} == ']' ]]; then (( P++ )); return 0; fi
    fail "expected , or ] in array at byte $P"
  done
}

# Inline table; registers its keys under encoded base $1.
parse_inline() {
  local ep=$1
  (( P++ ))
  T_TYPE[$ep]=inline
  skip_sp
  if [[ ${C[P]} == '}' ]]; then (( P++ )); return 0; fi
  while true; do
    parse_keyval "$ep"
    skip_sp
    case ${C[P]} in
      ',') (( P++ )); skip_sp ;;
      '}') (( P++ )); return 0 ;;
      *) fail "expected , or } in inline table at byte $P" ;;
    esac
  done
}

# Sets VT: string | array | inline | other | bool:true | bool:false
parse_value() {
  local ep=$1 ch t
  ch=${C[P]}
  case $ch in
    '"'|"'") parse_quoted 0 1; VT=string ;;
    '[') parse_array; VT=array ;;
    '{') parse_inline "$ep"; VT=inline ;;
    *)
      t=""
      while (( P <= N )); do
        ch=${C[P]}
        if [[ $ch == [A-Za-z0-9_:.+-] ]]; then
          t+=$ch; (( P++ ))
        elif [[ $ch == ' ' && $t == [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] && ${C[P+1]} == [0-9] ]]; then
          t+=' '; (( P++ ))
        else
          break
        fi
      done
      [[ -n $t ]] || fail "expected a value at byte $P"
      if [[ $t == true || $t == false ]]; then
        VT="bool:$t"
      elif [[ $t =~ $RE_INT || $t =~ $RE_XINT || $t =~ $RE_OINT || $t =~ $RE_BINT \
           || $t =~ $RE_FLT || $t =~ $RE_SPEC || $t =~ $RE_DT || $t =~ $RE_TM ]]; then
        VT=other
      else
        fail "invalid value '$t'"
      fi
      ;;
  esac
}

# key = value; base is the encoded path of the enclosing table.
parse_keyval() {
  local base=$1 acc i n off
  parse_key
  n=${#KEYS}
  acc=$base
  for (( i=1; i<=n; i++ )); do
    enc "${KEYS[i]}"
    acc+=$E
    if (( i < n )); then
      [[ -z ${T_TYPE[$acc]} ]] || fail "key path conflicts with a value"
      [[ -z ${T_TAB[$acc]} ]] && T_TAB[$acc]=dotted
    fi
  done
  [[ -z ${T_TYPE[$acc]} && -z ${T_TAB[$acc]} ]] || fail "duplicate key"
  skip_sp
  [[ ${C[P]} == '=' ]] || fail "expected = at byte $P"
  (( P++ ))
  skip_sp
  off=$P
  parse_value "$acc"
  T_TYPE[$acc]=$VT
  T_OFF[$acc]=$off
}

# Table or array-of-tables header; sets BASE.
parse_header() {
  local aot=0 ph="" full="" cand seg i n
  if [[ ${C[P+1]} == '[' ]]; then aot=1; (( P += 2 )); else (( P++ )); fi
  skip_sp
  parse_key
  skip_sp
  if (( aot )); then
    [[ ${C[P]} == ']' && ${C[P+1]} == ']' ]] || fail "expected ]] at byte $P"
    (( P += 2 ))
  else
    [[ ${C[P]} == ']' ]] || fail "expected ] at byte $P"
    (( P++ ))
  fi
  n=${#KEYS}
  for (( i=1; i<=n; i++ )); do
    enc "${KEYS[i]}"
    seg=$E
    if (( i < n )); then
      cand=$ph$seg
      if [[ ${T_TYPE[$cand]} == aot ]]; then
        ph="$cand@${T_AOTN[$cand]}@"
      else
        [[ -z ${T_TYPE[$cand]} ]] || fail "table conflicts with a value"
        [[ -z ${T_TAB[$cand]} ]] && T_TAB[$cand]=implicit
        ph=$cand
      fi
    else
      full=$ph$seg
    fi
  done
  if (( aot )); then
    if [[ -n ${T_TYPE[$full]} ]]; then
      [[ ${T_TYPE[$full]} == aot ]] || fail "array of tables conflicts with a value"
    else
      [[ -z ${T_TAB[$full]} ]] || fail "table redefined as array of tables"
      T_TYPE[$full]=aot
      T_AOTN[$full]=0
    fi
    T_AOTN[$full]=$(( T_AOTN[$full] + 1 ))
    BASE="$full@${T_AOTN[$full]}@"
    T_TAB[$BASE]=header
  else
    [[ -z ${T_TYPE[$full]} ]] || fail "table conflicts with a value"
    [[ -z ${T_TAB[$full]} || ${T_TAB[$full]} == implicit ]] || fail "duplicate table header"
    T_TAB[$full]=header
    BASE=$full
  fi
}

main() {
  (( $# >= 1 )) || fail "usage: solution.zsh ROOT"
  local root=$1 f ch out off tv t1 t2 t3
  [[ -n $root ]] || fail "empty ROOT"
  [[ -d $root && ! -L $root ]] || fail "ROOT is not a directory: $root"
  f=$root/monitor.toml
  [[ -f $f && ! -L $f ]] || fail "missing or non-regular file: $f"
  [[ -r $f && -w $f ]] || fail "file not readable and writable: $f"

  iconv -f UTF-8 -t UTF-8 < "$f" >/dev/null 2>&1 || fail "file is not valid UTF-8"
  tr -d '\000' < "$f" | cmp -s - "$f" || fail "file contains NUL bytes"

  D=$(cat -- "$f" && printf x) || fail "cannot read $f"
  D=${D%x}
  N=${#D}
  C=("${(@s::)D}")

  E=${D//$'\r\n'/}
  [[ $E == *$'\r'* ]] && fail "bare carriage return"
  E=${E//$'\n'/}
  E=${E//$'\t'/}
  [[ $E == *[[:cntrl:]]* ]] && fail "control character in file"

  P=1
  BASE=""
  while (( P <= N )); do
    ch=${C[P]}
    case $ch in
      ' '|$'\t'|$'\n') (( P++ )) ;;
      $'\r') [[ ${C[P+1]} == $'\n' ]] || fail "bare carriage return"; (( P += 2 )) ;;
      '#') skip_comment ;;
      '[') parse_header; stmt_end ;;
      *) parse_keyval "$BASE"; stmt_end ;;
    esac
  done

  enc delivery; t1=$E
  enc alerts; t2=$t1$E
  enc enabled; t3=$t2$E
  case ${T_TYPE[$t1]} in ''|inline) ;; *) fail "delivery is not a table" ;; esac
  case ${T_TYPE[$t2]} in ''|inline) ;; *) fail "delivery.alerts is not a table" ;; esac

  tv=${T_TYPE[$t3]}
  [[ -n $tv ]] || fail "missing field delivery.alerts.enabled"
  case $tv in
    bool:true) exit 0 ;;
    bool:false) ;;
    *) fail "delivery.alerts.enabled is not a boolean" ;;
  esac

  off=${T_OFF[$t3]}
  [[ ${(j::)C[off,off+4]} == false ]] || fail "internal offset mismatch"
  out="${(j::)C[1,off-1]}true${(j::)C[off+5,N]}"
  printf '%s' "$out" >| "$f" || fail "write failed: $f"
  exit 0
}

main "$@"

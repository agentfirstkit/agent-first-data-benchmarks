#!/bin/zsh -f
# solution.zsh ROOT
#
# Sets the boolean at /sync/enabled to true in ROOT/settings.json.
#  - The file must be a regular, non-link file containing strict JSON (UTF-8,
#    single top-level object, no duplicate keys) with /sync an object and
#    /sync/enabled a boolean. Keys are compared after JSON unescaping.
#  - If the value is already true the file is left untouched (exit 0).
#  - If it is false only those five bytes are replaced; every other byte,
#    including the original spelling of keys, is preserved.
#  - Everything is validated before anything is written. Exit 0 on success,
#    1 on any invalid input. No temporary files are left behind.

export LC_ALL=C

typeset -g S=""
typeset -gi P=1 N=0
typeset -g V_T=""
typeset -gi SYNC_S=0 SYNC_E=0 EN_S=0 EN_E=0
typeset -g SYNC_T="" EN_T=""
typeset -g TMP=""
typeset -g REPLY=""

fail() {
  print -u2 -- "solution.zsh: error: $*"
  exit 1
}

cleanup() {
  if [[ -n $TMP && -e $TMP ]]; then
    rm -f -- "$TMP"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

skip_ws() {
  local c
  while (( P <= N )); do
    c=${S[P]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( P++ )) ;;
      *) break ;;
    esac
  done
}

# Encode code point $1 as UTF-8 (or a marker token for control characters)
# into REPLY. Control characters are never raw in JSON strings, so their
# marker cannot collide with real text.
enc_cp() {
  local -i c=$1
  local -a b
  local fmt="" x h
  if (( c < 0x20 )); then
    printf -v h '%04x' $c
    REPLY=$'\x02'"$h"$'\x03'
    return 0
  fi
  if (( c < 0x80 )); then
    b=($c)
  elif (( c < 0x800 )); then
    b=($(( 0xC0 | (c >> 6) )) $(( 0x80 | (c & 0x3F) )))
  elif (( c < 0x10000 )); then
    b=($(( 0xE0 | (c >> 12) )) $(( 0x80 | ((c >> 6) & 0x3F) )) $(( 0x80 | (c & 0x3F) )))
  else
    b=($(( 0xF0 | (c >> 18) )) $(( 0x80 | ((c >> 12) & 0x3F) )) $(( 0x80 | ((c >> 6) & 0x3F) )) $(( 0x80 | (c & 0x3F) )))
  fi
  for x in $b; do
    printf -v h '\\x%02x' $x
    fmt+=$h
  done
  printf -v REPLY "$fmt"
}

hex4_ok() {
  [[ $1 == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]]
}

# Parse a JSON string at P; decoded (canonical) key text in REPLY.
parse_string() {
  local c h lo out="" cp
  [[ ${S[P]} == '"' ]] || fail "expected string at byte $P"
  (( P++ ))
  while :; do
    (( P <= N )) || fail "unterminated string"
    c=${S[P]}
    if [[ $c == '"' ]]; then
      (( P++ ))
      break
    fi
    if [[ $c == '\' ]]; then
      (( P++ ))
      (( P <= N )) || fail "unterminated escape"
      c=${S[P]}
      case $c in
        '"') out+='"' ;;
        '\') out+='\' ;;
        /) out+='/' ;;
        b) enc_cp 8; out+=$REPLY ;;
        f) enc_cp 12; out+=$REPLY ;;
        n) enc_cp 10; out+=$REPLY ;;
        r) enc_cp 13; out+=$REPLY ;;
        t) enc_cp 9; out+=$REPLY ;;
        u)
          (( P + 4 <= N )) || fail "bad \\u escape at byte $P"
          h=${S[P+1,P+4]}
          hex4_ok "$h" || fail "bad \\u escape at byte $P"
          cp=$(( 16#$h ))
          (( P += 4 ))
          if (( cp >= 0xD800 && cp < 0xDC00 )) && (( P + 6 <= N )) \
             && [[ ${S[P+1,P+2]} == '\u' ]]; then
            lo=${S[P+3,P+6]}
            if hex4_ok "$lo"; then
              local -i lc=$(( 16#$lo ))
              if (( lc >= 0xDC00 && lc < 0xE000 )); then
                cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lc - 0xDC00) ))
                (( P += 6 ))
              fi
            fi
          fi
          enc_cp $cp
          out+=$REPLY
          ;;
        *) fail "bad escape at byte $P" ;;
      esac
      (( P++ ))
      continue
    fi
    if [[ $c == [[:cntrl:]] && $c != $'\x7f' ]]; then
      fail "control character in string at byte $P"
    fi
    out+=$c
    (( P++ ))
  done
  REPLY=$out
}

parse_lit() {
  local w=$1
  local -i L=${#1}
  [[ ${S[P,P+L-1]} == "$w" ]] || fail "invalid literal at byte $P"
  (( P += L ))
}

parse_number() {
  local c
  if [[ ${S[P]} == '-' ]]; then
    (( P++ ))
  fi
  c=${S[P]}
  if [[ $c == 0 ]]; then
    (( P++ ))
  elif [[ $c == [1-9] ]]; then
    (( P++ ))
    while [[ ${S[P]} == [0-9] ]]; do (( P++ )); done
  else
    fail "invalid number at byte $P"
  fi
  if [[ ${S[P]} == '.' ]]; then
    (( P++ ))
    [[ ${S[P]} == [0-9] ]] || fail "invalid number at byte $P"
    while [[ ${S[P]} == [0-9] ]]; do (( P++ )); done
  fi
  if [[ ${S[P]} == [eE] ]]; then
    (( P++ ))
    if [[ ${S[P]} == [+-] ]]; then
      (( P++ ))
    fi
    [[ ${S[P]} == [0-9] ]] || fail "invalid number at byte $P"
    while [[ ${S[P]} == [0-9] ]]; do (( P++ )); done
  fi
}

parse_value() {
  local ctx=$1 c
  local -i st
  skip_ws
  (( P <= N )) || fail "unexpected end of input"
  st=$P
  c=${S[P]}
  case $c in
    '{') parse_object "$ctx"; V_T=object ;;
    '[') parse_array; V_T=array ;;
    '"') parse_string; V_T=string ;;
    t) parse_lit true; V_T=true ;;
    f) parse_lit false; V_T=false ;;
    n) parse_lit null; V_T=null ;;
    '-'|[0-9]) parse_number; V_T=number ;;
    *) fail "unexpected character at byte $P" ;;
  esac
  case $ctx in
    sync) SYNC_S=$st; SYNC_E=$(( P - 1 )); SYNC_T=$V_T ;;
    enabled) EN_S=$st; EN_E=$(( P - 1 )); EN_T=$V_T ;;
  esac
}

parse_array() {
  local c
  (( P++ ))
  skip_ws
  if [[ ${S[P]} == ']' ]]; then
    (( P++ ))
    return 0
  fi
  while :; do
    parse_value other
    skip_ws
    c=${S[P]}
    if [[ $c == ',' ]]; then
      (( P++ ))
    elif [[ $c == ']' ]]; then
      (( P++ ))
      return 0
    else
      fail "expected , or ] at byte $P"
    fi
  done
}

parse_object() {
  local ctx=$1 name child c
  local -a names
  local -aU uniq
  (( P++ ))
  skip_ws
  if [[ ${S[P]} == '}' ]]; then
    (( P++ ))
    return 0
  fi
  while :; do
    skip_ws
    parse_string
    name=$REPLY
    names+=("$name")
    skip_ws
    [[ ${S[P]} == ':' ]] || fail "expected : at byte $P"
    (( P++ ))
    child=other
    if [[ $ctx == root && $name == sync ]]; then
      child=sync
    elif [[ $ctx == sync && $name == enabled ]]; then
      child=enabled
    fi
    parse_value "$child"
    skip_ws
    c=${S[P]}
    if [[ $c == ',' ]]; then
      (( P++ ))
    elif [[ $c == '}' ]]; then
      (( P++ ))
      break
    else
      fail "expected , or } at byte $P"
    fi
  done
  uniq=("${names[@]}")
  (( ${#uniq} == ${#names} )) || fail "duplicate key in object"
}

# Read and strictly parse the JSON file $1 into the parser globals.
load_json() {
  local f=$1
  LC_ALL=C tr -d '\000' < "$f" | cmp -s - "$f" || fail "file contains NUL bytes"
  iconv -f UTF-8 -t UTF-8 < "$f" > /dev/null 2>&1 || fail "file is not valid UTF-8"
  S=$(cat -- "$f" && printf x) || fail "cannot read $f"
  S=${S%x}
  N=${#S}
  P=1
  SYNC_S=0; SYNC_E=0; EN_S=0; EN_E=0
  SYNC_T=""; EN_T=""
  parse_value root
  [[ $V_T == object ]] || fail "top-level JSON value is not an object"
  skip_ws
  (( P > N )) || fail "trailing data after JSON value"
}

main() {
  (( $# == 1 )) || fail "usage: solution.zsh ROOT"
  local root=$1 f
  [[ -n $root ]] || fail "ROOT is empty"
  [[ -d $root && ! -L $root ]] || fail "ROOT is not a real directory"
  [[ -r $root && -w $root && -x $root ]] || fail "ROOT is not accessible"
  f=$root/settings.json
  [[ -f $f && ! -L $f ]] || fail "settings.json is missing or not a regular file"
  [[ -r $f && -w $f ]] || fail "settings.json is not readable and writable"

  load_json "$f"
  (( SYNC_S > 0 )) || fail "/sync is missing"
  [[ $SYNC_T == object ]] || fail "/sync is not an object"
  (( EN_S > 0 )) || fail "/sync/enabled is missing"
  case $EN_T in
    true) return 0 ;;
    false) ;;
    *) fail "/sync/enabled is not a boolean" ;;
  esac

  local -i head_n=$(( EN_S - 1 )) tail_from=$(( EN_E + 1 ))
  TMP=$(mktemp "$root/.settings.json.XXXXXX") || fail "cannot create temporary file"
  head -c $head_n -- "$f" > "$TMP" || fail "cannot write temporary file"
  printf '%s' true >> "$TMP" || fail "cannot write temporary file"
  tail -c +$tail_from -- "$f" >> "$TMP" || fail "cannot write temporary file"

  # Re-validate the candidate before touching the original.
  load_json "$TMP"
  [[ $SYNC_T == object && $EN_T == true ]] || fail "internal check failed"

  cat -- "$TMP" > "$f" || fail "cannot update settings.json"
  rm -f -- "$TMP"
  TMP=""
  return 0
}

main "$@"

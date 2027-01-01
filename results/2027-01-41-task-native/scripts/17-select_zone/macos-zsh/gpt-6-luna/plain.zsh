#!/bin/zsh
emulate -L zsh
setopt LOCAL_OPTIONS
export LC_ALL=C

fail() { exit 1; }

# JSON parser state: J is the complete input, indexed bytewise under LC_ALL=C.
J=''
N=0
I=1
BAD=0
DEPTH=0
STR_TEXT=''
STR_ASCII=1
UCP=0
DOC=''
ROOT_TYPE=''
PROFILE_FOUND=0
PROFILE_TYPE=''
PROFILE_TEXT=''
PROFILE_ASCII=0
NETWORK_FOUND=0
NETWORK_TYPE=''
ZONE_FOUND=0
ZONE_TYPE=''
ZONE_TEXT=''
ZONE_ASCII=0
ZONE_START=0
ZONE_END=0

skip_ws() {
  local c
  while (( I <= N )); do
    c=${J[$I]}
    case "$c" in
      ' '|$'\t'|$'\r'|$'\n') (( I++ )) ;;
      *) break ;;
    esac
  done
}

parse_utf8() {
  local c b first len min k cont
  c=${J[$I]}
  printf -v first '%d' "'$c"
  if (( first >= 194 && first <= 223 )); then
    len=2; min=128; UCP=$(( first & 31 ))
  elif (( first >= 224 && first <= 239 )); then
    len=3; min=2048; UCP=$(( first & 15 ))
  elif (( first >= 240 && first <= 244 )); then
    len=4; min=65536; UCP=$(( first & 7 ))
  else
    BAD=1; return
  fi
  (( I++ ))
  for (( k=2; k<=len; k++ )); do
    (( I <= N )) || { BAD=1; return; }
    c=${J[$I]}
    printf -v b '%d' "'$c"
    if (( b < 128 || b > 191 )); then BAD=1; return; fi
    UCP=$(( (UCP << 6) | (b & 63) ))
    (( I++ ))
  done
  if (( UCP < min || UCP > 1114111 || (UCP >= 55296 && UCP <= 57343) )); then BAD=1; fi
}

hex_value() {
  case "$1" in
    0) DIGIT=0 ;; 1) DIGIT=1 ;; 2) DIGIT=2 ;; 3) DIGIT=3 ;; 4) DIGIT=4 ;; 5) DIGIT=5 ;; 6) DIGIT=6 ;; 7) DIGIT=7 ;; 8) DIGIT=8 ;; 9) DIGIT=9 ;;
    a|A) DIGIT=10 ;; b|B) DIGIT=11 ;; c|C) DIGIT=12 ;; d|D) DIGIT=13 ;; e|E) DIGIT=14 ;; f|F) DIGIT=15 ;;
    *) BAD=1 ;;
  esac
}

parse_string() {
  local c b cp k h x decoded
  STR_TEXT=''
  STR_ASCII=1
  [[ ${J[$I]} == '"' ]] || { BAD=1; return; }
  (( I++ ))
  while (( I <= N )); do
    c=${J[$I]}
    if [[ $c == '"' ]]; then
      (( I++ ))
      return
    elif [[ $c == $'\\' ]]; then
      (( I++ ))
      (( I <= N )) || { BAD=1; return; }
      c=${J[$I]}
      (( I++ ))
      case "$c" in
        '"') decoded='"' ;;
        $'\\') decoded=$'\\' ;;
        '/') decoded='/' ;;
        b|f|n|r|t) STR_ASCII=0; continue ;;
        u)
          (( I + 3 <= N )) || { BAD=1; return; }
          cp=0
          for (( k=0; k<4; k++ )); do
            x=${J[$((I+k))]}
            hex_value "$x"
            (( BAD )) && return
            cp=$(( cp * 16 + DIGIT ))
          done
          (( I += 4 ))
          if (( cp >= 55296 && cp <= 56319 )); then
            if [[ ${J[$I]} != $'\\' || ${J[$((I+1))]} != u ]]; then BAD=1; return; fi
            (( I += 2 ))
            (( I + 3 <= N )) || { BAD=1; return; }
            h=0
            for (( k=0; k<4; k++ )); do
              x=${J[$((I+k))]}
              hex_value "$x"
              (( BAD )) && return
              h=$(( h * 16 + DIGIT ))
            done
            (( I += 4 ))
            if (( h < 56320 || h > 57343 )); then BAD=1; return; fi
            cp=$(( 65536 + ((cp - 55296) << 10) + h - 56320 ))
          elif (( cp >= 56320 && cp <= 57343 )); then
            BAD=1; return
          fi
          if (( cp <= 127 )); then
            if (( cp < 32 )); then STR_ASCII=0; continue; fi
            printf -v h '%02x' "$cp"
            printf -v decoded '%b' "\\x$h"
          else
            STR_ASCII=0
            continue
          fi
          ;;
        *) BAD=1; return ;;
      esac
      STR_TEXT+=$decoded
    else
      printf -v b '%d' "'$c"
      if (( b < 32 )); then BAD=1; return; fi
      if (( b < 128 )); then
        STR_TEXT+=$c
        (( I++ ))
      else
        parse_utf8
        (( BAD )) && return
        STR_ASCII=0
      fi
    fi
  done
  BAD=1
}

parse_number() {
  local c
  if [[ ${J[$I]} == '-' ]]; then (( I++ )); fi
  (( I <= N )) || { BAD=1; return; }
  c=${J[$I]}
  if [[ $c == '0' ]]; then
    (( I++ ))
  elif [[ $c == [1-9] ]]; then
    while (( I <= N )) && [[ ${J[$I]} == [0-9] ]]; do (( I++ )); done
  else
    BAD=1; return
  fi
  if [[ ${J[$I]} == '.' ]]; then
    (( I++ ))
    if (( I > N )) || [[ ${J[$I]} != [0-9] ]]; then BAD=1; return; fi
    while (( I <= N )) && [[ ${J[$I]} == [0-9] ]]; do (( I++ )); done
  fi
  if [[ ${J[$I]} == [eE] ]]; then
    (( I++ ))
    if [[ ${J[$I]} == [+\-] ]]; then (( I++ )); fi
    if (( I > N )) || [[ ${J[$I]} != [0-9] ]]; then BAD=1; return; fi
    while (( I <= N )) && [[ ${J[$I]} == [0-9] ]]; do (( I++ )); done
  fi
}

parse_value() {
  local tag="$1" c typ key child literal ch
  (( DEPTH++ ))
  if (( DEPTH > 4096 )) || (( I > N )); then BAD=1; (( DEPTH-- )); return; fi
  c=${J[$I]}
  case "$c" in
    '{') typ=object ;;
    '[') typ=array ;;
    '"') typ=string ;;
    t|f) typ=boolean ;;
    n) typ=null ;;
    -|[0-9]) typ=number ;;
    *) BAD=1; (( DEPTH-- )); return ;;
  esac
  case "$tag" in
    CTXROOT|CLIROOT) ROOT_TYPE=$typ ;;
    CTXPROFILE) PROFILE_FOUND=1; PROFILE_TYPE=$typ ;;
    CLINETWORK) NETWORK_FOUND=1; NETWORK_TYPE=$typ ;;
    CLIZONE) ZONE_FOUND=1; ZONE_TYPE=$typ; ZONE_START=$I ;;
  esac
  case "$typ" in
    object)
      (( I++ )); skip_ws
      if [[ ${J[$I]} == '}' ]]; then (( I++ )); else
        while (( ! BAD )); do
          if [[ ${J[$I]} != '"' ]]; then BAD=1; break; fi
          parse_string
          (( BAD )) && break
          key=$STR_TEXT; child=''
          if (( STR_ASCII )); then
            case "$tag:$key" in
              CTXROOT:profile) child=CTXPROFILE ;;
              CLIROOT:network) child=CLINETWORK ;;
              CLINETWORK:zone) child=CLIZONE ;;
            esac
          fi
          skip_ws
          if [[ ${J[$I]} != ':' ]]; then BAD=1; break; fi
          (( I++ )); skip_ws
          parse_value "$child"
          (( BAD )) && break
          skip_ws
          if [[ ${J[$I]} == '}' ]]; then (( I++ )); break; fi
          if [[ ${J[$I]} != ',' ]]; then BAD=1; break; fi
          (( I++ )); skip_ws
        done
      fi
      ;;
    array)
      (( I++ )); skip_ws
      if [[ ${J[$I]} == ']' ]]; then (( I++ )); else
        while (( ! BAD )); do
          parse_value ''
          (( BAD )) && break
          skip_ws
          if [[ ${J[$I]} == ']' ]]; then (( I++ )); break; fi
          if [[ ${J[$I]} != ',' ]]; then BAD=1; break; fi
          (( I++ )); skip_ws
        done
      fi
      ;;
    string)
      parse_string
      if (( ! BAD )); then
        case "$tag" in
          CTXPROFILE) PROFILE_TEXT=$STR_TEXT; PROFILE_ASCII=$STR_ASCII ;;
          CLIZONE) ZONE_TEXT=$STR_TEXT; ZONE_ASCII=$STR_ASCII; ZONE_END=$I ;;
        esac
      fi
      ;;
    number) parse_number ;;
    boolean|null)
      case "$typ" in boolean) if [[ $c == t ]]; then literal=true; else literal=false; fi ;; null) literal=null ;; esac
      for (( ch=1; ch<=${#literal}; ch++ )); do
        if [[ ${J[$I]} != ${literal[$ch]} ]]; then BAD=1; break; fi
        (( I++ ))
      done
      ;;
  esac
  (( DEPTH-- ))
}

read_json() {
  local file="$1" rc
  J=''
  if IFS= read -r -d '' J < "$file"; then
    # A NUL delimiter is never legal in a JSON text.
    BAD=1
    return 1
  else
    rc=$?
    # EOF without a NUL is the expected read status.
    (( rc == 1 )) || { BAD=1; return 1; }
  fi
  N=${#J}
  I=1; BAD=0; DEPTH=0
  skip_ws
  parse_value "$DOC"
  skip_ws
  (( ! BAD && I > N )) || return 1
  return 0
}

if (( $# != 1 )) || [[ -z $1 ]]; then fail; fi
ROOT=$1
case "$ROOT" in
  /*) ;;
  *) ROOT="./$ROOT" ;;
esac
[[ -d $ROOT && ! -L $ROOT ]] || fail
CTX="$ROOT/context.json"
CLIENT="$ROOT/client.json"
[[ -f $CTX && ! -L $CTX ]] || fail

PROFILE_FOUND=0; PROFILE_TYPE=''; PROFILE_TEXT=''; PROFILE_ASCII=0
DOC=CTXROOT
read_json "$CTX" || fail
[[ $ROOT_TYPE == object && $PROFILE_FOUND == 1 && $PROFILE_TYPE == string && $PROFILE_ASCII == 1 ]] || fail
case "$PROFILE_TEXT" in
  hold) exit 0 ;;
  home) TARGET=local ;;
  away) TARGET=edge ;;
  *) fail ;;
esac

[[ -f $CLIENT && ! -L $CLIENT ]] || fail
NETWORK_FOUND=0; NETWORK_TYPE=''; ZONE_FOUND=0; ZONE_TYPE=''; ZONE_TEXT=''; ZONE_ASCII=0
DOC=CLIROOT
read_json "$CLIENT" || fail
[[ $ROOT_TYPE == object && $NETWORK_FOUND == 1 && $NETWORK_TYPE == object && $ZONE_FOUND == 1 && $ZONE_TYPE == string && $ZONE_ASCII == 1 ]] || fail
[[ $ZONE_TEXT == "$TARGET" ]] && exit 0

# Replace only the zone string token. Everything else remains byte-for-byte intact.
REPLACEMENT="\"$TARGET\""
if (( ZONE_START > 1 )); then PREFIX=${J[1,$((ZONE_START-1))]}; else PREFIX=''; fi
if (( ZONE_END <= N )); then SUFFIX=${J[$ZONE_END,-1]}; else SUFFIX=''; fi
NEW_JSON="$PREFIX$REPLACEMENT$SUFFIX"
TMP=''
cleanup() { if [[ -n $TMP ]]; then rm -f "$TMP"; fi }
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM
if TMP=$(mktemp "$ROOT/.client.json.XXXXXXXX"); then :; else fail; fi
if cp -p "$CLIENT" "$TMP"; then :; else fail; fi
if printf '%s' "$NEW_JSON" > "$TMP"; then :; else fail; fi
if mv -f "$TMP" "$CLIENT"; then TMP=''; else fail; fi
exit 0

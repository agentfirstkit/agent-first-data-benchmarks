#!/bin/zsh
emulate -L zsh

# All parser state is byte-oriented so JSON escaping and UTF-8 validation are
# independent of the shell's locale and of the spelling used for object keys.
BAD=0
P=1
DEPTH=0

fail() { BAD=1; }

skip_ws() {
  while (( P <= ${#B} )); do
    case $B[P] in
      9|10|13|32) (( P++ )) ;;
      *) break ;;
    esac
  done
}

hex_value() {
  case $1 in
    (48|49|50|51|52|53|54|55|56|57) HV=$(( $1 - 48 )) ;;
    (65|66|67|68|69|70) HV=$(( $1 - 55 )) ;;
    (97|98|99|100|101|102) HV=$(( $1 - 87 )) ;;
    (*) return 1 ;;
  esac
  return 0
}

read_u_escape() {
  local i v
  v=0
  for i in 1 2 3 4; do
    (( P <= ${#B} )) || { fail; return 1; }
    hex_value "$B[P]" || { fail; return 1; }
    v=$(( v * 16 + HV ))
    (( P++ ))
  done
  UVAL=$v
  return 0
}

parse_string() {
  local c cp n j b
  SCP=()
  (( P <= ${#B} && B[P] == 34 )) || { fail; return 1; }
  (( P++ ))
  while (( P <= ${#B} )); do
    c=$B[P]
    if (( c == 34 )); then
      (( P++ ))
      return 0
    elif (( c == 92 )); then
      (( P++ ))
      (( P <= ${#B} )) || { fail; return 1; }
      c=$B[P]
      (( P++ ))
      case $c in
        (34|47|92) cp=$c ;;
        (98) cp=8 ;;
        (102) cp=12 ;;
        (110) cp=10 ;;
        (114) cp=13 ;;
        (116) cp=9 ;;
        (117)
          read_u_escape || return 1
          cp=$UVAL
          if (( cp >= 55296 && cp <= 56319 )); then
            (( P + 1 <= ${#B} && B[P] == 92 && B[P+1] == 117 )) || { fail; return 1; }
            (( P += 2 ))
            read_u_escape || return 1
            (( UVAL >= 56320 && UVAL <= 57343 )) || { fail; return 1; }
            cp=$(( 65536 + (cp - 55296) * 1024 + UVAL - 56320 ))
          elif (( cp >= 56320 && cp <= 57343 )); then
            fail; return 1
          fi
          ;;
        (*) fail; return 1 ;;
      esac
      SCP+=( "$cp" )
      continue
    elif (( c < 32 )); then
      fail; return 1
    elif (( c < 128 )); then
      SCP+=( "$c" )
      (( P++ ))
      continue
    elif (( c >= 194 && c <= 223 )); then
      n=2; cp=$(( c & 31 ))
    elif (( c >= 224 && c <= 239 )); then
      n=3; cp=$(( c & 15 ))
    elif (( c >= 240 && c <= 244 )); then
      n=4; cp=$(( c & 7 ))
    else
      fail; return 1
    fi

    (( P++ ))
    for (( j=2; j<=n; j++ )); do
      (( P <= ${#B} )) || { fail; return 1; }
      b=$B[P]
      (( b >= 128 && b <= 191 )) || { fail; return 1; }
      cp=$(( cp * 64 + (b & 63) ))
      (( P++ ))
    done
    if (( (n == 3 && cp < 2048) || (n == 4 && cp < 65536) || (cp >= 55296 && cp <= 57343) || cp > 1114111 )); then
      fail; return 1
    fi
    SCP+=( "$cp" )
  done
  fail
  return 1
}

consume_literal() {
  local i ch
  for (( i=1; i<=${#LIT}; i++ )); do
    (( P <= ${#B} )) || { fail; return 1; }
    ch=$(printf '%d' "'${LIT[i]}")
    (( B[P] == ch )) || { fail; return 1; }
    (( P++ ))
  done
  return 0
}

parse_bool() {
  if (( P <= ${#B} && B[P] == 116 )); then
    LIT=true
    consume_literal || return 1
    BV=true
  elif (( P <= ${#B} && B[P] == 102 )); then
    LIT=false
    consume_literal || return 1
    BV=false
  else
    fail; return 1
  fi
  return 0
}

parse_number() {
  local c digits
  if (( P <= ${#B} && B[P] == 45 )); then (( P++ )); fi
  (( P <= ${#B} )) || { fail; return 1; }
  c=$B[P]
  if (( c == 48 )); then
    (( P++ ))
  elif (( c >= 49 && c <= 57 )); then
    (( P++ ))
    while (( P <= ${#B} && B[P] >= 48 && B[P] <= 57 )); do (( P++ )); done
  else
    fail; return 1
  fi
  if (( P <= ${#B} && B[P] == 46 )); then
    (( P++ )); digits=0
    while (( P <= ${#B} && B[P] >= 48 && B[P] <= 57 )); do (( P++ )); (( digits++ )); done
    (( digits > 0 )) || { fail; return 1; }
  fi
  if (( P <= ${#B} && (B[P] == 69 || B[P] == 101) )); then
    (( P++ ))
    if (( P <= ${#B} && (B[P] == 43 || B[P] == 45) )); then (( P++ )); fi
    digits=0
    while (( P <= ${#B} && B[P] >= 48 && B[P] <= 57 )); do (( P++ )); (( digits++ )); done
    (( digits > 0 )) || { fail; return 1; }
  fi
  return 0
}

parse_generic_object() {
  (( P++ )); skip_ws
  if (( P <= ${#B} && B[P] == 125 )); then (( P++ )); return 0; fi
  while (( P <= ${#B} )); do
    parse_string || return 1
    skip_ws
    (( P <= ${#B} && B[P] == 58 )) || { fail; return 1; }
    (( P++ )); skip_ws
    parse_value || return 1
    skip_ws
    if (( P <= ${#B} && B[P] == 125 )); then (( P++ )); return 0; fi
    (( P <= ${#B} && B[P] == 44 )) || { fail; return 1; }
    (( P++ )); skip_ws
  done
  fail; return 1
}

parse_generic_array() {
  (( P++ )); skip_ws
  if (( P <= ${#B} && B[P] == 93 )); then (( P++ )); return 0; fi
  while (( P <= ${#B} )); do
    parse_value || return 1
    skip_ws
    if (( P <= ${#B} && B[P] == 93 )); then (( P++ )); return 0; fi
    (( P <= ${#B} && B[P] == 44 )) || { fail; return 1; }
    (( P++ )); skip_ws
  done
  fail; return 1
}

parse_value() {
  local c
  (( DEPTH++ ))
  if (( DEPTH > 512 )); then fail; (( DEPTH-- )); return 1; fi
  skip_ws
  (( P <= ${#B} )) || { fail; (( DEPTH-- )); return 1; }
  c=$B[P]
  if (( c == 34 )); then
    parse_string || { (( DEPTH-- )); return 1; }
  elif (( c == 123 )); then
    parse_generic_object || { (( DEPTH-- )); return 1; }
  elif (( c == 91 )); then
    parse_generic_array || { (( DEPTH-- )); return 1; }
  elif (( c == 116 )); then
    LIT=true; consume_literal || { (( DEPTH-- )); return 1; }
  elif (( c == 102 )); then
    LIT=false; consume_literal || { (( DEPTH-- )); return 1; }
  elif (( c == 110 )); then
    LIT=null; consume_literal || { (( DEPTH-- )); return 1; }
  elif (( c == 45 || (c >= 48 && c <= 57) )); then
    parse_number || { (( DEPTH-- )); return 1; }
  else
    fail; (( DEPTH-- )); return 1
  fi
  (( DEPTH-- ))
  return 0
}

is_enabled_key() {
  (( ${#SCP} == 7 && SCP[1] == 101 && SCP[2] == 110 && SCP[3] == 97 && SCP[4] == 98 && SCP[5] == 108 && SCP[6] == 101 && SCP[7] == 100 ))
}
is_failed_key() {
  (( ${#SCP} == 6 && SCP[1] == 102 && SCP[2] == 97 && SCP[3] == 105 && SCP[4] == 108 && SCP[5] == 101 && SCP[6] == 100 ))
}
is_name_key() {
  (( ${#SCP} == 4 && SCP[1] == 110 && SCP[2] == 97 && SCP[3] == 109 && SCP[4] == 101 ))
}

parse_settings() {
  local have_enabled=0 is_enabled
  skip_ws
  (( P <= ${#B} && B[P] == 123 )) || { fail; return 1; }
  (( P++ )); skip_ws
  if (( P <= ${#B} && B[P] == 125 )); then fail; return 1; fi
  while (( P <= ${#B} )); do
    parse_string || return 1
    is_enabled=0
    is_enabled_key && is_enabled=1
    skip_ws
    (( P <= ${#B} && B[P] == 58 )) || { fail; return 1; }
    (( P++ )); skip_ws
    if (( is_enabled )); then
      (( have_enabled == 0 )) || { fail; return 1; }
      parse_bool || return 1
      SETTINGS_ENABLED=$BV
      have_enabled=1
    else
      parse_value || return 1
    fi
    skip_ws
    if (( P <= ${#B} && B[P] == 125 )); then (( P++ )); break; fi
    (( P <= ${#B} && B[P] == 44 )) || { fail; return 1; }
    (( P++ )); skip_ws
  done
  (( have_enabled == 1 )) || { fail; return 1; }
  skip_ws
  (( P > ${#B} )) || { fail; return 1; }
  return 0
}

parse_job() {
  local have_failed=0 have_name=0 is_failed is_name
  JOB_FAILED=0
  skip_ws
  (( P <= ${#B} && B[P] == 123 )) || { fail; return 1; }
  (( P++ )); skip_ws
  if (( P <= ${#B} && B[P] == 125 )); then fail; return 1; fi
  while (( P <= ${#B} )); do
    parse_string || return 1
    is_failed=0; is_name=0
    is_failed_key && is_failed=1
    is_name_key && is_name=1
    skip_ws
    (( P <= ${#B} && B[P] == 58 )) || { fail; return 1; }
    (( P++ )); skip_ws
    if (( is_failed )); then
      (( have_failed == 0 )) || { fail; return 1; }
      parse_bool || return 1
      JOB_FAILED=$BV
      have_failed=1
    elif (( is_name )); then
      (( have_name == 0 )) || { fail; return 1; }
      parse_string || return 1
      (( ${#SCP} > 0 )) || { fail; return 1; }
      JOB_NAME=${(j:,:)SCP}
      have_name=1
    else
      parse_value || return 1
    fi
    skip_ws
    if (( P <= ${#B} && B[P] == 125 )); then (( P++ )); break; fi
    (( P <= ${#B} && B[P] == 44 )) || { fail; return 1; }
    (( P++ )); skip_ws
  done
  (( have_failed == 1 && have_name == 1 )) || { fail; return 1; }
  skip_ws
  (( P > ${#B} )) || { fail; return 1; }
  return 0
}

read_json_bytes() {
  local read_path=$1 raw
  local IFS=$' \t\n'
  raw=$(od -An -v -tu1 "$read_path")
  local od_status=$?
  (( od_status == 0 )) || return 1
  B=( ${=raw} )
  return 0
}

name_less() {
  local -a left right
  left=( ${(s:,:)1} )
  right=( ${(s:,:)2} )
  local i limit
  limit=${#left}
  (( ${#right} < limit )) && limit=${#right}
  for (( i=1; i<=limit; i++ )); do
    if (( left[i] < right[i] )); then return 0; fi
    if (( left[i] > right[i] )); then return 1; fi
  done
  (( ${#left} < ${#right} ))
}

encode_name() {
  local -a cps
  cps=( ${(s:,:)1} )
  local cp hx lo hi
  JSON_NAME='"'
  for cp in "${cps[@]}"; do
    if (( cp == 34 )); then JSON_NAME+='\"'
    elif (( cp == 92 )); then JSON_NAME+='\\'
    elif (( cp < 32 )); then
      hx=$(printf '%04X' "$cp")
      JSON_NAME+="\\u$hx"
    elif (( cp < 128 )); then
      hx=$(printf '%02X' "$cp")
      JSON_NAME+="$(printf '%b' "\\x$hx")"
    elif (( cp <= 65535 )); then
      hx=$(printf '%04X' "$cp")
      JSON_NAME+="\\u$hx"
    else
      cp=$(( cp - 65536 ))
      hi=$(( 55296 + cp / 1024 )); lo=$(( 56320 + cp % 1024 ))
      hx=$(printf '%04X' "$hi")
      JSON_NAME+="\\u$hx"
      hx=$(printf '%04X' "$lo")
      JSON_NAME+="\\u$hx"
    fi
  done
  JSON_NAME+='"'
}

if (( $# < 1 )); then
  print -u2 'usage: solution.zsh ROOT [ARGS...]'
  exit 2
fi
ROOT_ARG=$1
if [[ $ROOT_ARG == /* ]]; then ROOT=$ROOT_ARG; else ROOT=$PWD/$ROOT_ARG; fi
ROOT=${ROOT%/}
[[ -n $ROOT ]] || ROOT=/
if [[ ! -d $ROOT || -L $ROOT ]]; then
  print -u2 'invalid ROOT'
  exit 1
fi
SETTINGS=$ROOT/settings.json
if [[ ! -f $SETTINGS || -L $SETTINGS ]]; then
  print -u2 'invalid settings.json'
  exit 1
fi
read_json_bytes "$SETTINGS" || { print -u2 'cannot read settings.json'; exit 1; }
P=1; DEPTH=0; BAD=0; SETTINGS_ENABLED=
parse_settings || { print -u2 'invalid settings.json'; exit 1; }
[[ $SETTINGS_ENABLED == true || $SETTINGS_ENABLED == false ]] || { print -u2 'invalid settings.json'; exit 1; }
if [[ $SETTINGS_ENABLED == false ]]; then exit 0; fi

JOBDIR=$ROOT/jobs
if [[ ! -d $JOBDIR || -L $JOBDIR ]]; then
  print -u2 'invalid jobs directory'
  exit 1
fi
NAMES=()
FILES=( "$JOBDIR"/*(N.D) )
for FILE in "${FILES[@]}"; do
  BASE=${FILE##*/}
  [[ $BASE == *.json ]] || continue
  if [[ -L $FILE ]]; then
    print -u2 'invalid job file'
    exit 1
  fi
  [[ -f $FILE ]] || continue
  read_json_bytes "$FILE" || { print -u2 'cannot read job file'; exit 1; }
  P=1; DEPTH=0; BAD=0
  parse_job || { print -u2 'invalid job file'; exit 1; }
  if [[ $JOB_FAILED == true ]]; then NAMES+=( "$JOB_NAME" ); fi
done

SORTED=()
for ITEM in "${NAMES[@]}"; do
  SORTED+=( "$ITEM" )
  J=${#SORTED}
  while (( J > 1 )); do
    name_less "${SORTED[J]}" "${SORTED[J-1]}"
    LESS=$?
    (( LESS == 0 )) || break
    SWAP=${SORTED[J]}
    SORTED[J]=${SORTED[J-1]}
    SORTED[J-1]=$SWAP
    (( J-- ))
  done
done

OUTPUT=$ROOT/failed.json
if [[ -e $OUTPUT || -L $OUTPUT ]]; then
  if [[ ! -f $OUTPUT || -L $OUTPUT ]]; then
    print -u2 'invalid failed.json target'
    exit 1
  fi
fi
OUT='['
FIRST=1
for ITEM in "${SORTED[@]}"; do
  (( FIRST )) || OUT+=','
  FIRST=0
  encode_name "$ITEM"
  OUT+=$JSON_NAME
done
OUT+=']'

TMP=''
cleanup() {
  if [[ -n $TMP ]]; then rm -f "$TMP" >/dev/null 2>&1; fi
  return 0
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
TMP=$(mktemp "$ROOT/.failed.json.tmp.XXXXXXXX")
MK_STATUS=$?
if (( MK_STATUS != 0 )) || [[ -z $TMP ]]; then
  print -u2 'cannot create temporary report'
  exit 1
fi
printf '%s\n' "$OUT" > "$TMP"
WRITE_STATUS=$?
if (( WRITE_STATUS != 0 )); then
  print -u2 'cannot write report'
  exit 1
fi
mv -f "$TMP" "$OUTPUT"
MV_STATUS=$?
if (( MV_STATUS != 0 )); then
  print -u2 'cannot replace report'
  exit 1
fi
TMP=''
exit 0

#!/bin/zsh
# Reconcile a three-file deployment vote while preserving the original JSON bytes.

# Do not rely on caller options or aliases.
emulate -R zsh

fail() {
  print -u2 -r -- "solution.zsh: $1"
  return 1
}

# JSON parser state (DOC, POS, LEN, and result variables are globals).
skip_ws() {
  local ch
  while (( POS <= LEN )); do
    ch=${DOC[$POS]}
    case $ch in
      ' '|$'\t'|$'\r'|$'\n') (( POS += 1 ));;
      *) break;;
    esac
  done
  return 0
}

# Parse one JSON string. On success STR_START/STR_END span its quotes and
# KEY_OUT contains a decoded key when WANT_KEY is set.
parse_string() {
  local ch esc hex cp low ascii
  STR_START=$POS
  [[ ${DOC[$POS]} == '"' ]] || return 1
  (( POS += 1 ))
  KEY_OUT=''
  KEY_ASCII=1
  while (( POS <= LEN )); do
    ch=${DOC[$POS]}
    if [[ $ch == '"' ]]; then
      STR_END=$POS
      (( POS += 1 ))
      return 0
    fi
    if [[ $ch == $'\\' ]]; then
      (( POS += 1 ))
      (( POS <= LEN )) || return 1
      esc=${DOC[$POS]}
      case $esc in
        '"'|$'\\'|'/')
          [[ ${WANT_KEY:-0} == 1 ]] && KEY_OUT+='#'
          (( POS += 1 ));;
        'b'|'f'|'n'|'r'|'t')
          [[ ${WANT_KEY:-0} == 1 ]] && KEY_OUT+='#'
          (( POS += 1 ));;
        'u')
          (( POS += 1 ))
          (( POS + 3 <= LEN )) || return 1
          hex=${DOC[$POS,$((POS + 3))]}
          [[ $hex == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
          cp=$(( 16#$hex ))
          (( POS += 4 ))
          if (( cp >= 55296 && cp <= 56319 )); then
            (( POS + 5 <= LEN )) || return 1
            [[ ${DOC[$POS]} == $'\\' && ${DOC[$((POS + 1))]} == 'u' ]] || return 1
            hex=${DOC[$((POS + 2)),$((POS + 5))]}
            [[ $hex == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
            low=$(( 16#$hex ))
            (( low >= 56320 && low <= 57343 )) || return 1
            (( POS += 6 ))
            if [[ ${WANT_KEY:-0} == 1 ]]; then KEY_OUT+='#'; KEY_ASCII=0; fi
          elif (( cp >= 56320 && cp <= 57343 )); then
            return 1
          elif [[ ${WANT_KEY:-0} == 1 ]]; then
            if (( cp > 127 )); then KEY_ASCII=0; fi
            if (( cp >= 32 && cp <= 126 )); then
              printf -v ascii '%b' "\\x${hex[-2,-1]}"
              KEY_OUT+=$ascii
            else
              KEY_OUT+='#'
            fi
          fi;;
        *) return 1;;
      esac
      continue
    fi
    [[ $ch == [$'\x01'-$'\x1f'] ]] && return 1
    if [[ ${WANT_KEY:-0} == 1 ]]; then
      [[ $ch == [[:ascii:]] ]] || KEY_ASCII=0
      KEY_OUT+=$ch
    fi
    (( POS += 1 ))
  done
  return 1
}

parse_number() {
  local ch
  ch=${DOC[$POS]}
  [[ $ch == '-' ]] && (( POS += 1 ))
  (( POS <= LEN )) || return 1
  ch=${DOC[$POS]}
  if [[ $ch == '0' ]]; then
    (( POS += 1 ))
    ch=${DOC[$POS]}
    [[ $ch == [0-9] ]] && return 1
  elif [[ $ch == [1-9] ]]; then
    while (( POS <= LEN )); do
      ch=${DOC[$POS]}
      [[ $ch == [0-9] ]] || break
      (( POS += 1 ))
    done
  else
    return 1
  fi
  if [[ ${DOC[$POS]} == '.' ]]; then
    (( POS += 1 ))
    ch=${DOC[$POS]}
    [[ $ch == [0-9] ]] || return 1
    while (( POS <= LEN )); do
      ch=${DOC[$POS]}
      [[ $ch == [0-9] ]] || break
      (( POS += 1 ))
    done
  fi
  ch=${DOC[$POS]}
  if [[ $ch == 'e' || $ch == 'E' ]]; then
    (( POS += 1 ))
    ch=${DOC[$POS]}
    [[ $ch == '+' || $ch == '-' ]] && (( POS += 1 ))
    ch=${DOC[$POS]}
    [[ $ch == [0-9] ]] || return 1
    while (( POS <= LEN )); do
      ch=${DOC[$POS]}
      [[ $ch == [0-9] ]] || break
      (( POS += 1 ))
    done
  fi
  return 0
}

parse_literal() {
  local word=$1 i
  for (( i = 1; i <= ${#word}; i++ )); do
    [[ ${DOC[$((POS + i - 1))]} == ${word[$i]} ]] || return 1
  done
  (( POS += ${#word} ))
  return 0
}

parse_array() {
  (( POS += 1 ))
  skip_ws
  if [[ ${DOC[$POS]} == ']' ]]; then
    (( POS += 1 )); return 0
  fi
  while true; do
    skip_ws
    parse_value || return 1
    skip_ws
    if [[ ${DOC[$POS]} == ']' ]]; then
      (( POS += 1 )); return 0
    fi
    [[ ${DOC[$POS]} == ',' ]] || return 1
    (( POS += 1 ))
  done
}

parse_object() {
  (( POS += 1 ))
  skip_ws
  if [[ ${DOC[$POS]} == '}' ]]; then
    (( POS += 1 )); return 0
  fi
  while true; do
    skip_ws
    WANT_KEY=1
    parse_string || return 1
    (( KEY_ASCII == 1 )) || return 1
    WANT_KEY=0
    skip_ws
    [[ ${DOC[$POS]} == ':' ]] || return 1
    (( POS += 1 ))
    skip_ws
    parse_value || return 1
    skip_ws
    if [[ ${DOC[$POS]} == '}' ]]; then
      (( POS += 1 )); return 0
    fi
    [[ ${DOC[$POS]} == ',' ]] || return 1
    (( POS += 1 ))
  done
}

parse_value() {
  local ch
  ch=${DOC[$POS]}
  case $ch in
    '"')
      WANT_KEY=0
      parse_string || return 1
      VALTYPE=string; VALSTART=$STR_START; VALEND=$STR_END; VALBOOL='';;
    '{') parse_object || return 1; VALTYPE=object; VALBOOL='';;
    '[') parse_array || return 1; VALTYPE=array; VALBOOL='';;
    't') parse_literal true || return 1; VALTYPE=bool; VALBOOL=true;;
    'f') parse_literal false || return 1; VALTYPE=bool; VALBOOL=false;;
    'n') parse_literal null || return 1; VALTYPE=null; VALBOOL='';;
    '-'|[0-9]) parse_number || return 1; VALTYPE=number; VALBOOL='';;
    *) return 1;;
  esac
  return 0
}

# Parse a top-level object and record only its direct fields.
parse_record() {
  local mode=$1 key
  HAS_FROZEN=0; HAS_CHANNEL=0; HAS_APPROVE=0; HAS_VETO=0
  FROZEN=''; APPROVE=''; VETO=''; CHANNEL_START=0; CHANNEL_END=0
  POS=1; LEN=${#DOC}; WANT_KEY=0
  skip_ws
  [[ ${DOC[$POS]} == '{' ]] || return 1
  (( POS += 1 )); skip_ws
  if [[ ${DOC[$POS]} != '}' ]]; then
    while true; do
      skip_ws
      WANT_KEY=1
      parse_string || return 1
      (( KEY_ASCII == 1 )) || return 1
      key=$KEY_OUT
      WANT_KEY=0
      skip_ws
      [[ ${DOC[$POS]} == ':' ]] || return 1
      (( POS += 1 )); skip_ws
      parse_value || return 1
      if [[ $mode == state ]]; then
        case $key in
          frozen) HAS_FROZEN=1; [[ $VALTYPE == bool ]] || return 1; FROZEN=$VALBOOL;;
          channel) HAS_CHANNEL=1; if [[ $VALTYPE == string ]]; then CHANNEL_START=$VALSTART; CHANNEL_END=$VALEND; else CHANNEL_START=0; fi;;
        esac
      else
        case $key in
          approve) HAS_APPROVE=1; [[ $VALTYPE == bool ]] || return 1; APPROVE=$VALBOOL;;
          veto) HAS_VETO=1; [[ $VALTYPE == bool ]] || return 1; VETO=$VALBOOL;;
        esac
      fi
      skip_ws
      if [[ ${DOC[$POS]} == '}' ]]; then (( POS += 1 )); break; fi
      [[ ${DOC[$POS]} == ',' ]] || return 1
      (( POS += 1 ))
    done
  else
    (( POS += 1 ))
  fi
  skip_ws
  (( POS > LEN )) || return 1
  if [[ $mode == state ]]; then
    (( HAS_FROZEN == 1 )) || return 1
  else
    (( HAS_APPROVE == 1 && HAS_VETO == 1 )) || return 1
  fi
  return 0
}

read_json_file() {
  local input=$1 read_status
  DOC=''
  [[ -f $input && -r $input ]] || return 1
  IFS= read -r -d '' DOC < "$input"
  read_status=$?
  # EOF is expected (status 1); status 0 means a forbidden NUL delimiter occurred.
  (( read_status == 1 )) || return 1
  printf '%s' "$DOC" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1
  read_status=$?
  (( read_status == 0 )) || return 1
  return 0
}

ROOT=${1-}
[[ -n $ROOT && -d $ROOT ]] || { fail 'ROOT must be a directory'; exit 1; }
[[ $ROOT == /* ]] || ROOT="./$ROOT"
STATE_FILE="$ROOT/state.json"
A_FILE="$ROOT/a.json"
B_FILE="$ROOT/b.json"
C_FILE="$ROOT/c.json"

read_json_file "$STATE_FILE" || { fail 'cannot read state.json'; exit 1; }
parse_record state || { fail 'invalid state.json'; exit 1; }
STATE_DOC=$DOC
STATE_HAS_CHANNEL=$HAS_CHANNEL
STATE_CHANNEL_START=$CHANNEL_START
STATE_CHANNEL_END=$CHANNEL_END
if [[ $FROZEN == true ]]; then
  exit 0
fi

APPROVALS=0
ANY_VETO=0
for vote_file in "$A_FILE" "$B_FILE" "$C_FILE"; do
  read_json_file "$vote_file" || { fail "cannot read ${vote_file##*/}"; exit 1; }
  parse_record vote || { fail "invalid ${vote_file##*/}"; exit 1; }
  [[ $APPROVE == true ]] && (( APPROVALS += 1 ))
  [[ $VETO == true ]] && ANY_VETO=1
done
DOC=$STATE_DOC
CHANNEL_START=$STATE_CHANNEL_START
CHANNEL_END=$STATE_CHANNEL_END
HAS_CHANNEL=$STATE_HAS_CHANNEL

if (( ANY_VETO )); then
  fail 'deployment vote vetoed'
  exit 1
fi
if (( APPROVALS < 2 )); then
  exit 0
fi
if (( HAS_CHANNEL != 1 || CHANNEL_START == 0 || CHANNEL_END == 0 )); then
  fail 'state.json must contain a string channel for a majority'
  exit 1
fi

UPDATED="${DOC[1,$((CHANNEL_START - 1))]}\"stable\"${DOC[$((CHANNEL_END + 1)),-1]}"
TEMP_FILE=$(mktemp "$ROOT/.state.json.XXXXXXXX")
mktemp_status=$?
(( mktemp_status == 0 )) || { fail 'cannot create state temporary file'; exit 1; }
if ! cp -p "$STATE_FILE" "$TEMP_FILE"; then
  rm -f "$TEMP_FILE"
  fail 'cannot prepare state update'
  exit 1
fi
RESTORE_OWNER_WRITE=0
if [[ ! -w $STATE_FILE ]]; then
  if ! chmod u+w "$TEMP_FILE"; then
    rm -f "$TEMP_FILE"
    fail 'cannot prepare state permissions'
    exit 1
  fi
  RESTORE_OWNER_WRITE=1
fi
if ! printf '%s' "$UPDATED" > "$TEMP_FILE"; then
  rm -f "$TEMP_FILE"
  fail 'cannot write state update'
  exit 1
fi
if (( RESTORE_OWNER_WRITE )); then
  if ! chmod u-w "$TEMP_FILE"; then
    rm -f "$TEMP_FILE"
    fail 'cannot restore state permissions'
    exit 1
  fi
fi
if ! mv -f "$TEMP_FILE" "$STATE_FILE"; then
  rm -f "$TEMP_FILE"
  fail 'cannot install state update'
  exit 1
fi
exit 0

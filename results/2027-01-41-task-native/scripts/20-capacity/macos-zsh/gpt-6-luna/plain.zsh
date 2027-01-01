#!/bin/zsh -f
emulate -L zsh
setopt no_unset extendedglob pipefail

fail() {
  print -u2 -r -- "solution.zsh: invalid input or update failure"
  exit 1
}

(( $# == 1 )) || fail
root=$1
[[ -d "$root" ]] || fail
queue_path="$root/queue.json"
loads_path="$root/loads.json"
[[ -f "$queue_path" && -r "$queue_path" ]] || fail

# read -d '' uses NUL as a delimiter: JSON cannot contain a raw NUL.
read_bytes() {
  local file=$1 read_rc
  READ_DATA=''
  IFS= read -r -d '' READ_DATA < "$file"
  read_rc=$?
  (( read_rc == 1 )) || return 1
  return 0
}
validate_utf8() {
  local checked conv_rc
  checked=$(print -rn -- "$1" | iconv -f UTF-8 -t UTF-8)
  conv_rc=$?
  (( conv_rc == 0 ))
}
read_bytes "$queue_path" || fail
queue_data=$READ_DATA
validate_utf8 "$queue_data" || fail

J=$queue_data
N=${#J}
P=1
DEPTH=0

skip_ws() {
  local ch
  while (( P <= N )); do
    ch=${J[$P]}
    case "$ch" in
      ' '|$'\t'|$'\r'|$'\n') (( P++ ));;
      *) break;;
    esac
  done
}

parse_string() {
  local ch esc hex cp lowhex low c
  local all_ascii=1
  STR_ASCII=''
  (( P <= N )) && [[ ${J[$P]} == '"' ]] || return 1
  (( P++ ))
  while (( P <= N )); do
    ch=${J[$P]}
    (( P++ ))
    if [[ $ch == '"' ]]; then
      (( all_ascii == 1 )) || STR_ASCII=''
      return 0
    elif [[ $ch == $'\\' ]]; then
      (( P <= N )) || return 1
      esc=${J[$P]}
      (( P++ ))
      case "$esc" in
        '"'|$'\\'|'/') STR_ASCII+="$esc";;
        b|f|n|r|t) all_ascii=0;;
        u)
          (( P + 3 <= N )) || return 1
          hex="${J[$P]}${J[$((P+1))]}${J[$((P+2))]}${J[$((P+3))]}"
          [[ $hex == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
          (( P += 4 ))
          cp=$(( 16#$hex ))
          if (( cp >= 0xd800 && cp <= 0xdbff )); then
            (( P + 5 <= N )) || return 1
            [[ ${J[$P]} == $'\\' && ${J[$((P+1))]} == u ]] || return 1
            (( P += 2 ))
            lowhex="${J[$P]}${J[$((P+1))]}${J[$((P+2))]}${J[$((P+3))]}"
            [[ $lowhex == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
            low=$(( 16#$lowhex ))
            (( low >= 0xdc00 && low <= 0xdfff )) || return 1
            (( P += 4 ))
            all_ascii=0
          elif (( cp >= 0xdc00 && cp <= 0xdfff )); then
            return 1
          elif (( cp <= 127 )); then
            if (( cp >= 32 )); then
              printf -v c '%b' "\\x${hex[3,4]}"
              STR_ASCII+="$c"
            else
              all_ascii=0
            fi
          else
            all_ascii=0
          fi
          ;;
        *) return 1;;
      esac
    else
      # Raw JSON control bytes are forbidden.
      [[ $ch != [$'\x01'-$'\x1f'] ]] || return 1
      if [[ $ch == [[:ascii:]] ]]; then
        STR_ASCII+="$ch"
      else
        all_ascii=0
      fi
    fi
  done
  return 1
}

parse_number() {
  local ch
  NUMBER_TEXT=''
  if [[ ${J[$P]} == '-' ]]; then
    NUMBER_TEXT='-'
    (( P++ ))
    (( P <= N )) || return 1
  fi
  ch=${J[$P]}
  if [[ $ch == '0' ]]; then
    NUMBER_TEXT+='0'
    (( P++ ))
    if (( P <= N )) && [[ ${J[$P]} == [0-9] ]]; then return 1; fi
  elif [[ $ch == [1-9] ]]; then
    while (( P <= N )) && [[ ${J[$P]} == [0-9] ]]; do
      NUMBER_TEXT+="${J[$P]}"
      (( P++ ))
    done
  else
    return 1
  fi
  if (( P <= N )) && [[ ${J[$P]} == '.' ]]; then
    NUMBER_TEXT+='.'
    (( P++ ))
    (( P <= N )) && [[ ${J[$P]} == [0-9] ]] || return 1
    while (( P <= N )) && [[ ${J[$P]} == [0-9] ]]; do
      NUMBER_TEXT+="${J[$P]}"
      (( P++ ))
    done
  fi
  if (( P <= N )) && [[ ${J[$P]} == [eE] ]]; then
    NUMBER_TEXT+="${J[$P]}"
    (( P++ ))
    if (( P <= N )) && [[ ${J[$P]} == [+-] ]]; then
      NUMBER_TEXT+="${J[$P]}"
      (( P++ ))
    fi
    (( P <= N )) && [[ ${J[$P]} == [0-9] ]] || return 1
    while (( P <= N )) && [[ ${J[$P]} == [0-9] ]]; do
      NUMBER_TEXT+="${J[$P]}"
      (( P++ ))
    done
  fi
  return 0
}

parse_value() {
  local start ch text kind
  skip_ws
  (( P <= N )) || return 1
  start=$P
  ch=${J[$P]}
  case "$ch" in
    '"')
      parse_string || return 1
      kind=string
      text=$STR_ASCII
      ;;
    '{')
      parse_object || return 1
      kind=object
      text=''
      ;;
    '[')
      parse_array || return 1
      kind=array
      text=''
      ;;
    t)
      [[ ${J[$P,$((P+3))]} == true ]] || return 1
      (( P += 4 ))
      kind=boolean; text=''
      ;;
    f)
      [[ ${J[$P,$((P+4))]} == false ]] || return 1
      (( P += 5 ))
      kind=boolean; text=''
      ;;
    n)
      [[ ${J[$P,$((P+3))]} == null ]] || return 1
      (( P += 4 ))
      kind=null; text=''
      ;;
    '-'|[0-9])
      parse_number || return 1
      kind=number
      text=$NUMBER_TEXT
      ;;
    *) return 1;;
  esac
  OUT_KIND=$kind
  OUT_TEXT=$text
  OUT_START=$start
  OUT_END=$((P-1))
  return 0
}

parse_object() {
  local key
  (( DEPTH++ ))
  (( DEPTH <= 200 )) || return 1
  (( P++ ))
  skip_ws
  if (( P <= N )) && [[ ${J[$P]} == '}' ]]; then
    (( P++ )); (( DEPTH-- )); return 0
  fi
  while true; do
    parse_string || return 1
    key=$STR_ASCII
    skip_ws
    (( P <= N )) && [[ ${J[$P]} == ':' ]] || return 1
    (( P++ ))
    parse_value || return 1
    skip_ws
    (( P <= N )) || return 1
    if [[ ${J[$P]} == '}' ]]; then
      (( P++ )); (( DEPTH-- )); return 0
    elif [[ ${J[$P]} == ',' ]]; then
      (( P++ )); skip_ws
    else
      return 1
    fi
  done
}

parse_array() {
  (( DEPTH++ ))
  (( DEPTH <= 200 )) || return 1
  (( P++ ))
  skip_ws
  if (( P <= N )) && [[ ${J[$P]} == ']' ]]; then
    (( P++ )); (( DEPTH-- )); return 0
  fi
  while true; do
    parse_value || return 1
    skip_ws
    (( P <= N )) || return 1
    if [[ ${J[$P]} == ']' ]]; then
      (( P++ )); (( DEPTH-- )); return 0
    elif [[ ${J[$P]} == ',' ]]; then
      (( P++ )); skip_ws
    else
      return 1
    fi
  done
}

parse_top_object() {
  local key
  TOP_STATE_SEEN=0 TOP_LEFT_SEEN=0 TOP_RIGHT_SEEN=0 TOP_LIMIT_SEEN=0
  TOP_STATE='' TOP_LEFT='' TOP_RIGHT='' TOP_LIMIT=''
  TOP_LEFT_KIND='' TOP_RIGHT_KIND='' TOP_LIMIT_KIND=''
  TOP_STATE_START=0 TOP_STATE_END=0
  skip_ws
  (( P <= N )) && [[ ${J[$P]} == '{' ]] || return 1
  (( P++ ))
  skip_ws
  if (( P <= N )) && [[ ${J[$P]} == '}' ]]; then
    (( P++ ))
  else
    while true; do
      parse_string || return 1
      key=$STR_ASCII
      skip_ws
      (( P <= N )) && [[ ${J[$P]} == ':' ]] || return 1
      (( P++ ))
      parse_value || return 1
      case "$key" in
        state)
          TOP_STATE_SEEN=1
          [[ $OUT_KIND == string ]] || return 1
          TOP_STATE=$OUT_TEXT
          TOP_STATE_START=$OUT_START
          TOP_STATE_END=$OUT_END
          ;;
        left)
          TOP_LEFT_SEEN=1; TOP_LEFT_KIND=$OUT_KIND; TOP_LEFT=$OUT_TEXT
          ;;
        right)
          TOP_RIGHT_SEEN=1; TOP_RIGHT_KIND=$OUT_KIND; TOP_RIGHT=$OUT_TEXT
          ;;
        limit)
          TOP_LIMIT_SEEN=1; TOP_LIMIT_KIND=$OUT_KIND; TOP_LIMIT=$OUT_TEXT
          ;;
      esac
      skip_ws
      (( P <= N )) || return 1
      if [[ ${J[$P]} == '}' ]]; then
        (( P++ )); break
      elif [[ ${J[$P]} == ',' ]]; then
        (( P++ )); skip_ws
      else
        return 1
      fi
    done
  fi
  skip_ws
  (( P > N )) || return 1
  return 0
}

parse_top_object || fail
if (( TOP_STATE_SEEN == 0 )); then fail; fi
case "$TOP_STATE" in
  closed) exit 0;;
  open|full) ;;
  *) fail;;
esac
queue_state=$TOP_STATE
queue_state_start=$TOP_STATE_START
queue_state_end=$TOP_STATE_END
queue_state_raw=${queue_data[$queue_state_start,$queue_state_end]}

[[ -f "$loads_path" && -r "$loads_path" ]] || fail
read_bytes "$loads_path" || fail
validate_utf8 "$READ_DATA" || fail
J=$READ_DATA
N=${#J}
P=1
DEPTH=0
parse_top_object || fail
(( TOP_LEFT_SEEN && TOP_RIGHT_SEEN && TOP_LIMIT_SEEN )) || fail

validate_count() {
  local kind=$1 text=$2
  [[ $kind == number && $text == [0-9]## ]] || return 1
  (( ${#text} <= 4 )) || return 1
  COUNT_VALUE=$(( 10#$text ))
  (( COUNT_VALUE >= 0 && COUNT_VALUE <= 9999 ))
}
validate_count "$TOP_LEFT_KIND" "$TOP_LEFT" || fail
left_value=$COUNT_VALUE
validate_count "$TOP_RIGHT_KIND" "$TOP_RIGHT" || fail
right_value=$COUNT_VALUE
validate_count "$TOP_LIMIT_KIND" "$TOP_LIMIT" || fail
limit_value=$COUNT_VALUE

if (( left_value + right_value >= limit_value )); then
  new_state=full
else
  new_state=open
fi
if [[ $new_state == "$queue_state" ]]; then
  exit 0
fi

# Recheck the old token before preparing the replacement, regardless of its escaping.
[[ ${queue_data[$queue_state_start,$queue_state_end]} == "$queue_state_raw" ]] || fail
updated_queue="${queue_data[1,$((queue_state_start-1))]}\"${new_state}\"${queue_data[$((queue_state_end+1)),-1]}"

tmp=''
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM
idx=0
tmp_candidate=''
while true; do
  tmp_candidate="$root/.queue.json.tmp.$$.$idx"
  if [[ ! -e $tmp_candidate && ! -L $tmp_candidate ]]; then
    tmp=$tmp_candidate
    break
  fi
  (( idx++ ))
done
( : > "$tmp" ) || fail
print -rn -- "$updated_queue" > "$tmp" || fail
command mv -f -- "$tmp" "$queue_path" || fail
tmp=''
exit 0

#!/bin/zsh -f
# Read a protocol-v1 JSON Lines feed and atomically write distinct active names.

emulate -L zsh
setopt MULTIBYTE
export LC_ALL=C

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

[[ $# -ge 1 ]] || fail 'ROOT argument required'
ROOT=$1
[[ -d "$ROOT" && ! -L "$ROOT" ]] || fail 'ROOT must be a directory, not a link'
cd -- "$ROOT" || fail 'cannot enter ROOT'

[[ -f feed.jsonl && ! -L feed.jsonl ]] || fail 'feed.jsonl must be a regular file, not a link'
if [[ -e names.json || -L names.json ]]; then
  [[ -f names.json && ! -L names.json ]] || fail 'names.json must be a regular file, not a link'
fi

# Shell strings cannot contain NUL; reject it before reading the JSONL records.
byte_dump=$(LC_ALL=C od -An -v -t x1 feed.jsonl)
cmd_status=$?
(( cmd_status == 0 )) || fail 'cannot inspect feed.jsonl'
[[ " $byte_dump " != *' 00 '* ]] || fail 'NUL byte in feed.jsonl'
unset byte_dump

# Parser state. Strings are returned as uppercase hexadecimal UTF-8 bytes so
# decoded values (including escaped keys) can be compared without ambiguity.
S=''
P=1
PARSE_OK=1
DEPTH=0
R_TYPE=''
R_HEX=''
R_BOOL=''
R_KEYS=''
R_KIND_TYPE=''
R_KIND_HEX=''
R_ACTIVE_TYPE=''
R_ACTIVE_BOOL=''
R_NAME_TYPE=''
R_NAME_HEX=''
R_ROWS_TYPE=''
R_ROWS_OK=0
R_ROWS_NAMES=''
R_DATA_TYPE=''
R_DATA_ROWS_TYPE=''
R_DATA_ROWS_OK=0
R_DATA_ROWS_NAMES=''

bad_json() { PARSE_OK=0; return 1; }

skip_ws() {
  local c
  while (( P <= ${#S} )); do
    c=${S[P]}
    case "$c" in
      ' '|$'\t'|$'\r'|$'\n') (( P += 1 )) ;;
      *) break ;;
    esac
  done
}

# Return decimal value of the byte at P in global B (empty means EOF).
get_byte() {
  local c
  B=-1
  (( P <= ${#S} )) || return 0
  c=${S[P]}
  printf -v B '%d' "'$c"
}

append_cp_hex() {
  local -i cp=$1
  local h
  if (( cp <= 0x7f )); then
    printf -v h '%02X' $cp
    OUT_HEX+=$h
  elif (( cp <= 0x7ff )); then
    printf -v h '%02X' $(( 0xc0 | (cp >> 6) )); OUT_HEX+=$h
    printf -v h '%02X' $(( 0x80 | (cp & 0x3f) )); OUT_HEX+=$h
  elif (( cp <= 0xffff )); then
    printf -v h '%02X' $(( 0xe0 | (cp >> 12) )); OUT_HEX+=$h
    printf -v h '%02X' $(( 0x80 | ((cp >> 6) & 0x3f) )); OUT_HEX+=$h
    printf -v h '%02X' $(( 0x80 | (cp & 0x3f) )); OUT_HEX+=$h
  else
    printf -v h '%02X' $(( 0xf0 | (cp >> 18) )); OUT_HEX+=$h
    printf -v h '%02X' $(( 0x80 | ((cp >> 12) & 0x3f) )); OUT_HEX+=$h
    printf -v h '%02X' $(( 0x80 | ((cp >> 6) & 0x3f) )); OUT_HEX+=$h
    printf -v h '%02X' $(( 0x80 | (cp & 0x3f) )); OUT_HEX+=$h
  fi
}

parse_string() {
  local c h c2 c3 c4
  local -i b b2 b3 b4 cp u1 u2
  OUT_HEX=''
  (( P <= ${#S} )) || return 1
  [[ ${S[P]} == '"' ]] || return 1
  (( P += 1 ))
  while (( P <= ${#S} )); do
    get_byte; b=$B
    if (( b == 34 )); then
      (( P += 1 ))
      return 0
    elif (( b == 92 )); then
      (( P += 1 ))
      (( P <= ${#S} )) || return 1
      c=${S[P]}
      case "$c" in
        '"') OUT_HEX+='22'; (( P += 1 )) ;;
        $'\\') OUT_HEX+='5C'; (( P += 1 )) ;;
        '/') OUT_HEX+='2F'; (( P += 1 )) ;;
        b) OUT_HEX+='08'; (( P += 1 )) ;;
        f) OUT_HEX+='0C'; (( P += 1 )) ;;
        n) OUT_HEX+='0A'; (( P += 1 )) ;;
        r) OUT_HEX+='0D'; (( P += 1 )) ;;
        t) OUT_HEX+='09'; (( P += 1 )) ;;
        u)
          (( P += 1 ))
          (( P + 3 <= ${#S} )) || return 1
          h=${S[P,P+3]}
          [[ $h == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
          u1=$(( 16#$h )); (( P += 4 ))
          if (( u1 >= 0xd800 && u1 <= 0xdbff )); then
            (( P + 5 <= ${#S} )) || return 1
            [[ ${S[P,P+1]} == $'\\u' ]] || return 1
            (( P += 2 ))
            h=${S[P,P+3]}
            [[ $h == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
            u2=$(( 16#$h )); (( P += 4 ))
            (( u2 >= 0xdc00 && u2 <= 0xdfff )) || return 1
            cp=$(( 0x10000 + ((u1 - 0xd800) << 10) + (u2 - 0xdc00) ))
          else
            (( u1 < 0xdc00 || u1 > 0xdfff )) || return 1
            cp=$u1
          fi
          append_cp_hex $cp
          ;;
        *) return 1 ;;
      esac
    elif (( b < 32 )); then
      return 1
    elif (( b < 128 )); then
      printf -v h '%02X' $b
      OUT_HEX+=$h
      (( P += 1 ))
    elif (( b >= 194 && b <= 223 )); then
      (( P + 1 <= ${#S} )) || return 1
      (( P += 1 )); get_byte; b2=$B
      (( b2 >= 128 && b2 <= 191 )) || return 1
      printf -v h '%02X' $b; OUT_HEX+=$h
      printf -v h '%02X' $b2; OUT_HEX+=$h
      (( P += 1 ))
    elif (( b >= 224 && b <= 239 )); then
      (( P + 2 <= ${#S} )) || return 1
      (( P += 1 )); get_byte; b2=$B
      (( P += 1 )); get_byte; b3=$B
      (( b2 >= 128 && b2 <= 191 && b3 >= 128 && b3 <= 191 )) || return 1
      (( b != 224 || b2 >= 160 )) || return 1
      (( b != 237 || b2 <= 159 )) || return 1
      printf -v h '%02X' $b; OUT_HEX+=$h
      printf -v h '%02X' $b2; OUT_HEX+=$h
      printf -v h '%02X' $b3; OUT_HEX+=$h
      (( P += 1 ))
    elif (( b >= 240 && b <= 244 )); then
      (( P + 3 <= ${#S} )) || return 1
      (( P += 1 )); get_byte; b2=$B
      (( P += 1 )); get_byte; b3=$B
      (( P += 1 )); get_byte; b4=$B
      (( b2 >= 128 && b2 <= 191 && b3 >= 128 && b3 <= 191 && b4 >= 128 && b4 <= 191 )) || return 1
      (( b != 240 || b2 >= 144 )) || return 1
      (( b != 244 || b2 <= 143 )) || return 1
      printf -v h '%02X' $b; OUT_HEX+=$h
      printf -v h '%02X' $b2; OUT_HEX+=$h
      printf -v h '%02X' $b3; OUT_HEX+=$h
      printf -v h '%02X' $b4; OUT_HEX+=$h
      (( P += 1 ))
    else
      return 1
    fi
  done
  return 1
}

parse_number() {
  local c
  local -i b
  (( P <= ${#S} )) || return 1
  c=${S[P]}
  if [[ $c == '-' ]]; then (( P += 1 )); (( P <= ${#S} )) || return 1; fi
  get_byte; b=$B
  if (( b == 48 )); then
    (( P += 1 ))
    get_byte
    (( B < 48 || B > 57 )) || return 1
  elif (( b >= 49 && b <= 57 )); then
    while true; do
      get_byte
      (( B >= 48 && B <= 57 )) || break
      (( P += 1 ))
    done
  else
    return 1
  fi
  if (( P <= ${#S} )) && [[ ${S[P]} == '.' ]]; then
    (( P += 1 )); get_byte; (( B >= 48 && B <= 57 )) || return 1
    while true; do get_byte; (( B >= 48 && B <= 57 )) || break; (( P += 1 )); done
  fi
  if (( P <= ${#S} )) && [[ ${S[P]} == [eE] ]]; then
    (( P += 1 ))
    if (( P <= ${#S} )) && [[ ${S[P]} == [+-] ]]; then (( P += 1 )); fi
    get_byte; (( B >= 48 && B <= 57 )) || return 1
    while true; do get_byte; (( B >= 48 && B <= 57 )) || break; (( P += 1 )); done
  fi
  return 0
}

reset_result() {
  R_TYPE=''; R_HEX=''; R_BOOL=''; R_KEYS=''
  R_KIND_TYPE=''; R_KIND_HEX=''
  R_ACTIVE_TYPE=''; R_ACTIVE_BOOL=''
  R_NAME_TYPE=''; R_NAME_HEX=''
  R_ROWS_TYPE=''; R_ROWS_OK=0; R_ROWS_NAMES=''
  R_DATA_TYPE=''; R_DATA_ROWS_TYPE=''; R_DATA_ROWS_OK=0; R_DATA_ROWS_NAMES=''
  R_ARRAY_OK=0; R_ARRAY_NAMES=''
}

parse_value() {
  local c lit chunk
  local -i litlen
  reset_result
  skip_ws
  (( P <= ${#S} )) || return 1
  c=${S[P]}
  case "$c" in
    '"')
      parse_string || return 1
      R_TYPE=string; R_HEX=$OUT_HEX
      ;;
    '{') parse_object || return 1 ;;
    '[') parse_array || return 1 ;;
    t|f|n)
      case "$c" in
        t) lit=true; R_TYPE=boolean; R_BOOL=true ;;
        f) lit=false; R_TYPE=boolean; R_BOOL=false ;;
        n) lit=null; R_TYPE=null ;;
      esac
      litlen=${#lit}
      chunk=${S[P,P+litlen-1]}
      [[ $chunk == $lit ]] || return 1
      (( P += litlen ))
      ;;
    '-'|[0-9])
      parse_number || return 1
      R_TYPE=number
      ;;
    *) return 1 ;;
  esac
  return 0
}

parse_object() {
  local key keyhex child_type child_hex child_bool
  local o_keys o_kind_type o_kind_hex o_active_type o_active_bool o_name_type o_name_hex
  local o_rows_type o_rows_ok o_rows_names o_data_type o_data_rows_type o_data_rows_ok o_data_rows_names
  local -i have_pair
  (( DEPTH += 1 )); (( DEPTH <= 128 )) || { (( DEPTH -= 1 )); return 1; }
  (( P += 1 )); skip_ws
  o_keys=''; o_kind_type=missing; o_kind_hex=''
  o_active_type=missing; o_active_bool=''; o_name_type=missing; o_name_hex=''
  o_rows_type=missing; o_rows_ok=0; o_rows_names=''
  o_data_type=missing; o_data_rows_type=missing; o_data_rows_ok=0; o_data_rows_names=''
  if [[ ${S[P]} == '}' ]]; then
    (( P += 1 )); (( DEPTH -= 1 ))
  else
    while true; do
      parse_string || { (( DEPTH -= 1 )); return 1; }
      keyhex=$OUT_HEX
      # Reconstitute only for diagnostics-free parser flow; decoded hex is the key identity.
      (( P <= ${#S} )) || { (( DEPTH -= 1 )); return 1; }
      skip_ws
      [[ ${S[P]} == ':' ]] || { (( DEPTH -= 1 )); return 1; }
      (( P += 1 ))
      parse_value || { (( DEPTH -= 1 )); return 1; }
      child_type=$R_TYPE; child_hex=$R_HEX; child_bool=$R_BOOL
      o_keys+="${keyhex},"
      case "$keyhex" in
        6B696E64) o_kind_type=$child_type; o_kind_hex=$child_hex ;;
        616374697665) o_active_type=$child_type; o_active_bool=$child_bool ;;
        6E616D65) o_name_type=$child_type; o_name_hex=$child_hex ;;
        726F7773) o_rows_type=$child_type; o_rows_ok=$R_ARRAY_OK; o_rows_names=$R_ARRAY_NAMES ;;
        64617461)
          o_data_type=$child_type
          if [[ $child_type == object ]]; then
            o_data_rows_type=$R_ROWS_TYPE; o_data_rows_ok=$R_ROWS_OK; o_data_rows_names=$R_ROWS_NAMES
          fi
          ;;
      esac
      skip_ws
      case "${S[P]}" in
        ',') (( P += 1 )); skip_ws ;;
        '}') (( P += 1 )); break ;;
        *) (( DEPTH -= 1 )); return 1 ;;
      esac
    done
    (( DEPTH -= 1 ))
  fi
  R_TYPE=object; R_KEYS=",${o_keys}"
  R_KIND_TYPE=$o_kind_type; R_KIND_HEX=$o_kind_hex
  R_ACTIVE_TYPE=$o_active_type; R_ACTIVE_BOOL=$o_active_bool
  R_NAME_TYPE=$o_name_type; R_NAME_HEX=$o_name_hex
  R_ROWS_TYPE=$o_rows_type; R_ROWS_OK=$o_rows_ok; R_ROWS_NAMES=$o_rows_names
  R_DATA_TYPE=$o_data_type; R_DATA_ROWS_TYPE=$o_data_rows_type
  R_DATA_ROWS_OK=$o_data_rows_ok; R_DATA_ROWS_NAMES=$o_data_rows_names
  return 0
}

parse_array() {
  local -i all_rows
  local arr_names item_type item_active_type item_active_bool item_name_type item_name_hex
  (( DEPTH += 1 )); (( DEPTH <= 128 )) || { (( DEPTH -= 1 )); return 1; }
  (( P += 1 )); skip_ws
  all_rows=1; arr_names=''
  if [[ ${S[P]} == ']' ]]; then
    (( P += 1 )); (( DEPTH -= 1 ))
  else
    while true; do
      parse_value || { (( DEPTH -= 1 )); return 1; }
      item_type=$R_TYPE; item_active_type=$R_ACTIVE_TYPE; item_active_bool=$R_ACTIVE_BOOL
      item_name_type=$R_NAME_TYPE; item_name_hex=$R_NAME_HEX
      if [[ $item_type != object || $item_active_type != boolean || $item_name_type != string || -z $item_name_hex ]]; then
        all_rows=0
      elif [[ $item_active_bool == true ]]; then
        arr_names+="${item_name_hex}:"
      fi
      skip_ws
      case "${S[P]}" in
        ',') (( P += 1 )); skip_ws ;;
        ']') (( P += 1 )); break ;;
        *) (( DEPTH -= 1 )); return 1 ;;
      esac
    done
    (( DEPTH -= 1 ))
  fi
  R_TYPE=array; R_ARRAY_OK=$all_rows; R_ARRAY_NAMES=${arr_names%:}
  return 0
}

# Validate and consume every physical JSONL record, accepting a final line without LF.
integer line_count=0 result_count=0 saw_result=0
 typeset -a ALL_NAMES
ALL_NAMES=()
exec 3< feed.jsonl || fail 'cannot open feed.jsonl'
while true; do
  line=''
  IFS= read -r line <&3
  read_status=$?
  if (( read_status != 0 )) && [[ -z $line ]]; then
    break
  fi
  (( line_count += 1 ))
  (( saw_result == 0 )) || { exec 3<&-; fail 'input follows the final result'; }
  # A terminal CR is the CR in a CRLF record; spaces are otherwise untouched.
  [[ $line == *$'\r' ]] && line=${line%$'\r'}
  S=$line; P=1; DEPTH=0
  PARSE_OK=1
  parse_value || { exec 3<&-; fail "invalid JSON on line $line_count"; }
  skip_ws
  (( P > ${#S} )) || { exec 3<&-; fail "trailing data on line $line_count"; }
  [[ $R_TYPE == object ]] || { exec 3<&-; fail "line $line_count is not an object"; }
  [[ $R_KIND_TYPE == string ]] || { exec 3<&-; fail "line $line_count lacks a string kind"; }
  kind_hex=$R_KIND_HEX
  case "$kind_hex" in
    64617461) payload_hex=64617461 ;;
    726573756C74) payload_hex=726573756C74 ;;
    6572726F72) payload_hex=6572726F72 ;;
    6C6F67) payload_hex=6C6F67 ;;
    70726F6772657373) payload_hex=70726F6772657373 ;;
    *) exec 3<&-; fail "unknown kind on line $line_count" ;;
  esac
  [[ $R_KEYS == *",${payload_hex},"* ]] || { exec 3<&-; fail "line $line_count lacks its kind payload"; }
  case "$kind_hex" in
    6572726F72) exec 3<&-; fail 'feed contains an error event' ;;
    64617461)
      [[ $R_DATA_TYPE == object && $R_DATA_ROWS_TYPE == array && $R_DATA_ROWS_OK == 1 ]] || {
        exec 3<&-; fail "invalid data.rows on line $line_count"
      }
      if [[ -n $R_DATA_ROWS_NAMES ]]; then
        local_names=( ${(s.:.)R_DATA_ROWS_NAMES} )
        ALL_NAMES+=( "${local_names[@]}" )
      fi
      ;;
    726573756C74) (( result_count += 1 )); saw_result=1 ;;
    6C6F67|70726F6772657373) ;;
  esac
  if (( read_status != 0 )); then break; fi
done
exec 3<&-
(( line_count > 0 )) || fail 'feed.jsonl is empty'
(( result_count == 1 && saw_result == 1 )) || fail 'feed must contain exactly one final result'

# All input has been validated. Prepare output only now, in a private directory
# within ROOT; the old names.json is replaced only by the final rename.
tmpdir=$(mktemp -d "$PWD/.names.json.tmp.XXXXXXXX")
cmd_status=$?
(( cmd_status == 0 )) || fail 'cannot create temporary directory'
cleanup() {
  if [[ -n ${tmpdir:-} && -d $tmpdir ]]; then
    rm -rf -- "$tmpdir"
  fi
}
trap cleanup EXIT

: > "$tmpdir/names.hex" || fail 'cannot create temporary names file'
for name_hex in "${ALL_NAMES[@]}"; do
  printf '%s\n' "$name_hex" >> "$tmpdir/names.hex"
  cmd_status=$?
  (( cmd_status == 0 )) || fail 'cannot write temporary names file'
done
LC_ALL=C sort -u "$tmpdir/names.hex" > "$tmpdir/names.sorted"
cmd_status=$?
(( cmd_status == 0 )) || fail 'cannot sort names'

json='['
first=1
while IFS= read -r name_hex || [[ -n $name_hex ]]; do
  [[ -n $name_hex ]] || fail 'internal empty name'
  (( first == 1 )) || json+=','
  first=0
  json+='"'
  i=1
  while (( i <= ${#name_hex} )); do
    pair=${name_hex[i,i+1]}
    byte=$(( 16#$pair ))
    case "$pair" in
      22) json+='\"' ;;
      5C) json+='\\' ;;
      00|01|02|03|04|05|06|07|08|09|0A|0B|0C|0D|0E|0F|10|11|12|13|14|15|16|17|18|19|1A|1B|1C|1D|1E|1F)
        json+="\\u00${pair}"
        ;;
      *) printf -v ch '%b' "\\x${pair}"; json+=$ch ;;
    esac
    (( i += 2 ))
  done
  json+='"'
done < "$tmpdir/names.sorted"
json+=']'
printf '%s\n' "$json" > "$tmpdir/names.json"
cmd_status=$?
(( cmd_status == 0 )) || fail 'cannot write output'
mv -f -- "$tmpdir/names.json" names.json
cmd_status=$?
(( cmd_status == 0 )) || fail 'cannot replace names.json'
exit 0

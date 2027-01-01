#!/bin/zsh -f
# Validate JSON reports in ROOT/in and publish the sorted successful IDs.

emulate -LR zsh
export LC_ALL=C

fail() {
  print -u2 -r -- "solution.zsh: $*"
  exit 1
}

(( $# >= 1 )) || fail 'usage: solution.zsh ROOT [ARGS...]'
root=$1
[[ "$root" == /* ]] || root="$PWD/$root"
[[ -d "$root" ]] || fail "ROOT is not a directory: $root"
in_dir="$root/in"
[[ -d "$in_dir" ]] || fail "missing input directory: $in_dir"
out_path="$root/result.json"
if [[ -e "$out_path" || -L "$out_path" ]]; then
  [[ -f "$out_path" && ! -L "$out_path" ]] || fail "result path is not a regular file: $out_path"
  [[ -w "$out_path" ]] || fail "result file is not writable: $out_path"
else
  [[ -w "$root" ]] || fail "ROOT is not writable: $root"
fi

# Parser state. Positions are byte-based because LC_ALL=C is in effect.
JSON=''
P=1
JLEN=0
S_HEX=''
S_RAW=''
V_TYPE=''
V_RAW=''
V_HEX=''
V_BOOL=''
REPORT_ID_HEX=''
REPORT_ID_RAW=''

skip_ws() {
  local c
  while (( P <= JLEN )); do
    c=${JSON[$P]}
    case "$c" in
      ' '|$'\t'|$'\r'|$'\n') (( P++ )) ;;
      *) break ;;
    esac
  done
}

append_codepoint() {
  local cp=$1 b hx
  if (( cp <= 0x7f )); then
    printf -v hx '%02x' "$cp" || return 1
    S_HEX+="$hx"
  elif (( cp <= 0x7ff )); then
    b=$(( 0xc0 | (cp >> 6) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
    b=$(( 0x80 | (cp & 0x3f) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
  elif (( cp <= 0xffff )); then
    b=$(( 0xe0 | (cp >> 12) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
    b=$(( 0x80 | ((cp >> 6) & 0x3f) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
    b=$(( 0x80 | (cp & 0x3f) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
  elif (( cp <= 0x10ffff )); then
    b=$(( 0xf0 | (cp >> 18) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
    b=$(( 0x80 | ((cp >> 12) & 0x3f) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
    b=$(( 0x80 | ((cp >> 6) & 0x3f) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
    b=$(( 0x80 | (cp & 0x3f) )); printf -v hx '%02x' "$b" || return 1; S_HEX+="$hx"
  else
    return 1
  fi
}

read_u4() {
  local h='' c i
  for i in 1 2 3 4; do
    (( P <= JLEN )) || return 1
    c=${JSON[$P]}
    [[ "$c" == [0-9a-fA-F] ]] || return 1
    h+="$c"
    (( P++ ))
  done
  UCODE=$(( 16#$h ))
}

parse_string() {
  local start c e cp low hx
  (( P <= JLEN )) && [[ ${JSON[$P]} == '"' ]] || return 1
  start=$P
  (( P++ ))
  S_HEX=''
  while (( P <= JLEN )); do
    c=${JSON[$P]}
    (( P++ ))
    if [[ "$c" == '"' ]]; then
      S_RAW=${JSON[$start,$(( P - 1 ))]}
      return 0
    elif [[ "$c" == $'\\' ]]; then
      (( P <= JLEN )) || return 1
      e=${JSON[$P]}
      (( P++ ))
      case "$e" in
        '"') cp=34 ;;
        $'\\') cp=92 ;;
        '/') cp=47 ;;
        b) cp=8 ;;
        f) cp=12 ;;
        n) cp=10 ;;
        r) cp=13 ;;
        t) cp=9 ;;
        u)
          read_u4 || return 1
          cp=$UCODE
          if (( cp >= 0xd800 && cp <= 0xdbff )); then
            (( P + 5 <= JLEN )) || return 1
            [[ ${JSON[$P]} == $'\\' && ${JSON[$((P + 1))]} == u ]] || return 1
            (( P += 2 ))
            read_u4 || return 1
            low=$UCODE
            (( low >= 0xdc00 && low <= 0xdfff )) || return 1
            cp=$(( 0x10000 + ((cp - 0xd800) << 10) + (low - 0xdc00) ))
          elif (( cp >= 0xdc00 && cp <= 0xdfff )); then
            return 1
          fi
          ;;
        *) return 1 ;;
      esac
      append_codepoint "$cp" || return 1
    else
      # Literal control bytes are forbidden by JSON. UTF-8 validity is checked before parsing.
      printf -v hx '%02x' "'$c" || return 1
      (( 16#$hx >= 0x20 )) || return 1
      S_HEX+="$hx"
    fi
  done
  return 1
}

parse_number() {
  local c
  if [[ ${JSON[$P]} == '-' ]]; then (( P++ )); fi
  (( P <= JLEN )) || return 1
  c=${JSON[$P]}
  if [[ "$c" == '0' ]]; then
    (( P++ ))
  elif [[ "$c" == [1-9] ]]; then
    (( P++ ))
    while (( P <= JLEN )) && [[ ${JSON[$P]} == [0-9] ]]; do (( P++ )); done
  else
    return 1
  fi
  if (( P <= JLEN )) && [[ ${JSON[$P]} == '.' ]]; then
    (( P++ ))
    (( P <= JLEN )) && [[ ${JSON[$P]} == [0-9] ]] || return 1
    while (( P <= JLEN )) && [[ ${JSON[$P]} == [0-9] ]]; do (( P++ )); done
  fi
  if (( P <= JLEN )) && [[ ${JSON[$P]} == [eE] ]]; then
    (( P++ ))
    if (( P <= JLEN )) && [[ ${JSON[$P]} == [+-] ]]; then (( P++ )); fi
    (( P <= JLEN )) && [[ ${JSON[$P]} == [0-9] ]] || return 1
    while (( P <= JLEN )) && [[ ${JSON[$P]} == [0-9] ]]; do (( P++ )); done
  fi
  V_TYPE=number
  V_RAW=''
  V_HEX=''
}

parse_array() {
  (( P++ ))
  skip_ws
  if (( P <= JLEN )) && [[ ${JSON[$P]} == ']' ]]; then (( P++ )); V_TYPE=array; return 0; fi
  while true; do
    parse_value || return 1
    skip_ws
    (( P <= JLEN )) || return 1
    if [[ ${JSON[$P]} == ']' ]]; then (( P++ )); V_TYPE=array; return 0; fi
    [[ ${JSON[$P]} == ',' ]] || return 1
    (( P++ ))
    skip_ws
  done
}

parse_object() {
  local keyhex
  (( P++ ))
  skip_ws
  if (( P <= JLEN )) && [[ ${JSON[$P]} == '}' ]]; then (( P++ )); V_TYPE=object; return 0; fi
  while true; do
    parse_string || return 1
    keyhex=$S_HEX
    skip_ws
    (( P <= JLEN )) && [[ ${JSON[$P]} == ':' ]] || return 1
    (( P++ ))
    skip_ws
    parse_value || return 1
    skip_ws
    (( P <= JLEN )) || return 1
    if [[ ${JSON[$P]} == '}' ]]; then (( P++ )); V_TYPE=object; return 0; fi
    [[ ${JSON[$P]} == ',' ]] || return 1
    (( P++ ))
    skip_ws
  done
}

parse_value() {
  local c lit i
  skip_ws
  (( P <= JLEN )) || return 1
  c=${JSON[$P]}
  case "$c" in
    '"')
      parse_string || return 1
      V_TYPE=string; V_RAW=$S_RAW; V_HEX=$S_HEX; V_BOOL=''
      ;;
    '{') parse_object || return 1 ;;
    '[') parse_array || return 1 ;;
    t|f|n)
      if [[ "$c" == t ]]; then lit=true; V_TYPE=bool; V_BOOL=true
      elif [[ "$c" == f ]]; then lit=false; V_TYPE=bool; V_BOOL=false
      else lit=null; V_TYPE=null; V_BOOL=''
      fi
      for (( i=1; i<=${#lit}; i++ )); do
        (( P <= JLEN )) && [[ ${JSON[$P]} == ${lit[$i]} ]] || return 1
        (( P++ ))
      done
      ;;
    '-'|[0-9]) parse_number || return 1 ;;
    *) return 1 ;;
  esac
}

parse_report() {
  local keyhex have_id=0 have_ok=0 id_hex='' id_raw='' okval=''
  P=1
  JLEN=${#JSON}
  skip_ws
  (( P <= JLEN )) && [[ ${JSON[$P]} == '{' ]] || return 1
  (( P++ ))
  skip_ws
  if (( P <= JLEN )) && [[ ${JSON[$P]} == '}' ]]; then (( P++ )); else
    while true; do
      parse_string || return 1
      keyhex=$S_HEX
      skip_ws
      (( P <= JLEN )) && [[ ${JSON[$P]} == ':' ]] || return 1
      (( P++ ))
      skip_ws
      parse_value || return 1
      if [[ "$keyhex" == 6964 ]]; then
        [[ "$V_TYPE" == string ]] || return 1
        have_id=1; id_hex=$V_HEX; id_raw=$V_RAW
      elif [[ "$keyhex" == 6f6b ]]; then
        [[ "$V_TYPE" == bool ]] || return 1
        have_ok=1; okval=$V_BOOL
      fi
      skip_ws
      (( P <= JLEN )) || return 1
      if [[ ${JSON[$P]} == '}' ]]; then (( P++ )); break; fi
      [[ ${JSON[$P]} == ',' ]] || return 1
      (( P++ ))
      skip_ws
    done
  fi
  skip_ws
  (( P > JLEN )) || return 1
  (( have_id == 1 && have_ok == 1 )) || return 1
  [[ -n "$id_hex" ]] || return 1
  REPORT_ID_HEX=$id_hex
  REPORT_ID_RAW=$id_raw
  REPORT_OK=$okval
  return 0
}

# NUL cannot be represented in shell variables, so reject it from the raw file first.
files=( "$in_dir"/*.json(ND) )
sort_keys=()
sort_json=()
for file in "${files[@]}"; do
  [[ -f "$file" && ! -L "$file" ]] || continue
  [[ -r "$file" ]] || fail "unreadable report: $file"
  iconv -f UTF-8 -t UTF-8 "$file" >/dev/null 2>&1 || fail "invalid UTF-8 report: $file"
  rawhex=$(od -An -v -t x1 "$file") || fail "cannot read report: $file"
  for byte in ${(z)rawhex}; do
    [[ "$byte" == 00 ]] && fail "NUL byte in report: $file"
  done
  JSON=$(<"$file") || fail "cannot read report: $file"
  parse_report || fail "invalid report: $file"
  if [[ "$REPORT_OK" == true ]]; then
    sort_keys+=( "$REPORT_ID_HEX" )
    sort_json+=( "$REPORT_ID_RAW" )
  fi
done

# Stable insertion sort; fixed-width hexadecimal UTF-8 byte keys sort by Unicode ordinal.
for (( i=2; i<=${#sort_keys}; i++ )); do
  key=${sort_keys[$i]}
  literal=${sort_json[$i]}
  j=$(( i - 1 ))
  while (( j >= 1 )) && [[ "$key" < "${sort_keys[$j]}" ]]; do
    sort_keys[$((j + 1))]=${sort_keys[$j]}
    sort_json[$((j + 1))]=${sort_json[$j]}
    (( j-- ))
  done
  sort_keys[$((j + 1))]=$key
  sort_json[$((j + 1))]=$literal
done

result='['
for (( i=1; i<=${#sort_json}; i++ )); do
  (( i > 1 )) && result+=','
  result+=${sort_json[$i]}
done
result+=']'
printf '%s\n' "$result" > "$out_path" || fail "cannot write result: $out_path"
exit 0

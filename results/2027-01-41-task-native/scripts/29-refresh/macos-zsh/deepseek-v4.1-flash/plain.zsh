#!/bin/zsh

# Work with raw UTF-8 bytes; validation and decoding are done by the parser.
setopt no_multibyte

typeset JSON_S='' JSON_P=0 JSON_N=0 JSON_U=0 JSON_CP=0 JSON_STR=''
typeset PV_TYPE='' PV_STR='' PV_BOOL=''
typeset KEY_ENABLED='' KEY_FAILED='' KEY_NAME=''
typeset SETTINGS_ENABLED='' JOB_FAILED='' JOB_NAME=''

json_skip_ws() {
  local c
  local -i b
  while (( JSON_P < JSON_N )); do
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    case $b in
      32|9|10|13) (( JSON_P += 1 )) ;;
      *) break ;;
    esac
  done
  return 0
}

json_parse_hex4() {
  local c
  local -i i b v=0
  (( JSON_P + 4 <= JSON_N )) || return 1
  for (( i = 0; i < 4; i++ )); do
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    if (( b >= 48 && b <= 57 )); then
      (( v = v * 16 + (b - 48) ))
    elif (( b >= 65 && b <= 70 )); then
      (( v = v * 16 + (b - 55) ))
    elif (( b >= 97 && b <= 102 )); then
      (( v = v * 16 + (b - 87) ))
    else
      return 1
    fi
    (( JSON_P += 1 ))
  done
  JSON_U=$v
  return 0
}

json_parse_utf8() {
  local c
  local -i b b1 b2 b3 cp
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  if (( b >= 0xC2 && b <= 0xDF )); then
    (( JSON_P + 1 < JSON_N )) || return 1
    c=${JSON_S:$(( JSON_P + 1 )):1}
    (( b1 = #c ))
    (( b1 >= 0x80 && b1 <= 0xBF )) || return 1
    (( cp = ((b & 0x1F) << 6) | (b1 & 0x3F) ))
    (( JSON_P += 2 ))
  elif (( b >= 0xE0 && b <= 0xEF )); then
    (( JSON_P + 2 < JSON_N )) || return 1
    c=${JSON_S:$(( JSON_P + 1 )):1}
    (( b1 = #c ))
    c=${JSON_S:$(( JSON_P + 2 )):1}
    (( b2 = #c ))
    (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
    if (( b == 0xE0 )); then
      (( b1 >= 0xA0 && b1 <= 0xBF )) || return 1
    elif (( b == 0xED )); then
      (( b1 >= 0x80 && b1 <= 0x9F )) || return 1
    else
      (( b1 >= 0x80 && b1 <= 0xBF )) || return 1
    fi
    (( cp = ((b & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F) ))
    (( JSON_P += 3 ))
  elif (( b >= 0xF0 && b <= 0xF4 )); then
    (( JSON_P + 3 < JSON_N )) || return 1
    c=${JSON_S:$(( JSON_P + 1 )):1}
    (( b1 = #c ))
    c=${JSON_S:$(( JSON_P + 2 )):1}
    (( b2 = #c ))
    c=${JSON_S:$(( JSON_P + 3 )):1}
    (( b3 = #c ))
    (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
    (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
    if (( b == 0xF0 )); then
      (( b1 >= 0x90 && b1 <= 0xBF )) || return 1
    elif (( b == 0xF4 )); then
      (( b1 >= 0x80 && b1 <= 0x8F )) || return 1
    else
      (( b1 >= 0x80 && b1 <= 0xBF )) || return 1
    fi
    (( cp = ((b & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F) ))
    (( JSON_P += 4 ))
  else
    return 1
  fi
  JSON_CP=$cp
  return 0
}

json_parse_string() {
  local c out='' h
  local -i b cp hi lo
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  (( b == 34 )) || return 1
  (( JSON_P += 1 ))
  while (( JSON_P < JSON_N )); do
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    if (( b == 34 )); then
      (( JSON_P += 1 ))
      JSON_STR=$out
      return 0
    elif (( b == 92 )); then
      (( JSON_P += 1 ))
      (( JSON_P < JSON_N )) || return 1
      c=${JSON_S:$JSON_P:1}
      (( b = #c ))
      case $b in
        34) cp=34; (( JSON_P += 1 )) ;;
        92) cp=92; (( JSON_P += 1 )) ;;
        47) cp=47; (( JSON_P += 1 )) ;;
        98) cp=8; (( JSON_P += 1 )) ;;
        102) cp=12; (( JSON_P += 1 )) ;;
        110) cp=10; (( JSON_P += 1 )) ;;
        114) cp=13; (( JSON_P += 1 )) ;;
        116) cp=9; (( JSON_P += 1 )) ;;
        117)
          (( JSON_P += 1 ))
          json_parse_hex4 || return 1
          (( cp = JSON_U ))
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            (( JSON_P + 2 <= JSON_N )) || return 1
            c=${JSON_S:$JSON_P:1}
            (( b = #c ))
            (( b == 92 )) || return 1
            c=${JSON_S:$(( JSON_P + 1 )):1}
            (( b = #c ))
            (( b == 117 )) || return 1
            (( JSON_P += 2 ))
            json_parse_hex4 || return 1
            (( lo = JSON_U ))
            (( lo >= 0xDC00 && lo <= 0xDFFF )) || return 1
            (( hi = cp ))
            (( cp = 0x10000 + ((hi - 0xD800) << 10) + (lo - 0xDC00) ))
          elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            return 1
          fi
          ;;
        *) return 1 ;;
      esac
      printf -v h '%08d' "$cp"
      out+=$h
    else
      if (( b < 0x20 )); then
        return 1
      elif (( b <= 0x7F )); then
        (( cp = b ))
        (( JSON_P += 1 ))
      else
        json_parse_utf8 || return 1
        (( cp = JSON_CP ))
      fi
      printf -v h '%08d' "$cp"
      out+=$h
    fi
  done
  return 1
}

json_parse_number() {
  local c
  local -i b
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  if (( b == 45 )); then
    (( JSON_P += 1 ))
  fi
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  if (( b == 48 )); then
    (( JSON_P += 1 ))
  elif (( b >= 49 && b <= 57 )); then
    (( JSON_P += 1 ))
    while (( JSON_P < JSON_N )); do
      c=${JSON_S:$JSON_P:1}
      (( b = #c ))
      (( b >= 48 && b <= 57 )) || break
      (( JSON_P += 1 ))
    done
  else
    return 1
  fi
  if (( JSON_P < JSON_N )); then
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    if (( b == 46 )); then
      (( JSON_P += 1 ))
      (( JSON_P < JSON_N )) || return 1
      c=${JSON_S:$JSON_P:1}
      (( b = #c ))
      (( b >= 48 && b <= 57 )) || return 1
      (( JSON_P += 1 ))
      while (( JSON_P < JSON_N )); do
        c=${JSON_S:$JSON_P:1}
        (( b = #c ))
        (( b >= 48 && b <= 57 )) || break
        (( JSON_P += 1 ))
      done
    fi
  fi
  if (( JSON_P < JSON_N )); then
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    if (( b == 101 || b == 69 )); then
      (( JSON_P += 1 ))
      (( JSON_P < JSON_N )) || return 1
      c=${JSON_S:$JSON_P:1}
      (( b = #c ))
      if (( b == 43 || b == 45 )); then
        (( JSON_P += 1 ))
      fi
      (( JSON_P < JSON_N )) || return 1
      c=${JSON_S:$JSON_P:1}
      (( b = #c ))
      (( b >= 48 && b <= 57 )) || return 1
      (( JSON_P += 1 ))
      while (( JSON_P < JSON_N )); do
        c=${JSON_S:$JSON_P:1}
        (( b = #c ))
        (( b >= 48 && b <= 57 )) || break
        (( JSON_P += 1 ))
      done
    fi
  fi
  return 0
}

json_parse_literal() {
  local lit=$1
  local -i len=${#1}
  (( JSON_P + len <= JSON_N )) || return 1
  [[ ${JSON_S:$JSON_P:$len} == "$lit" ]] || return 1
  (( JSON_P += len ))
  return 0
}

json_parse_object() {
  local -A seen
  local c key sk
  local -i b
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  (( b == 123 )) || return 1
  (( JSON_P += 1 ))
  json_skip_ws
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  if (( b == 125 )); then
    (( JSON_P += 1 ))
    return 0
  fi
  while :; do
    json_skip_ws
    (( JSON_P < JSON_N )) || return 1
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    (( b == 34 )) || return 1
    json_parse_string || return 1
    key=$JSON_STR
    sk="k$key"
    if (( ${+seen[$sk]} )); then
      return 1
    fi
    seen[$sk]=1
    json_skip_ws
    (( JSON_P < JSON_N )) || return 1
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    (( b == 58 )) || return 1
    (( JSON_P += 1 ))
    json_parse_value || return 1
    json_skip_ws
    (( JSON_P < JSON_N )) || return 1
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    if (( b == 44 )); then
      (( JSON_P += 1 ))
    elif (( b == 125 )); then
      (( JSON_P += 1 ))
      return 0
    else
      return 1
    fi
  done
}

json_parse_array() {
  local c
  local -i b
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  (( b == 91 )) || return 1
  (( JSON_P += 1 ))
  json_skip_ws
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  if (( b == 93 )); then
    (( JSON_P += 1 ))
    return 0
  fi
  while :; do
    json_parse_value || return 1
    json_skip_ws
    (( JSON_P < JSON_N )) || return 1
    c=${JSON_S:$JSON_P:1}
    (( b = #c ))
    if (( b == 44 )); then
      (( JSON_P += 1 ))
    elif (( b == 93 )); then
      (( JSON_P += 1 ))
      return 0
    else
      return 1
    fi
  done
}

json_parse_value() {
  local c
  local -i b
  json_skip_ws
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  PV_TYPE=''
  PV_STR=''
  PV_BOOL=''
  case $b in
    123)
      json_parse_object || return 1
      PV_TYPE=object
      ;;
    91)
      json_parse_array || return 1
      PV_TYPE=array
      ;;
    34)
      json_parse_string || return 1
      PV_TYPE=string
      PV_STR=$JSON_STR
      ;;
    116)
      json_parse_literal true || return 1
      PV_TYPE=bool
      PV_BOOL=true
      ;;
    102)
      json_parse_literal false || return 1
      PV_TYPE=bool
      PV_BOOL=false
      ;;
    110)
      json_parse_literal null || return 1
      PV_TYPE=null
      ;;
    45|48|49|50|51|52|53|54|55|56|57)
      json_parse_number || return 1
      PV_TYPE=number
      ;;
    *)
      return 1
      ;;
  esac
  return 0
}

json_parse_document() {
  local mode=$1
  local -A seen
  local c key sk
  local -i b had_enabled=0 enabled_val=0 had_failed=0 failed_val=0 had_name=0
  local name_hex='' pv_type pv_str pv_bool

  JSON_P=0
  JSON_N=${#JSON_S}
  if (( JSON_N >= 3 )); then
    if [[ ${JSON_S:0:3} == $'\xef\xbb\xbf' ]]; then
      (( JSON_P = 3 ))
    fi
  fi
  json_skip_ws
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  (( b == 123 )) || return 1
  (( JSON_P += 1 ))
  json_skip_ws
  (( JSON_P < JSON_N )) || return 1
  c=${JSON_S:$JSON_P:1}
  (( b = #c ))
  if (( b == 125 )); then
    (( JSON_P += 1 ))
  else
    while :; do
      json_skip_ws
      (( JSON_P < JSON_N )) || return 1
      c=${JSON_S:$JSON_P:1}
      (( b = #c ))
      (( b == 34 )) || return 1
      json_parse_string || return 1
      key=$JSON_STR
      sk="k$key"
      if (( ${+seen[$sk]} )); then
        return 1
      fi
      seen[$sk]=1
      json_skip_ws
      (( JSON_P < JSON_N )) || return 1
      c=${JSON_S:$JSON_P:1}
      (( b = #c ))
      (( b == 58 )) || return 1
      (( JSON_P += 1 ))
      json_parse_value || return 1
      pv_type=$PV_TYPE
      pv_str=$PV_STR
      pv_bool=$PV_BOOL

      if [[ $mode == settings ]]; then
        if [[ $key == "$KEY_ENABLED" ]]; then
          [[ $pv_type == bool ]] || return 1
          had_enabled=1
          if [[ $pv_bool == true ]]; then
            enabled_val=1
          else
            enabled_val=0
          fi
        fi
      else
        if [[ $key == "$KEY_FAILED" ]]; then
          [[ $pv_type == bool ]] || return 1
          had_failed=1
          if [[ $pv_bool == true ]]; then
            failed_val=1
          else
            failed_val=0
          fi
        elif [[ $key == "$KEY_NAME" ]]; then
          [[ $pv_type == string ]] || return 1
          [[ -n $pv_str ]] || return 1
          had_name=1
          name_hex=$pv_str
        fi
      fi

      json_skip_ws
      (( JSON_P < JSON_N )) || return 1
      c=${JSON_S:$JSON_P:1}
      (( b = #c ))
      if (( b == 44 )); then
        (( JSON_P += 1 ))
      elif (( b == 125 )); then
        (( JSON_P += 1 ))
        break
      else
        return 1
      fi
    done
  fi
  json_skip_ws
  (( JSON_P == JSON_N )) || return 1

  if [[ $mode == settings ]]; then
    (( had_enabled == 1 )) || return 1
    SETTINGS_ENABLED=$enabled_val
  else
    (( had_failed == 1 && had_name == 1 )) || return 1
    JOB_FAILED=$failed_val
    JOB_NAME=$name_hex
  fi
  return 0
}

json_ascii_canon() {
  local s=$1 c h out=''
  local -i i
  for (( i = 0; i < ${#s}; i++ )); do
    c=${s:$i:1}
    printf -v h '%08d' "$(( #c ))"
    out+=$h
  done
  REPLY=$out
  return 0
}

hex_to_json_string() {
  local hex=$1 out='"' enc
  local -i i len=${#1} cp v hi lo
  for (( i = 0; i < len; i += 8 )); do
    cp=$(( 10#${hex:$i:8} ))
    if (( cp <= 0xFFFF )); then
      printf -v enc '\\u%04x' "$cp"
    else
      (( v = cp - 0x10000 ))
      (( hi = 0xD800 + (v >> 10) ))
      (( lo = 0xDC00 + (v & 0x3FF) ))
      printf -v enc '\\u%04x\\u%04x' "$hi" "$lo"
    fi
    out+=$enc
  done
  out+='"'
  REPLY=$out
  return 0
}

cleanup_tmp() {
  if [[ -n $TMP_FILE && -e $TMP_FILE ]]; then
    rm -f "$TMP_FILE"
  fi
}

if (( $# < 1 )); then
  exit 1
fi

ROOT=$1
if [[ -z $ROOT ]]; then
  exit 1
fi
if [[ $ROOT != /* ]]; then
  ROOT="./$ROOT"
fi

if [[ ! -d $ROOT || -L $ROOT ]]; then
  exit 1
fi

SETTINGS_FILE="$ROOT/settings.json"
if [[ ! -f $SETTINGS_FILE || -L $SETTINGS_FILE ]]; then
  exit 1
fi
if ! JSON_S=$(<"$SETTINGS_FILE"); then
  exit 1
fi

json_ascii_canon enabled
KEY_ENABLED=$REPLY
json_ascii_canon failed
KEY_FAILED=$REPLY
json_ascii_canon name
KEY_NAME=$REPLY

if ! json_parse_document settings; then
  exit 1
fi

if (( SETTINGS_ENABLED == 0 )); then
  exit 0
fi

JOBS_DIR="$ROOT/jobs"
if [[ ! -d $JOBS_DIR || -L $JOBS_DIR ]]; then
  exit 1
fi
if [[ ! -r $JOBS_DIR || ! -x $JOBS_DIR ]]; then
  exit 1
fi

failed_names=()
for job_file in "$JOBS_DIR"/*(DN.); do
  job_base=${job_file:t}
  if [[ $job_base != *.json ]]; then
    continue
  fi
  if [[ ! -f $job_file || -L $job_file ]]; then
    continue
  fi
  if ! JSON_S=$(<"$job_file"); then
    exit 1
  fi
  if ! json_parse_document job; then
    exit 1
  fi
  if (( JOB_FAILED == 1 )); then
    failed_names+=("$JOB_NAME")
  fi
done

if (( ${#failed_names} == 0 )); then
  OUTPUT='[]'
else
  sorted_names=( ${(o)failed_names} )
  OUTPUT='['
  sep=''
  for name_hex in "${sorted_names[@]}"; do
    hex_to_json_string "$name_hex"
    OUTPUT+="$sep$REPLY"
    sep=','
  done
  OUTPUT+=']'
fi

OUT_FILE="$ROOT/failed.json"
if [[ -e $OUT_FILE || -L $OUT_FILE ]]; then
  if [[ ! -f $OUT_FILE || -L $OUT_FILE ]]; then
    exit 1
  fi
fi

TMP_FILE=''
cleanup() {
  cleanup_tmp
}
trap cleanup EXIT INT TERM HUP

if ! TMP_FILE=$(mktemp "$ROOT/.failed.json.XXXXXX"); then
  TMP_FILE=''
  exit 1
fi
if ! print -r -- "$OUTPUT" >| "$TMP_FILE"; then
  cleanup_tmp
  TMP_FILE=''
  exit 1
fi
if ! mv -f "$TMP_FILE" "$ROOT/failed.json"; then
  cleanup_tmp
  TMP_FILE=''
  exit 1
fi
TMP_FILE=''
exit 0

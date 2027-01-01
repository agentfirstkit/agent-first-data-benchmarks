#!/bin/zsh

emulate -R zsh

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

skip_ws() {
  while (( P <= N )); do
    ws_char=${JSON[P]}
    case $ws_char in
      ' ' | $'\t' | $'\r' | $'\n') (( P++ )) ;;
      *) break ;;
    esac
  done
}

parse_string() {
  local string_char escaped_char hex_digits hex_char codepoint decoded encoded
  STR_START=$P
  (( P <= N )) || return 1
  [[ ${JSON[P]} == '"' ]] || return 1
  (( P++ ))
  STR_VALUE=''
  STR_ASCII=1
  while (( P <= N )); do
    string_char=${JSON[P]}
    if [[ $string_char == '"' ]]; then
      STR_END=$P
      (( P++ ))
      return 0
    fi
    if [[ $string_char == $'\\' ]]; then
      (( P++ ))
      (( P <= N )) || return 1
      escaped_char=${JSON[P]}
      (( P++ ))
      case $escaped_char in
        '"') STR_VALUE+='"' ;;
        $'\\') STR_VALUE+=$'\\' ;;
        '/') STR_VALUE+='/' ;;
        b | f | n | r | t) STR_ASCII=0 ;;
        u)
          (( P + 3 <= N )) || return 1
          hex_digits=${JSON[$P,$((P + 3))]}
          for hex_char in ${(s::)hex_digits}; do
            case $hex_char in
              [0-9] | [a-f] | [A-F]) ;;
              *) return 1 ;;
            esac
          done
          codepoint=$(( 16#$hex_digits ))
          (( P += 4 ))
          if (( codepoint >= 0xD800 && codepoint <= 0xDBFF )); then
            (( P + 5 <= N )) || return 1
            [[ ${JSON[P]} == $'\\' && ${JSON[$((P + 1))]} == u ]] || return 1
            hex_digits=${JSON[$((P + 2)),$((P + 5))]}
            for hex_char in ${(s::)hex_digits}; do
              case $hex_char in
                [0-9] | [a-f] | [A-F]) ;;
                *) return 1 ;;
              esac
            done
            codepoint=$(( 16#$hex_digits ))
            (( codepoint >= 0xDC00 && codepoint <= 0xDFFF )) || return 1
            (( P += 6 ))
            STR_ASCII=0
          elif (( codepoint >= 0xDC00 && codepoint <= 0xDFFF )); then
            return 1
          elif (( codepoint >= 32 && codepoint <= 126 )); then
            printf -v encoded '%02x' $codepoint || return 1
            printf -v decoded '%b' "\\x${encoded}" || return 1
            STR_VALUE+=$decoded
          else
            STR_ASCII=0
          fi
          ;;
        *) return 1 ;;
      esac
      continue
    fi
    [[ $string_char == [[:cntrl:]] ]] && return 1
    if [[ $string_char == [[:ascii:]] ]]; then
      STR_VALUE+=$string_char
    else
      STR_ASCII=0
    fi
    (( P++ ))
  done
  return 1
}

parse_literal() {
  local literal_text=$1 literal_pos
  for (( literal_pos = 1; literal_pos <= ${#literal_text}; literal_pos++ )); do
    (( P <= N )) || return 1
    [[ ${JSON[P]} == ${literal_text[literal_pos]} ]] || return 1
    (( P++ ))
  done
  return 0
}

parse_number() {
  local number_char
  if (( P <= N )) && [[ ${JSON[P]} == '-' ]]; then
    (( P++ ))
  fi
  (( P <= N )) || return 1
  number_char=${JSON[P]}
  if [[ $number_char == '0' ]]; then
    (( P++ ))
    if (( P <= N )) && [[ ${JSON[P]} == [0-9] ]]; then
      return 1
    fi
  elif [[ $number_char == [1-9] ]]; then
    (( P++ ))
    while (( P <= N )) && [[ ${JSON[P]} == [0-9] ]]; do (( P++ )); done
  else
    return 1
  fi
  if (( P <= N )) && [[ ${JSON[P]} == '.' ]]; then
    (( P++ ))
    (( P <= N )) && [[ ${JSON[P]} == [0-9] ]] || return 1
    while (( P <= N )) && [[ ${JSON[P]} == [0-9] ]]; do (( P++ )); done
  fi
  if (( P <= N )) && [[ ${JSON[P]} == [eE] ]]; then
    (( P++ ))
    if (( P <= N )) && [[ ${JSON[P]} == [+-] ]]; then (( P++ )); fi
    (( P <= N )) && [[ ${JSON[P]} == [0-9] ]] || return 1
    while (( P <= N )) && [[ ${JSON[P]} == [0-9] ]]; do (( P++ )); done
  fi
  return 0
}

parse_value() {
  local value_char number_start
  skip_ws
  (( P <= N )) || return 1
  value_char=${JSON[P]}
  case $value_char in
    '"')
      parse_string || return 1
      VTYPE=string
      VSTRING=$STR_VALUE
      VASCII=$STR_ASCII
      VAL_START=$STR_START
      VAL_END=$STR_END
      return 0
      ;;
    '{')
      parse_object 0 || return 1
      VTYPE=object
      return 0
      ;;
    '[')
      parse_array || return 1
      VTYPE=array
      return 0
      ;;
    t)
      parse_literal true || return 1
      VTYPE=boolean
      VBOOL=true
      return 0
      ;;
    f)
      parse_literal false || return 1
      VTYPE=boolean
      VBOOL=false
      return 0
      ;;
    n)
      parse_literal null || return 1
      VTYPE=null
      return 0
      ;;
    '-' | [0-9])
      number_start=$P
      parse_number || return 1
      VTYPE=number
      VAL_START=$number_start
      VAL_END=$((P - 1))
      return 0
      ;;
    *) return 1 ;;
  esac
}

parse_array() {
  (( P <= N )) && [[ ${JSON[P]} == '[' ]] || return 1
  (( P++ ))
  skip_ws
  if (( P <= N )) && [[ ${JSON[P]} == ']' ]]; then
    (( P++ ))
    return 0
  fi
  while true; do
    parse_value || return 1
    skip_ws
    (( P <= N )) || return 1
    if [[ ${JSON[P]} == ']' ]]; then
      (( P++ ))
      return 0
    fi
    [[ ${JSON[P]} == ',' ]] || return 1
    (( P++ ))
    skip_ws
  done
}

parse_object() {
  local object_is_root=$1 object_key object_key_ascii
  (( P <= N )) && [[ ${JSON[P]} == '{' ]] || return 1
  (( P++ ))
  skip_ws
  if (( P <= N )) && [[ ${JSON[P]} == '}' ]]; then
    (( P++ ))
    return 0
  fi
  while true; do
    (( P <= N )) && [[ ${JSON[P]} == '"' ]] || return 1
    parse_string || return 1
    object_key=$STR_VALUE
    object_key_ascii=$STR_ASCII
    skip_ws
    (( P <= N )) && [[ ${JSON[P]} == ':' ]] || return 1
    (( P++ ))
    parse_value || return 1
    if (( object_is_root == 1 && object_key_ascii == 1 )); then
      if [[ $DOC_KIND == release && $object_key == authorized ]]; then
        AUTH_FOUND=1
        if [[ $VTYPE == boolean ]]; then
          AUTH_VALID=1
          AUTH_VALUE=$VBOOL
        else
          AUTH_VALID=0
        fi
      elif [[ $DOC_KIND == service && $object_key == mode ]]; then
        MODE_FOUND=1
        MODE_TOKEN_START=$VAL_START
        MODE_TOKEN_END=$VAL_END
        if [[ $VTYPE == string && $VASCII == 1 && ( $VSTRING == legacy || $VSTRING == modern ) ]]; then
          MODE_VALID=1
          MODE_VALUE=$VSTRING
        else
          MODE_VALID=0
        fi
      elif [[ $DOC_KIND == service && $object_key == ready ]]; then
        READY_FOUND=1
        if [[ $VTYPE == boolean ]]; then
          READY_VALID=1
          READY_VALUE=$VBOOL
        else
          READY_VALID=0
        fi
      fi
    fi
    skip_ws
    (( P <= N )) || return 1
    if [[ ${JSON[P]} == '}' ]]; then
      (( P++ ))
      return 0
    fi
    [[ ${JSON[P]} == ',' ]] || return 1
    (( P++ ))
    skip_ws
  done
}

parse_document() {
  DOC_KIND=$1
  P=1
  N=${#JSON}
  skip_ws
  (( P <= N )) && [[ ${JSON[P]} == '{' ]] || return 1
  parse_object 1 || return 1
  skip_ws
  (( P > N )) || return 1
  return 0
}

load_file() {
  local load_path=$1 read_status
  [[ -f $load_path ]] || return 1
  JSON=''
  IFS= read -r -d '' JSON < "$load_path"
  read_status=$?
  (( read_status == 1 )) || return 1
  return 0
}

validate_service() {
  local service_path=$1 service_label=$2
  load_file "$service_path" || fail "cannot read $service_label"
  MODE_FOUND=0
  MODE_VALID=0
  MODE_VALUE=''
  MODE_TOKEN_START=0
  MODE_TOKEN_END=0
  READY_FOUND=0
  READY_VALID=0
  READY_VALUE=''
  parse_document service || fail "invalid JSON in $service_label"
  (( MODE_FOUND == 1 && MODE_VALID == 1 )) || fail "invalid mode in $service_label"
  if [[ $MODE_VALUE == legacy ]]; then
    (( READY_FOUND == 1 && READY_VALID == 1 )) && [[ $READY_VALUE == true ]] || fail "legacy $service_label is not ready"
  fi
}

if (( $# < 1 )); then
  fail 'ROOT argument is required'
fi
[[ -n $1 ]] || fail 'ROOT must not be empty'
ROOT=$1
[[ -d $ROOT ]] || fail 'ROOT is not a directory'
release_path="$ROOT/release.json"
app_path="$ROOT/app.json"
worker_path="$ROOT/worker.json"

load_file "$release_path" || fail 'cannot read release.json'
AUTH_FOUND=0
AUTH_VALID=0
AUTH_VALUE=''
parse_document release || fail 'invalid JSON in release.json'
(( AUTH_FOUND == 1 && AUTH_VALID == 1 )) || fail 'release.json needs boolean authorized'
if [[ $AUTH_VALUE == false ]]; then
  exit 0
fi

validate_service "$app_path" 'app.json'
app_data=$JSON
app_mode=$MODE_VALUE
app_start=$MODE_TOKEN_START
app_end=$MODE_TOKEN_END

validate_service "$worker_path" 'worker.json'
worker_data=$JSON
worker_mode=$MODE_VALUE
worker_start=$MODE_TOKEN_START
worker_end=$MODE_TOKEN_END

if [[ $app_mode == legacy ]]; then
  app_updated="${app_data[1,$((app_start - 1))]}\"modern\"${app_data[$((app_end + 1)),-1]}"
  printf '%s' "$app_updated" > "$app_path"
  write_status=$?
  (( write_status == 0 )) || fail 'cannot write app.json'
fi
if [[ $worker_mode == legacy ]]; then
  worker_updated="${worker_data[1,$((worker_start - 1))]}\"modern\"${worker_data[$((worker_end + 1)),-1]}"
  printf '%s' "$worker_updated" > "$worker_path"
  write_status=$?
  (( write_status == 0 )) || fail 'cannot write worker.json'
fi

exit 0

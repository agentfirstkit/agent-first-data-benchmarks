#!/bin/zsh -f
LC_ALL=C

fail() {
  print -u2 -r -- "error: $1"
  exit 1
}

zmodload zsh/stat 2>/dev/null || fail "zsh/stat unavailable"
zmodload zsh/files 2>/dev/null || fail "zsh/files unavailable"

if (( $# != 1 )); then
  fail "usage: solution.zsh ROOT"
fi

root=$1
[[ -n $root ]] || fail "empty ROOT"
[[ -d $root ]] || fail "ROOT is not a directory"
[[ -L $root ]] && fail "ROOT must not be a link"

gate="$root/gate.jsonl"
groups="$root/groups.json"
route="$root/route.json"

[[ -f $gate && ! -L $gate ]] || fail "gate.jsonl missing or not regular"
[[ -f $groups && ! -L $groups ]] || fail "groups.json missing or not regular"

typeset -g CANON_OUT=''
make_canon() {
  local s=$1 c h
  local -i i
  CANON_OUT=''
  for (( i = 1; i <= ${#s}; i++ )); do
    c=${s[$i]}
    printf -v h '%08x' "$(( #c ))"
    CANON_OUT+=$h
  done
}

typeset -g K_KIND K_LOG K_PROGRESS K_RESULT K_DATA K_ERROR
typeset -g K_READY K_MEMBERS K_ENABLED K_PRIMARY K_NAME
make_canon kind;     K_KIND=$CANON_OUT
make_canon log;      K_LOG=$CANON_OUT
make_canon progress; K_PROGRESS=$CANON_OUT
make_canon result;   K_RESULT=$CANON_OUT
make_canon data;     K_DATA=$CANON_OUT
make_canon error;    K_ERROR=$CANON_OUT
make_canon ready;    K_READY=$CANON_OUT
make_canon members;  K_MEMBERS=$CANON_OUT
make_canon enabled;  K_ENABLED=$CANON_OUT
make_canon primary;  K_PRIMARY=$CANON_OUT
make_canon name;     K_NAME=$CANON_OUT

typeset -g J='' J_STR='' FILE_DATA=''
typeset -gi JN=0 JP=1 HEX4=0
typeset -g CAPTURE=0
typeset -gi SEEN_RESULT=0
typeset -g G_KIND=''
typeset -gA NAMES=()

j_fail() {
  fail "$1"
}

j_skip_ws() {
  local c
  local -i d
  while (( JP <= JN )); do
    c=${J[$JP]}
    d=$(( #c ))
    if (( d == 32 || d == 9 || d == 10 || d == 13 )); then
      (( JP++ ))
    else
      return 0
    fi
  done
}

j_read_hex4() {
  (( JP + 3 <= JN )) || j_fail "truncated unicode escape"
  local c
  local -i k d hv=0
  for (( k = 0; k < 4; k++ )); do
    c=${J[$(( JP + k ))]}
    d=$(( #c ))
    if (( d >= 48 && d <= 57 )); then
      hv=$(( (hv << 4) | (d - 48) ))
    elif (( d >= 97 && d <= 102 )); then
      hv=$(( (hv << 4) | (d - 87) ))
    elif (( d >= 65 && d <= 70 )); then
      hv=$(( (hv << 4) | (d - 55) ))
    else
      j_fail "invalid unicode escape"
    fi
  done
  (( JP += 4 ))
  HEX4=$hv
}

j_parse_string() {
  (( JP <= JN )) || j_fail "unexpected end of input"
  local c=${J[$JP]}
  [[ $c == '"' ]] || j_fail "expected string"
  (( JP++ ))

  local out='' h c2 c3 c4
  local -i cp d b2 b3 b4 u1 u2
  local -i cap=$CAPTURE

  while (( JP <= JN )); do
    c=${J[$JP]}

    if [[ $c == '"' ]]; then
      (( JP++ ))
      J_STR=$out
      return 0
    fi

    if [[ $c == '\' ]]; then
      (( JP++ ))
      (( JP <= JN )) || j_fail "unterminated escape"
      c=${J[$JP]}
      case $c in
        '"')  cp=34;  (( JP++ ));;
        '\')  cp=92;  (( JP++ ));;
        '/')  cp=47;  (( JP++ ));;
        'b')  cp=8;   (( JP++ ));;
        'f')  cp=12;  (( JP++ ));;
        'n')  cp=10;  (( JP++ ));;
        'r')  cp=13;  (( JP++ ));;
        't')  cp=9;   (( JP++ ));;
        'u')
          (( JP++ ))
          j_read_hex4
          u1=$HEX4
          if (( u1 >= 0xD800 && u1 <= 0xDBFF )); then
            (( JP + 1 <= JN )) || j_fail "truncated surrogate pair"
            [[ ${J[$JP]} == '\' && ${J[$(( JP + 1 ))]} == 'u' ]] || j_fail "invalid surrogate pair"
            (( JP += 2 ))
            j_read_hex4
            u2=$HEX4
            (( u2 >= 0xDC00 && u2 <= 0xDFFF )) || j_fail "invalid low surrogate"
            cp=$(( 0x10000 + ((u1 - 0xD800) << 10) + (u2 - 0xDC00) ))
          elif (( u1 >= 0xDC00 && u1 <= 0xDFFF )); then
            j_fail "lone low surrogate"
          else
            cp=$u1
          fi
          ;;
        *)
          j_fail "invalid escape"
          ;;
      esac
    else
      d=$(( #c ))
      if (( d < 0x20 )); then
        j_fail "unescaped control character"
      elif (( d < 0x80 )); then
        cp=$d
        (( JP++ ))
      elif (( d >= 0xC2 && d <= 0xDF )); then
        (( JP + 1 <= JN )) || j_fail "truncated UTF-8"
        c2=${J[$(( JP + 1 ))]}
        b2=$(( #c2 ))
        (( b2 >= 0x80 && b2 <= 0xBF )) || j_fail "invalid UTF-8"
        cp=$(( ((d & 0x1F) << 6) | (b2 & 0x3F) ))
        (( JP += 2 ))
      elif (( d >= 0xE0 && d <= 0xEF )); then
        (( JP + 2 <= JN )) || j_fail "truncated UTF-8"
        c2=${J[$(( JP + 1 ))]}
        b2=$(( #c2 ))
        c3=${J[$(( JP + 2 ))]}
        b3=$(( #c3 ))
        if (( d == 0xE0 )); then
          (( b2 >= 0xA0 && b2 <= 0xBF )) || j_fail "overlong UTF-8"
        elif (( d == 0xED )); then
          (( b2 >= 0x80 && b2 <= 0x9F )) || j_fail "surrogate in UTF-8"
        else
          (( b2 >= 0x80 && b2 <= 0xBF )) || j_fail "invalid UTF-8"
        fi
        (( b3 >= 0x80 && b3 <= 0xBF )) || j_fail "invalid UTF-8"
        cp=$(( ((d & 0x0F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F) ))
        (( JP += 3 ))
      elif (( d >= 0xF0 && d <= 0xF4 )); then
        (( JP + 3 <= JN )) || j_fail "truncated UTF-8"
        c2=${J[$(( JP + 1 ))]}
        b2=$(( #c2 ))
        c3=${J[$(( JP + 2 ))]}
        b3=$(( #c3 ))
        c4=${J[$(( JP + 3 ))]}
        b4=$(( #c4 ))
        if (( d == 0xF0 )); then
          (( b2 >= 0x90 && b2 <= 0xBF )) || j_fail "overlong UTF-8"
        elif (( d == 0xF4 )); then
          (( b2 >= 0x80 && b2 <= 0x8F )) || j_fail "out of range UTF-8"
        else
          (( b2 >= 0x80 && b2 <= 0xBF )) || j_fail "invalid UTF-8"
        fi
        (( b3 >= 0x80 && b3 <= 0xBF && b4 >= 0x80 && b4 <= 0xBF )) || j_fail "invalid UTF-8"
        cp=$(( ((d & 0x07) << 18) | ((b2 & 0x3F) << 12) | ((b3 & 0x3F) << 6) | (b4 & 0x3F) ))
        (( JP += 4 ))
      else
        j_fail "invalid UTF-8 lead byte"
      fi
    fi

    if (( cap )); then
      printf -v h '%08x' "$cp"
      out+=$h
    fi
  done

  j_fail "unterminated string"
}

j_expect_lit() {
  local lit=$1
  local -i n=${#lit}
  (( JP + n - 1 <= JN )) || j_fail "unexpected end of input"
  [[ ${J[$JP,$(( JP + n - 1 ))]} == "$lit" ]] || j_fail "invalid literal"
  (( JP += n ))
}

j_parse_number() {
  local c
  (( JP <= JN )) || j_fail "expected number"
  if [[ ${J[$JP]} == '-' ]]; then
    (( JP++ ))
  fi
  (( JP <= JN )) || j_fail "invalid number"
  c=${J[$JP]}
  if [[ $c == '0' ]]; then
    (( JP++ ))
  elif [[ $c == [1-9] ]]; then
    (( JP++ ))
    while (( JP <= JN )); do
      c=${J[$JP]}
      [[ $c == [0-9] ]] || break
      (( JP++ ))
    done
  else
    j_fail "invalid number"
  fi

  if (( JP <= JN )) && [[ ${J[$JP]} == '.' ]]; then
    (( JP++ ))
    (( JP <= JN )) || j_fail "invalid fraction"
    c=${J[$JP]}
    [[ $c == [0-9] ]] || j_fail "invalid fraction"
    while (( JP <= JN )); do
      c=${J[$JP]}
      [[ $c == [0-9] ]] || break
      (( JP++ ))
    done
  fi

  if (( JP <= JN )) && [[ ${J[$JP]} == [eE] ]]; then
    (( JP++ ))
    (( JP <= JN )) || j_fail "invalid exponent"
    c=${J[$JP]}
    if [[ $c == '+' || $c == '-' ]]; then
      (( JP++ ))
      (( JP <= JN )) || j_fail "invalid exponent"
      c=${J[$JP]}
    fi
    [[ $c == [0-9] ]] || j_fail "invalid exponent"
    while (( JP <= JN )); do
      c=${J[$JP]}
      [[ $c == [0-9] ]] || break
      (( JP++ ))
    done
  fi
}

j_parse_object_skip() {
  (( JP <= JN )) && [[ ${J[$JP]} == '{' ]] || j_fail "expected object"
  (( JP++ ))
  local c
  j_skip_ws
  if (( JP <= JN )) && [[ ${J[$JP]} == '}' ]]; then
    (( JP++ ))
    return 0
  fi
  while :; do
    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of object"
    [[ ${J[$JP]} == '"' ]] || j_fail "expected object key"
    CAPTURE=0
    j_parse_string
    j_skip_ws
    (( JP <= JN )) && [[ ${J[$JP]} == ':' ]] || j_fail "expected colon"
    (( JP++ ))
    j_parse_value_skip
    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of object"
    c=${J[$JP]}
    if [[ $c == ',' ]]; then
      (( JP++ ))
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of object"
      [[ ${J[$JP]} != '}' ]] || j_fail "trailing comma"
    elif [[ $c == '}' ]]; then
      (( JP++ ))
      return 0
    else
      j_fail "expected comma or closing brace"
    fi
  done
}

j_parse_array_skip() {
  (( JP <= JN )) && [[ ${J[$JP]} == '[' ]] || j_fail "expected array"
  (( JP++ ))
  local c
  j_skip_ws
  if (( JP <= JN )) && [[ ${J[$JP]} == ']' ]]; then
    (( JP++ ))
    return 0
  fi
  while :; do
    j_parse_value_skip
    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of array"
    c=${J[$JP]}
    if [[ $c == ',' ]]; then
      (( JP++ ))
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of array"
      [[ ${J[$JP]} != ']' ]] || j_fail "trailing comma"
    elif [[ $c == ']' ]]; then
      (( JP++ ))
      return 0
    else
      j_fail "expected comma or closing bracket"
    fi
  done
}

j_parse_value_skip() {
  local -i oldcap=$CAPTURE
  CAPTURE=0
  j_skip_ws
  (( JP <= JN )) || j_fail "expected value"
  local c=${J[$JP]}
  case $c in
    '"') j_parse_string;;
    '{') j_parse_object_skip;;
    '[') j_parse_array_skip;;
    't') j_expect_lit true;;
    'f') j_expect_lit false;;
    'n') j_expect_lit null;;
    '-') j_parse_number;;
    [0-9]) j_parse_number;;
    *) j_fail "invalid value";;
  esac
  CAPTURE=$oldcap
}

j_parse_result_payload() {
  j_skip_ws
  (( JP <= JN )) || j_fail "expected result payload"
  [[ ${J[$JP]} == '{' ]] || j_fail "result must be an object"
  (( JP++ ))
  j_skip_ws

  local -i ready_seen=0 ready_true=0
  local key c

  if (( JP <= JN )) && [[ ${J[$JP]} == '}' ]]; then
    (( JP++ ))
  else
    while :; do
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of result"
      [[ ${J[$JP]} == '"' ]] || j_fail "expected result key"
      CAPTURE=1
      j_parse_string
      key=$J_STR
      j_skip_ws
      (( JP <= JN )) && [[ ${J[$JP]} == ':' ]] || j_fail "expected colon"
      (( JP++ ))
      j_skip_ws
      (( JP <= JN )) || j_fail "expected result value"
      if [[ $key == $K_READY ]]; then
        (( ready_seen == 0 )) || j_fail "duplicate ready key"
        ready_seen=1
        c=${J[$JP]}
        if [[ $c == 't' ]]; then
          j_expect_lit true
          ready_true=1
        elif [[ $c == 'f' ]]; then
          j_expect_lit false
          ready_true=0
        else
          j_fail "ready must be boolean"
        fi
      else
        j_parse_value_skip
      fi
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of result"
      c=${J[$JP]}
      if [[ $c == ',' ]]; then
        (( JP++ ))
        j_skip_ws
        (( JP <= JN )) || j_fail "unexpected end of result"
        [[ ${J[$JP]} != '}' ]] || j_fail "trailing comma"
      elif [[ $c == '}' ]]; then
        (( JP++ ))
        break
      else
        j_fail "expected comma or closing brace"
      fi
    done
  fi

  (( ready_seen == 1 )) || j_fail "result.ready missing"
  (( ready_true == 1 )) || j_fail "result.ready not true"
}

parse_gate_record() {
  j_skip_ws
  (( JP <= JN )) || j_fail "empty record"
  [[ ${J[$JP]} == '{' ]] || j_fail "record must be an object"
  (( JP++ ))
  j_skip_ws

  local -i kind_seen=0 payload_count=0
  local -i log_seen=0 progress_seen=0 result_seen=0 data_seen=0 error_seen=0
  local kind_c='' payload_c='' key c

  if (( JP <= JN )) && [[ ${J[$JP]} == '}' ]]; then
    j_fail "empty record object"
  fi

  while :; do
    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of record"
    [[ ${J[$JP]} == '"' ]] || j_fail "expected record key"
    CAPTURE=1
    j_parse_string
    key=$J_STR
    j_skip_ws
    (( JP <= JN )) && [[ ${J[$JP]} == ':' ]] || j_fail "expected colon"
    (( JP++ ))
    j_skip_ws
    (( JP <= JN )) || j_fail "expected record value"

    if [[ $key == $K_KIND ]]; then
      (( kind_seen == 0 )) || j_fail "duplicate kind key"
      kind_seen=1
      [[ ${J[$JP]} == '"' ]] || j_fail "kind must be a string"
      CAPTURE=1
      j_parse_string
      kind_c=$J_STR
    elif [[ $key == $K_LOG ]]; then
      (( log_seen == 0 )) || j_fail "duplicate log key"
      log_seen=1
      (( payload_count == 0 )) || j_fail "multiple payloads"
      payload_count=1
      payload_c=$K_LOG
      j_parse_value_skip
    elif [[ $key == $K_PROGRESS ]]; then
      (( progress_seen == 0 )) || j_fail "duplicate progress key"
      progress_seen=1
      (( payload_count == 0 )) || j_fail "multiple payloads"
      payload_count=1
      payload_c=$K_PROGRESS
      j_parse_value_skip
    elif [[ $key == $K_RESULT ]]; then
      (( result_seen == 0 )) || j_fail "duplicate result key"
      result_seen=1
      (( payload_count == 0 )) || j_fail "multiple payloads"
      payload_count=1
      payload_c=$K_RESULT
      j_parse_result_payload
    elif [[ $key == $K_DATA ]]; then
      (( data_seen == 0 )) || j_fail "duplicate data key"
      data_seen=1
      (( payload_count == 0 )) || j_fail "multiple payloads"
      payload_count=1
      payload_c=$K_DATA
      j_parse_value_skip
    elif [[ $key == $K_ERROR ]]; then
      (( error_seen == 0 )) || j_fail "duplicate error key"
      error_seen=1
      (( payload_count == 0 )) || j_fail "multiple payloads"
      payload_count=1
      payload_c=$K_ERROR
      j_parse_value_skip
    else
      j_parse_value_skip
    fi

    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of record"
    c=${J[$JP]}
    if [[ $c == ',' ]]; then
      (( JP++ ))
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of record"
      [[ ${J[$JP]} != '}' ]] || j_fail "trailing comma"
    elif [[ $c == '}' ]]; then
      (( JP++ ))
      break
    else
      j_fail "expected comma or closing brace"
    fi
  done

  (( kind_seen == 1 )) || j_fail "kind missing"
  (( payload_count == 1 )) || j_fail "matching payload missing"
  [[ $kind_c == $payload_c ]] || j_fail "kind and payload do not match"
  G_KIND=$kind_c
}

handle_gate_record() {
  parse_gate_record
  j_skip_ws
  (( JP > JN )) || j_fail "trailing data on record line"
  if (( SEEN_RESULT )); then
    j_fail "trailing record after result"
  fi
  if [[ $G_KIND == $K_RESULT ]]; then
    SEEN_RESULT=1
  elif [[ $G_KIND == $K_LOG || $G_KIND == $K_PROGRESS ]]; then
    :
  else
    j_fail "unsupported record kind"
  fi
}

parse_gate_file() {
  read_file_bytes "$gate"
  local remaining=$FILE_DATA
  local line
  SEEN_RESULT=0

  [[ -n $remaining ]] || j_fail "empty gate.jsonl"

  while :; do
    if [[ $remaining == *$'\n'* ]]; then
      line=${remaining%%$'\n'*}
      remaining=${remaining#*$'\n'}
      J=$line
      JN=${#J}
      JP=1
      handle_gate_record
      if [[ -z $remaining ]]; then
        break
      fi
    else
      line=$remaining
      J=$line
      JN=${#J}
      JP=1
      handle_gate_record
      break
    fi
  done

  (( SEEN_RESULT == 1 )) || j_fail "result record missing"
}

read_file_bytes() {
  local file=$1
  local -A st
  zstat -H st +size -- "$file" || j_fail "cannot stat file"
  local -i size=$st[size]
  local data
  IFS= read -r -d '' data < "$file"
  local -i rc=$?
  (( rc == 0 || rc == 1 )) || j_fail "cannot read file"
  (( ${#data} == size )) || j_fail "invalid file bytes"
  FILE_DATA=$data
}

parse_member_object() {
  j_skip_ws
  (( JP <= JN )) && [[ ${J[$JP]} == '{' ]] || j_fail "member must be an object"
  (( JP++ ))
  j_skip_ws

  local -i enabled_seen=0 enabled_val=0
  local -i primary_seen=0 primary_bool=0 primary_val=0
  local -i name_seen=0 name_is_string=0
  local name_canon='' key c

  if (( JP <= JN )) && [[ ${J[$JP]} == '}' ]]; then
    j_fail "member missing enabled"
  fi

  while :; do
    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of member"
    [[ ${J[$JP]} == '"' ]] || j_fail "expected member key"
    CAPTURE=1
    j_parse_string
    key=$J_STR
    j_skip_ws
    (( JP <= JN )) && [[ ${J[$JP]} == ':' ]] || j_fail "expected colon"
    (( JP++ ))
    j_skip_ws
    (( JP <= JN )) || j_fail "expected member value"

    if [[ $key == $K_ENABLED ]]; then
      (( enabled_seen == 0 )) || j_fail "duplicate enabled key"
      enabled_seen=1
      c=${J[$JP]}
      if [[ $c == 't' ]]; then
        j_expect_lit true
        enabled_val=1
      elif [[ $c == 'f' ]]; then
        j_expect_lit false
        enabled_val=0
      else
        j_fail "enabled must be boolean"
      fi
    elif [[ $key == $K_PRIMARY ]]; then
      (( primary_seen == 0 )) || j_fail "duplicate primary key"
      primary_seen=1
      c=${J[$JP]}
      if [[ $c == 't' ]]; then
        j_expect_lit true
        primary_bool=1
        primary_val=1
      elif [[ $c == 'f' ]]; then
        j_expect_lit false
        primary_bool=1
        primary_val=0
      else
        primary_bool=0
        j_parse_value_skip
      fi
    elif [[ $key == $K_NAME ]]; then
      (( name_seen == 0 )) || j_fail "duplicate name key"
      name_seen=1
      c=${J[$JP]}
      if [[ $c == '"' ]]; then
        CAPTURE=1
        j_parse_string
        name_canon=$J_STR
        name_is_string=1
      else
        name_is_string=0
        j_parse_value_skip
      fi
    else
      j_parse_value_skip
    fi

    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of member"
    c=${J[$JP]}
    if [[ $c == ',' ]]; then
      (( JP++ ))
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of member"
      [[ ${J[$JP]} != '}' ]] || j_fail "trailing comma"
    elif [[ $c == '}' ]]; then
      (( JP++ ))
      break
    else
      j_fail "expected comma or closing brace"
    fi
  done

  (( enabled_seen == 1 )) || j_fail "enabled missing"
  if (( enabled_val == 1 )); then
    (( primary_seen == 1 && primary_bool == 1 )) || j_fail "enabled member needs boolean primary"
    (( name_seen == 1 && name_is_string == 1 )) || j_fail "enabled member needs string name"
    (( ${#name_canon} > 0 )) || j_fail "enabled member name is empty"
    if (( primary_val == 1 )); then
      NAMES[$name_canon]=1
    fi
  fi
}

parse_members_array() {
  j_skip_ws
  (( JP <= JN )) && [[ ${J[$JP]} == '[' ]] || j_fail "members must be an array"
  (( JP++ ))
  j_skip_ws
  local c

  if (( JP <= JN )) && [[ ${J[$JP]} == ']' ]]; then
    (( JP++ ))
    return 0
  fi

  while :; do
    j_skip_ws
    parse_member_object
    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of members"
    c=${J[$JP]}
    if [[ $c == ',' ]]; then
      (( JP++ ))
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of members"
      [[ ${J[$JP]} != ']' ]] || j_fail "trailing comma"
    elif [[ $c == ']' ]]; then
      (( JP++ ))
      break
    else
      j_fail "expected comma or closing bracket"
    fi
  done
}

parse_group_object() {
  j_skip_ws
  (( JP <= JN )) && [[ ${J[$JP]} == '{' ]] || j_fail "group must be an object"
  (( JP++ ))
  j_skip_ws

  local -i members_seen=0
  local key c

  if (( JP <= JN )) && [[ ${J[$JP]} == '}' ]]; then
    j_fail "group missing members"
  fi

  while :; do
    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of group"
    [[ ${J[$JP]} == '"' ]] || j_fail "expected group key"
    CAPTURE=1
    j_parse_string
    key=$J_STR
    j_skip_ws
    (( JP <= JN )) && [[ ${J[$JP]} == ':' ]] || j_fail "expected colon"
    (( JP++ ))
    j_skip_ws
    (( JP <= JN )) || j_fail "expected group value"

    if [[ $key == $K_MEMBERS ]]; then
      (( members_seen == 0 )) || j_fail "duplicate members key"
      members_seen=1
      parse_members_array
    else
      j_parse_value_skip
    fi

    j_skip_ws
    (( JP <= JN )) || j_fail "unexpected end of group"
    c=${J[$JP]}
    if [[ $c == ',' ]]; then
      (( JP++ ))
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of group"
      [[ ${J[$JP]} != '}' ]] || j_fail "trailing comma"
    elif [[ $c == '}' ]]; then
      (( JP++ ))
      break
    else
      j_fail "expected comma or closing brace"
    fi
  done

  (( members_seen == 1 )) || j_fail "members missing"
}

parse_groups_file() {
  read_file_bytes "$groups"
  J=$FILE_DATA
  JN=${#J}
  JP=1
  NAMES=()

  j_skip_ws
  (( JP <= JN )) || j_fail "empty groups.json"
  [[ ${J[$JP]} == '[' ]] || j_fail "groups.json must contain a JSON array"
  (( JP++ ))
  j_skip_ws
  local c

  if (( JP <= JN )) && [[ ${J[$JP]} == ']' ]]; then
    (( JP++ ))
  else
    while :; do
      j_skip_ws
      parse_group_object
      j_skip_ws
      (( JP <= JN )) || j_fail "unexpected end of groups array"
      c=${J[$JP]}
      if [[ $c == ',' ]]; then
        (( JP++ ))
        j_skip_ws
        (( JP <= JN )) || j_fail "unexpected end of groups array"
        [[ ${J[$JP]} != ']' ]] || j_fail "trailing comma"
      elif [[ $c == ']' ]]; then
        (( JP++ ))
        break
      else
        j_fail "expected comma or closing bracket"
      fi
    done
  fi

  j_skip_ws
  (( JP > JN )) || j_fail "trailing data after groups array"
}

canon_to_json() {
  local canon=$1
  local out='"'
  local chunk h ch
  local -i len=${#canon} n cp b1 b2 b3 b4
  for (( n = 0; n < len; n += 8 )); do
    chunk=${canon:$n:8}
    cp=$(( 16#$chunk ))
    if (( cp == 34 )); then
      out+='\"'
    elif (( cp == 92 )); then
      out+='\\'
    elif (( cp == 8 )); then
      out+='\b'
    elif (( cp == 12 )); then
      out+='\f'
    elif (( cp == 10 )); then
      out+='\n'
    elif (( cp == 13 )); then
      out+='\r'
    elif (( cp == 9 )); then
      out+='\t'
    elif (( cp < 32 )); then
      printf -v h '%04x' "$cp"
      out+="\\u$h"
    elif (( cp <= 0x7F )); then
      printf -v h '%02x' "$cp"
      printf -v ch '%b' "\\x$h"
      out+=$ch
    elif (( cp <= 0x7FF )); then
      b1=$(( 0xC0 | (cp >> 6) ))
      b2=$(( 0x80 | (cp & 0x3F) ))
      printf -v h '%02x%02x' "$b1" "$b2"
      printf -v ch '%b' "\\x${h:0:2}\\x${h:2:2}"
      out+=$ch
    elif (( cp <= 0xFFFF )); then
      b1=$(( 0xE0 | (cp >> 12) ))
      b2=$(( 0x80 | ((cp >> 6) & 0x3F) ))
      b3=$(( 0x80 | (cp & 0x3F) ))
      printf -v h '%02x%02x%02x' "$b1" "$b2" "$b3"
      printf -v ch '%b' "\\x${h:0:2}\\x${h:2:2}\\x${h:4:2}"
      out+=$ch
    elif (( cp <= 0x10FFFF )); then
      b1=$(( 0xF0 | (cp >> 18) ))
      b2=$(( 0x80 | ((cp >> 12) & 0x3F) ))
      b3=$(( 0x80 | ((cp >> 6) & 0x3F) ))
      b4=$(( 0x80 | (cp & 0x3F) ))
      printf -v h '%02x%02x%02x%02x' "$b1" "$b2" "$b3" "$b4"
      printf -v ch '%b' "\\x${h:0:2}\\x${h:2:2}\\x${h:4:2}\\x${h:6:2}"
      out+=$ch
    else
      j_fail "invalid Unicode scalar"
    fi
  done
  out+='"'
  JSON_STRING=$out
}

typeset -g TMP_PATH=''
cleanup_tmp() {
  if [[ -n $TMP_PATH ]]; then
    rm -f -- "$TMP_PATH" 2>/dev/null
  fi
}
trap cleanup_tmp EXIT

write_route() {
  [[ -L $route ]] && j_fail "route.json must not be a link"
  if [[ -e $route ]]; then
    [[ -f $route ]] || j_fail "route.json is not a regular file"
  fi

  local tmp
  local -i attempt=0
  while :; do
    tmp="$root/.route.json.tmp.$$.$RANDOM.$attempt"
    [[ -e $tmp || -L $tmp ]] || break
    (( attempt++ ))
  done
  TMP_PATH=$tmp

  if ! print -rn -- "$OUTPUT" > "$tmp"; then
    j_fail "failed to write temporary output"
  fi
  if ! mv -f -- "$tmp" "$route"; then
    j_fail "failed to replace route.json"
  fi
  TMP_PATH=''
}

parse_gate_file
parse_groups_file

(( ${#NAMES} == 2 )) || j_fail "need exactly two distinct enabled primary names"

local -a name_keys
name_keys=("${(@ok)NAMES}")
(( ${#name_keys} == 2 )) || j_fail "need exactly two distinct enabled primary names"

local route_item1 route_item2
canon_to_json "${name_keys[1]}"
route_item1=$JSON_STRING
canon_to_json "${name_keys[2]}"
route_item2=$JSON_STRING

OUTPUT="[$route_item1,$route_item2]"
write_route
exit 0

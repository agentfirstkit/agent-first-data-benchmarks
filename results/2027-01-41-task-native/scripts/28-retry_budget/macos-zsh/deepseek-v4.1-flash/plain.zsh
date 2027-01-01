#!/bin/zsh -f

emulate -R zsh
LC_ALL=C
export LC_ALL

die() {
  print -ru2 -- "error: $*"
  exit 1
}

if (( $# < 1 )); then
  die "missing ROOT"
fi
root=$1
if [[ -z $root ]]; then
  die "empty ROOT"
fi
if [[ ! -d $root || -L $root ]]; then
  die "ROOT is not a regular directory"
fi
file="$root/worker.json"
if [[ ! -f $file || -L $file ]]; then
  die "worker.json is missing or not a regular file"
fi
if [[ ! -r $file ]]; then
  die "worker.json is not readable"
fi

if ! size_raw="$(wc -c < "$file")"; then
  die "could not determine worker.json size"
fi
size_raw=${size_raw//[[:space:]]/}
if [[ -z $size_raw || $size_raw == *[^0-9]* ]]; then
  die "invalid file size"
fi
size=$size_raw

if ! content="$(cat -- "$file" && print -n x)"; then
  die "could not read worker.json"
fi
content=${content%x}
if (( ${#content} != size )); then
  die "worker.json contains unsupported bytes"
fi

jstr=$content
jlen=${#content}
jpos=1

skip_ws() {
  local c
  while (( jpos <= jlen )); do
    c=${jstr[$jpos]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') (( jpos++ )) ;;
      *) return 0 ;;
    esac
  done
  return 0
}

parse_key() {
  local c e ch hex d code first
  jkey=""
  (( jpos < 1 )) && die "invalid parser state"
  if (( jpos > jlen )) || [[ ${jstr[$jpos]} != '"' ]]; then
    die "expected JSON key string"
  fi
  (( jpos++ ))
  first=1
  while true; do
    if (( jpos > jlen )); then
      die "unterminated JSON key"
    fi
    c=${jstr[$jpos]}
    if [[ $c == '"' ]]; then
      (( jpos++ ))
      if (( ${#jkey} == 0 )); then
        die "empty JSON key"
      fi
      return 0
    elif [[ $c == '\' ]]; then
      (( jpos++ ))
      if (( jpos > jlen )); then
        die "incomplete escape in key"
      fi
      e=${jstr[$jpos]}
      if [[ $e != 'u' ]]; then
        die "invalid escape in JSON key"
      fi
      if (( jpos + 4 > jlen )); then
        die "short unicode escape in key"
      fi
      code=0
      local i=1
      while (( i <= 4 )); do
        ch=${jstr[$((jpos + i))]}
        d=$(( #ch ))
        if (( d >= 48 && d <= 57 )); then
          d=$(( d - 48 ))
        elif (( d >= 65 && d <= 70 )); then
          d=$(( d - 55 ))
        elif (( d >= 97 && d <= 102 )); then
          d=$(( d - 87 ))
        else
          die "invalid unicode escape in key"
        fi
        code=$(( code * 16 + d ))
        (( i++ ))
      done
      (( jpos += 5 ))
      if (( first )); then
        if ! (( (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95 )); then
          die "key is not an ASCII identifier"
        fi
      else
        if ! (( (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95 )); then
          die "key is not an ASCII identifier"
        fi
      fi
      printf -v hex '%02x' "$code"
      printf -v ch "\\x$hex"
      jkey+=$ch
      first=0
    else
      code=$(( #c ))
      if (( code < 32 || code > 127 )); then
        die "invalid character in JSON key"
      fi
      if (( first )); then
        if ! (( (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95 )); then
          die "key is not an ASCII identifier"
        fi
      else
        if ! (( (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95 )); then
          die "key is not an ASCII identifier"
        fi
      fi
      jkey+=$c
      first=0
      (( jpos++ ))
    fi
  done
}

parse_number() {
  local c code start
  jtype="number"
  jint=1
  start=$jpos
  if [[ ${jstr[$jpos]} == '-' ]]; then
    (( jpos++ ))
    if (( jpos > jlen )); then
      die "invalid JSON number"
    fi
  fi
  c=${jstr[$jpos]}
  code=$(( #c ))
  if (( code == 48 )); then
    (( jpos++ ))
    if (( jpos <= jlen )); then
      c=${jstr[$jpos]}
      code=$(( #c ))
      if (( code >= 48 && code <= 57 )); then
        die "leading zero in JSON number"
      fi
    fi
  elif (( code >= 49 && code <= 57 )); then
    (( jpos++ ))
    while (( jpos <= jlen )); do
      c=${jstr[$jpos]}
      code=$(( #c ))
      if (( code >= 48 && code <= 57 )); then
        (( jpos++ ))
      else
        break
      fi
    done
  else
    die "invalid JSON number"
  fi
  if (( jpos <= jlen )) && [[ ${jstr[$jpos]} == '.' ]]; then
    jint=0
    (( jpos++ ))
    if (( jpos > jlen )); then
      die "invalid JSON fraction"
    fi
    c=${jstr[$jpos]}
    code=$(( #c ))
    if ! (( code >= 48 && code <= 57 )); then
      die "invalid JSON fraction"
    fi
    while (( jpos <= jlen )); do
      c=${jstr[$jpos]}
      code=$(( #c ))
      if (( code >= 48 && code <= 57 )); then
        (( jpos++ ))
      else
        break
      fi
    done
  fi
  if (( jpos <= jlen )); then
    c=${jstr[$jpos]}
    if [[ $c == 'e' || $c == 'E' ]]; then
      jint=0
      (( jpos++ ))
      if (( jpos <= jlen )); then
        c=${jstr[$jpos]}
        if [[ $c == '+' || $c == '-' ]]; then
          (( jpos++ ))
        fi
      fi
      if (( jpos > jlen )); then
        die "invalid JSON exponent"
      fi
      c=${jstr[$jpos]}
      code=$(( #c ))
      if ! (( code >= 48 && code <= 57 )); then
        die "invalid JSON exponent"
      fi
      while (( jpos <= jlen )); do
        c=${jstr[$jpos]}
        code=$(( #c ))
        if (( code >= 48 && code <= 57 )); then
          (( jpos++ ))
        else
          break
        fi
      done
    fi
  fi
  jstart=$start
  jend=$(( jpos - 1 ))
  jtoken=${jstr[$start,$jend]}
}

parse_value() {
  local c code
  if (( jpos > jlen )); then
    die "missing JSON value"
  fi
  c=${jstr[$jpos]}
  if [[ $c == '"' ]]; then
    (( jpos++ ))
    while true; do
      if (( jpos > jlen )); then
        die "unterminated JSON string"
      fi
      c=${jstr[$jpos]}
      if [[ $c == '"' ]]; then
        (( jpos++ ))
        break
      fi
      code=$(( #c ))
      if (( (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) )); then
        (( jpos++ ))
      else
        die "invalid string value"
      fi
    done
    jtype="string"
  elif [[ $c == 't' ]]; then
    if (( jpos + 3 <= jlen )) && [[ ${jstr[$jpos,$((jpos + 3))]} == 'true' ]]; then
      (( jpos += 4 ))
      jtype="bool"
      jbool=1
    else
      die "invalid JSON literal"
    fi
  elif [[ $c == 'f' ]]; then
    if (( jpos + 4 <= jlen )) && [[ ${jstr[$jpos,$((jpos + 4))]} == 'false' ]]; then
      (( jpos += 5 ))
      jtype="bool"
      jbool=0
    else
      die "invalid JSON literal"
    fi
  elif [[ $c == 'n' ]]; then
    if (( jpos + 3 <= jlen )) && [[ ${jstr[$jpos,$((jpos + 3))]} == 'null' ]]; then
      (( jpos += 4 ))
      jtype="null"
    else
      die "invalid JSON literal"
    fi
  elif [[ $c == '-' || $c == [0-9] ]]; then
    parse_number
  else
    die "invalid JSON value"
  fi
}

typeset -A seen
seen=()

active_present=0
active_type=""
active_bool=0
attempts_present=0
attempts_type=""
attempts_int=0
attempts_token=""
attempts_start=0
attempts_end=0

skip_ws
if (( jpos > jlen )) || [[ ${jstr[$jpos]} != '{' ]]; then
  die "top level is not a JSON object"
fi
(( jpos++ ))
skip_ws

if (( jpos <= jlen )) && [[ ${jstr[$jpos]} == '}' ]]; then
  (( jpos++ ))
else
  while true; do
    skip_ws
    if (( jpos > jlen )) || [[ ${jstr[$jpos]} != '"' ]]; then
      die "expected JSON key"
    fi
    parse_key
    if (( ${+seen[$jkey]} )); then
      die "duplicate JSON key"
    fi
    seen[$jkey]=1

    skip_ws
    if (( jpos > jlen )) || [[ ${jstr[$jpos]} != ':' ]]; then
      die "expected colon after JSON key"
    fi
    (( jpos++ ))
    skip_ws
    parse_value

    if [[ $jkey == 'active' ]]; then
      active_present=1
      active_type=$jtype
      if [[ $jtype == 'bool' ]]; then
        active_bool=$jbool
      fi
    elif [[ $jkey == 'attempts' ]]; then
      attempts_present=1
      attempts_type=$jtype
      if [[ $jtype == 'number' ]]; then
        attempts_int=$jint
        attempts_token=$jtoken
        attempts_start=$jstart
        attempts_end=$jend
      fi
    fi

    skip_ws
    if (( jpos <= jlen )) && [[ ${jstr[$jpos]} == ',' ]]; then
      (( jpos++ ))
      continue
    elif (( jpos <= jlen )) && [[ ${jstr[$jpos]} == '}' ]]; then
      (( jpos++ ))
      break
    else
      die "expected comma or closing brace"
    fi
  done
fi

skip_ws
if (( jpos <= jlen )); then
  die "trailing data after JSON object"
fi

if (( !active_present )); then
  die "missing required field active"
fi
if [[ $active_type != 'bool' ]]; then
  die "active is not a boolean"
fi
if (( active_bool == 0 )); then
  exit 0
fi

if (( !attempts_present )); then
  die "missing required field attempts"
fi
if [[ $attempts_type != 'number' ]]; then
  die "attempts is not an integer"
fi
if (( attempts_int == 0 )); then
  die "attempts is not an integer"
fi
if [[ $attempts_token == '6' ]]; then
  exit 0
fi

if (( attempts_start > 1 )); then
  prefix=${content[1,$((attempts_start - 1))]}
else
  prefix=""
fi
if (( attempts_end < jlen )); then
  suffix=${content[$((attempts_end + 1)),$jlen]}
else
  suffix=""
fi
new_content="${prefix}6${suffix}"

if ! print -rn -- "$new_content" >| "$file"; then
  die "could not write worker.json"
fi
exit 0

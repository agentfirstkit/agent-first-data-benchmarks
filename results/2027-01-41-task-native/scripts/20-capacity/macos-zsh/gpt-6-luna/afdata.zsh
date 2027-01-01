#!/bin/zsh
emulate -LR zsh
export LC_ALL=C

fail() {
  print -u2 -r -- "$1"
  exit 1
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT'
fi
root=$1
if [[ ! -d $root ]]; then
  fail 'ROOT is not a directory'
fi
queue="$root/queue.json"
loads="$root/loads.json"
if [[ ! -f $queue ]]; then
  fail 'queue.json must be a regular file'
fi

afdata read "$queue" /state --raw --require-type string >/dev/null
rc=$?
if (( rc != 0 )); then
  fail 'invalid queue.json state'
fi
is_closed=$(afdata bool equals "$queue" /state --equals-json '"closed"' --raw)
rc=$?
if (( rc != 0 )); then
  fail 'could not compare queue.json state'
fi
if [[ $is_closed == true ]]; then
  exit 0
fi
is_open=$(afdata bool equals "$queue" /state --equals-json '"open"' --raw)
rc=$?
if (( rc != 0 )); then
  fail 'could not compare queue.json state'
fi
if [[ $is_open == true ]]; then
  state=open
  expected_state_json='"open"'
else
  is_full=$(afdata bool equals "$queue" /state --equals-json '"full"' --raw)
  rc=$?
  if (( rc != 0 )); then
    fail 'could not compare queue.json state'
  fi
  if [[ $is_full != true ]]; then
    fail 'queue.json state must be open, full, or closed'
  fi
  state=full
  expected_state_json='"full"'
fi
if [[ ! -f $loads ]]; then
  fail 'loads.json must be a regular file'
fi

left=$(afdata read "$loads" /left --raw --require-type integer)
rc=$?
if (( rc != 0 )); then
  fail 'loads.json left must be an integer'
fi
right=$(afdata read "$loads" /right --raw --require-type integer)
rc=$?
if (( rc != 0 )); then
  fail 'loads.json right must be an integer'
fi
limit=$(afdata read "$loads" /limit --raw --require-type integer)
rc=$?
if (( rc != 0 )); then
  fail 'loads.json limit must be an integer'
fi

for number in "$left" "$right" "$limit"; do
  if [[ ! $number =~ '^[0-9]+$' ]] || (( ${#number} > 4 )); then
    fail 'loads.json integers must be in 0..9999'
  fi
  if (( 10#$number > 9999 )); then
    fail 'loads.json integers must be in 0..9999'
  fi
done

if (( left + right >= limit )); then
  new_state=full
else
  new_state=open
fi
if [[ $new_state == $state ]]; then
  exit 0
fi

# Read the original document without command-substitution newline trimming.
queue_data=''
if IFS= read -r -d '' queue_data < "$queue"; then
  :
else
  rc=$?
  if (( rc != 1 )); then
    fail 'could not read queue.json'
  fi
fi

# Find the top-level state value token. afdata has already validated the JSON;
# this scanner only identifies the byte-preserving splice boundaries.
keyname=state
expected_codes=(115 116 97 116 101)
data_length=${#queue_data}
i=1
if [[ ${queue_data[$i,$((i + 2))]} == $'\xEF\xBB\xBF' ]]; then
  (( i += 3 ))
fi
while (( i <= data_length )) && { [[ ${queue_data[$i]} == ' ' || ${queue_data[$i]} == $'\t' || ${queue_data[$i]} == $'\r' || ${queue_data[$i]} == $'\n' ]]; }; do
  (( i++ ))
done
if [[ ${queue_data[$i]} != '{' ]]; then
  fail 'could not locate top-level queue object'
fi
(( i++ ))
found_state=0
state_start=0
state_end=0
while (( i <= data_length )); do
  while (( i <= data_length )) && { [[ ${queue_data[$i]} == ' ' || ${queue_data[$i]} == $'\t' || ${queue_data[$i]} == $'\r' || ${queue_data[$i]} == $'\n' ]]; }; do
    (( i++ ))
  done
  if [[ ${queue_data[$i]} == '}' ]]; then
    break
  fi
  if [[ ${queue_data[$i]} != '"' ]]; then
    fail 'could not locate queue object member'
  fi

  p=$(( i + 1 ))
  key_match=1
  keypos=0
  while (( p <= data_length )); do
    ch=${queue_data[$p]}
    if [[ $ch == '"' ]]; then
      break
    elif [[ $ch == $'\\' ]]; then
      esc=${queue_data[$((p + 1))]}
      if [[ $esc == u ]]; then
        hex=${queue_data[$((p + 2)),$((p + 5))]}
        (( keypos++ ))
        if (( keypos > 5 )); then
          key_match=0
        else
          (( code = 16#$hex ))
          if (( code != expected_codes[keypos] )); then
            key_match=0
          fi
        fi
        (( p += 6 ))
      else
        key_match=0
        (( keypos++ ))
        (( p += 2 ))
      fi
    else
      (( keypos++ ))
      if (( keypos > 5 )); then
        key_match=0
      elif [[ $ch != ${keyname[$keypos]} ]]; then
        key_match=0
      fi
      (( p++ ))
    fi
  done
  if (( p > data_length )); then
    fail 'unterminated queue object key'
  fi
  if (( keypos != 5 )); then
    key_match=0
  fi

  i=$(( p + 1 ))
  while (( i <= data_length )) && { [[ ${queue_data[$i]} == ' ' || ${queue_data[$i]} == $'\t' || ${queue_data[$i]} == $'\r' || ${queue_data[$i]} == $'\n' ]]; }; do
    (( i++ ))
  done
  if [[ ${queue_data[$i]} != ':' ]]; then
    fail 'invalid queue object member separator'
  fi
  (( i++ ))
  while (( i <= data_length )) && { [[ ${queue_data[$i]} == ' ' || ${queue_data[$i]} == $'\t' || ${queue_data[$i]} == $'\r' || ${queue_data[$i]} == $'\n' ]]; }; do
    (( i++ ))
  done
  value_start=$i

  scan=$i
  depth=0
  in_string=0
  escaped=0
  while (( scan <= data_length )); do
    ch=${queue_data[$scan]}
    if (( in_string )); then
      if (( escaped )); then
        escaped=0
      elif [[ $ch == $'\\' ]]; then
        escaped=1
      elif [[ $ch == '"' ]]; then
        in_string=0
      fi
    else
      if [[ $ch == '"' ]]; then
        in_string=1
      elif [[ $ch == '{' || $ch == '[' ]]; then
        (( depth++ ))
      elif [[ $ch == '}' || $ch == ']' ]]; then
        if (( depth == 0 )); then
          break
        fi
        (( depth-- ))
      elif [[ $ch == ',' ]] && (( depth == 0 )); then
        break
      fi
    fi
    (( scan++ ))
  done
  value_end=$(( scan - 1 ))
  while (( value_end >= value_start )); do
    ch=${queue_data[$value_end]}
    if [[ $ch == ' ' || $ch == $'\t' || $ch == $'\r' || $ch == $'\n' ]]; then
      (( value_end-- ))
    else
      break
    fi
  done

  if (( key_match )); then
    if (( found_state )); then
      fail 'duplicate queue state key'
    fi
    found_state=1
    state_start=$value_start
    state_end=$value_end
  fi

  if [[ ${queue_data[$scan]} == ',' ]]; then
    i=$(( scan + 1 ))
  elif [[ ${queue_data[$scan]} == '}' ]]; then
    break
  else
    fail 'could not finish scanning queue object'
  fi
done
if (( ! found_state || state_start < 1 || state_end < state_start )); then
  fail 'could not locate queue state value'
fi

replacement='"'"$new_state"'"'
new_data="${queue_data[1,$((state_start - 1))]}${replacement}${queue_data[$((state_end + 1)),-1]}"

tmp=''
cleanup() {
  if [[ -n $tmp && -e $tmp ]]; then
    afdata file remove "$tmp" >/dev/null 2>&1
    cleanup_status=$?
    if (( cleanup_status != 0 )); then
      print -u2 -r -- 'could not remove temporary file'
    fi
  fi
}
trap cleanup EXIT

tmp=$(mktemp "$root/.queue.json.XXXXXXXXXX")
rc=$?
if (( rc != 0 )) || [[ -z $tmp ]]; then
  fail 'could not create temporary file'
fi

# Copy through afdata so the staged replacement retains source file metadata.
afdata file copy "$queue" "$tmp" --replace >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
  fail 'could not stage queue.json'
fi
printf '%s' "$new_data" > "$tmp"
rc=$?
if (( rc != 0 )); then
  fail 'could not write staged queue.json'
fi

# Guard publication with the old state observed before staging.
old_state_matches=$(afdata bool equals "$queue" /state --equals-json "$expected_state_json" --raw)
rc=$?
if (( rc != 0 )) || [[ $old_state_matches != true ]]; then
  fail 'queue.json state changed before update'
fi
afdata file rename "$tmp" "$queue" --replace >/dev/null 2>&1
rc=$?
if (( rc != 0 )); then
  fail 'could not publish updated queue.json'
fi
tmp=''
exit 0

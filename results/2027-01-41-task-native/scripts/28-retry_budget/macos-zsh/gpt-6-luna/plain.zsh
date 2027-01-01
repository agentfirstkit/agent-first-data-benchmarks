#!/bin/zsh
emulate -L zsh
export LC_ALL=C

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# < 1 )); then
  fail 'usage: solution.zsh ROOT [ARGS...]'
fi
root=$1
file="$root/worker.json"
if [[ ! -d "$root" || ! -f "$file" ]]; then
  fail 'ROOT must contain a regular worker.json file'
fi

# The input is JSON, so it cannot contain NUL. Reading to a NUL delimiter
# preserves all trailing whitespace and an unterminated final line.
data=''
IFS= read -r -d '' data < "$file"
read_status=$?
# EOF (status 1) is expected; a NUL cannot occur in valid JSON.
if (( read_status != 1 )); then
  fail 'could not read worker.json'
fi

n=${#data}
i=1
active_seen=0
active_value=''
attempts_seen=0
attempts_type=''
attempts_integer=0
attempt_start=0
attempt_len=0
typeset -A seen_keys

skip_ws() {
  while (( i <= n )); do
    ch=${data[$i]}
    case "$ch" in
      ' '|$'\t'|$'\r'|$'\n') (( i += 1 )) ;;
      *) return 0 ;;
    esac
  done
}

is_ident_start() {
  [[ $1 == [A-Za-z_] ]]
}
is_ident_rest() {
  [[ $1 == [A-Za-z0-9_] ]]
}
is_digit() {
  [[ $1 == [0-9] ]]
}

skip_ws
if [[ ${data[$i]} != '{' ]]; then fail 'worker.json must be a JSON object'; fi
(( i += 1 ))
skip_ws
if [[ ${data[$i]} == '}' ]]; then
  (( i += 1 ))
else
  while true; do
    skip_ws
    if [[ ${data[$i]} != '"' ]]; then fail 'expected an object key'; fi
    (( i += 1 ))
    key=''
    key_closed=0
    while (( i <= n )); do
      ch=${data[$i]}
      (( i += 1 ))
      if [[ $ch == '"' ]]; then
        key_closed=1
        break
      elif [[ $ch == $'\\' ]]; then
        if (( i > n )); then fail 'incomplete key escape'; fi
        esc=${data[$i]}
        (( i += 1 ))
        case "$esc" in
          '"') key+='"' ;;
          $'\\') key+=$'\\' ;;
          '/') key+='/' ;;
          b) key+=$'\b' ;;
          f) key+=$'\f' ;;
          n) key+=$'\n' ;;
          r) key+=$'\r' ;;
          t) key+=$'\t' ;;
          u)
            if (( i + 3 > n )); then fail 'incomplete Unicode key escape'; fi
            hex=${data[$i,$((i+3))]}
            code=0
            for (( hpos=1; hpos<=4; hpos++ )); do
              hchar=${hex[$hpos]}
              case "$hchar" in
                [0-9]) hval=$(( hchar )) ;;
                [a-f]|[A-F])
                  upper=${(U)hchar}
                  printf -v hval '%d' "'$upper"
                  if (( $? != 0 )); then fail 'invalid Unicode key escape'; fi
                  hval=$(( hval - 55 ))
                  ;;
                *) fail 'invalid Unicode key escape' ;;
              esac
              code=$(( code * 16 + hval ))
            done
            (( i += 4 ))
            if (( code >= 65 && code <= 90 )); then
              alphabet=ABCDEFGHIJKLMNOPQRSTUVWXYZ
              key+=${alphabet[$((code-64))]}
            elif (( code >= 97 && code <= 122 )); then
              alphabet=abcdefghijklmnopqrstuvwxyz
              key+=${alphabet[$((code-96))]}
            elif (( code >= 48 && code <= 57 )); then
              alphabet=0123456789
              key+=${alphabet[$((code-47))]}
            elif (( code == 95 )); then
              key+='_'
            else
              key+='?'
            fi
            ;;
          *) fail 'invalid key escape' ;;
        esac
      else
        key+=$ch
      fi
    done
    if (( key_closed == 0 )); then fail 'unterminated object key'; fi
    if [[ -z $key ]] || ! is_ident_start "${key[1]}"; then fail 'object key is not an ASCII identifier'; fi
    for (( kpos=2; kpos<=${#key}; kpos++ )); do
      if ! is_ident_rest "${key[$kpos]}"; then fail 'object key is not an ASCII identifier'; fi
    done
    if (( ${+seen_keys[$key]} )); then fail 'duplicate object key'; fi
    seen_keys[$key]=1

    skip_ws
    if [[ ${data[$i]} != ':' ]]; then fail 'expected colon after object key'; fi
    (( i += 1 ))
    skip_ws
    value_type=''
    value_token=''
    value_integer=0
    value_start=$i
    ch=${data[$i]}
    if [[ $ch == '"' ]]; then
      (( i += 1 ))
      while (( i <= n )); do
        ch=${data[$i]}
        (( i += 1 ))
        if [[ $ch == '"' ]]; then
          value_type='string'
          break
        fi
        if [[ $ch == $'\\' ]] || ! [[ $ch == [A-Za-z0-9] ]]; then
          fail 'string values must contain only unescaped ASCII letters and digits'
        fi
      done
      if [[ $value_type != string ]]; then fail 'unterminated string value'; fi
    elif [[ $ch == 't' ]]; then
      if [[ ${data[$i,$((i+3))]} != true ]]; then fail 'invalid JSON value'; fi
      (( i += 4 ))
      value_type='boolean'
      value_token=true
    elif [[ $ch == 'f' ]]; then
      if [[ ${data[$i,$((i+4))]} != false ]]; then fail 'invalid JSON value'; fi
      (( i += 5 ))
      value_type='boolean'
      value_token=false
    elif [[ $ch == 'n' ]]; then
      if [[ ${data[$i,$((i+3))]} != null ]]; then fail 'invalid JSON value'; fi
      (( i += 4 ))
      value_type='null'
    elif [[ $ch == '-' ]] || is_digit "$ch"; then
      number_start=$i
      if [[ ${data[$i]} == '-' ]]; then (( i += 1 )); fi
      if (( i > n )) || ! is_digit "${data[$i]}"; then fail 'invalid JSON number'; fi
      if [[ ${data[$i]} == '0' ]]; then
        (( i += 1 ))
      else
        if ! [[ ${data[$i]} == [1-9] ]]; then fail 'invalid JSON number'; fi
        while (( i <= n )) && is_digit "${data[$i]}"; do (( i += 1 )); done
      fi
      integer_form=1
      if [[ ${data[$i]} == '.' ]]; then
        integer_form=0
        (( i += 1 ))
        if (( i > n )) || ! is_digit "${data[$i]}"; then fail 'invalid JSON fraction'; fi
        while (( i <= n )) && is_digit "${data[$i]}"; do (( i += 1 )); done
      fi
      if [[ ${data[$i]} == [eE] ]]; then
        integer_form=0
        (( i += 1 ))
        if [[ ${data[$i]} == '+' || ${data[$i]} == '-' ]]; then (( i += 1 )); fi
        if (( i > n )) || ! is_digit "${data[$i]}"; then fail 'invalid JSON exponent'; fi
        while (( i <= n )) && is_digit "${data[$i]}"; do (( i += 1 )); done
      fi
      value_type='number'
      value_token=${data[$number_start,$((i-1))]}
      value_integer=$integer_form
    else
      fail 'invalid JSON value'
    fi

    if [[ $key == active ]]; then
      active_seen=1
      if [[ $value_type != boolean ]]; then fail 'active must be a boolean'; fi
      active_value=$value_token
    elif [[ $key == attempts ]]; then
      attempts_seen=1
      attempts_type=$value_type
      attempts_integer=$value_integer
      if [[ $value_type == number ]]; then
        attempts_start=$value_start
        attempts_length=$(( i - value_start ))
      fi
    fi

    skip_ws
    if [[ ${data[$i]} == ',' ]]; then
      (( i += 1 ))
      skip_ws
      if [[ ${data[$i]} == '}' ]]; then fail 'trailing comma in object'; fi
    elif [[ ${data[$i]} == '}' ]]; then
      (( i += 1 ))
      break
    else
      fail 'expected comma or closing brace'
    fi
  done
fi
skip_ws
if (( i <= n )); then fail 'extra data after JSON object'; fi
if (( active_seen == 0 )); then fail 'missing active field'; fi
if [[ $active_value == false ]]; then
  exit 0
fi
if (( attempts_seen == 0 )); then fail 'missing attempts field'; fi
if [[ $attempts_type != number ]] || (( attempts_integer == 0 )); then
  fail 'attempts must be an integer'
fi

if [[ ${data[$attempts_start,$((attempts_start+attempts_length-1))]} == 6 ]]; then
  exit 0
fi
prefix_len=$(( attempts_start - 1 ))
suffix_start=$(( attempts_start + attempts_length ))
suffix_len=$(( n - suffix_start + 1 ))
updated=''
if (( prefix_len > 0 )); then updated=${data[1,$prefix_len]}; fi
updated+='6'
if (( suffix_len > 0 )); then updated+=${data[$suffix_start,$n]}; fi
if ! printf '%s' "$updated" > "$file"; then
  fail 'could not update worker.json'
fi
exit 0

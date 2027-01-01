#!/bin/zsh
# Validate worker.json completely before asking afdata to perform a byte-preserving scalar update.

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# < 1 )); then
  fail 'usage: solution.zsh ROOT [ARGS...]'
fi
root=$1
if [[ ! -d "$root" ]]; then
  fail 'ROOT is not a directory'
fi
file="$root/worker.json"
if [[ ! -f "$file" || ! -r "$file" ]]; then
  fail 'worker.json is missing or unreadable'
fi

# afdata is the JSON parser and typed-field authority.
parsed_root=$(afdata read "$file" --require-type object --raw)
afstatus=$?
if (( afstatus != 0 )); then
  fail 'worker.json must be a JSON object'
fi
if [[ -z "$parsed_root" ]]; then
  fail 'worker.json could not be parsed as an object'
fi

# Check the task's stricter flat-object grammar against the original spelling.
# This scanner is intentionally limited to ASCII syntax and does not rewrite bytes.
json=$(<"$file")
readstatus=$?
if (( readstatus != 0 )); then
  fail 'could not read worker.json'
fi
scan_object() {
  local n=${#json} c rest re code ch first hexv hv idx
  local ascii='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_'
  local key='' vkind=''
  local -A seen
  local pos=1
  seen=()

  skip_ws() {
    local c
    while (( pos <= n )); do
      c=${json[pos]}
      case "$c" in
        ' '|$'\t'|$'\r'|$'\n') (( pos++ )) ;;
        *) return 0 ;;
      esac
    done
    return 0
  }

  parse_key() {
    local c esc j hexch
    key=''
    [[ ${json[pos]} == '"' ]] || return 1
    (( pos++ ))
    while (( pos <= n )); do
      c=${json[pos]}
      if [[ $c == '"' ]]; then
        (( pos++ ))
        [[ -n $key ]] || return 1
        first=${key[1,1]}
        [[ $first == [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_] ]] || return 1
        return 0
      fi
      if [[ $c == $'\\' ]]; then
        (( pos++ ))
        [[ ${json[pos]} == u ]] || return 1
        (( pos++ ))
        code=0
        for (( j=0; j<4; j++ )); do
          (( pos <= n )) || return 1
          hexch=${json[pos]}
          case "$hexch" in
            0|1|2|3|4|5|6|7|8|9) hv=$hexch ;;
            a|A) hv=10 ;; b|B) hv=11 ;; c|C) hv=12 ;;
            d|D) hv=13 ;; e|E) hv=14 ;; f|F) hv=15 ;;
            *) return 1 ;;
          esac
          (( code = code * 16 + hv ))
          (( pos++ ))
        done
        if (( (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || (code >= 48 && code <= 57) || code == 95 )); then
          if (( code >= 65 && code <= 90 )); then idx=$(( code - 64 ))
          elif (( code >= 97 && code <= 122 )); then idx=$(( code - 70 ))
          elif (( code >= 48 && code <= 57 )); then idx=$(( code - 47 ))
          else idx=63
          fi
          ch=${ascii[idx]}
          key+=$ch
        else
          return 1
        fi
      else
        [[ $c == [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_] ]] || return 1
        key+=$c
        (( pos++ ))
      fi
    done
    return 1
  }

  parse_value() {
    local c rest matched
    (( pos <= n )) || return 1
    c=${json[pos]}
    if [[ $c == '"' ]]; then
      (( pos++ ))
      while (( pos <= n )); do
        c=${json[pos]}
        if [[ $c == '"' ]]; then
          (( pos++ ))
          vkind=string
          return 0
        fi
        [[ $c == [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789] ]] || return 1
        (( pos++ ))
      done
      return 1
    fi
    rest=${json[pos,-1]}
    re='^(true|false|null)'
    if [[ $rest =~ $re ]]; then
      matched=$MATCH
      (( pos += ${#matched} ))
      if [[ $matched == true || $matched == false ]]; then vkind=boolean; else vkind=null; fi
      return 0
    fi
    re='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?'
    if [[ $rest =~ $re ]]; then
      matched=$MATCH
      (( pos += ${#matched} ))
      vkind=number
      return 0
    fi
    return 1
  }

  skip_ws
  [[ ${json[pos]} == '{' ]] || return 1
  (( pos++ ))
  skip_ws
  if [[ ${json[pos]} == '}' ]]; then
    (( pos++ ))
    skip_ws
    (( pos > n )) || return 1
    return 0
  fi
  while true; do
    parse_key || return 1
    (( ${+seen[$key]} == 0 )) || return 1
    seen[$key]=1
    skip_ws
    [[ ${json[pos]} == ':' ]] || return 1
    (( pos++ ))
    skip_ws
    parse_value || return 1
    skip_ws
    if [[ ${json[pos]} == '}' ]]; then
      (( pos++ ))
      skip_ws
      (( pos > n )) || return 1
      return 0
    fi
    [[ ${json[pos]} == ',' ]] || return 1
    (( pos++ ))
    skip_ws
  done
}

scan_object
scanstatus=$?
if (( scanstatus != 0 )); then
  fail 'worker.json does not match the required flat JSON format'
fi

active=$(afdata read "$file" /active --require-type boolean --raw)
afstatus=$?
if (( afstatus != 0 )); then
  fail 'worker.json must contain a top-level boolean active'
fi
if [[ "$active" == false ]]; then
  exit 0
fi
if [[ "$active" != true ]]; then
  fail 'active must be a boolean'
fi

attempts=$(afdata read "$file" /attempts --require-type integer --raw)
afstatus=$?
if (( afstatus != 0 )); then
  fail 'active worker.json must contain a top-level integer attempts'
fi
if [[ "$attempts" == 6 ]]; then
  exit 0
fi

afdata set "$file" /attempts --json 6 --require-type integer --expect /active --equals-json true
afstatus=$?
if (( afstatus != 0 )); then
  fail 'could not update attempts'
fi
exit 0

#!/bin/zsh
# Ensure engine.json limits.workers is the JSON integer 12, preserving all other bytes.

emulate -L zsh
setopt NO_UNSET PIPE_FAIL

if (( $# != 1 )); then
  print -u2 -- 'usage: solution.zsh ROOT'
  exit 2
fi

root=$1
if [[ "$root" != /* ]]; then root="./$root"; fi
if [[ ! -d "$root" ]]; then
  print -u2 -- 'ROOT is not a directory'
  exit 1
fi
file="$root/engine.json"
if [[ ! -f "$file" ]]; then
  print -u2 -- 'engine.json is missing or is not a regular file'
  exit 1
fi

# afdata performs the JSON parse, pointer lookup, and strict integer type check.
if ! current=$(afdata read "$file" /limits/workers --raw --require-type integer); then
  exit 1
fi

# Keep the input's terminal newlines: a marker prevents command substitution from
# trimming them. afdata has already verified that this is valid JSON.
if ! data=$(cat "$file" && print -rn -- '__AFDATA_END_6d6e821a__'); then
  exit 1
fi
data=${data%__AFDATA_END_6d6e821a__}

pos=1
found=0
target_start=0
target_end=0
target_token=''

skip_ws() {
  local ch
  while (( pos <= ${#data} )); do
    ch=${data[pos]}
    case "$ch" in
      ' '|$'\t'|$'\r'|$'\n') (( pos++ )) ;;
      *) return 0 ;;
    esac
  done
}

# Consume a JSON string and compare its decoded value to the supplied ASCII name.
# The document parser in afdata has already ruled out malformed escape sequences.
scan_string() {
  local wanted=$1 decoded='' bad=0 ch esc hex code
  strmatch=0
  (( pos++ )) # opening quote
  while (( pos <= ${#data} )); do
    ch=${data[pos]}
    (( pos++ ))
    if [[ "$ch" == '"' ]]; then
      if (( ! bad )) && [[ "$decoded" == "$wanted" ]]; then strmatch=1; fi
      return 0
    fi
    if [[ "$ch" == $'\\' ]]; then
      esc=${data[pos]}
      (( pos++ ))
      case "$esc" in
        '"'|$'\\'|'/') decoded+="$esc" ;;
        b|f|n|r|t) bad=1 ;;
        u)
          hex=${data[$pos,$((pos+3))]}
          (( pos += 4 ))
          code=$(( 16#$hex ))
          if (( code <= 127 )); then
            if (( code < 32 )); then bad=1
            else
              # Convert the ASCII code point without invoking another parser.
              printf -v ch '%b' "\\u$hex"
              decoded+="$ch"
            fi
          else
            bad=1
          fi
          ;;
        *) bad=1 ;;
      esac
    else
      # Non-ASCII decoded names remain distinct from the ASCII target keys.
      decoded+="$ch"
    fi
  done
  return 1
}

parse_value() {
  local state=$1 ch
  skip_ws
  ch=${data[pos]}
  case "$ch" in
    '{') (( pos++ )); parse_object "$state" ;;
    '[') (( pos++ )); parse_array ;;
    '"') scan_string '' ;;
    *)
      if (( state == 2 )); then
        target_start=$pos
        while (( pos <= ${#data} )); do
          ch=${data[pos]}
          case "$ch" in
            ' '|$'\t'|$'\r'|$'\n'|','|']'|'}') break ;;
            *) (( pos++ )) ;;
          esac
        done
        target_end=$(( pos - 1 ))
        target_token=${data[$target_start,$target_end]}
        found=1
      else
        while (( pos <= ${#data} )); do
          ch=${data[pos]}
          case "$ch" in
            ' '|$'\t'|$'\r'|$'\n'|','|']'|'}') break ;;
            *) (( pos++ )) ;;
          esac
        done
      fi
      ;;
  esac
}

parse_object() {
  local parent=$1 ch is_limits is_workers child key_start after_key
  skip_ws
  if [[ ${data[pos]} == '}' ]]; then (( pos++ )); return 0; fi
  while (( pos <= ${#data} )); do
    key_start=$pos
    scan_string limits || return 1
    is_limits=$strmatch
    after_key=$pos
    pos=$key_start
    scan_string workers || return 1
    is_workers=$strmatch
    pos=$after_key
    skip_ws
    [[ ${data[pos]} == ':' ]] || return 1
    (( pos++ ))
    skip_ws
    child=-1
    if (( parent == 0 && is_limits )); then child=1
    elif (( parent == 1 && is_workers )); then child=2
    fi
    parse_value "$child" || return 1
    skip_ws
    ch=${data[pos]}
    if [[ "$ch" == ',' ]]; then
      (( pos++ )); skip_ws
    elif [[ "$ch" == '}' ]]; then
      (( pos++ )); return 0
    else
      return 1
    fi
  done
  return 1
}

parse_array() {
  local ch
  skip_ws
  if [[ ${data[pos]} == ']' ]]; then (( pos++ )); return 0; fi
  while (( pos <= ${#data} )); do
    parse_value -1 || return 1
    skip_ws
    ch=${data[pos]}
    if [[ "$ch" == ',' ]]; then
      (( pos++ )); skip_ws
    elif [[ "$ch" == ']' ]]; then
      (( pos++ )); return 0
    else
      return 1
    fi
  done
  return 1
}

parse_value 0 || { print -u2 -- 'could not locate limits.workers token'; exit 1; }
if (( ! found )); then
  print -u2 -- 'limits.workers token was not found'
  exit 1
fi
if [[ "$target_token" != <-> && "$target_token" != -<-> ]]; then
  print -u2 -- 'limits.workers must use an integer JSON number token without fraction or exponent'
  exit 1
fi
if [[ "$target_token" != "$current" ]]; then
  print -u2 -- 'afdata and source token disagree'
  exit 1
fi

if [[ "$target_token" == 12 ]]; then
  exit 0
fi

updated="${data[1,$((target_start-1))]}12${data[$((target_end+1)),-1]}"
tmp=''
cleanup() {
  if [[ -n "$tmp" ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT

if ! tmp=$(mktemp "$root/.engine.json.XXXXXXXX"); then
  exit 1
fi
if ! cp -p "$file" "$tmp"; then
  exit 1
fi
if ! print -rn -- "$updated" > "$tmp"; then
  exit 1
fi
if ! mv -f -- "$tmp" "$file"; then
  exit 1
fi
tmp=''
exit 0

#!/bin/zsh

emulate -LR zsh
export LC_ALL=C

fail() {
  print -u2 -- "solution.zsh: $1"
  return 1
}

skip_ws() {
  local c
  while (( pos <= json_len )); do
    c=${json[$pos]}
    if [[ $c == ' ' || $c == $'\t' || $c == $'\r' || $c == $'\n' ]]; then
      (( pos += 1 ))
    else
      break
    fi
  done
}

read_hex4() {
  local i c h
  local hex=''
  for (( i = 0; i < 4; i++ )); do
    (( pos <= json_len )) || return 1
    c=${json[$pos]}
    case $c in
      ([0-9]) h=$c ;;
      ([a-f]) h=$c ;;
      ([A-F]) h=$c ;;
      (*) return 1 ;;
    esac
    hex+=$h
    (( pos += 1 ))
  done
  (( hex_cp = 16#$hex ))
  return 0
}

parse_string() {
  local c esc b b2 b3 b4 n cp second third
  local decoded_char hex_byte
  (( pos <= json_len )) || return 1
  [[ ${json[$pos]} == '"' ]] || return 1
  (( pos += 1 ))
  str_ascii=1
  str_decoded=''

  while (( pos <= json_len )); do
    c=${json[$pos]}
    if [[ $c == '"' ]]; then
      (( pos += 1 ))
      return 0
    fi
    if [[ $c == $'\\' ]]; then
      (( pos += 1 ))
      (( pos <= json_len )) || return 1
      esc=${json[$pos]}
      (( pos += 1 ))
      case $esc in
        ('"') str_decoded+='"' ;;
        ('\\') str_decoded+='\\' ;;
        ('/') str_decoded+='/' ;;
        (b|f|n|r|t) str_ascii=0 ;;
        (u)
          read_hex4 || return 1
          cp=$hex_cp
          if (( cp >= 55296 && cp <= 56319 )); then
            (( pos + 5 <= json_len )) || return 1
            [[ ${json[$pos]} == $'\\' && ${json[$((pos + 1))]} == u ]] || return 1
            (( pos += 2 ))
            read_hex4 || return 1
            (( hex_cp >= 56320 && hex_cp <= 57343 )) || return 1
            str_ascii=0
          elif (( cp >= 56320 && cp <= 57343 )); then
            return 1
          elif (( cp <= 127 )); then
            if (( cp < 32 )); then
              str_ascii=0
            else
              printf -v hex_byte '%02x' "$cp"
              printf -v decoded_char '%b' "\\x${hex_byte}"
              str_decoded+=$decoded_char
            fi
          else
            str_ascii=0
          fi
          ;;
        (*) return 1 ;;
      esac
      continue
    fi

    printf -v b '%d' "'$c"
    if (( b < 32 )); then
      return 1
    elif (( b < 128 )); then
      str_decoded+=$c
      (( pos += 1 ))
      continue
    fi

    # Validate raw UTF-8, rejecting overlong forms and encoded surrogates.
    (( pos + 1 <= json_len )) || return 1
    second=${json[$((pos + 1))]}
    printf -v b2 '%d' "'$second"
    if (( b >= 194 && b <= 223 )); then
      (( b2 >= 128 && b2 <= 191 )) || return 1
      n=2
    elif (( b >= 224 && b <= 239 )); then
      (( pos + 2 <= json_len )) || return 1
      third=${json[$((pos + 2))]}
      printf -v b3 '%d' "'$third"
      if (( b == 224 )); then
        (( b2 >= 160 && b2 <= 191 )) || return 1
      elif (( b == 237 )); then
        (( b2 >= 128 && b2 <= 159 )) || return 1
      else
        (( b2 >= 128 && b2 <= 191 )) || return 1
      fi
      (( b3 >= 128 && b3 <= 191 )) || return 1
      n=3
    elif (( b >= 240 && b <= 244 )); then
      (( pos + 3 <= json_len )) || return 1
      third=${json[$((pos + 2))]}
      local fourth=${json[$((pos + 3))]}
      printf -v b3 '%d' "'$third"
      printf -v b4 '%d' "'$fourth"
      if (( b == 240 )); then
        (( b2 >= 144 && b2 <= 191 )) || return 1
      elif (( b == 244 )); then
        (( b2 >= 128 && b2 <= 143 )) || return 1
      else
        (( b2 >= 128 && b2 <= 191 )) || return 1
      fi
      (( b3 >= 128 && b3 <= 191 && b4 >= 128 && b4 <= 191 )) || return 1
      n=4
    else
      return 1
    fi
    str_ascii=0
    (( pos += n ))
  done
  return 1
}

parse_number() {
  local c
  if [[ ${json[$pos]} == '-' ]]; then
    (( pos += 1 ))
    (( pos <= json_len )) || return 1
  fi
  c=${json[$pos]}
  if [[ $c == '0' ]]; then
    (( pos += 1 ))
    if (( pos <= json_len )) && [[ ${json[$pos]} == [0-9] ]]; then
      return 1
    fi
  elif [[ $c == [1-9] ]]; then
    while (( pos <= json_len )) && [[ ${json[$pos]} == [0-9] ]]; do
      (( pos += 1 ))
    done
  else
    return 1
  fi
  if (( pos <= json_len )) && [[ ${json[$pos]} == '.' ]]; then
    (( pos += 1 ))
    (( pos <= json_len )) && [[ ${json[$pos]} == [0-9] ]] || return 1
    while (( pos <= json_len )) && [[ ${json[$pos]} == [0-9] ]]; do
      (( pos += 1 ))
    done
  fi
  if (( pos <= json_len )) && [[ ${json[$pos]} == [eE] ]]; then
    (( pos += 1 ))
    if (( pos <= json_len )) && [[ ${json[$pos]} == [+-] ]]; then
      (( pos += 1 ))
    fi
    (( pos <= json_len )) && [[ ${json[$pos]} == [0-9] ]] || return 1
    while (( pos <= json_len )) && [[ ${json[$pos]} == [0-9] ]]; do
      (( pos += 1 ))
    done
  fi
  return 0
}

parse_array() {
  local depth=$1
  (( depth <= 512 )) || return 1
  (( pos += 1 ))
  skip_ws
  if [[ ${json[$pos]} == ']' ]]; then
    (( pos += 1 ))
    return 0
  fi
  while true; do
    parse_value 0 $((depth + 1)) || return 1
    skip_ws
    if [[ ${json[$pos]} == ']' ]]; then
      (( pos += 1 ))
      return 0
    fi
    [[ ${json[$pos]} == ',' ]] || return 1
    (( pos += 1 ))
    skip_ws
  done
}

parse_object() {
  local context=$1 depth=$2 child
  (( depth <= 512 )) || return 1
  (( pos += 1 ))
  skip_ws
  if [[ ${json[$pos]} == '}' ]]; then
    (( pos += 1 ))
    return 0
  fi
  while true; do
    parse_string || return 1
    skip_ws
    [[ ${json[$pos]} == ':' ]] || return 1
    (( pos += 1 ))
    skip_ws
    child=0
    if (( context == 1 )) && (( str_ascii )) && [[ $str_decoded == sync ]]; then
      child=2
    elif (( context == 2 )) && (( str_ascii )) && [[ $str_decoded == enabled ]]; then
      child=3
    fi
    parse_value "$child" $((depth + 1)) || return 1
    skip_ws
    if [[ ${json[$pos]} == '}' ]]; then
      (( pos += 1 ))
      return 0
    fi
    [[ ${json[$pos]} == ',' ]] || return 1
    (( pos += 1 ))
    skip_ws
  done
}

parse_value() {
  local mode=$1 depth=$2 c start
  (( depth <= 512 )) || return 1
  skip_ws
  (( pos <= json_len )) || return 1
  c=${json[$pos]}

  if (( mode == 2 )); then
    [[ $c == '{' ]] || return 1
    parse_object 2 "$depth"
    return $?
  fi
  if (( mode == 3 )); then
    start=$pos
    if [[ ${json[$pos,$((pos + 3))]} == true ]]; then
      (( pos += 4 ))
    elif [[ ${json[$pos,$((pos + 4))]} == false ]]; then
      (( pos += 5 ))
    else
      return 1
    fi
    target_found=1
    target_start=$start
    target_end=$((pos - 1))
    return 0
  fi

  case $c in
    ('{') parse_object 0 "$depth" ;;
    ('[') parse_array "$depth" ;;
    ('"') parse_string ;;
    (t)
      [[ ${json[$pos,$((pos + 3))]} == true ]] || return 1
      (( pos += 4 ))
      ;;
    (f)
      [[ ${json[$pos,$((pos + 4))]} == false ]] || return 1
      (( pos += 5 ))
      ;;
    (n)
      [[ ${json[$pos,$((pos + 3))]} == null ]] || return 1
      (( pos += 4 ))
      ;;
    (-|[0-9]) parse_number ;;
    (*) return 1 ;;
  esac
}

cleanup() {
  if (( temp_created )); then
    rm -f -- "$temp_path"
    cleanup_rc=$?
    temp_created=0
    if (( cleanup_rc != 0 )); then
      print -u2 -- 'solution.zsh: could not remove temporary file'
    fi
  fi
}

if (( $# != 1 )); then
  fail 'usage: solution.zsh ROOT' || exit 2
fi
root=$1
if [[ -z $root || ! -d $root || -L $root ]]; then
  fail 'ROOT must be a non-link directory' || exit 2
fi
if [[ $root == /* ]]; then
  settings_path="$root/settings.json"
else
  settings_path="./$root/settings.json"
fi
if [[ ! -f $settings_path || -L $settings_path || ! -r $settings_path || ! -w $settings_path ]]; then
  fail 'ROOT/settings.json must be a readable, writable regular file' || exit 2
fi

nul_scan=$(od -An -v -tu1 < "$settings_path")
rc=$?
if (( rc != 0 )); then
  fail 'could not inspect settings.json' || exit 2
fi
for byte in ${=nul_scan}; do
  if [[ $byte == 0 ]]; then
    fail 'settings.json contains a NUL byte' || exit 2
  fi
done

IFS= read -r -d '' json < "$settings_path"
read_status=$?
# read returns 1 at EOF when the file contains no NUL delimiter.
if (( read_status != 1 )); then
  fail 'could not read settings.json' || exit 2
fi
byte_count=$(wc -c < "$settings_path")
rc=$?
if (( rc != 0 )); then
  fail 'could not measure settings.json' || exit 2
fi
byte_count=${byte_count//[[:space:]]/}
if [[ ! $byte_count == <-> ]] || (( ${#json} != byte_count )); then
  fail 'could not read settings.json completely' || exit 2
fi

json_len=${#json}
pos=1
target_found=0
target_start=0
target_end=0
skip_ws
if [[ ${json[$pos]} != '{' ]]; then
  fail 'settings.json must contain a JSON object with /sync/enabled' || exit 2
fi
parse_object 1 0 || { fail 'settings.json is malformed or /sync/enabled is not boolean' || exit 2; }
skip_ws
if (( pos <= json_len )) || (( ! target_found )); then
  fail 'settings.json is malformed or /sync/enabled is missing' || exit 2
fi

# A true value is already correct; do not touch the file.
if [[ ${json[$target_start,$target_end]} == true ]]; then
  exit 0
fi

if [[ $root == /* ]]; then
  temp_base="$root"
else
  temp_base="./$root"
fi
temp_created=0
temp_path=''
for attempt in {1..100}; do
  candidate="$temp_base/.settings.json.$$.${attempt}.tmp"
  if [[ ! -e $candidate && ! -L $candidate ]]; then
    temp_path=$candidate
    break
  fi
done
if [[ -z $temp_path ]]; then
  fail 'could not choose a temporary path' || exit 2
fi
trap cleanup EXIT
temp_created=1
cp -p -- "$settings_path" "$temp_path"
rc=$?
if (( rc != 0 )); then
  fail 'could not prepare settings.json update' || exit 2
fi
replacement="${json[1,$((target_start - 1))]}true${json[$((target_end + 1)),-1]}"
print -rn -- "$replacement" > "$temp_path"
rc=$?
if (( rc != 0 )); then
  fail 'could not write updated settings.json' || exit 2
fi
mv -f -- "$temp_path" "$settings_path"
rc=$?
if (( rc != 0 )); then
  fail 'could not replace settings.json' || exit 2
fi
temp_created=0
exit 0

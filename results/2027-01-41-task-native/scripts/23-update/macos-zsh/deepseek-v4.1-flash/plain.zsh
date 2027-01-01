#!/bin/zsh
emulate -L zsh
export LC_ALL=C
setopt no_multibyte no_glob

j_content=""
j_len=0
j_pos=1
j_decoded=""
j_last_type=""
j_ver_count=0
j_ver_start=0
j_ver_end=0
j_ver_is_string=0

die() {
  print -u2 -r -- "error: $*"
  exit 1
}

read_whole_file() {
  local file=$1
  local data rc
  data=$(cat -- "$file"; rc=$?; print -n X; exit $rc)
  rc=$?
  if (( rc != 0 )); then
    return 1
  fi
  data=${data%X}
  REPLY=$data
  return 0
}

parse_skip_ws() {
  local c
  while (( j_pos <= j_len )); do
    c=${j_content[$j_pos]}
    case "$c" in
      ' '|$'\t'|$'\n'|$'\r') (( j_pos += 1 )) ;;
      *) break ;;
    esac
  done
  return 0
}

encode_utf8() {
  local cp=$1 out h ch b1 b2 b3 b4
  if (( cp <= 0x7F )); then
    printf -v h '%02x' "$cp"
    printf -v ch "\\x$h"
    out=$ch
  elif (( cp <= 0x7FF )); then
    b1=$(( 0xC0 | (cp >> 6) ))
    b2=$(( 0x80 | (cp & 0x3F) ))
    printf -v h '%02x' "$b1"; printf -v ch "\\x$h"; out=$ch
    printf -v h '%02x' "$b2"; printf -v ch "\\x$h"; out+=$ch
  elif (( cp <= 0xFFFF )); then
    b1=$(( 0xE0 | (cp >> 12) ))
    b2=$(( 0x80 | ((cp >> 6) & 0x3F) ))
    b3=$(( 0x80 | (cp & 0x3F) ))
    printf -v h '%02x' "$b1"; printf -v ch "\\x$h"; out=$ch
    printf -v h '%02x' "$b2"; printf -v ch "\\x$h"; out+=$ch
    printf -v h '%02x' "$b3"; printf -v ch "\\x$h"; out+=$ch
  elif (( cp <= 0x10FFFF )); then
    b1=$(( 0xF0 | (cp >> 18) ))
    b2=$(( 0x80 | ((cp >> 12) & 0x3F) ))
    b3=$(( 0x80 | ((cp >> 6) & 0x3F) ))
    b4=$(( 0x80 | (cp & 0x3F) ))
    printf -v h '%02x' "$b1"; printf -v ch "\\x$h"; out=$ch
    printf -v h '%02x' "$b2"; printf -v ch "\\x$h"; out+=$ch
    printf -v h '%02x' "$b3"; printf -v ch "\\x$h"; out+=$ch
    printf -v h '%02x' "$b4"; printf -v ch "\\x$h"; out+=$ch
  else
    return 1
  fi
  REPLY=$out
  return 0
}

parse_hex4() {
  local k c hb val=0
  for (( k = 0; k < 4; k++ )); do
    (( j_pos <= j_len )) || return 1
    c=${j_content[$j_pos]}
    printf -v hb '%d' "'$c"
    if (( hb >= 0x30 && hb <= 0x39 )); then
      val=$(( val * 16 + (hb - 0x30) ))
    elif (( hb >= 0x41 && hb <= 0x46 )); then
      val=$(( val * 16 + (hb - 0x41 + 10) ))
    elif (( hb >= 0x61 && hb <= 0x66 )); then
      val=$(( val * 16 + (hb - 0x61 + 10) ))
    else
      return 1
    fi
    (( j_pos += 1 ))
  done
  REPLY=$val
  return 0
}

parse_utf8_sequence() {
  local p=$j_pos c b need=0 first_min=0x80 first_max=0xBF
  local k cc b2 seq
  (( p <= j_len )) || return 1
  c=${j_content[$p]}
  printf -v b '%d' "'$c"
  if (( b >= 0xC2 && b <= 0xDF )); then
    need=1
  elif (( b == 0xE0 )); then
    need=2; first_min=0xA0
  elif (( b >= 0xE1 && b <= 0xEC )); then
    need=2
  elif (( b == 0xED )); then
    need=2; first_max=0x9F
  elif (( b >= 0xEE && b <= 0xEF )); then
    need=2
  elif (( b == 0xF0 )); then
    need=3; first_min=0x90
  elif (( b >= 0xF1 && b <= 0xF3 )); then
    need=3
  elif (( b == 0xF4 )); then
    need=3; first_max=0x8F
  else
    return 1
  fi
  (( p + need <= j_len )) || return 1
  seq=$c
  for (( k = 1; k <= need; k++ )); do
    cc=${j_content[$(( p + k ))]}
    printf -v b2 '%d' "'$cc"
    if (( k == 1 )); then
      (( b2 >= first_min && b2 <= first_max )) || return 1
    else
      (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
    fi
    seq+=$cc
  done
  j_pos=$(( p + need + 1 ))
  REPLY=$seq
  return 0
}

parse_string() {
  local c b decoded="" code lo
  (( j_pos <= j_len )) || return 1
  [[ ${j_content[$j_pos]} == '"' ]] || return 1
  (( j_pos += 1 ))
  while (( j_pos <= j_len )); do
    c=${j_content[$j_pos]}
    printf -v b '%d' "'$c"
    if (( b == 0x22 )); then
      (( j_pos += 1 ))
      j_decoded=$decoded
      return 0
    elif (( b == 0x5C )); then
      (( j_pos += 1 ))
      (( j_pos <= j_len )) || return 1
      c=${j_content[$j_pos]}
      printf -v b '%d' "'$c"
      if (( b == 0x75 )); then
        (( j_pos += 1 ))
        parse_hex4 || return 1
        code=$REPLY
        if (( code >= 0xD800 && code <= 0xDBFF )); then
          (( j_pos + 1 <= j_len )) || return 1
          [[ ${j_content[$j_pos]} == '\' && ${j_content[$(( j_pos + 1 ))]} == 'u' ]] || return 1
          (( j_pos += 2 ))
          parse_hex4 || return 1
          lo=$REPLY
          (( lo >= 0xDC00 && lo <= 0xDFFF )) || return 1
          code=$(( 0x10000 + ((code - 0xD800) << 10) + (lo - 0xDC00) ))
        elif (( code >= 0xDC00 && code <= 0xDFFF )); then
          return 1
        fi
        encode_utf8 "$code" || return 1
        decoded+=$REPLY
      else
        case $b in
          0x22) decoded+='"' ;;
          0x5C) decoded+='\' ;;
          0x2F) decoded+='/' ;;
          0x62) decoded+=$'\b' ;;
          0x66) decoded+=$'\f' ;;
          0x6E) decoded+=$'\n' ;;
          0x72) decoded+=$'\r' ;;
          0x74) decoded+=$'\t' ;;
          *) return 1 ;;
        esac
        (( j_pos += 1 ))
      fi
    else
      if (( b < 0x20 )); then
        return 1
      elif (( b < 0x80 )); then
        decoded+=$c
        (( j_pos += 1 ))
      else
        parse_utf8_sequence || return 1
        decoded+=$REPLY
      fi
    fi
  done
  return 1
}

parse_literal() {
  local lit=$1 len=$2
  (( j_pos + len - 1 <= j_len )) || return 1
  [[ ${j_content[$j_pos, $(( j_pos + len - 1 ))]} == "$lit" ]] || return 1
  (( j_pos += len ))
  return 0
}

parse_number() {
  local c
  (( j_pos <= j_len )) || return 1
  c=${j_content[$j_pos]}
  if [[ $c == '-' ]]; then
    (( j_pos += 1 ))
    (( j_pos <= j_len )) || return 1
    c=${j_content[$j_pos]}
  fi
  if [[ $c == '0' ]]; then
    (( j_pos += 1 ))
    if (( j_pos <= j_len )); then
      c=${j_content[$j_pos]}
      case "$c" in
        [0-9]) return 1 ;;
      esac
    fi
  elif [[ $c == [1-9] ]]; then
    (( j_pos += 1 ))
    while (( j_pos <= j_len )); do
      c=${j_content[$j_pos]}
      [[ $c == [0-9] ]] || break
      (( j_pos += 1 ))
    done
  else
    return 1
  fi
  if (( j_pos <= j_len )) && [[ ${j_content[$j_pos]} == '.' ]]; then
    (( j_pos += 1 ))
    (( j_pos <= j_len )) || return 1
    c=${j_content[$j_pos]}
    [[ $c == [0-9] ]] || return 1
    while (( j_pos <= j_len )); do
      c=${j_content[$j_pos]}
      [[ $c == [0-9] ]] || break
      (( j_pos += 1 ))
    done
  fi
  if (( j_pos <= j_len )); then
    c=${j_content[$j_pos]}
    if [[ $c == [eE] ]]; then
      (( j_pos += 1 ))
      (( j_pos <= j_len )) || return 1
      c=${j_content[$j_pos]}
      if [[ $c == '+' || $c == '-' ]]; then
        (( j_pos += 1 ))
        (( j_pos <= j_len )) || return 1
        c=${j_content[$j_pos]}
      fi
      [[ $c == [0-9] ]] || return 1
      while (( j_pos <= j_len )); do
        c=${j_content[$j_pos]}
        [[ $c == [0-9] ]] || break
        (( j_pos += 1 ))
      done
    fi
  fi
  return 0
}

parse_object() {
  local depth=$1
  local c key vstart is_version
  (( j_pos <= j_len )) || return 1
  [[ ${j_content[$j_pos]} == '{' ]] || return 1
  (( j_pos += 1 ))
  parse_skip_ws
  if (( j_pos <= j_len )) && [[ ${j_content[$j_pos]} == '}' ]]; then
    (( j_pos += 1 ))
    return 0
  fi
  while true; do
    (( j_pos <= j_len )) || return 1
    [[ ${j_content[$j_pos]} == '"' ]] || return 1
    parse_string || return 1
    key=$j_decoded
    parse_skip_ws
    (( j_pos <= j_len )) || return 1
    [[ ${j_content[$j_pos]} == ':' ]] || return 1
    (( j_pos += 1 ))
    parse_skip_ws
    (( j_pos <= j_len )) || return 1
    vstart=$j_pos
    is_version=0
    if (( depth == 1 )) && [[ $key == "version" ]]; then
      is_version=1
      (( j_ver_count += 1 ))
      (( j_ver_count == 1 )) || return 1
      j_ver_start=$vstart
    fi
    parse_value $(( depth + 1 )) || return 1
    if (( is_version )); then
      j_ver_end=$j_pos
      if [[ $j_last_type == "string" ]]; then
        j_ver_is_string=1
      else
        return 1
      fi
    fi
    parse_skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_content[$j_pos]}
    if [[ $c == ',' ]]; then
      (( j_pos += 1 ))
      parse_skip_ws
      continue
    elif [[ $c == '}' ]]; then
      (( j_pos += 1 ))
      return 0
    else
      return 1
    fi
  done
}

parse_array() {
  local depth=$1
  local c
  (( j_pos <= j_len )) || return 1
  [[ ${j_content[$j_pos]} == '[' ]] || return 1
  (( j_pos += 1 ))
  parse_skip_ws
  if (( j_pos <= j_len )) && [[ ${j_content[$j_pos]} == ']' ]]; then
    (( j_pos += 1 ))
    return 0
  fi
  while true; do
    parse_value $(( depth + 1 )) || return 1
    parse_skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_content[$j_pos]}
    if [[ $c == ',' ]]; then
      (( j_pos += 1 ))
      parse_skip_ws
      continue
    elif [[ $c == ']' ]]; then
      (( j_pos += 1 ))
      return 0
    else
      return 1
    fi
  done
}

parse_value() {
  local depth=$1
  local c
  parse_skip_ws
  (( j_pos <= j_len )) || return 1
  c=${j_content[$j_pos]}
  case "$c" in
    '{')
      parse_object "$depth" || return 1
      j_last_type="object"
      return 0
      ;;
    '[')
      parse_array "$depth" || return 1
      j_last_type="array"
      return 0
      ;;
    '"')
      parse_string || return 1
      j_last_type="string"
      return 0
      ;;
    't')
      parse_literal "true" 4 || return 1
      j_last_type="bool"
      return 0
      ;;
    'f')
      parse_literal "false" 5 || return 1
      j_last_type="bool"
      return 0
      ;;
    'n')
      parse_literal "null" 4 || return 1
      j_last_type="null"
      return 0
      ;;
    '-')
      parse_number || return 1
      j_last_type="number"
      return 0
      ;;
    [0-9])
      parse_number || return 1
      j_last_type="number"
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

validate_version() {
  local v=$1
  local i c
  (( ${#v} > 0 )) || return 1
  [[ $v == *.* ]] || return 1
  [[ $v == .* || $v == *. || $v == *..* ]] && return 1
  for (( i = 1; i <= ${#v}; i++ )); do
    c=${v[$i]}
    case "$c" in
      [0-9]|'.') ;;
      *) return 1 ;;
    esac
  done
  return 0
}

prepare_file() {
  local file=$1 version=$2
  local content prefix suffix new_content
  read_whole_file "$file" || return 1
  content=$REPLY
  j_content=$content
  j_len=${#j_content}
  j_pos=1
  j_decoded=""
  j_last_type=""
  j_ver_count=0
  j_ver_start=0
  j_ver_end=0
  j_ver_is_string=0
  parse_value 1 || return 1
  parse_skip_ws
  (( j_pos == j_len + 1 )) || return 1
  (( j_ver_count == 1 )) || return 1
  (( j_ver_is_string == 1 )) || return 1
  if (( j_ver_start > 1 )); then
    prefix=${content[1, $(( j_ver_start - 1 ))]}
  else
    prefix=""
  fi
  if (( j_ver_end <= j_len )); then
    suffix=${content[$j_ver_end, $j_len]}
  else
    suffix=""
  fi
  new_content="${prefix}\"${version}\"${suffix}"
  REPLY=$new_content
  return 0
}

if (( $# != 2 )); then
  die "usage: solution.zsh ROOT VERSION"
fi

root=$1
version=$2

[[ -n $root && -d $root && ! -L $root ]] || die "invalid ROOT"
validate_version "$version" || die "invalid VERSION"

app="$root/app.json"
lib="$root/lib.json"

[[ -f $app && ! -L $app ]] || die "missing or invalid app.json"
[[ -f $lib && ! -L $lib ]] || die "missing or invalid lib.json"
[[ -r $app && -r $lib && -w $app && -w $lib ]] || die "unreadable or unwritable files"

prepare_file "$app" "$version" || die "invalid app.json"
new_app=$REPLY
prepare_file "$lib" "$version" || die "invalid lib.json"
new_lib=$REPLY

if ! read_whole_file "$app"; then
  die "failed to read app.json"
fi
orig_app=$REPLY
if ! read_whole_file "$lib"; then
  die "failed to read lib.json"
fi
orig_lib=$REPLY

if ! printf '%s' "$new_app" > "$app"; then
  printf '%s' "$orig_app" > "$app" 2>/dev/null
  die "failed to write app.json"
fi
if ! printf '%s' "$new_lib" > "$lib"; then
  printf '%s' "$orig_lib" > "$lib" 2>/dev/null
  printf '%s' "$orig_app" > "$app" 2>/dev/null
  die "failed to write lib.json"
fi

exit 0

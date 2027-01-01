#!/bin/zsh
setopt no_multibyte

# Validate that a string is well-formed UTF-8.
_validate_utf8() {
  local s=$1
  local -i n=${#s} i=1 b b2 b3 b4
  local ch

  while (( i <= n )); do
    ch=${s[i]}
    b=$(( #ch ))
    if (( b < 0x80 )); then
      (( i += 1 ))
    elif (( b >= 0xC2 && b <= 0xDF )); then
      (( i + 1 <= n )) || return 1
      ch=${s[i+1]}
      b2=$(( #ch ))
      (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
      (( i += 2 ))
    elif (( b >= 0xE0 && b <= 0xEF )); then
      (( i + 2 <= n )) || return 1
      ch=${s[i+1]}
      b2=$(( #ch ))
      ch=${s[i+2]}
      b3=$(( #ch ))
      (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
      (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
      if (( b == 0xE0 )); then
        (( b2 >= 0xA0 )) || return 1
      fi
      if (( b == 0xED )); then
        (( b2 <= 0x9F )) || return 1
      fi
      (( i += 3 ))
    elif (( b >= 0xF0 && b <= 0xF4 )); then
      (( i + 3 <= n )) || return 1
      ch=${s[i+1]}
      b2=$(( #ch ))
      ch=${s[i+2]}
      b3=$(( #ch ))
      ch=${s[i+3]}
      b4=$(( #ch ))
      (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
      (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
      (( b4 >= 0x80 && b4 <= 0xBF )) || return 1
      if (( b == 0xF0 )); then
        (( b2 >= 0x90 )) || return 1
      fi
      if (( b == 0xF4 )); then
        (( b2 <= 0x8F )) || return 1
      fi
      (( i += 4 ))
    else
      return 1
    fi
  done
  return 0
}

# Read a file byte-for-byte (including NULs and trailing newlines).
_read_file() {
  local file=$1
  local content st

  content="$(cat -- "$file"; st=$?; printf x; exit $st)"
  st=$?
  if (( st != 0 )); then
    return 1
  fi
  content=${content%x}
  _READ_RESULT=$content
  return 0
}

# JSON parser state.
_J_DATA=""
_J_I=1
_J_N=0
_P_STR=""
_V_LAST_STR=0
_V_LAST_STRVAL=""
_HEX=0
_RAW_RUN_RE='^[^"\\'
_RAW_RUN_RE+=$'\x01-\x1f'
_RAW_RUN_RE+=']*'
_WS_RE=$'^[ \t\r\n]*'

_skip_ws() {
  local ch
  local -i b n
  local rest run
  while (( _J_I <= _J_N )); do
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    if (( b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D )); then
      rest=${_J_DATA[_J_I,_J_N]}
      if [[ $rest =~ $_WS_RE ]]; then
        run=$MATCH
        n=${#run}
        (( n > 0 )) || return 1
        (( _J_I += n ))
      else
        return 1
      fi
    else
      break
    fi
  done
}

_parse_hex4() {
  local ch
  local -i k b val=0
  for (( k = 1; k <= 4; k++ )); do
    (( _J_I <= _J_N )) || return 1
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    if (( b >= 48 && b <= 57 )); then
      (( val = val * 16 + (b - 48) ))
    elif (( b >= 65 && b <= 70 )); then
      (( val = val * 16 + (b - 55) ))
    elif (( b >= 97 && b <= 102 )); then
      (( val = val * 16 + (b - 87) ))
    else
      return 1
    fi
    (( _J_I += 1 ))
  done
  _HEX=$val
  return 0
}

_append_codepoint() {
  local -i cp=$1
  local fmt ch
  printf -v fmt '\\U%08x' "$cp"
  printf -v ch "$fmt"
  _P_BUF+=$ch
}

_parse_string() {
  local ch
  local -i b cp hi lo runlen
  local rest run
  local buf=""

  # Current byte must be the opening quote.
  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))
  (( b == 34 )) || return 1
  (( _J_I += 1 ))

  while (( _J_I <= _J_N )); do
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    if (( b == 34 )); then
      (( _J_I += 1 ))
      _P_STR=$buf
      return 0
    elif (( b == 92 )); then
      (( _J_I += 1 ))
      (( _J_I <= _J_N )) || return 1
      ch=${_J_DATA[_J_I]}
      b=$(( #ch ))
      case $b in
        34)  buf+='"'; (( _J_I += 1 )) ;;
        92)  buf+='\\'; (( _J_I += 1 )) ;;
        47)  buf+='/'; (( _J_I += 1 )) ;;
        98)  buf+=$'\b'; (( _J_I += 1 )) ;;
        102) buf+=$'\f'; (( _J_I += 1 )) ;;
        110) buf+=$'\n'; (( _J_I += 1 )) ;;
        114) buf+=$'\r'; (( _J_I += 1 )) ;;
        116) buf+=$'\t'; (( _J_I += 1 )) ;;
        117)
          (( _J_I += 1 ))
          _parse_hex4 || return 1
          hi=$_HEX
          if (( hi >= 0xD800 && hi <= 0xDBFF )); then
            (( _J_I + 1 <= _J_N )) || return 1
            ch=${_J_DATA[_J_I]}
            b=$(( #ch ))
            (( b == 92 )) || return 1
            ch=${_J_DATA[_J_I+1]}
            b=$(( #ch ))
            (( b == 117 )) || return 1
            (( _J_I += 2 ))
            _parse_hex4 || return 1
            lo=$_HEX
            (( lo >= 0xDC00 && lo <= 0xDFFF )) || return 1
            cp=$(( 0x10000 + ((hi - 0xD800) << 10) + (lo - 0xDC00) ))
            _P_BUF=$buf
            _append_codepoint $cp
            buf=$_P_BUF
          elif (( hi >= 0xDC00 && hi <= 0xDFFF )); then
            return 1
          else
            _P_BUF=$buf
            _append_codepoint $hi
            buf=$_P_BUF
          fi
          ;;
        *)
          return 1
          ;;
      esac
    elif (( b < 0x20 )); then
      return 1
    else
      # Copy a whole unescaped run at once. It is already valid UTF-8.
      rest=${_J_DATA[_J_I,_J_N]}
      if [[ $rest =~ $_RAW_RUN_RE ]]; then
        run=$MATCH
        runlen=${#run}
        (( runlen > 0 )) || return 1
        buf+=$run
        (( _J_I += runlen ))
      else
        return 1
      fi
    fi
  done
  return 1
}

_parse_literal() {
  local lit=$1
  local -i k
  local ch
  (( _J_I + ${#lit} - 1 <= _J_N )) || return 1
  for (( k = 0; k < ${#lit}; k++ )); do
    ch=${_J_DATA[_J_I+k]}
    [[ $ch == "${lit[k+1]}" ]] || return 1
  done
  (( _J_I += ${#lit} ))
  return 0
}

_parse_number() {
  local ch
  local -i b

  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))
  if (( b == 45 )); then
    (( _J_I += 1 ))
    (( _J_I <= _J_N )) || return 1
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
  fi

  if (( b == 48 )); then
    (( _J_I += 1 ))
    if (( _J_I <= _J_N )); then
      ch=${_J_DATA[_J_I]}
      b=$(( #ch ))
      if (( b >= 48 && b <= 57 )); then
        return 1
      fi
    fi
  elif (( b >= 49 && b <= 57 )); then
    (( _J_I += 1 ))
    while (( _J_I <= _J_N )); do
      ch=${_J_DATA[_J_I]}
      b=$(( #ch ))
      if (( b >= 48 && b <= 57 )); then
        (( _J_I += 1 ))
      else
        break
      fi
    done
  else
    return 1
  fi

  if (( _J_I <= _J_N )); then
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    if (( b == 46 )); then
      (( _J_I += 1 ))
      (( _J_I <= _J_N )) || return 1
      ch=${_J_DATA[_J_I]}
      b=$(( #ch ))
      (( b >= 48 && b <= 57 )) || return 1
      (( _J_I += 1 ))
      while (( _J_I <= _J_N )); do
        ch=${_J_DATA[_J_I]}
        b=$(( #ch ))
        if (( b >= 48 && b <= 57 )); then
          (( _J_I += 1 ))
        else
          break
        fi
      done
    fi
  fi

  if (( _J_I <= _J_N )); then
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    if (( b == 101 || b == 69 )); then
      (( _J_I += 1 ))
      (( _J_I <= _J_N )) || return 1
      ch=${_J_DATA[_J_I]}
      b=$(( #ch ))
      if (( b == 43 || b == 45 )); then
        (( _J_I += 1 ))
        (( _J_I <= _J_N )) || return 1
        ch=${_J_DATA[_J_I]}
        b=$(( #ch ))
      fi
      (( b >= 48 && b <= 57 )) || return 1
      (( _J_I += 1 ))
      while (( _J_I <= _J_N )); do
        ch=${_J_DATA[_J_I]}
        b=$(( #ch ))
        if (( b >= 48 && b <= 57 )); then
          (( _J_I += 1 ))
        else
          break
        fi
      done
    fi
  fi
  return 0
}

_parse_object() {
  local -i depth=$1
  local -A seen
  local key ch
  local -i b

  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))
  (( b == 123 )) || return 1
  (( _J_I += 1 ))
  _skip_ws
  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))
  if (( b == 125 )); then
    (( _J_I += 1 ))
    return 0
  fi

  while true; do
    _skip_ws
    (( _J_I <= _J_N )) || return 1
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    (( b == 34 )) || return 1
    _parse_string || return 1
    key=$_P_STR
    if (( ${+seen["$key"]} )); then
      return 1
    fi
    seen["$key"]=1

    _skip_ws
    (( _J_I <= _J_N )) || return 1
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    (( b == 58 )) || return 1
    (( _J_I += 1 ))

    _parse_value $(( depth + 1 )) || return 1

    _skip_ws
    (( _J_I <= _J_N )) || return 1
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    if (( b == 44 )); then
      (( _J_I += 1 ))
      continue
    elif (( b == 125 )); then
      (( _J_I += 1 ))
      return 0
    else
      return 1
    fi
  done
}

_parse_array() {
  local -i depth=$1
  local ch
  local -i b

  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))
  (( b == 91 )) || return 1
  (( _J_I += 1 ))
  _skip_ws
  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))
  if (( b == 93 )); then
    (( _J_I += 1 ))
    return 0
  fi

  while true; do
    _parse_value $(( depth + 1 )) || return 1
    _skip_ws
    (( _J_I <= _J_N )) || return 1
    ch=${_J_DATA[_J_I]}
    b=$(( #ch ))
    if (( b == 44 )); then
      (( _J_I += 1 ))
      continue
    elif (( b == 93 )); then
      (( _J_I += 1 ))
      return 0
    else
      return 1
    fi
  done
}

_parse_value() {
  local -i depth=$1
  local ch
  local -i b

  if (( depth > 500 )); then
    return 1
  fi
  _skip_ws
  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))

  if (( b == 123 )); then
    _V_LAST_STR=0
    _parse_object $depth || return 1
    _V_LAST_STR=0
  elif (( b == 91 )); then
    _V_LAST_STR=0
    _parse_array $depth || return 1
    _V_LAST_STR=0
  elif (( b == 34 )); then
    _parse_string || return 1
    _V_LAST_STR=1
    _V_LAST_STRVAL=$_P_STR
  elif (( b == 116 )); then
    _parse_literal 'true' || return 1
    _V_LAST_STR=0
  elif (( b == 102 )); then
    _parse_literal 'false' || return 1
    _V_LAST_STR=0
  elif (( b == 110 )); then
    _parse_literal 'null' || return 1
    _V_LAST_STR=0
  elif (( b == 45 || (b >= 48 && b <= 57) )); then
    _parse_number || return 1
    _V_LAST_STR=0
  else
    return 1
  fi
  return 0
}

_parse_config() {
  local data=$1
  local -A seen
  local key ch
  local -i b mode_seen=0 mode_ok=0
  _J_DATA=$data
  _J_N=${#data}
  _J_I=1
  _V_LAST_STR=0
  _V_LAST_STRVAL=""

  _skip_ws
  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))
  (( b == 123 )) || return 1
  (( _J_I += 1 ))
  _skip_ws
  (( _J_I <= _J_N )) || return 1
  ch=${_J_DATA[_J_I]}
  b=$(( #ch ))
  if (( b == 125 )); then
    (( _J_I += 1 ))
  else
    while true; do
      _skip_ws
      (( _J_I <= _J_N )) || return 1
      ch=${_J_DATA[_J_I]}
      b=$(( #ch ))
      (( b == 34 )) || return 1
      _parse_string || return 1
      key=$_P_STR
      if (( ${+seen["$key"]} )); then
        return 1
      fi
      seen["$key"]=1

      _skip_ws
      (( _J_I <= _J_N )) || return 1
      ch=${_J_DATA[_J_I]}
      b=$(( #ch ))
      (( b == 58 )) || return 1
      (( _J_I += 1 ))

      _parse_value 1 || return 1
      if [[ $key == 'mode' ]]; then
        (( mode_seen += 1 ))
        if (( _V_LAST_STR == 1 )) && [[ $_V_LAST_STRVAL == 'local' ]]; then
          (( mode_ok = 1 ))
        else
          (( mode_ok = 0 ))
        fi
      fi

      _skip_ws
      (( _J_I <= _J_N )) || return 1
      ch=${_J_DATA[_J_I]}
      b=$(( #ch ))
      if (( b == 44 )); then
        (( _J_I += 1 ))
        continue
      elif (( b == 125 )); then
        (( _J_I += 1 ))
        break
      else
        return 1
      fi
    done
  fi

  _skip_ws
  (( _J_I == _J_N + 1 )) || return 1
  (( mode_seen == 1 && mode_ok == 1 )) || return 1
  return 0
}

_tmp_path=""
_cleanup() {
  if [[ -n $_tmp_path ]]; then
    rm -f -- "$_tmp_path" 2>/dev/null
    _tmp_path=""
  fi
  return 0
}
trap '_cleanup' EXIT
trap '_cleanup; exit 1' HUP INT TERM

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 1
fi

root=$1
if [[ -z $root ]]; then
  print -u2 -- "invalid root" >&2
  exit 1
fi

root_path=$root
while [[ $root_path == */ && $root_path != / ]]; do
  root_path=${root_path%/}
done

if [[ ! -d $root_path || -L $root_path ]]; then
  print -u2 -- "invalid root"
  exit 1
fi

docs_dir="${root_path}/docs"
config_file="${root_path}/config.json"
target_file="${docs_dir}/quick start.md"

if [[ ! -d $docs_dir || -L $docs_dir ]]; then
  print -u2 -- "missing or invalid docs directory"
  exit 1
fi
if [[ ! -f $config_file || -L $config_file ]]; then
  print -u2 -- "missing or invalid config.json"
  exit 1
fi
if [[ ! -f $target_file || -L $target_file ]]; then
  print -u2 -- "missing or invalid docs/quick start.md"
  exit 1
fi

_read_file "$config_file" || {
  print -u2 -- "cannot read config.json"
  exit 1
}
config_raw=$_READ_RESULT

_read_file "$target_file" || {
  print -u2 -- "cannot read docs/quick start.md"
  exit 1
}
docs_raw=$_READ_RESULT

if ! iconv -f UTF-8 -t UTF-8 < "$config_file" > /dev/null 2>/dev/null; then
  print -u2 -- "invalid UTF-8 in config.json"
  exit 1
fi
if ! iconv -f UTF-8 -t UTF-8 < "$target_file" > /dev/null 2>/dev/null; then
  print -u2 -- "invalid UTF-8 in docs/quick start.md"
  exit 1
fi

_parse_config "$config_raw" || {
  print -u2 -- "invalid config.json or mode is not local"
  exit 1
}

needle='--color=auto'
replacement='--color=always'
local -i needle_len=${#needle}
local -i pos=0 count=0 match_start=0
local scan_ch window=""
for scan_ch in "${(@s::)docs_raw}"; do
  (( pos += 1 ))
  window+=$scan_ch
  if (( ${#window} > needle_len )); then
    window=${window[2,-1]}
  fi
  if (( ${#window} == needle_len )) && [[ $window == "$needle" ]]; then
    (( count += 1 ))
    if (( count > 1 )); then
      break
    fi
    (( match_start = pos - needle_len + 1 ))
    window=""
  fi
done
if (( count != 1 )); then
  print -u2 -- "expected exactly one --color=auto occurrence"
  exit 1
fi

before=${docs_raw[1,$(( match_start - 1 ))]}
after=${docs_raw[$(( match_start + needle_len )),-1]}
new_docs="${before}${replacement}${after}"

if ! _tmp_path=$(mktemp -- "${target_file}.tmp.XXXXXX"); then
  _tmp_path=""
  print -u2 -- "cannot create temporary file"
  exit 1
fi
if ! cp -p -- "$target_file" "$_tmp_path"; then
  print -u2 -- "cannot prepare temporary file"
  exit 1
fi
if ! printf '%s' "$new_docs" > "$_tmp_path"; then
  print -u2 -- "cannot write temporary file"
  exit 1
fi
if ! mv -f -- "$_tmp_path" "$target_file"; then
  print -u2 -- "cannot replace target file"
  exit 1
fi
_tmp_path=""
exit 0

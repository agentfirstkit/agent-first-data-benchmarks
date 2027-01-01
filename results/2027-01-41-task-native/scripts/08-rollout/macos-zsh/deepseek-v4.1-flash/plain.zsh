#!/bin/zsh -f

# Minimal, byte-preserving JSON state upgrader for release.json, app.json and
# worker.json.  Only top-level "mode" string values are ever rewritten.

setopt extendedglob

_j_s=""
_j_r=""
_j_len=0
_j_pos=1
_j_type=""
_j_str=""
_j_bool=""
_j_start=0
_j_end=0
_j_hexval=0
_j_file_content=""
_J_BUF=1024
_J_LOW=64

_J_ASCII=""
for (( _ai = 32; _ai <= 126; _ai++ )); do
  printf -v _ach "\\$(printf '%03o' "$_ai")"
  _J_ASCII+=$_ach
done
unset _ai _ach

_j_ensure() {
  if (( _j_pos <= _j_len )); then
    if (( ${#_j_r} < _J_LOW )); then
      _j_r=${_j_s:$((_j_pos - 1)):_J_BUF}
    fi
  else
    _j_r=""
  fi
  return 0
}

_j_skip_ws() {
  local c ws n
  while true; do
    _j_ensure
    [[ -n $_j_r ]] || return 0
    c=${_j_r[1]}
    case $c in
      ' '|$'\t'|$'\n'|$'\r') ;;
      *) return 0;;
    esac
    if [[ $_j_r == (#b)([ $'\t'$'\n'$'\r']##)* ]]; then
      ws=$match[1]
      n=${#ws}
      _j_r=${_j_r:$n}
      (( _j_pos += n ))
    else
      _j_r=${_j_r:1}
      (( _j_pos++ ))
    fi
  done
}

_j_hexval_of() {
  local h=$1
  local ch d val i
  val=0
  for (( i = 1; i <= 4; i++ )); do
    ch=${h[$i]}
    case $ch in
      [0-9]) d=$((ch));;
      a|A) d=10;;
      b|B) d=11;;
      c|C) d=12;;
      d|D) d=13;;
      e|E) d=14;;
      f|F) d=15;;
      *) return 1;;
    esac
    (( val = val * 16 + d ))
  done
  _j_hexval=$val
  return 0
}

_j_consume_digits() {
  local cnt
  while true; do
    _j_ensure
    [[ -n $_j_r ]] || return 0
    if [[ $_j_r == (#b)([0-9]##)* ]]; then
      cnt=${#match[1]}
      _j_r=${_j_r:$cnt}
      (( _j_pos += cnt ))
    else
      return 0
    fi
  done
}

_j_parse_string() {
  local out="" c e cp lo h chunk ch cnt
  _j_start=$_j_pos
  _j_r=${_j_r:1}
  (( _j_pos++ ))
  while (( _j_pos <= _j_len )); do
    _j_ensure
    [[ -n $_j_r ]] || return 1
    c=${_j_r[1]}
    case $c in
      '"')
        _j_end=$_j_pos
        _j_r=${_j_r:1}
        (( _j_pos++ ))
        _j_str=$out
        return 0
        ;;
      '\')
        _j_r=${_j_r:1}
        (( _j_pos++ ))
        _j_ensure
        [[ -n $_j_r ]] || return 1
        e=${_j_r[1]}
        case $e in
          '"'|'\'|'/')
            out+=$e
            _j_r=${_j_r:1}
            (( _j_pos++ ))
            ;;
          b|f|n|r|t)
            out+=$'\x01'
            _j_r=${_j_r:1}
            (( _j_pos++ ))
            ;;
          u)
            _j_ensure
            (( ${#_j_r} >= 5 )) || return 1
            h=${_j_r:1:4}
            [[ $h == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
            _j_hexval_of "$h" || return 1
            cp=$_j_hexval
            _j_r=${_j_r:5}
            (( _j_pos += 5 ))
            if (( cp >= 0xD800 && cp <= 0xDBFF )); then
              _j_ensure
              (( ${#_j_r} >= 6 )) || return 1
              [[ ${_j_r[1]} == '\' && ${_j_r[2]} == 'u' ]] || return 1
              h=${_j_r:2:4}
              [[ $h == [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F] ]] || return 1
              _j_hexval_of "$h" || return 1
              lo=$_j_hexval
              (( lo >= 0xDC00 && lo <= 0xDFFF )) || return 1
              (( cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) ))
              _j_r=${_j_r:6}
              (( _j_pos += 6 ))
            elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
              return 1
            fi
            if (( cp >= 32 && cp <= 126 )); then
              out+=${_J_ASCII[$((cp - 31))]}
            else
              out+=$'\x01'
            fi
            ;;
          *)
            return 1
            ;;
        esac
        ;;
      [$'\x01'-$'\x1f'])
        return 1
        ;;
      *)
        if [[ $_j_r == (#b)([^\"\\$'\x01'-$'\x1f']##)* ]]; then
          chunk=$match[1]
          cnt=${#chunk}
          out+=$chunk
          _j_r=${_j_r:$cnt}
          (( _j_pos += cnt ))
        else
          return 1
        fi
        ;;
    esac
  done
  return 1
}

_j_parse_number() {
  local c
  _j_ensure
  [[ -n $_j_r ]] || return 1
  if [[ ${_j_r[1]} == '-' ]]; then
    _j_r=${_j_r:1}
    (( _j_pos++ ))
    _j_ensure
    [[ -n $_j_r ]] || return 1
  fi
  c=${_j_r[1]}
  if [[ $c == '0' ]]; then
    _j_r=${_j_r:1}
    (( _j_pos++ ))
  elif [[ $c == [1-9] ]]; then
    _j_consume_digits
  else
    return 1
  fi
  _j_ensure
  if [[ -n $_j_r && ${_j_r[1]} == '.' ]]; then
    _j_r=${_j_r:1}
    (( _j_pos++ ))
    _j_ensure
    [[ -n $_j_r && ${_j_r[1]} == [0-9] ]] || return 1
    _j_consume_digits
  fi
  _j_ensure
  if [[ -n $_j_r ]]; then
    c=${_j_r[1]}
    if [[ $c == [eE] ]]; then
      _j_r=${_j_r:1}
      (( _j_pos++ ))
      _j_ensure
      if [[ -n $_j_r && ${_j_r[1]} == [+-] ]]; then
        _j_r=${_j_r:1}
        (( _j_pos++ ))
        _j_ensure
      fi
      [[ -n $_j_r && ${_j_r[1]} == [0-9] ]] || return 1
      _j_consume_digits
    fi
  fi
  _j_type=number
  return 0
}

_j_parse_object() {
  local depth=$1 c
  _j_r=${_j_r:1}
  (( _j_pos++ ))
  _j_skip_ws
  _j_ensure
  [[ -n $_j_r ]] || return 1
  c=${_j_r[1]}
  if [[ $c == '}' ]]; then
    _j_r=${_j_r:1}
    (( _j_pos++ ))
    return 0
  fi
  while true; do
    _j_skip_ws
    _j_ensure
    [[ -n $_j_r && ${_j_r[1]} == '"' ]] || return 1
    _j_parse_string || return 1
    _j_skip_ws
    _j_ensure
    [[ -n $_j_r && ${_j_r[1]} == ':' ]] || return 1
    _j_r=${_j_r:1}
    (( _j_pos++ ))
    _j_parse_value "$depth" || return 1
    _j_skip_ws
    _j_ensure
    [[ -n $_j_r ]] || return 1
    c=${_j_r[1]}
    if [[ $c == ',' ]]; then
      _j_r=${_j_r:1}
      (( _j_pos++ ))
    elif [[ $c == '}' ]]; then
      _j_r=${_j_r:1}
      (( _j_pos++ ))
      return 0
    else
      return 1
    fi
  done
}

_j_parse_array() {
  local depth=$1 c
  _j_r=${_j_r:1}
  (( _j_pos++ ))
  _j_skip_ws
  _j_ensure
  [[ -n $_j_r ]] || return 1
  c=${_j_r[1]}
  if [[ $c == ']' ]]; then
    _j_r=${_j_r:1}
    (( _j_pos++ ))
    return 0
  fi
  while true; do
    _j_parse_value "$depth" || return 1
    _j_skip_ws
    _j_ensure
    [[ -n $_j_r ]] || return 1
    c=${_j_r[1]}
    if [[ $c == ',' ]]; then
      _j_r=${_j_r:1}
      (( _j_pos++ ))
    elif [[ $c == ']' ]]; then
      _j_r=${_j_r:1}
      (( _j_pos++ ))
      return 0
    else
      return 1
    fi
  done
}

_j_parse_value() {
  local depth=$1 c
  (( depth <= 512 )) || return 1
  _j_skip_ws
  _j_ensure
  [[ -n $_j_r ]] || return 1
  c=${_j_r[1]}
  case $c in
    '"')
      _j_parse_string || return 1
      _j_type=string
      return 0
      ;;
    '{')
      _j_parse_object $((depth + 1)) || return 1
      _j_type=object
      return 0
      ;;
    '[')
      _j_parse_array $((depth + 1)) || return 1
      _j_type=array
      return 0
      ;;
    t)
      [[ ${_j_r:0:4} == 'true' ]] || return 1
      _j_r=${_j_r:4}
      (( _j_pos += 4 ))
      _j_type=boolean
      _j_bool=1
      return 0
      ;;
    f)
      [[ ${_j_r:0:5} == 'false' ]] || return 1
      _j_r=${_j_r:5}
      (( _j_pos += 5 ))
      _j_type=boolean
      _j_bool=0
      return 0
      ;;
    n)
      [[ ${_j_r:0:4} == 'null' ]] || return 1
      _j_r=${_j_r:4}
      (( _j_pos += 4 ))
      _j_type=null
      _j_bool=""
      return 0
      ;;
    -|[0-9])
      _j_parse_number || return 1
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

_j_top_reset() {
  _seen_authorized=0
  _seen_mode=0
  _seen_ready=0
  _authorized_type=""
  _authorized_bool=""
  _mode_type=""
  _mode_str=""
  _mode_start=0
  _mode_end=0
  _ready_type=""
  _ready_bool=""
}

_j_parse_top() {
  local key c
  _j_skip_ws
  _j_ensure
  [[ -n $_j_r && ${_j_r[1]} == '{' ]] || return 1
  _j_r=${_j_r:1}
  (( _j_pos++ ))
  _j_skip_ws
  _j_ensure
  [[ -n $_j_r ]] || return 1
  c=${_j_r[1]}
  if [[ $c == '}' ]]; then
    _j_r=${_j_r:1}
    (( _j_pos++ ))
  else
    while true; do
      _j_skip_ws
      _j_ensure
      [[ -n $_j_r && ${_j_r[1]} == '"' ]] || return 1
      _j_parse_string || return 1
      key=$_j_str
      _j_skip_ws
      _j_ensure
      [[ -n $_j_r && ${_j_r[1]} == ':' ]] || return 1
      _j_r=${_j_r:1}
      (( _j_pos++ ))
      _j_parse_value 1 || return 1
      case $key in
        authorized)
          (( _seen_authorized == 0 )) || return 1
          _seen_authorized=1
          _authorized_type=$_j_type
          if [[ $_j_type == boolean ]]; then
            _authorized_bool=$_j_bool
          fi
          ;;
        mode)
          (( _seen_mode == 0 )) || return 1
          _seen_mode=1
          _mode_type=$_j_type
          if [[ $_j_type == string ]]; then
            _mode_str=$_j_str
            _mode_start=$_j_start
            _mode_end=$_j_end
          fi
          ;;
        ready)
          (( _seen_ready == 0 )) || return 1
          _seen_ready=1
          _ready_type=$_j_type
          if [[ $_j_type == boolean ]]; then
            _ready_bool=$_j_bool
          fi
          ;;
      esac
      _j_skip_ws
      _j_ensure
      [[ -n $_j_r ]] || return 1
      c=${_j_r[1]}
      if [[ $c == ',' ]]; then
        _j_r=${_j_r:1}
        (( _j_pos++ ))
      elif [[ $c == '}' ]]; then
        _j_r=${_j_r:1}
        (( _j_pos++ ))
        break
      else
        return 1
      fi
    done
  fi
  _j_skip_ws
  _j_ensure
  (( _j_pos > _j_len )) || return 1
  return 0
}

_j_read_file() {
  local file=$1
  local st
  _j_file_content=""
  [[ -f $file && ! -L $file ]] || return 1
  IFS= read -r -d '' _j_file_content < "$file"
  st=$?
  if (( st == 0 )); then
    # A NUL delimiter was encountered; raw NUL is not valid JSON.
    return 1
  elif (( st != 1 )); then
    return 1
  fi
  return 0
}

_j_prepare_parse() {
  _j_s=$_j_file_content
  _j_len=${#_j_s}
  _j_pos=1
  if (( _j_len > _J_BUF )); then
    _j_r=${_j_s:0:_J_BUF}
  else
    _j_r=$_j_s
  fi
}

_j_validate_service() {
  local file=$1
  _j_read_file "$file" || return 1
  _j_prepare_parse
  _j_top_reset
  _j_parse_top || return 1
  (( _seen_mode == 1 )) || return 1
  [[ $_mode_type == string ]] || return 1
  if [[ $_mode_str == modern ]]; then
    _svc_need_update=0
    _svc_content=$_j_file_content
    _svc_start=0
    _svc_end=0
    return 0
  fi
  [[ $_mode_str == legacy ]] || return 1
  (( _seen_ready == 1 )) || return 1
  [[ $_ready_type == boolean ]] || return 1
  [[ $_ready_bool == 1 ]] || return 1
  _svc_need_update=1
  _svc_content=$_j_file_content
  _svc_start=$_mode_start
  _svc_end=$_mode_end
  return 0
}

_j_replace_mode() {
  local content=$1 start=$2 end=$3
  _new_content="${content:0:$((start - 1))}"'"modern"'${content:$end}
}

if (( $# < 1 )); then
  exit 1
fi
root=$1
[[ -n $root && -d $root ]] || exit 1

base=$root
while [[ $base != '/' && $base == */ ]]; do
  base=${base%/}
done

release_path="$base/release.json"
app_path="$base/app.json"
worker_path="$base/worker.json"

_j_read_file "$release_path" || exit 1
_j_prepare_parse
_j_top_reset
_j_parse_top || exit 1
(( _seen_authorized == 1 )) || exit 1
[[ $_authorized_type == boolean ]] || exit 1
if [[ $_authorized_bool == 0 ]]; then
  exit 0
fi

# Both service files must validate before either one is written.
_j_validate_service "$app_path" || exit 1
app_need_update=$_svc_need_update
app_content=$_svc_content
app_start=$_svc_start
app_end=$_svc_end

_j_validate_service "$worker_path" || exit 1
worker_need_update=$_svc_need_update
worker_content=$_svc_content
worker_start=$_svc_start
worker_end=$_svc_end

if (( app_need_update )); then
  _j_replace_mode "$app_content" "$app_start" "$app_end"
  printf '%s' "$_new_content" > "$app_path"
  st=$?
  if (( st != 0 )); then
    exit 1
  fi
fi

if (( worker_need_update )); then
  _j_replace_mode "$worker_content" "$worker_start" "$worker_end"
  printf '%s' "$_new_content" > "$worker_path"
  st=$?
  if (( st != 0 )); then
    exit 1
  fi
fi

exit 0

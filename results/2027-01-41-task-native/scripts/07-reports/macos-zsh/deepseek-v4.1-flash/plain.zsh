#!/bin/zsh -f

LC_ALL=C

typeset -ga HEXBYTE
{
  local _n _h
  for (( _n = 0; _n < 256; _n++ )); do
    printf -v _h '%02x' "$_n"
    HEXBYTE[$(( _n + 1 ))]=$_h
  done
}

die() {
  print -ru2 -- "error: $1"
  exit 1
}

cleanup_tmp() {
  if [[ -n $TMP_PATH && -e $TMP_PATH ]]; then
    rm -f "$TMP_PATH"
  fi
}

# Parser state and results
typeset j_s j_len j_pos
typeset j_hex j_raw j_type j_bool
typeset REPORT_ID_RAW REPORT_ID_HEX REPORT_OK
typeset TMP_PATH=""

skip_ws() {
  local c o
  while (( j_pos <= j_len )); do
    c=${j_s[j_pos]}
    o=$(( #c ))
    if (( o == 32 || o == 9 || o == 10 || o == 13 )); then
      (( j_pos++ ))
    else
      return 0
    fi
  done
  return 0
}

utf8_append_hex() {
  local cp=$1
  local b1 b2 b3 b4
  if (( cp <= 0x7F )); then
    j_hex+=${HEXBYTE[$(( cp + 1 ))]}
  elif (( cp <= 0x7FF )); then
    b1=$(( 0xC0 | (cp >> 6) ))
    b2=$(( 0x80 | (cp & 0x3F) ))
    j_hex+=${HEXBYTE[$(( b1 + 1 ))]}${HEXBYTE[$(( b2 + 1 ))]}
  elif (( cp <= 0xFFFF )); then
    b1=$(( 0xE0 | (cp >> 12) ))
    b2=$(( 0x80 | ((cp >> 6) & 0x3F) ))
    b3=$(( 0x80 | (cp & 0x3F) ))
    j_hex+=${HEXBYTE[$(( b1 + 1 ))]}${HEXBYTE[$(( b2 + 1 ))]}${HEXBYTE[$(( b3 + 1 ))]}
  else
    b1=$(( 0xF0 | (cp >> 18) ))
    b2=$(( 0x80 | ((cp >> 12) & 0x3F) ))
    b3=$(( 0x80 | ((cp >> 6) & 0x3F) ))
    b4=$(( 0x80 | (cp & 0x3F) ))
    j_hex+=${HEXBYTE[$(( b1 + 1 ))]}${HEXBYTE[$(( b2 + 1 ))]}${HEXBYTE[$(( b3 + 1 ))]}${HEXBYTE[$(( b4 + 1 ))]}
  fi
}

# Parse a JSON string at j_pos (which must point at the opening quote).
# On success j_pos is just after the closing quote, j_hex is the decoded
# UTF-8 bytes in lowercase hex, and j_raw is the original JSON token.
parse_string() {
  (( j_pos <= j_len )) || return 1
  local i=$j_pos start=$j_pos
  local c o
  c=${j_s[i]}
  (( #c == 34 )) || return 1
  (( i++ ))
  j_hex=''
  while (( i <= j_len )); do
    c=${j_s[i]}
    o=$(( #c ))
    if (( o == 34 )); then
      j_raw=${j_s:$(( start - 1 )):$(( i - start + 1 ))}
      j_pos=$(( i + 1 ))
      j_type=string
      return 0
    elif (( o == 92 )); then
      (( i < j_len )) || return 1
      (( i++ ))
      c=${j_s[i]}
      case $c in
        '"') j_hex+='22'; (( i++ )) ;;
        '\') j_hex+='5c'; (( i++ )) ;;
        '/') j_hex+='2f'; (( i++ )) ;;
        'b') j_hex+='08'; (( i++ )) ;;
        'f') j_hex+='0c'; (( i++ )) ;;
        'n') j_hex+='0a'; (( i++ )) ;;
        'r') j_hex+='0d'; (( i++ )) ;;
        't') j_hex+='09'; (( i++ )) ;;
        'u')
          (( i + 4 <= j_len )) || return 1
          local h=${j_s:$i:4}
          [[ $h == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
          local cp=$(( 16#$h ))
          (( i += 5 ))
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            (( i + 5 <= j_len )) || return 1
            c=${j_s[i]}
            (( #c == 92 )) || return 1
            c=${j_s[i + 1]}
            [[ $c == 'u' ]] || return 1
            local h2=${j_s:$(( i + 1 )):4}
            [[ $h2 == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
            local lo=$(( 16#$h2 ))
            (( lo >= 0xDC00 && lo <= 0xDFFF )) || return 1
            cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) ))
            (( i += 6 ))
          elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            return 1
          fi
          utf8_append_hex "$cp"
          ;;
        *)
          return 1
          ;;
      esac
    elif (( o < 32 )); then
      return 1
    elif (( o < 128 )); then
      j_hex+=${HEXBYTE[$(( o + 1 ))]}
      (( i++ ))
    elif (( o >= 0xC2 && o <= 0xDF )); then
      (( i + 1 <= j_len )) || return 1
      c=${j_s[i + 1]}
      local b2=$(( #c ))
      (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
      j_hex+=${HEXBYTE[$(( o + 1 ))]}${HEXBYTE[$(( b2 + 1 ))]}
      (( i += 2 ))
    elif (( o >= 0xE0 && o <= 0xEF )); then
      (( i + 2 <= j_len )) || return 1
      c=${j_s[i + 1]}
      local b2=$(( #c ))
      c=${j_s[i + 2]}
      local b3=$(( #c ))
      if (( o == 0xE0 )); then
        (( b2 >= 0xA0 && b2 <= 0xBF )) || return 1
      elif (( o == 0xED )); then
        (( b2 >= 0x80 && b2 <= 0x9F )) || return 1
      else
        (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
      fi
      (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
      j_hex+=${HEXBYTE[$(( o + 1 ))]}${HEXBYTE[$(( b2 + 1 ))]}${HEXBYTE[$(( b3 + 1 ))]}
      (( i += 3 ))
    elif (( o >= 0xF0 && o <= 0xF4 )); then
      (( i + 3 <= j_len )) || return 1
      c=${j_s[i + 1]}
      local b2=$(( #c ))
      c=${j_s[i + 2]}
      local b3=$(( #c ))
      c=${j_s[i + 3]}
      local b4=$(( #c ))
      if (( o == 0xF0 )); then
        (( b2 >= 0x90 && b2 <= 0xBF )) || return 1
      elif (( o == 0xF4 )); then
        (( b2 >= 0x80 && b2 <= 0x8F )) || return 1
      else
        (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
      fi
      (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
      (( b4 >= 0x80 && b4 <= 0xBF )) || return 1
      j_hex+=${HEXBYTE[$(( o + 1 ))]}${HEXBYTE[$(( b2 + 1 ))]}${HEXBYTE[$(( b3 + 1 ))]}${HEXBYTE[$(( b4 + 1 ))]}
      (( i += 4 ))
    else
      return 1
    fi
  done
  return 1
}

parse_literal() {
  local sub c o
  (( j_pos <= j_len )) || return 1
  c=${j_s[j_pos]}
  case $c in
    t)
      (( j_pos + 3 <= j_len )) || return 1
      sub=${j_s:$(( j_pos - 1 )):4}
      [[ $sub == 'true' ]] || return 1
      (( j_pos += 4 ))
      j_type=bool
      j_bool=1
      return 0
      ;;
    f)
      (( j_pos + 4 <= j_len )) || return 1
      sub=${j_s:$(( j_pos - 1 )):5}
      [[ $sub == 'false' ]] || return 1
      (( j_pos += 5 ))
      j_type=bool
      j_bool=0
      return 0
      ;;
    n)
      (( j_pos + 3 <= j_len )) || return 1
      sub=${j_s:$(( j_pos - 1 )):4}
      [[ $sub == 'null' ]] || return 1
      (( j_pos += 4 ))
      j_type=null
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

is_digit() {
  local o=$(( #1 ))
  (( o >= 48 && o <= 57 ))
}

parse_number() {
  local i=$j_pos c o
  (( i <= j_len )) || return 1
  c=${j_s[i]}
  if [[ $c == '-' ]]; then
    (( i++ ))
  fi
  (( i <= j_len )) || return 1
  c=${j_s[i]}
  o=$(( #c ))
  if (( o == 48 )); then
    (( i++ ))
  elif (( o >= 49 && o <= 57 )); then
    (( i++ ))
    while (( i <= j_len )); do
      c=${j_s[i]}
      o=$(( #c ))
      if (( o >= 48 && o <= 57 )); then
        (( i++ ))
      else
        break
      fi
    done
  else
    return 1
  fi
  if (( i <= j_len )); then
    c=${j_s[i]}
    if [[ $c == '.' ]]; then
      (( i++ ))
      (( i <= j_len )) || return 1
      c=${j_s[i]}
      o=$(( #c ))
      (( o >= 48 && o <= 57 )) || return 1
      (( i++ ))
      while (( i <= j_len )); do
        c=${j_s[i]}
        o=$(( #c ))
        if (( o >= 48 && o <= 57 )); then
          (( i++ ))
        else
          break
        fi
      done
    fi
  fi
  if (( i <= j_len )); then
    c=${j_s[i]}
    if [[ $c == 'e' || $c == 'E' ]]; then
      (( i++ ))
      (( i <= j_len )) || return 1
      c=${j_s[i]}
      if [[ $c == '+' || $c == '-' ]]; then
        (( i++ ))
      fi
      (( i <= j_len )) || return 1
      c=${j_s[i]}
      o=$(( #c ))
      (( o >= 48 && o <= 57 )) || return 1
      (( i++ ))
      while (( i <= j_len )); do
        c=${j_s[i]}
        o=$(( #c ))
        if (( o >= 48 && o <= 57 )); then
          (( i++ ))
        else
          break
        fi
      done
    fi
  fi
  j_pos=$i
  j_type=number
  return 0
}

parse_value() {
  (( j_pos <= j_len )) || return 1
  local c=${j_s[j_pos]}
  local o=$(( #c ))
  case $o in
    123) parse_object ;;
    91) parse_array ;;
    34) parse_string ;;
    116|102|110) parse_literal ;;
    45|48|49|50|51|52|53|54|55|56|57) parse_number ;;
    *) return 1 ;;
  esac
}

parse_object() {
  (( j_pos <= j_len )) || return 1
  local c=${j_s[j_pos]}
  (( #c == 123 )) || return 1
  (( j_pos++ ))
  local -A seen
  local key o
  skip_ws
  (( j_pos <= j_len )) || return 1
  c=${j_s[j_pos]}
  if (( #c == 125 )); then
    (( j_pos++ ))
    j_type=object
    return 0
  fi
  while :; do
    skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_s[j_pos]}
    (( #c == 34 )) || return 1
    parse_string || return 1
    key=$j_hex
    if (( ${+seen[x$key]} )); then
      return 1
    fi
    seen[x$key]=1
    skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_s[j_pos]}
    (( #c == 58 )) || return 1
    (( j_pos++ ))
    skip_ws
    parse_value || return 1
    skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_s[j_pos]}
    o=$(( #c ))
    if (( o == 44 )); then
      (( j_pos++ ))
      continue
    elif (( o == 125 )); then
      (( j_pos++ ))
      j_type=object
      return 0
    else
      return 1
    fi
  done
}

parse_array() {
  (( j_pos <= j_len )) || return 1
  local c=${j_s[j_pos]}
  (( #c == 91 )) || return 1
  (( j_pos++ ))
  local o
  skip_ws
  (( j_pos <= j_len )) || return 1
  c=${j_s[j_pos]}
  if (( #c == 93 )); then
    (( j_pos++ ))
    j_type=array
    return 0
  fi
  while :; do
    skip_ws
    parse_value || return 1
    skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_s[j_pos]}
    o=$(( #c ))
    if (( o == 44 )); then
      (( j_pos++ ))
      continue
    elif (( o == 93 )); then
      (( j_pos++ ))
      j_type=array
      return 0
    else
      return 1
    fi
  done
}

parse_report() {
  skip_ws
  (( j_pos <= j_len )) || return 1
  local c=${j_s[j_pos]}
  (( #c == 123 )) || return 1
  (( j_pos++ ))
  local -A seen
  local saw_id=0 saw_ok=0 key o
  local id_raw='' id_hex='' ok_bool=0
  skip_ws
  (( j_pos <= j_len )) || return 1
  c=${j_s[j_pos]}
  if (( #c == 125 )); then
    return 1
  fi
  while :; do
    skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_s[j_pos]}
    (( #c == 34 )) || return 1
    parse_string || return 1
    key=$j_hex
    if (( ${+seen[x$key]} )); then
      return 1
    fi
    seen[x$key]=1
    skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_s[j_pos]}
    (( #c == 58 )) || return 1
    (( j_pos++ ))
    skip_ws
    (( j_pos <= j_len )) || return 1
    if [[ $key == '6964' ]]; then
      c=${j_s[j_pos]}
      (( #c == 34 )) || return 1
      parse_string || return 1
      [[ -n $j_hex ]] || return 1
      saw_id=1
      id_raw=$j_raw
      id_hex=$j_hex
    elif [[ $key == '6f6b' ]]; then
      parse_literal || return 1
      [[ $j_type == 'bool' ]] || return 1
      saw_ok=1
      ok_bool=$j_bool
    else
      parse_value || return 1
    fi
    skip_ws
    (( j_pos <= j_len )) || return 1
    c=${j_s[j_pos]}
    o=$(( #c ))
    if (( o == 44 )); then
      (( j_pos++ ))
      continue
    elif (( o == 125 )); then
      (( j_pos++ ))
      break
    else
      return 1
    fi
  done
  skip_ws
  (( j_pos > j_len )) || return 1
  (( saw_id == 1 && saw_ok == 1 )) || return 1
  REPORT_ID_RAW=$id_raw
  REPORT_ID_HEX=$id_hex
  REPORT_OK=$ok_bool
  return 0
}

main() {
  (( $# >= 1 )) || die "missing ROOT"
  local root=$1
  [[ -n $root ]] || die "empty ROOT"
  if [[ $root != /* ]]; then
    root="./$root"
  fi

  local indir="$root/in"
  local result="$root/result.json"

  [[ -d $root ]] || die "ROOT is not a directory"
  [[ -d $indir ]] || die "missing input directory"
  [[ -r $indir && -x $indir ]] || die "unreadable input directory"

  local -a reports
  reports=("$indir"/*.json(DN.))

  local -a entries
  local f content
  for f in "${reports[@]}"; do
    if [[ ! -f $f || ! -r $f ]]; then
      die "unreadable report"
    fi
    if ! content=$(<"$f"); then
      die "unreadable report"
    fi
    j_s=$content
    j_len=${#j_s}
    j_pos=1
    j_hex=''
    j_raw=''
    j_type=''
    j_bool=0
    REPORT_ID_RAW=''
    REPORT_ID_HEX=''
    REPORT_OK=0
    if ! parse_report; then
      die "invalid report: $f"
    fi
    if (( REPORT_OK == 1 )); then
      entries+=("${REPORT_ID_HEX}"$'\t'"${REPORT_ID_RAW}")
    fi
  done

  if (( ${#entries[@]} > 0 )); then
    entries=("${(@o)entries}")
  fi

  local out='[' raw first=1 entry
  for entry in "${entries[@]}"; do
    raw=${entry#*$'\t'}
    if (( first )); then
      out+=$raw
      first=0
    else
      out+=","$raw
    fi
  done
  out+=']'
  if [[ -e $result || -L $result ]]; then
    if [[ ! -f $result ]]; then
      die "result path is not a regular file"
    fi
  fi

  TMP_PATH=$(mktemp "$root/.result.json.XXXXXX") || die "cannot create temporary file"
  [[ -n $TMP_PATH && -f $TMP_PATH ]] || die "cannot create temporary file"
  trap cleanup_tmp EXIT
  trap 'cleanup_tmp; exit 130' INT
  trap 'cleanup_tmp; exit 143' TERM
  trap 'cleanup_tmp; exit 129' HUP

  if ! print -rn -- "$out" > "$TMP_PATH"; then
    die "cannot write result"
  fi
  if ! mv -f "$TMP_PATH" "$result"; then
    die "cannot publish result"
  fi
  TMP_PATH=''
  trap - EXIT INT TERM HUP
  return 0
}

main "$@"

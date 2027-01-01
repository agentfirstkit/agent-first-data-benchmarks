#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Reads ROOT/in/*.json (regular files, dotfiles included, no recursion), validates
# each report strictly (JSON grammar, decoded duplicate-key detection, id/ok types)
# and publishes ROOT/result.json: a JSON array of ids whose ok is true, sorted by
# ordinal (byte/code point) order, duplicates kept. Nothing is written unless
# every report is valid.

emulate -L zsh
export LC_ALL=C

typeset -g tmp_file=""
typeset -g cur_file=""
typeset -g TXT="" N=0 P=1
typeset -g BASE=1 BUF="" C="" W=""
typeset -g V="" S="" B="" CPB="" CH1="" ENC="" MS=""
typeset -g T_ID_KIND="" T_ID="" T_OK_KIND="" T_OK=""

die() {
  print -r -- "solution.zsh: $*" >&2
  exit 1
}

die_json() {
  die "invalid JSON in ${cur_file:-input}"
}

cleanup() {
  if [[ -n $tmp_file ]]; then
    rm -f -- "$tmp_file" 2>/dev/null
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# Regular expressions (byte based). ctl = bytes 0x01-0x1F (NUL is rejected earlier).
typeset -g ctl=$'\001\002\003\004\005\006\007\010\011\012\013\014\015\016\017\020\021\022\023\024\025\026\027\030\031\032\033\034\035\036\037'
typeset -g re_plain='^[^"\\'"$ctl"']+'
typeset -g re_u='^\\u[0-9A-Fa-f]{4}$'
typeset -g re_ulo='^\\u[dD][c-fC-F][0-9A-Fa-f]{2}$'
typeset -g re_num='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$'

# Sliding buffer: BUF holds TXT from absolute position BASE. Guarantees that
# at least 16 characters from P are buffered unless the end of input is reached.
ensure() {
  local end=$(( BASE + ${#BUF} - 1 ))
  if (( P < BASE || (P + 15 > end && end < N) )); then
    BASE=$P
    BUF=${TXT[P,P+1023]}
  fi
}

# C = character at P+$1 (empty past end of input).
at() {
  ensure
  C=${BUF[P-BASE+1+$1]}
}

# W = the next $1 characters starting at P (at most 16).
lit() {
  ensure
  W=${BUF[P-BASE+1,P-BASE+$1]}
}

skip_ws() {
  while :; do
    at 0
    case $C in
      ' '|$'\t'|$'\n'|$'\r') (( P++ )) ;;
      *) return 0 ;;
    esac
  done
}

# Sets CPB to the canonical form of code point $1.
# Canonical form: decoded UTF-8 bytes, a literal backslash is written as two
# backslashes and NUL as backslash-zero (bijective and NUL-free).
add_cp() {
  local cp=$1 hx
  if (( cp == 0 )); then
    CPB='\0'
    return 0
  fi
  if (( cp < 0x80 )); then
    printf -v hx '%02x' $cp; printf -v CPB '%b' "\\x$hx"
  elif (( cp < 0x800 )); then
    printf -v hx '%02x' $(( 0xC0 | (cp >> 6) )); printf -v CPB '%b' "\\x$hx"
    printf -v hx '%02x' $(( 0x80 | (cp & 0x3F) )); printf -v CH1 '%b' "\\x$hx"; CPB+=$CH1
  elif (( cp < 0x10000 )); then
    printf -v hx '%02x' $(( 0xE0 | (cp >> 12) )); printf -v CPB '%b' "\\x$hx"
    printf -v hx '%02x' $(( 0x80 | ((cp >> 6) & 0x3F) )); printf -v CH1 '%b' "\\x$hx"; CPB+=$CH1
    printf -v hx '%02x' $(( 0x80 | (cp & 0x3F) )); printf -v CH1 '%b' "\\x$hx"; CPB+=$CH1
  else
    printf -v hx '%02x' $(( 0xF0 | (cp >> 18) )); printf -v CPB '%b' "\\x$hx"
    printf -v hx '%02x' $(( 0x80 | ((cp >> 12) & 0x3F) )); printf -v CH1 '%b' "\\x$hx"; CPB+=$CH1
    printf -v hx '%02x' $(( 0x80 | ((cp >> 6) & 0x3F) )); printf -v CH1 '%b' "\\x$hx"; CPB+=$CH1
    printf -v hx '%02x' $(( 0x80 | (cp & 0x3F) )); printf -v CH1 '%b' "\\x$hx"; CPB+=$CH1
  fi
  return 0
}

# Parses a JSON string whose opening quote is at P; sets S to canonical value.
parse_string() {
  local out="" cp lo hex
  (( P++ ))
  while :; do
    at 0
    if [[ $C == '"' ]]; then
      (( P++ ))
      S=$out
      return 0
    fi
    if [[ $C == '\' ]]; then
      at 1
      case $C in
        '"') out+='"'; (( P += 2 )) ;;
        '/') out+='/'; (( P += 2 )) ;;
        '\') out+='\\'; (( P += 2 )) ;;
        b) out+=$'\b'; (( P += 2 )) ;;
        f) out+=$'\f'; (( P += 2 )) ;;
        n) out+=$'\n'; (( P += 2 )) ;;
        r) out+=$'\r'; (( P += 2 )) ;;
        t) out+=$'\t'; (( P += 2 )) ;;
        u)
          lit 6
          [[ $W =~ $re_u ]] || die_json
          hex=${W[3,6]}
          cp=$(( 16#$hex ))
          (( P += 6 ))
          if (( cp >= 0xDC00 && cp <= 0xDFFF )); then
            die_json
          fi
          if (( cp >= 0xD800 && cp <= 0xDBFF )); then
            lit 6
            [[ $W =~ $re_ulo ]] || die_json
            lo=$(( 16#${W[3,6]} ))
            (( P += 6 ))
            cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) ))
          fi
          add_cp $cp
          out+=$CPB
          ;;
        *) die_json ;;
      esac
      continue
    fi
    ensure
    W=${BUF[P-BASE+1,-1]}
    if [[ $W =~ $re_plain ]]; then
      out+=$MATCH
      (( P += ${#MATCH} ))
    else
      die_json
    fi
  done
}

# Parses any JSON value at P; sets V (kind), S (string), B (bool).
parse_value() {
  at 0
  case $C in
    '{') parse_object ""; V=object ;;
    '[') parse_array; V=array ;;
    '"') parse_string; V=string ;;
    t)
      lit 4
      [[ $W == true ]] || die_json
      (( P += 4 )); V=bool; B=true ;;
    f)
      lit 5
      [[ $W == false ]] || die_json
      (( P += 5 )); V=bool; B=false ;;
    n)
      lit 4
      [[ $W == null ]] || die_json
      (( P += 4 )); V=null ;;
    -|0|1|2|3|4|5|6|7|8|9)
      MS=""
      while :; do
        at 0
        case $C in
          [-+.eE0-9]) MS+=$C; (( P++ )) ;;
          *) break ;;
        esac
      done
      [[ $MS =~ $re_num ]] || die_json
      V=number ;;
    *) die_json ;;
  esac
}

# Parses an object whose '{' is at P. $1 == 1 for the top-level report.
parse_object() {
  local top=$1 key
  local -A seen
  (( P++ ))
  skip_ws
  at 0
  if [[ $C == '}' ]]; then
    (( P++ ))
    return 0
  fi
  while :; do
    at 0
    [[ $C == '"' ]] || die_json
    parse_string
    key=$S
    if (( ${+seen[$key]} )); then
      die "duplicate key in ${cur_file:-input}"
    fi
    seen[$key]=1
    skip_ws
    at 0
    [[ $C == ':' ]] || die_json
    (( P++ ))
    skip_ws
    parse_value
    if [[ $top == 1 ]]; then
      if [[ $key == id ]]; then
        T_ID_KIND=$V; T_ID=$S
      elif [[ $key == ok ]]; then
        T_OK_KIND=$V; T_OK=$B
      fi
    fi
    skip_ws
    at 0
    case $C in
      ',') (( P++ )); skip_ws ;;
      '}') (( P++ )); break ;;
      *) die_json ;;
    esac
  done
  return 0
}

# Parses an array whose '[' is at P.
parse_array() {
  (( P++ ))
  skip_ws
  at 0
  if [[ $C == ']' ]]; then
    (( P++ ))
    return 0
  fi
  while :; do
    parse_value
    skip_ws
    at 0
    case $C in
      ',') (( P++ )); skip_ws ;;
      ']') (( P++ )); break ;;
      *) die_json ;;
    esac
  done
  return 0
}

# Encodes canonical string $1 as a JSON string literal into ENC.
encode() {
  local s=$1 i=1 n=${#1} c o='"' code hx
  while (( i <= n )); do
    c=${s[i]}
    if [[ $c == '\' ]]; then
      if [[ ${s[i+1]} == '\' ]]; then
        o+='\\'
      else
        o+='\u0000'
      fi
      (( i += 2 ))
      continue
    fi
    case $c in
      '"') o+='\"' ;;
      $'\b') o+='\b' ;;
      $'\f') o+='\f' ;;
      $'\n') o+='\n' ;;
      $'\r') o+='\r' ;;
      $'\t') o+='\t' ;;
      *)
        printf -v code '%d' "'$c"
        if (( code < 32 )); then
          printf -v hx '%04x' $code
          o+="\\u$hx"
        else
          o+=$c
        fi
        ;;
    esac
    (( i++ ))
  done
  ENC="$o\""
}

# ---- main ----

(( $# >= 1 )) || die "usage: solution.zsh ROOT"
root=$1
[[ -d $root ]] || die "ROOT is not a directory: $root"

in_dir=$root/in
[[ -d $in_dir && ! -L $in_dir ]] || die "missing input directory: $in_dir"
[[ -r $in_dir && -x $in_dir ]] || die "unreadable input directory: $in_dir"

target=$root/result.json
[[ ! -d $target ]] || die "result.json is a directory"

setopt nullglob globdots
files=( "$in_dir"/*.json(N.) )
unsetopt nullglob globdots

typeset -a ids
ids=()

for f in "${files[@]}"; do
  cur_file=$f
  [[ -r $f ]] || die "unreadable: $f"
  text=$(cat -- "$f") || die "unreadable: $f"
  if ! tr -d '\000' < "$f" | cmp -s -- - "$f"; then
    die "NUL byte in $f"
  fi
  iconv -f UTF-8 -t UTF-8 < "$f" > /dev/null 2>&1 || die "invalid UTF-8: $f"

  TXT=$text
  text=""
  N=${#TXT}
  P=1
  BASE=1
  BUF=""
  T_ID_KIND=""; T_ID=""; T_OK_KIND=""; T_OK=""
  skip_ws
  at 0
  [[ $C == '{' ]] || die "report is not an object: $f"
  parse_object 1
  skip_ws
  (( P > N )) || die_json
  [[ $T_ID_KIND == string && -n $T_ID ]] || die "missing or invalid id: $f"
  [[ $T_OK_KIND == bool ]] || die "missing or invalid ok: $f"
  if [[ $T_OK == true ]]; then
    ids+=( "$T_ID" )
  fi
done

sorted=( "${(@o)ids}" )

out="["
sep=""
for id in "${sorted[@]}"; do
  encode "$id"
  out+="$sep$ENC"
  sep=","
done
out+="]"

tmp_file=$(mktemp "$root/.result.json.XXXXXX") || die "cannot create temporary file"
chmod 644 "$tmp_file" || die "chmod failed"
printf '%s\n' "$out" > "$tmp_file" || die "write failed"
mv -f -- "$tmp_file" "$target" || die "publish failed"
tmp_file=""
exit 0

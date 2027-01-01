#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Sets the boolean at /sync/enabled in ROOT/settings.json to true.
# Validates the whole JSON document before writing; no temporary files.

LC_ALL=C
export LC_ALL

fail() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

# ---------- parser state (globals; no subshells are used) ----------
s=""
n=0
p=0
STR=""
sync_found=0
en_found=0
en_start=0
en_end=0
en_val=""

ws() {
  while (( p < n )); do
    case ${s:p:1} in
      ' '|$'\t'|$'\n'|$'\r') p=$((p+1)) ;;
      *) break ;;
    esac
  done
}

lit() {
  local len=${#1}
  [[ ${s:p:len} == "$1" ]] || fail "bad literal at offset $p"
  p=$((p+len))
}

parse_number() {
  local re='^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?'
  local rest=${s:p}
  [[ $rest =~ $re ]] || fail "bad number at offset $p"
  p=$((p+${#BASH_REMATCH[0]}))
}

# Parses a string at p; sets STR to the decoded value.
parse_string() {
  local c d hx cp oct ch
  STR=""
  p=$((p+1))
  while :; do
    (( p < n )) || fail "unterminated string"
    c=${s:p:1}
    case $c in
      '"')
        p=$((p+1))
        return ;;
      \\)
        d=${s:p+1:1}
        case $d in
          '"'|\\|/) STR+=$d; p=$((p+2)) ;;
          b) STR+=$'\b'; p=$((p+2)) ;;
          f) STR+=$'\f'; p=$((p+2)) ;;
          n) STR+=$'\n'; p=$((p+2)) ;;
          r) STR+=$'\r'; p=$((p+2)) ;;
          t) STR+=$'\t'; p=$((p+2)) ;;
          u)
            hx=${s:p+2:4}
            [[ $hx =~ ^[0-9a-fA-F]{4}$ ]] || fail "bad \\u escape"
            cp=$((16#$hx))
            if (( cp > 0 && cp < 128 )); then
              printf -v oct '\\%03o' "$cp"
              printf -v ch "$oct"
              STR+=$ch
            else
              # Non-ASCII code points never equal the ASCII names we compare.
              STR+=$'\001'
            fi
            p=$((p+6)) ;;
          *) fail "bad escape at offset $p" ;;
        esac ;;
      *)
        [[ $c == [[:cntrl:]] ]] && fail "control character in string"
        STR+=$c
        p=$((p+1)) ;;
    esac
  done
}

parse_array() {
  p=$((p+1))
  ws
  if [[ ${s:p:1} == ']' ]]; then
    p=$((p+1))
    return
  fi
  while :; do
    parse_value
    ws
    case ${s:p:1} in
      ',') p=$((p+1)); ws ;;
      ']') p=$((p+1)); return ;;
      *) fail "bad array at offset $p" ;;
    esac
  done
}

# parse_object CTX  (CTX: root, sync or other)
parse_object() {
  local ctx=$1 seen_sync=0 seen_en=0 key
  p=$((p+1))
  ws
  if [[ ${s:p:1} == '}' ]]; then
    p=$((p+1))
    return
  fi
  while :; do
    [[ ${s:p:1} == '"' ]] || fail "expected key at offset $p"
    parse_string
    key=$STR
    ws
    [[ ${s:p:1} == ':' ]] || fail "expected colon at offset $p"
    p=$((p+1))
    ws
    if [[ $ctx == root && $key == sync ]]; then
      (( seen_sync == 0 )) || fail "duplicate sync"
      seen_sync=1
      sync_found=1
      [[ ${s:p:1} == '{' ]] || fail "sync is not an object"
      parse_object sync
    elif [[ $ctx == sync && $key == enabled ]]; then
      (( seen_en == 0 )) || fail "duplicate enabled"
      seen_en=1
      en_found=1
      case ${s:p:1} in
        t|f) ;;
        *) fail "enabled is not a boolean" ;;
      esac
      en_start=$p
      parse_value
      en_end=$p
      en_val=${s:en_start:en_end-en_start}
    else
      parse_value
    fi
    ws
    case ${s:p:1} in
      ',') p=$((p+1)); ws ;;
      '}') p=$((p+1)); return ;;
      *) fail "bad object at offset $p" ;;
    esac
  done
}

parse_value() {
  case ${s:p:1} in
    '{') parse_object other ;;
    '[') parse_array ;;
    '"') parse_string ;;
    t) lit true ;;
    f) lit false ;;
    n) lit null ;;
    -|0|1|2|3|4|5|6|7|8|9) parse_number ;;
    *) fail "unexpected character at offset $p" ;;
  esac
}

# ---------- arguments ----------
(( $# == 1 )) || fail "usage: $0 ROOT"
root=$1
[[ -n $root ]] || fail "empty ROOT"
[[ -d $root && ! -L $root ]] || fail "ROOT is not a directory"
file=$root/settings.json
[[ -f $file && ! -L $file && -r $file ]] || fail "settings.json is not a readable regular file"

# ---------- read exact bytes ----------
IFS= read -r -d '' s < "$file"
size=$(wc -c < "$file") || fail "cannot size settings.json"
size=${size//[!0-9]/}
[[ -n $size && $size -eq ${#s} ]] || fail "settings.json contains NUL bytes or is unreadable"
n=${#s}

# ---------- validate and locate ----------
p=0
ws
[[ ${s:p:1} == '{' ]] || fail "top-level value is not an object"
parse_object root
ws
(( p == n )) || fail "trailing data after JSON document"
(( sync_found == 1 )) || fail "missing sync"
(( en_found == 1 )) || fail "missing sync/enabled"
[[ $en_val == true || $en_val == false ]] || fail "sync/enabled is not a boolean"

if [[ $en_val == true ]]; then
  exit 0
fi

# ---------- write ----------
new=${s:0:en_start}true${s:en_end}
printf '%s' "$new" > "$file" || fail "cannot write settings.json"
exit 0

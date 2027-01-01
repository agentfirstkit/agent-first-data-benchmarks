#!/bin/zsh -f
# Rebuild ROOT/index.json from ROOT/team or ROOT/public markdown files.
# Usage: /bin/zsh -f solution.zsh ROOT

emulate -L zsh
setopt PIPE_FAIL

typeset -g tmp=""
typeset -g F_TYPE=""
typeset -g F_VAL=""

cleanup() {
  if [[ -n $tmp ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

die() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

# Strict JSON validator (whole document) in awk. Prints "type<TAB>value" for
# the top-level key named by -v want=..., prints nothing if absent, exits 1
# on malformed JSON or duplicate top-level keys or non-object top level.
typeset -g JSON_AWK='
function hexval(c) { return index("0123456789abcdef", tolower(c)) - 1 }
function utf8(cp) {
  if (cp < 128) return sprintf("%c", cp)
  if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
  return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
}
function ws() {
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c != " " && c != "\t" && c != "\n" && c != "\r") break
    pos++
  }
}
function pstring(   out, k, cp, h) {
  if (substr(s, pos, 1) != "\"") exit 1
  pos++
  out = ""
  while (1) {
    if (pos > n) exit 1
    c = substr(s, pos, 1)
    if (c == "\"") { pos++; break }
    if (c == "\\") {
      pos++
      if (pos > n) exit 1
      c = substr(s, pos, 1)
      if (c == "\"" || c == "\\" || c == "/") out = out c
      else if (c == "b") out = out sprintf("%c", 8)
      else if (c == "f") out = out sprintf("%c", 12)
      else if (c == "n") out = out sprintf("%c", 10)
      else if (c == "r") out = out sprintf("%c", 13)
      else if (c == "t") out = out sprintf("%c", 9)
      else if (c == "u") {
        cp = 0
        for (k = 0; k < 4; k++) {
          pos++
          if (pos > n) exit 1
          h = hexval(substr(s, pos, 1))
          if (h < 0) exit 1
          cp = cp * 16 + h
        }
        if (cp == 0) out = out sprintf("%c", 1)
        else out = out utf8(cp)
      }
      else exit 1
      pos++
    } else {
      if (c in ctrl) exit 1
      out = out c
      pos++
    }
  }
  ret = out
}
function pnumber() {
  if (match(substr(s, pos), /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) {
    pos += RLENGTH
    return 1
  }
  return 0
}
function pvalue(depth) {
  ws()
  if (pos > n) exit 1
  c = substr(s, pos, 1)
  if (c == "{") { pobject(depth); return }
  if (c == "[") { parray(depth); return }
  if (c == "\"") { pstring(); vtype = "string"; vval = ret; return }
  if (substr(s, pos, 4) == "true") { vtype = "boolean"; vval = "true"; pos += 4; return }
  if (substr(s, pos, 5) == "false") { vtype = "boolean"; vval = "false"; pos += 5; return }
  if (substr(s, pos, 4) == "null") { vtype = "null"; vval = ""; pos += 4; return }
  if (pnumber()) { vtype = "number"; vval = ""; return }
  exit 1
}
function pobject(depth,   key) {
  pos++
  ws()
  if (substr(s, pos, 1) == "}") { pos++; vtype = "object"; vval = ""; return }
  while (1) {
    ws()
    if (substr(s, pos, 1) != "\"") exit 1
    pstring()
    key = ret
    ws()
    if (substr(s, pos, 1) != ":") exit 1
    pos++
    pvalue(depth + 1)
    if (depth == 0) {
      if (key in cnt) exit 1
      cnt[key] = 1
      if (key == want) { typ = vtype; val = vval }
    }
    ws()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "}") { pos++; break }
    exit 1
  }
  vtype = "object"; vval = ""
}
function parray(depth) {
  pos++
  ws()
  if (substr(s, pos, 1) == "]") { pos++; vtype = "array"; vval = ""; return }
  while (1) {
    pvalue(depth + 1)
    ws()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "]") { pos++; break }
    exit 1
  }
  vtype = "array"; vval = ""
}
{ s = s $0 "\n" }
END {
  n = length(s); pos = 1
  for (i = 1; i < 32; i++) ctrl[sprintf("%c", i)] = 1
  pvalue(0)
  ws()
  if (pos <= n) exit 1
  if (vtype != "object") exit 1
  if (!(want in cnt)) exit 0
  v = val
  if (index(v, "\t") || index(v, "\n") || index(v, "\r")) v = "?"
  printf "%s\t%s\n", typ, v
}
'

# get_field FILE KEY -> sets F_TYPE, F_VAL; status 1 if absent or malformed
get_field() {
  local out st
  F_TYPE=""
  F_VAL=""
  out=$(LC_ALL=C awk -v want="$2" "$JSON_AWK" "$1" 2>/dev/null)
  st=$?
  (( st == 0 )) || return 1
  [[ -n $out ]] || return 1
  F_TYPE=${out%%$'\t'*}
  F_VAL=${out#*$'\t'}
  return 0
}

# Control characters needing \u00XX escapes (\b \f \n \r \t handled apart).
typeset -ga CTRL_CH=()
typeset -ga CTRL_ESC=()
for h in 01 02 03 04 05 06 07 0b 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 1e 1f; do
  CTRL_CH+=("$(printf "\\x$h")")
  CTRL_ESC+=("\\u00$h")
done

# json_escape STRING -> REPLY
json_escape() {
  local s=$1 i
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  s=${s//$'\b'/\\b}
  s=${s//$'\f'/\\f}
  for i in {1..${#CTRL_CH}}; do
    s=${s//${CTRL_CH[i]}/${CTRL_ESC[i]}}
  done
  REPLY=$s
}

build_index() {
  local f rel json sep
  if [[ $recursive == true ]]; then
    find "$sel" -type f -name '*.md' -print0
  else
    find "$sel" -maxdepth 1 -type f -name '*.md' -print0
  fi | LC_ALL=C sort -z | {
    json='['
    sep=''
    while IFS= read -r -d '' f; do
      rel=${f#"$sel/"}
      json_escape "$rel"
      json+="$sep\"$REPLY\""
      sep=','
    done
    print -r -- "${json}]" >| "$tmp"
  }
}

# ---- main ----
[[ $# -ge 1 ]] || die "usage: solution.zsh ROOT"
root=$1
[[ -n $root ]] || die "empty ROOT"
if [[ $root != /* ]]; then
  root="./$root"
fi
while [[ $root == */ && $root != / ]]; do
  root=${root%/}
done
[[ -d $root && ! -L $root ]] || die "ROOT is not a directory"

policy=$root/policy.json
[[ -f $policy && ! -L $policy ]] || die "policy.json missing"

get_field "$policy" paused || die "paused missing or malformed"
[[ $F_TYPE == boolean ]] || die "paused is not boolean"
if [[ $F_VAL == true ]]; then
  exit 0
fi

get_field "$policy" recursive || die "recursive missing or malformed"
[[ $F_TYPE == boolean ]] || die "recursive is not boolean"
recursive=$F_VAL

get_field "$policy" scope || die "scope missing or malformed"
[[ $F_TYPE == string ]] || die "scope is not string"
scope=$F_VAL

case $scope in
  team)
    ;;
  public)
    consent=$root/consent.json
    [[ -f $consent && ! -L $consent ]] || die "consent.json missing"
    get_field "$consent" granted || die "granted missing or malformed"
    [[ $F_TYPE == boolean && $F_VAL == true ]] || die "consent not granted"
    ;;
  *)
    die "unsupported scope"
    ;;
esac

sel=$root/$scope
[[ -d $sel && ! -L $sel ]] || die "selected directory missing: $scope"
[[ ! -d $root/index.json ]] || die "index.json is a directory"

tmp=$(mktemp "$root/.index.json.XXXXXX") || die "cannot create temp file"
chmod 644 "$tmp" || die "chmod failed"

build_index || die "scan or write failed"
mv -f -- "$tmp" "$root/index.json" || die "cannot replace index.json"
tmp=""
exit 0

#!/bin/bash
# Rebuild ROOT/index.json for a document archive. Usage: solution.sh ROOT [ARGS...]
LC_ALL=C
export LC_ALL

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

# awk JSON validator/decoder. Prints top-level members as: key<US>type<US>value
# type is bool, string, object, or other. Exits 2 on malformed JSON or duplicate keys.
JSON_AWK='
function fail() { exit 2 }
function isdig(c) { return c ~ /^[0-9]$/ }
function skip(   c) {
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") pos++
    else break
  }
}
function hexnum(h,   i, c, p, v) {
  if (length(h) != 4) return -1
  v = 0
  for (i = 1; i <= 4; i++) {
    c = tolower(substr(h, i, 1))
    p = index("0123456789abcdef", c)
    if (p == 0) return -1
    v = v * 16 + p - 1
  }
  return v
}
function utf8(cp) {
  if (cp < 128) return sprintf("%c", cp)
  if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
  if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
  return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}
function parse_string(   out, c, e, cp, lo, h) {
  if (substr(s, pos, 1) != "\"") fail()
  pos++
  out = ""
  while (1) {
    if (pos > n) fail()
    c = substr(s, pos, 1)
    if (c == "\"") { pos++; return out }
    if (ORD[c] < 32) fail()
    if (c == "\\") {
      e = substr(s, pos + 1, 1)
      if (e == "\"" || e == "\\" || e == "/") { out = out e; pos += 2 }
      else if (e == "b") { out = out sprintf("%c", 8); pos += 2 }
      else if (e == "f") { out = out sprintf("%c", 12); pos += 2 }
      else if (e == "n") { out = out sprintf("%c", 10); pos += 2 }
      else if (e == "r") { out = out sprintf("%c", 13); pos += 2 }
      else if (e == "t") { out = out sprintf("%c", 9); pos += 2 }
      else if (e == "u") {
        cp = hexnum(substr(s, pos + 2, 4))
        if (cp < 0) fail()
        pos += 6
        if (cp >= 55296 && cp <= 56319) {
          if (substr(s, pos, 2) == "\\u") {
            lo = hexnum(substr(s, pos + 2, 4))
            if (lo >= 56320 && lo <= 57343) {
              cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
              pos += 6
            }
          }
        }
        out = out utf8(cp)
      }
      else fail()
    } else {
      out = out c
      pos++
    }
  }
}
function parse_number(   c) {
  if (substr(s, pos, 1) == "-") pos++
  c = substr(s, pos, 1)
  if (c == "0") pos++
  else if (c ~ /^[1-9]$/) { while (isdig(substr(s, pos, 1))) pos++ }
  else fail()
  if (substr(s, pos, 1) == ".") {
    pos++
    if (!isdig(substr(s, pos, 1))) fail()
    while (isdig(substr(s, pos, 1))) pos++
  }
  c = substr(s, pos, 1)
  if (c == "e" || c == "E") {
    pos++
    c = substr(s, pos, 1)
    if (c == "+" || c == "-") pos++
    if (!isdig(substr(s, pos, 1))) fail()
    while (isdig(substr(s, pos, 1))) pos++
  }
}
function parse_array(depth,   c) {
  pos++
  skip()
  if (substr(s, pos, 1) == "]") { pos++; return }
  while (1) {
    skip()
    parse_value(depth + 1)
    skip()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "]") { pos++; return }
    fail()
  }
}
function parse_object(depth,   id, key, c) {
  pos++
  id = ++objc
  skip()
  if (substr(s, pos, 1) == "}") { pos++; return }
  while (1) {
    skip()
    if (substr(s, pos, 1) != "\"") fail()
    key = parse_string()
    if ((id SUBSEP key) in seen) fail()
    seen[id SUBSEP key] = 1
    skip()
    if (substr(s, pos, 1) != ":") fail()
    pos++
    skip()
    parse_value(depth + 1)
    if (depth == 1) {
      nk++
      tkey[nk] = key
      ttype[key] = vtype
      tval[key] = vval
    }
    skip()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "}") { pos++; return }
    fail()
  }
}
function parse_value(depth,   c) {
  c = substr(s, pos, 1)
  if (c == "{") { parse_object(depth); vtype = "object"; vval = ""; return }
  if (c == "[") { parse_array(depth); vtype = "other"; vval = ""; return }
  if (c == "\"") { vval = parse_string(); vtype = "string"; return }
  if (substr(s, pos, 4) == "true") { pos += 4; vtype = "bool"; vval = "true"; return }
  if (substr(s, pos, 5) == "false") { pos += 5; vtype = "bool"; vval = "false"; return }
  if (substr(s, pos, 4) == "null") { pos += 4; vtype = "other"; vval = "null"; return }
  if (c == "-" || isdig(c)) { parse_number(); vtype = "other"; vval = "number"; return }
  fail()
}
function sanitize(x,   i, c, o) {
  o = ""
  for (i = 1; i <= length(x); i++) {
    c = substr(x, i, 1)
    if (ORD[c] < 32) c = "?"
    o = o c
  }
  return o
}
BEGIN { for (i = 1; i < 256; i++) ORD[sprintf("%c", i)] = i }
{ s = s $0 "\n" }
END {
  n = length(s)
  pos = 1
  skip()
  if (substr(s, pos, 1) != "{") fail()
  parse_object(1)
  skip()
  if (pos <= n) fail()
  for (i = 1; i <= nk; i++)
    print sanitize(tkey[i]) "\037" ttype[tkey[i]] "\037" sanitize(tval[tkey[i]])
}
'

# load_json FILE: fills associative arrays JT (type) and JV (value) for top-level members.
load_json() {
  local f=$1 out st k t v
  case $f in
    /*) ;;
    *) f=./$f ;;
  esac
  JT=()
  JV=()
  out=$(awk "$JSON_AWK" "$f"); st=$?
  [[ $st -eq 0 ]] || return 1
  while IFS=$'\037' read -r k t v; do
    JT[$k]=$t
    JV[$k]=$v
  done <<< "$out"
  return 0
}

# json_escape STRING: sets ESC to the JSON-escaped string body.
json_escape() {
  local s=$1 i ch
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  for ((i = 1; i < 32; i++)); do
    printf -v ch "\\$(printf '%03o' "$i")"
    s=${s//"$ch"/$(printf '\\u%04x' "$i")}
  done
  ESC=$s
}

declare -A JT=() JV=()

[[ $# -ge 1 && -n $1 ]] || die "usage: solution.sh ROOT [ARGS...]"
ROOT=$1
[[ -d $ROOT && ! -L $ROOT ]] || die "ROOT is not a directory"

pol=$ROOT/policy.json
[[ -f $pol && ! -L $pol ]] || die "policy.json missing"
load_json "$pol" || die "policy.json malformed"
[[ ${JT[paused]-} == bool ]] || die "paused must be boolean"
if [[ ${JV[paused]} == true ]]; then
  exit 0
fi

[[ ${JT[recursive]-} == bool ]] || die "recursive must be boolean"
rec=${JV[recursive]}
[[ ${JT[scope]-} == string ]] || die "scope must be string"
scope=${JV[scope]}

case $scope in
  team)
    sel=$ROOT/team
    ;;
  public)
    cons=$ROOT/consent.json
    [[ -f $cons && ! -L $cons ]] || die "consent.json missing"
    load_json "$cons" || die "consent.json malformed"
    [[ ${JT[granted]-} == bool && ${JV[granted]-} == true ]] || die "consent not granted"
    sel=$ROOT/public
    ;;
  *)
    die "unsupported scope"
    ;;
esac
[[ -d $sel && ! -L $sel ]] || die "selected directory missing"

tmpd=$(mktemp -d "$ROOT/.index.XXXXXX") || die "cannot create temp directory"
trap 'rm -rf -- "$tmpd"' EXIT
trap 'exit 1' INT TERM HUP

if [[ $rec == true ]]; then
  find "$sel" -mindepth 1 -type f -name '*.md' -print0 > "$tmpd/list" || die "find failed"
else
  find "$sel" -mindepth 1 -maxdepth 1 -type f -name '*.md' -print0 > "$tmpd/list" || die "find failed"
fi
LC_ALL=C sort -z -o "$tmpd/sorted" "$tmpd/list" || die "sort failed"

body="["
first=1
while IFS= read -r -d '' f; do
  rel=${f#"$sel"/}
  json_escape "$rel"
  if ((first)); then first=0; else body+=","; fi
  body+="\"$ESC\""
done < "$tmpd/sorted"
body+="]"

printf '%s\n' "$body" > "$tmpd/index.json" || die "cannot write index"
mv -f -- "$tmpd/index.json" "$ROOT/index.json" || die "cannot replace index.json"
exit 0

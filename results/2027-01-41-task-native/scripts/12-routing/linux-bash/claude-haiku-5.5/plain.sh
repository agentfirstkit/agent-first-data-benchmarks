#!/bin/bash
# Refresh ROOT/routes.json from policy.json, primary/backup health and directory scans.
# Usage: /bin/bash solution.sh ROOT [ARGS...]
export LC_ALL=C
shopt -s dotglob nullglob

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# One awk program used in two modes:
#   mode=bool : prints the boolean value of top-level key "key" in ARGV[1]
#   mode=scan : validates every file in ARGV[1..] and prints the sorted unique live names as a JSON array
# Any invalid JSON, missing or non-boolean field, or non-string name makes awk exit 1.
IFS= read -r -d '' PROG <<'AWK'
function fail() { exit 1 }

function ws() {
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c != " " && c != "\t" && c != "\n" && c != "\r") break
    pos++
  }
}

function isdig(c) { return c != "" && index("0123456789", c) > 0 }

function hexval(c) {
  if (c == "") return -1
  return index("0123456789abcdef", tolower(c)) - 1
}

function hex4(p,   k, v, h) {
  v = 0
  for (k = 0; k < 4; k++) {
    h = hexval(substr(s, p + k, 1))
    if (h < 0) fail()
    v = v * 16 + h
  }
  return v
}

function utf8(cp) {
  if (cp < 128) return sprintf("%c", cp)
  if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
  if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
  return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}

# Parses a JSON string at pos; decoded value goes to RES.
function pstr(   out, c, d, cp, cp2) {
  if (substr(s, pos, 1) != "\"") fail()
  pos++
  out = ""
  while (1) {
    if (pos > n) fail()
    c = substr(s, pos, 1)
    if (c == "\"") { pos++; break }
    if (ORD[c] < 32) fail()
    if (c != "\\") { out = out c; pos++; continue }
    d = substr(s, pos + 1, 1)
    if (d == "\"" || d == "\\" || d == "/") out = out d
    else if (d == "b") out = out sprintf("%c", 8)
    else if (d == "f") out = out sprintf("%c", 12)
    else if (d == "n") out = out "\n"
    else if (d == "r") out = out "\r"
    else if (d == "t") out = out "\t"
    else if (d == "u") {
      cp = hex4(pos + 2)
      pos += 6
      if (cp >= 55296 && cp <= 56319) {
        if (substr(s, pos, 2) != "\\u") fail()
        cp2 = hex4(pos + 2)
        if (cp2 < 56320 || cp2 > 57343) fail()
        cp = 65536 + (cp - 55296) * 1024 + (cp2 - 56320)
        pos += 6
      } else if (cp >= 56320 && cp <= 57343) fail()
      out = out utf8(cp)
      continue
    }
    else fail()
    pos += 2
  }
  RES = out
}

function pnum(   c) {
  c = substr(s, pos, 1)
  if (c == "-") pos++
  c = substr(s, pos, 1)
  if (c == "0") pos++
  else if (isdig(c)) { while (isdig(substr(s, pos, 1))) pos++ }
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

# Parses any value; sets VT (type) and VS (decoded string value for strings).
function pvalue(   c) {
  ws()
  if (pos > n) fail()
  c = substr(s, pos, 1)
  if (c == "{") { pobj(0); VT = "object" }
  else if (c == "[") { parr(); VT = "array" }
  else if (c == "\"") { pstr(); VS = RES; VT = "string" }
  else if (substr(s, pos, 4) == "true") { pos += 4; VT = "true" }
  else if (substr(s, pos, 5) == "false") { pos += 5; VT = "false" }
  else if (substr(s, pos, 4) == "null") { pos += 4; VT = "null" }
  else { pnum(); VT = "number" }
}

# Parses an object at pos; when top is set, stores members in MT (type) and MS (string value).
function pobj(top,   k, c) {
  pos++
  ws()
  if (substr(s, pos, 1) == "}") { pos++; return }
  while (1) {
    ws()
    pstr()
    k = RES
    ws()
    if (substr(s, pos, 1) != ":") fail()
    pos++
    pvalue()
    if (top) { MT[k] = VT; MS[k] = VS }
    ws()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "}") { pos++; return }
    fail()
  }
}

function parr(   c) {
  pos++
  ws()
  if (substr(s, pos, 1) == "]") { pos++; return }
  while (1) {
    pvalue()
    ws()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "]") { pos++; return }
    fail()
  }
}

function parse(text) {
  s = text; n = length(s); pos = 1
  delete MT; delete MS
  ws()
  if (substr(s, pos, 1) != "{") fail()
  pobj(1)
  ws()
  if (pos <= n) fail()
}

function slurp(f,   line, t, first, st) {
  t = ""; first = 1
  while ((st = (getline line < f)) > 0) {
    t = t (first ? "" : "\n") line
    first = 0
  }
  if (st < 0) fail()
  close(f)
  return t
}

function enc(x,   i, c, o, code) {
  o = ""
  for (i = 1; i <= length(x); i++) {
    c = substr(x, i, 1)
    code = ORD[c] + 0
    if (c == "\"") o = o "\\\""
    else if (c == "\\") o = o "\\\\"
    else if (code == 8) o = o "\\b"
    else if (code == 9) o = o "\\t"
    else if (code == 10) o = o "\\n"
    else if (code == 12) o = o "\\f"
    else if (code == 13) o = o "\\r"
    else if (code < 32) o = o sprintf("\\u%04x", code)
    else o = o c
  }
  return o
}

BEGIN {
  for (i = 1; i < 256; i++) ORD[sprintf("%c", i)] = i
  if (mode == "bool") {
    parse(slurp(ARGV[1]))
    if (!(key in MT)) fail()
    if (MT[key] != "true" && MT[key] != "false") fail()
    print MT[key]
    exit 0
  }
  nn = 0
  for (a = 1; a < ARGC; a++) {
    parse(slurp(ARGV[a]))
    if (!("live" in MT) || (MT["live"] != "true" && MT["live"] != "false")) fail()
    if (!("name" in MT) || MT["name"] != "string" || MS["name"] == "") fail()
    if (MT["live"] == "true" && !(MS["name"] in SEEN)) {
      SEEN[MS["name"]] = 1
      L[++nn] = MS["name"]
    }
  }
  for (i = 2; i <= nn; i++) {
    v = L[i]; j = i - 1
    while (j >= 1 && L[j] > v) { L[j + 1] = L[j]; j-- }
    L[j + 1] = v
  }
  out = "["
  for (i = 1; i <= nn; i++) out = out (i > 1 ? "," : "") "\"" enc(L[i]) "\""
  print out "]"
}
AWK

# Reads a boolean field into global RB; dies on any problem.
read_bool() {
  local out
  out=$(awk -v mode=bool -v key="$2" "$PROG" "$1") || die "invalid or missing boolean '$2' in $1"
  case $out in
    true|false) RB=$out ;;
    *) die "'$2' in $1 is not a boolean" ;;
  esac
}

# Regular file with valid UTF-8 and no NUL bytes.
check_file() {
  [[ -f $1 && ! -L $1 ]] || die "missing or non-regular file: $1"
  iconv -f UTF-8 -t UTF-8 < "$1" >/dev/null 2>&1 || die "invalid UTF-8: $1"
  tr -d '\000' < "$1" | cmp -s - "$1" || die "NUL byte in: $1"
}

[[ $# -ge 1 ]] || die "usage: $0 ROOT [ARGS...]"
root=$1
[[ -d $root && ! -L $root ]] || die "ROOT is not a directory: $root"
if [[ $root != /* ]]; then root=$PWD/$root; fi

check_file "$root/policy.json"
read_bool "$root/policy.json" enabled
[[ $RB == true || $RB == false ]] || die "enabled"
if [[ $RB == false ]]; then
  exit 0
fi

check_file "$root/primary.json"
read_bool "$root/primary.json" healthy
if [[ $RB == true ]]; then
  sel=primary
else
  check_file "$root/backup.json"
  read_bool "$root/backup.json" healthy
  [[ $RB == true ]] || die "neither primary nor backup is healthy"
  sel=backup
fi

dir=$root/$sel
[[ -d $dir && ! -L $dir ]] || die "missing directory: $dir"

jsonfiles=()
for f in "$dir"/*; do
  b=${f##*/}
  [[ $b == *.json && -f $f ]] || continue
  check_file "$f"
  jsonfiles+=("$f")
done

out=[]
if (( ${#jsonfiles[@]} > 0 )); then
  out=$(awk -v mode=scan "$PROG" "${jsonfiles[@]}") || die "invalid file in $dir"
fi

printf '%s\n' "$out" > "$root/routes.json" || die "cannot write $root/routes.json"
exit 0

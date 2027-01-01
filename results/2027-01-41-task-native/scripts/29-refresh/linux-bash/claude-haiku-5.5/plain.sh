#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads ROOT/settings.json; when enabled is true, scans ROOT/jobs/*.json and
# atomically replaces ROOT/failed.json with a sorted JSON array of failed names.

set -u
set -o pipefail
export LC_ALL=C

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

# JSON validator/extractor (mawk). MODE=settings or MODE=job.
# Prints results on success; exits 2 on any invalid input.
read -r -d '' PROG <<'AWKEOF'
function fail(m) { printf "invalid json: %s at %d\n", m, P > "/dev/stderr"; exit 2 }
function isdig(p) { return substr(S, p, 1) ~ /^[0-9]$/ }
function ws(   c) {
  while (P <= N) {
    c = substr(S, P, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") P++
    else return
  }
}
function hex4(p,   k, v, d, ch) {
  if (p + 3 > N) return -1
  v = 0
  for (k = 0; k < 4; k++) {
    ch = tolower(substr(S, p + k, 1))
    d = index("0123456789abcdef", ch)
    if (d == 0) return -1
    v = v * 16 + d - 1
  }
  return v
}
function jesc(cp) {
  if (cp == 34) return "\\\""
  if (cp == 92) return "\\\\"
  if (cp == 8) return "\\b"
  if (cp == 12) return "\\f"
  if (cp == 10) return "\\n"
  if (cp == 13) return "\\r"
  if (cp == 9) return "\\t"
  if (cp < 32) return sprintf("\\u%04x", cp)
  return CH[cp]
}
# Append code point cp to HEX (hex of UTF-8 bytes) and ESC (JSON content).
function addcp(cp,   bs, n, i) {
  n = 0
  if (cp < 128) { bs[1] = cp; n = 1 }
  else if (cp < 2048) { bs[1] = 192 + int(cp / 64); bs[2] = 128 + cp % 64; n = 2 }
  else if (cp < 65536) {
    bs[1] = 224 + int(cp / 4096); bs[2] = 128 + int(cp / 64) % 64; bs[3] = 128 + cp % 64; n = 3
  } else {
    bs[1] = 240 + int(cp / 262144); bs[2] = 128 + int(cp / 4096) % 64
    bs[3] = 128 + int(cp / 64) % 64; bs[4] = 128 + cp % 64; n = 4
  }
  for (i = 1; i <= n; i++) HEX = HEX HX[bs[i]]
  if (cp < 128) ESC = ESC jesc(cp)
  else for (i = 1; i <= n; i++) ESC = ESC CH[bs[i]]
}
function parseString(   c, e, cp, lo) {
  if (substr(S, P, 1) != "\"") fail("expected string")
  P++
  HEX = ""; ESC = ""
  while (1) {
    if (P > N) fail("unterminated string")
    c = substr(S, P, 1)
    if (c == "\"") { P++; return }
    if (c == "\\") {
      e = substr(S, P + 1, 1)
      if (e == "\"") { addcp(34); P += 2 }
      else if (e == "\\") { addcp(92); P += 2 }
      else if (e == "/") { addcp(47); P += 2 }
      else if (e == "b") { addcp(8); P += 2 }
      else if (e == "f") { addcp(12); P += 2 }
      else if (e == "n") { addcp(10); P += 2 }
      else if (e == "r") { addcp(13); P += 2 }
      else if (e == "t") { addcp(9); P += 2 }
      else if (e == "u") {
        cp = hex4(P + 2)
        if (cp < 0) fail("bad \\u escape")
        P += 6
        if (cp >= 55296 && cp <= 56319) {
          if (substr(S, P, 2) != "\\u") fail("lone high surrogate")
          lo = hex4(P + 2)
          if (lo < 56320 || lo > 57343) fail("bad low surrogate")
          cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
          P += 6
        } else if (cp >= 56320 && cp <= 57343) fail("lone low surrogate")
        addcp(cp)
      } else fail("bad escape")
    } else {
      if (ORD[c] < 32) fail("control character in string")
      HEX = HEX HX[ORD[c]]
      ESC = ESC c
      P++
    }
  }
}
function parseNumber(   c) {
  if (substr(S, P, 1) == "-") P++
  c = substr(S, P, 1)
  if (c == "0") P++
  else if (c ~ /^[1-9]$/) { P++; while (isdig(P)) P++ }
  else fail("bad number")
  if (substr(S, P, 1) == ".") {
    P++
    if (!isdig(P)) fail("bad fraction")
    while (isdig(P)) P++
  }
  c = substr(S, P, 1)
  if (c == "e" || c == "E") {
    P++
    c = substr(S, P, 1)
    if (c == "+" || c == "-") P++
    if (!isdig(P)) fail("bad exponent")
    while (isdig(P)) P++
  }
}
function parseValue(   c) {
  ws()
  if (P > N) fail("missing value")
  c = substr(S, P, 1)
  if (c == "{") parseObject(0)
  else if (c == "[") parseArray()
  else if (c == "\"") { parseString(); VT = "string" }
  else if (substr(S, P, 4) == "true") { P += 4; VT = "true" }
  else if (substr(S, P, 5) == "false") { P += 5; VT = "false" }
  else if (substr(S, P, 4) == "null") { P += 4; VT = "null" }
  else if (c == "-" || isdig(P)) { parseNumber(); VT = "number" }
  else fail("unexpected character")
}
function parseArray(   c) {
  P++
  ws()
  if (substr(S, P, 1) == "]") { P++; VT = "array"; return }
  while (1) {
    parseValue()
    ws()
    c = substr(S, P, 1)
    if (c == ",") { P++; continue }
    if (c == "]") { P++; VT = "array"; return }
    fail("expected , or ] in array")
  }
}
function parseObject(top,   key, vt, c, nHex, nEsc) {
  P++
  ws()
  if (substr(S, P, 1) == "}") { P++; VT = "object"; return }
  while (1) {
    ws()
    parseString()
    key = HEX
    ws()
    if (substr(S, P, 1) != ":") fail("expected :")
    P++
    parseValue()
    vt = VT
    if (top) {
      if (key == KEN) enType = vt
      else if (key == KFA) faType = vt
      else if (key == KNA) { naType = vt; naHex = (vt == "string") ? HEX : ""; naEsc = (vt == "string") ? ESC : "" }
    }
    ws()
    c = substr(S, P, 1)
    if (c == ",") { P++; continue }
    if (c == "}") { P++; VT = "object"; return }
    fail("expected , or } in object")
  }
}
BEGIN {
  for (i = 0; i < 256; i++) {
    HX[i] = sprintf("%02x", i)
    CH[i] = sprintf("%c", i)
  }
  for (i = 1; i < 256; i++) ORD[CH[i]] = i
  KEN = "656e61626c6564"   # "enabled"
  KFA = "6661696c6564"     # "failed"
  KNA = "6e616d65"         # "name"
  FILE = ARGV[1]
  S = ""
  while ((getline line < FILE) > 0) S = S line "\n"
  close(FILE)
  N = length(S)
  P = 1
  ws()
  if (substr(S, P, 1) != "{") fail("top level must be an object")
  parseObject(1)
  ws()
  if (P <= N) fail("trailing data")
  if (MODE == "settings") {
    if (enType != "true" && enType != "false") fail("enabled must be boolean")
    print (enType == "true") ? "true" : "false"
    exit 0
  }
  if (MODE == "job") {
    if (faType != "true" && faType != "false") fail("failed must be boolean")
    if (naType != "string" || naHex == "") fail("name must be nonempty string")
    if (faType == "true") printf "%s\t%s\n", naHex, naEsc
    exit 0
  }
  fail("bad mode")
}
AWKEOF

# check_input FILE: regular file, not a link, no NUL bytes, valid UTF-8.
check_input() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  if ! tr -d '\000' <"$1" | cmp -s - "$1"; then return 1; fi
  iconv -f UTF-8 -t UTF-8 <"$1" >/dev/null 2>&1 || return 1
  return 0
}

[ $# -ge 1 ] || die "usage: $0 ROOT [ARGS...]"
root=$1
case $root in
  /*) ;;
  *) root=./$root ;;
esac
[ -d "$root" ] || die "ROOT is not a directory: $1"

work=$(mktemp -d) || die "cannot create work directory"
tmpout=""
trap 'rm -rf -- "$work"; if [ -n "$tmpout" ]; then rm -f -- "$tmpout"; fi' EXIT
trap 'exit 1' INT TERM HUP

settings=$root/settings.json
check_input "$settings" || die "invalid or missing settings.json"
enabled=$(awk -v MODE=settings "$PROG" "$settings") || die "invalid settings.json"
case $enabled in
  true) ;;
  false) exit 0 ;;
  *) die "invalid settings.json" ;;
esac

jobs=$root/jobs
[ -d "$jobs" ] && [ ! -L "$jobs" ] || die "jobs directory missing: $jobs"

target=$root/failed.json
if [ -e "$target" ] || [ -L "$target" ]; then
  [ -f "$target" ] && [ ! -L "$target" ] || die "failed.json is not a regular file"
fi

find "$jobs" -mindepth 1 -maxdepth 1 -type f -name '*.json' -print0 >"$work/list" || die "cannot scan jobs"

collect=$work/collect
: >"$collect" || die "cannot create work file"
while IFS= read -r -d '' f; do
  check_input "$f" || die "invalid job file: $f"
  awk -v MODE=job "$PROG" "$f" >"$work/one" || die "invalid job file: $f"
  cat -- "$work/one" >>"$collect" || die "cannot collect results"
done <"$work/list"

sorted=$work/sorted
LC_ALL=C sort -o "$sorted" "$collect" || die "sort failed"

tmpout=$(mktemp "$root/.failed.json.XXXXXX") || die "cannot create temporary output"
awk 'BEGIN { printf "[" }
     { i = index($0, "\t"); if (n++) printf ","; printf "\"%s\"", substr($0, i + 1) }
     END { print "]" }' "$sorted" >"$tmpout" || die "cannot build output"
chmod 644 -- "$tmpout" || die "cannot set permissions"
mv -f -- "$tmpout" "$target" || die "cannot replace failed.json"
tmpout=""
exit 0

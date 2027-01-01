#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Updates ROOT/ticket.json: requires approved === true and state === "ready";
# sets state to "active", removes "draft", appends "active" to "history".
set -u
export LC_ALL=C

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

[ "$#" -ge 1 ] || die "usage: solution.sh ROOT [ARGS...]"
root=$1
case $root in
  -*) root=./$root ;;
esac

[ -d "$root" ] || die "ROOT is not a directory: $root"
[ ! -L "$root" ] || die "ROOT must not be a link: $root"

file=$root/ticket.json
[ -e "$file" ] || die "missing ticket.json"
[ -f "$file" ] && [ ! -L "$file" ] || die "ticket.json must be a regular file, not a link"
[ -r "$file" ] || die "ticket.json is not readable"

# No NUL bytes, and valid UTF-8.
total=$(wc -c < "$file") || die "cannot read ticket.json"
nonnul=$(tr -d '\000' < "$file" | wc -c) || die "cannot read ticket.json"
[ "$total" = "$nonnul" ] || die "ticket.json contains NUL bytes"
iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null || die "ticket.json is not valid UTF-8"

# Parse, validate and render the new document (in memory only).
prog='
function ws() {
  while (P <= L) {
    c = substr(S, P, 1)
    if (c == " " || c == "\t" || c == "\r" || c == "\n") P++
    else break
  }
}
function ishex4(h) {
  return h ~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/
}
function hexval(h,   v, i) {
  v = 0
  for (i = 1; i <= 4; i++)
    v = v * 16 + index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
  return v
}
function u8(cp) {
  if (cp == 0) return sprintf("%c%c", 192, 128)
  if (cp < 128) return sprintf("%c", cp)
  if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
  if (cp < 65536)
    return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
  return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}
# Parses a string at P. Returns the raw text; decoded value in SD.
function pstr(   st, c, e, h, cp, lo, dec) {
  st = P
  P++
  dec = ""
  for (;;) {
    if (P > L) exit 2
    c = substr(S, P, 1)
    if (c == "\"") { P++; break }
    if (c < " ") exit 2
    if (c == "\\") {
      e = substr(S, P + 1, 1)
      if (e == "\"") { dec = dec "\""; P += 2 }
      else if (e == "\\") { dec = dec "\\"; P += 2 }
      else if (e == "/") { dec = dec "/"; P += 2 }
      else if (e == "b") { dec = dec sprintf("%c", 8); P += 2 }
      else if (e == "f") { dec = dec sprintf("%c", 12); P += 2 }
      else if (e == "n") { dec = dec sprintf("%c", 10); P += 2 }
      else if (e == "r") { dec = dec sprintf("%c", 13); P += 2 }
      else if (e == "t") { dec = dec sprintf("%c", 9); P += 2 }
      else if (e == "u") {
        h = substr(S, P + 2, 4)
        if (!ishex4(h)) exit 2
        cp = hexval(h)
        P += 6
        if (cp >= 55296 && cp <= 56319) {
          if (substr(S, P, 2) != "\\u") exit 2
          lo = substr(S, P + 2, 4)
          if (!ishex4(lo)) exit 2
          lo = hexval(lo)
          if (lo < 56320 || lo > 57343) exit 2
          cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
          P += 6
        } else if (cp >= 56320 && cp <= 57343) exit 2
        dec = dec u8(cp)
      }
      else exit 2
    } else {
      dec = dec c
      P++
    }
  }
  SD = dec
  return substr(S, st, P - st)
}
function pnum(   t, r) {
  t = substr(S, P)
  if (!match(t, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) exit 2
  r = substr(t, 1, RLENGTH)
  P += RLENGTH
  return r
}
# Parses any value at P. Returns normalized text; type in VT, decoded string in VD.
function pval(   c, r) {
  ws()
  c = substr(S, P, 1)
  if (c == "{") return pobj(0)
  if (c == "[") return parr()
  if (c == "\"") { r = pstr(); VT = "string"; VD = SD; return r }
  if (c == "-" || c ~ /^[0-9]$/) { r = pnum(); VT = "number"; VD = ""; return r }
  if (substr(S, P, 4) == "true") { P += 4; VT = "true"; VD = ""; return "true" }
  if (substr(S, P, 5) == "false") { P += 5; VT = "false"; VD = ""; return "false" }
  if (substr(S, P, 4) == "null") { P += 4; VT = "null"; VD = ""; return "null" }
  exit 2
}
function pobj(top,   seen, n, out, kd, kr, vr, vt, vd, c) {
  P++
  ws()
  if (substr(S, P, 1) == "}") { P++; VT = "object"; return "{}" }
  n = 0
  out = "{"
  for (;;) {
    ws()
    if (substr(S, P, 1) != "\"") exit 2
    kr = pstr()
    kd = SD
    if (kd in seen) exit 2
    seen[kd] = 1
    ws()
    if (substr(S, P, 1) != ":") exit 2
    P++
    vr = pval()
    vt = VT
    vd = VD
    n++
    if (top) { TK[n] = kd; TR[n] = kr; TV[n] = vr; TT[n] = vt; TD[n] = vd }
    out = out (n > 1 ? "," : "") kr ":" vr
    ws()
    c = substr(S, P, 1)
    P++
    if (c == ",") continue
    if (c == "}") break
    exit 2
  }
  if (top) TN = n
  VT = "object"
  return out "}"
}
function parr(   out, n, c, r) {
  P++
  ws()
  if (substr(S, P, 1) == "]") { P++; VT = "array"; return "[]" }
  n = 0
  out = "["
  for (;;) {
    r = pval()
    n++
    out = out (n > 1 ? "," : "") r
    ws()
    c = substr(S, P, 1)
    P++
    if (c == ",") continue
    if (c == "]") break
    exit 2
  }
  VT = "array"
  return out "]"
}
{ S = S $0 "\n" }
END {
  L = length(S)
  P = 1
  pobj(1)
  ws()
  if (P <= L) exit 2
  ap = 0; st = 0; hi = 0
  for (i = 1; i <= TN; i++) {
    if (TK[i] == "approved") { if (TT[i] != "true") exit 2; ap = 1 }
    else if (TK[i] == "state") { if (TT[i] != "string" || TD[i] != "ready") exit 2; st = 1 }
    else if (TK[i] == "history") { if (TT[i] != "array") exit 2; hi = i }
  }
  if (!ap || !st || !hi) exit 2
  res = "{"
  first = 1
  for (i = 1; i <= TN; i++) {
    if (TK[i] == "draft") continue
    v = TV[i]
    if (TK[i] == "state") v = "\"active\""
    if (TK[i] == "history")
      v = (v == "[]") ? "[\"active\"]" : substr(v, 1, length(v) - 1) ",\"active\"]"
    res = res (first ? "" : ",") TR[i] ":" v
    first = 0
  }
  printf "%s}\n", res
}
'

out=$(awk "$prog" < "$file") || die "ticket.json is invalid or not ready"
[ -n "$out" ] || die "rendering failed"

tmp=$(mktemp "$root/.ticket.json.XXXXXX") || die "cannot create temporary file"
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cp -p -- "$file" "$tmp" || die "cannot prepare temporary file"
chmod u+w -- "$tmp" || die "cannot prepare temporary file"
printf '%s\n' "$out" > "$tmp" || die "cannot write temporary file"
mv -f -- "$tmp" "$file" || die "cannot replace ticket.json"
trap - EXIT HUP INT TERM
exit 0

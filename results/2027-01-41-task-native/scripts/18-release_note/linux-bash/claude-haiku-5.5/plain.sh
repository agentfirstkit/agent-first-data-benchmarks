#!/bin/bash
# Usage: /bin/bash solution.sh ROOT VERSION
# Sets the top-level "version" of ROOT/package.json to VERSION (dotted numeric).
# Requires top-level "private" to be true and "version" to be a string.
# Only the version string's bytes change; everything else is preserved.

export LC_ALL=C
set -u

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

[ "$#" -eq 2 ] || die "usage: solution.sh ROOT VERSION"
root=$1
ver=$2

re='^[0-9]+(\.[0-9]+)*$'
[[ $ver =~ $re ]] || die "invalid version: $ver"

[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a plain directory: $root"

pkg="$root/package.json"
[ -f "$pkg" ] && [ ! -L "$pkg" ] || die "package.json is not a regular file"
[ -r "$pkg" ] && [ -w "$pkg" ] || die "package.json is not readable and writable"
[ -s "$pkg" ] || die "package.json is empty"

# NUL bytes are never valid JSON text; reject them before awk sees the file.
if ! tr -d '\000' < "$pkg" | cmp -s -- - "$pkg"; then
  die "package.json contains NUL bytes"
fi

tmp=$(mktemp "$root/.package.json.XXXXXX") || die "cannot create temporary file"
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

# Strict JSON parser in awk. The whole file is read as one record (RS is \001,
# which cannot appear in valid JSON); the top-level members are recorded and
# the version string span is replaced.
awk -v ver="$ver" '
function fail() { exit 1 }

function ws() {
  while (P <= N) {
    c = substr(S, P, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") P++
    else break
  }
}

function hexval(h,   i, v, d, c) {
  v = 0
  for (i = 1; i <= length(h); i++) {
    c = tolower(substr(h, i, 1))
    d = index("0123456789abcdef", c)
    if (d == 0) return -1
    v = v * 16 + d - 1
  }
  return v
}

# Parses a string starting at P; sets DEC to the decoded value (non-printable
# or non-ASCII code points are mapped to a placeholder, which never equals a
# plain ASCII name).
function pstring(   c, e, h, code, out) {
  if (substr(S, P, 1) != "\"") fail()
  P++
  out = ""
  while (1) {
    if (P > N) fail()
    c = substr(S, P, 1)
    if (c == "\"") { P++; break }
    if (c ~ /[\001-\037]/) fail()
    if (c == "\\") {
      e = substr(S, P + 1, 1)
      if (e == "\"" || e == "\\" || e == "/") { out = out e; P += 2 }
      else if (index("bfnrt", e) > 0 && e != "") { out = out "\001"; P += 2 }
      else if (e == "u") {
        h = substr(S, P + 2, 4)
        if (h !~ /^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$/) fail()
        code = hexval(h)
        if (code >= 32 && code < 127) out = out sprintf("%c", code)
        else out = out "\001"
        P += 6
      }
      else fail()
    } else {
      out = out c
      P++
    }
  }
  DEC = out
}

function pvalue(top,   c, rem) {
  ws()
  if (P > N) fail()
  c = substr(S, P, 1)
  if (c == "{") return pobject(top)
  if (c == "[") return parray()
  if (c == "\"") { pstring(); return "s" }
  if (substr(S, P, 4) == "true") { P += 4; return "t" }
  if (substr(S, P, 5) == "false") { P += 5; return "f" }
  if (substr(S, P, 4) == "null") { P += 4; return "z" }
  rem = substr(S, P)
  if (match(rem, /^-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][+-]?[0-9]+)?/)) {
    P += RLENGTH
    return "n"
  }
  fail()
}

function pobject(top,   k, vs, t, c) {
  P++
  ws()
  if (substr(S, P, 1) == "}") { P++; return "o" }
  while (1) {
    ws()
    pstring()
    k = DEC
    ws()
    if (substr(S, P, 1) != ":") fail()
    P++
    ws()
    vs = P
    t = pvalue(0)
    if (top) { NM++; MK[NM] = k; MS[NM] = vs; ME[NM] = P - 1; MT[NM] = t }
    ws()
    c = substr(S, P, 1)
    if (c == ",") { P++; continue }
    if (c == "}") { P++; return "o" }
    fail()
  }
}

function parray(   c) {
  P++
  ws()
  if (substr(S, P, 1) == "]") { P++; return "a" }
  while (1) {
    pvalue(0)
    ws()
    c = substr(S, P, 1)
    if (c == ",") { P++; continue }
    if (c == "]") { P++; return "a" }
    fail()
  }
}

BEGIN { RS = "\001"; NM = 0 }
{ R[NR] = $0 }
END {
  if (NR != 1) fail()
  S = R[1]
  N = length(S)
  P = 1
  ws()
  if (substr(S, P, 1) != "{") fail()
  pobject(1)
  ws()
  if (P <= N) fail()

  np = 0; nv = 0
  for (i = 1; i <= NM; i++) {
    if (MK[i] == "private") { np++; ip = i }
    if (MK[i] == "version") { nv++; iv = i }
  }
  if (np != 1 || nv != 1) fail()
  if (MT[ip] != "t") fail()
  if (MT[iv] != "s") fail()
  printf "%s", substr(S, 1, MS[iv] - 1) "\"" ver "\"" substr(S, ME[iv] + 1)
}
' "$pkg" > "$tmp" || die "package.json is not valid JSON or fails preconditions"

[ -s "$tmp" ] || die "generated output is empty"

cat -- "$tmp" > "$pkg" || die "cannot write package.json"
cmp -s -- "$tmp" "$pkg" || die "verification of write failed"

exit 0

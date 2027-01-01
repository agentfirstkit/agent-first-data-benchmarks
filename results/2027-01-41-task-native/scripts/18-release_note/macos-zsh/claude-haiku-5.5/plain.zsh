#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT VERSION
# One-time edit of ROOT/package.json: set top-level "version" to VERSION.
# Requires top-level "private" to be literal true and "version" to be a string.
# Everything else in the file is preserved byte-for-byte.

fail() {
  print -u2 -- "error: $*"
  exit 1
}

if (( $# != 2 )); then
  fail "usage: solution.zsh ROOT VERSION"
fi

root=$1
ver=$2

[[ -n $root ]] || fail "empty ROOT"
[[ $ver =~ '^[0-9]+([.][0-9]+)*$' ]] || fail "VERSION must be dotted numeric"
[[ -d $root && ! -L $root ]] || fail "ROOT is not a directory: $root"

case $root in
  -*) root=./$root ;;
esac

pkg=$root/package.json
[[ -f $pkg && ! -L $pkg ]] || fail "package.json is not a regular file"
[[ -r $pkg && -w $pkg ]] || fail "package.json is not readable and writable"

# Reject NUL and control characters other than TAB, LF, CR (never valid in JSON text).
if ! LC_ALL=C tr -d '\000-\010\013\014\016-\037' < "$pkg" | LC_ALL=C cmp -s - "$pkg"; then
  fail "package.json contains control characters"
fi

tmp=$(LC_ALL=C mktemp "$root/.package.json.XXXXXX") || fail "cannot create temporary file"
trap 'rm -f -- "$tmp"' EXIT INT TERM HUP

prog='
BEGIN {
  RS = "\001"
  for (i = 1; i < 128; i++) ord[sprintf("%c", i)] = i
}
{ s = $0; nrec++ }

function err() { print "invalid" > "/dev/stderr"; exit 1 }

function skipws(   c) {
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == " " || c == "\t" || c == "\r" || c == "\n") p++
    else return
  }
}

function isdig(c) { return c ~ /^[0-9]$/ }

function hexv(h,   i, v) {
  v = 0
  for (i = 1; i <= 4; i++)
    v = v * 16 + index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
  return v
}

# p is at the opening quote. Returns decoded string (keys: printable ASCII only).
function parse_string(key,   out, c, e, h, code) {
  out = ""
  p++
  for (;;) {
    if (p > n) err()
    c = substr(s, p, 1)
    if (c == "\"") { p++; return out }
    if (c == "\\") {
      e = substr(s, p + 1, 1)
      if (e == "\"" || e == "\\" || e == "/") { if (key) out = out e; p += 2 }
      else if (e ~ /^[bfnrt]$/) { if (key) err(); out = out "?"; p += 2 }
      else if (e == "u") {
        h = substr(s, p + 2, 4)
        if (h !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) err()
        code = hexv(h)
        if (key) {
          if (code < 32 || code > 126) err()
          out = out sprintf("%c", code)
        } else out = out "?"
        p += 6
      }
      else err()
      continue
    }
    if (!(c in ord)) { if (key) err() }
    else if (ord[c] < 32 || (key && ord[c] > 126)) err()
    if (key) out = out c
    p++
  }
}

function parse_number(   c) {
  if (substr(s, p, 1) == "-") p++
  c = substr(s, p, 1)
  if (c == "0") p++
  else if (c ~ /^[1-9]$/) { while (isdig(substr(s, p, 1))) p++ }
  else err()
  if (substr(s, p, 1) == ".") {
    p++
    if (!isdig(substr(s, p, 1))) err()
    while (isdig(substr(s, p, 1))) p++
  }
  c = substr(s, p, 1)
  if (c == "e" || c == "E") {
    p++
    c = substr(s, p, 1)
    if (c == "+" || c == "-") p++
    if (!isdig(substr(s, p, 1))) err()
    while (isdig(substr(s, p, 1))) p++
  }
}

function parse_value(depth,   c) {
  skipws()
  if (p > n) err()
  c = substr(s, p, 1)
  if (c == "{") return parse_object(depth)
  if (c == "[") return parse_array(depth)
  if (c == "\"") { parse_string(0); return "string" }
  if (c == "-" || isdig(c)) { parse_number(); return "number" }
  if (substr(s, p, 4) == "true") { p += 4; return "true" }
  if (substr(s, p, 5) == "false") { p += 5; return "false" }
  if (substr(s, p, 4) == "null") { p += 4; return "null" }
  err()
}

function parse_array(depth,   c) {
  p++
  skipws()
  if (substr(s, p, 1) == "]") { p++; return "array" }
  for (;;) {
    parse_value(depth + 1)
    skipws()
    c = substr(s, p, 1)
    if (c == ",") { p++; continue }
    if (c == "]") { p++; return "array" }
    err()
  }
}

function parse_object(depth,   id, key, vs, t, c) {
  p++
  id = ++nobj
  skipws()
  if (substr(s, p, 1) == "}") { p++; return "object" }
  for (;;) {
    skipws()
    if (substr(s, p, 1) != "\"") err()
    key = parse_string(1)
    if ((id SUBSEP key) in seen) err()
    seen[id SUBSEP key] = 1
    skipws()
    if (substr(s, p, 1) != ":") err()
    p++
    skipws()
    vs = p
    t = parse_value(depth + 1)
    if (depth == 0) { rtype[key] = t; rstart[key] = vs; rend[key] = p - 1 }
    skipws()
    c = substr(s, p, 1)
    if (c == ",") { p++; continue }
    if (c == "}") { p++; return "object" }
    err()
  }
}

END {
  if (nrec != 1) err()
  n = length(s)
  p = 1
  skipws()
  if (substr(s, p, 1) != "{") err()
  parse_object(0)
  skipws()
  if (p <= n) err()
  if (!("private" in rtype) || rtype["private"] != "true") err()
  if (!("version" in rtype) || rtype["version"] != "string") err()
  printf "%s", substr(s, 1, rstart["version"] - 1) "\"" ver "\"" substr(s, rend["version"] + 1)
}
'

if ! LC_ALL=C awk -v ver="$ver" "$prog" "$pkg" > "$tmp"; then
  fail "invalid package.json"
fi
[[ -s $tmp ]] || fail "empty result"

if ! cat -- "$tmp" > "$pkg"; then
  fail "cannot write package.json"
fi

exit 0

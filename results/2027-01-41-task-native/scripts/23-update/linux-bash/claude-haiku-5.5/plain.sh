#!/bin/bash
# Usage: /bin/bash solution.sh ROOT VERSION
# Sets the top-level string "version" of ROOT/app.json and ROOT/lib.json to
# VERSION, preserving every other byte. Validates both files before writing.
export LC_ALL=C

die() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

# awk program: strict JSON validator plus top-level "version" replacement.
# Input on stdin is the file contents followed by a literal "X" sentinel.
# Output is the new contents followed by "X"; exits 1 on any invalid input.
AWK_PROG=$(cat <<'AWKEOF'
function fail() { exit 1 }

function at(i) { return substr(s, i, 1) }

function isdig(c) { return c != "" && index("0123456789", c) > 0 }

function ws(   c) {
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") p++
    else break
  }
}

function hexval(h,   i, v, c, k) {
  v = 0
  for (i = 1; i <= 4; i++) {
    c = tolower(substr(h, i, 1))
    k = index("0123456789abcdef", c)
    if (k == 0) return -1
    v = v * 16 + k - 1
  }
  return v
}

# Parses a string at p; sets LASTDEC to its decoded value (ASCII escapes
# decoded, other non-ASCII escapes replaced by a placeholder byte).
function parse_string(   dec, c, e, h, cp, k) {
  if (at(p) != "\"") fail()
  p++
  dec = ""
  while (p <= n) {
    c = substr(s, p, 1)
    if (c == "\"") { p++; LASTDEC = dec; return }
    if (c == "\\") {
      e = substr(s, p + 1, 1)
      if (e == "u") {
        h = substr(s, p + 2, 4)
        cp = hexval(h)
        if (cp < 0) fail()
        if (cp > 0 && cp < 128) dec = dec sprintf("%c", cp)
        else dec = dec "\001"
        p += 6
      } else {
        if (e == "" || index("\"\\/bfnrt", e) == 0) fail()
        k = index("\"\\/bfnrt", e)
        dec = dec substr("\"\\/\b\f\n\r\t", k, 1)
        p += 2
      }
    } else if (c < " ") {
      fail()
    } else {
      dec = dec c
      p++
    }
  }
  fail()
}

function parse_number(   c) {
  if (at(p) == "-") p++
  c = at(p)
  if (c == "0") p++
  else if (isdig(c)) { while (isdig(at(p))) p++ }
  else fail()
  if (at(p) == ".") {
    p++
    if (!isdig(at(p))) fail()
    while (isdig(at(p))) p++
  }
  if (at(p) == "e" || at(p) == "E") {
    p++
    if (at(p) == "+" || at(p) == "-") p++
    if (!isdig(at(p))) fail()
    while (isdig(at(p))) p++
  }
}

function parse_array(   c) {
  p++
  ws()
  if (at(p) == "]") { p++; return }
  while (1) {
    parse_value()
    ws()
    c = at(p)
    if (c == ",") { p++; continue }
    if (c == "]") { p++; return }
    fail()
  }
}

function parse_object(   key, c, st) {
  p++
  dep++
  ws()
  if (at(p) == "}") { p++; dep--; return }
  while (1) {
    ws()
    if (at(p) != "\"") fail()
    parse_string()
    key = LASTDEC
    ws()
    if (at(p) != ":") fail()
    p++
    ws()
    st = p
    parse_value()
    if (dep == 1 && key == "version") {
      if (vfound) fail()
      vfound = 1
      if (at(st) != "\"") fail()
      vs = st
      ve = p - 1
    }
    ws()
    c = at(p)
    if (c == ",") { p++; continue }
    if (c == "}") { p++; dep--; return }
    fail()
  }
}

function parse_value(   c) {
  ws()
  c = at(p)
  if (c == "{") parse_object()
  else if (c == "[") parse_array()
  else if (c == "\"") parse_string()
  else if (c == "-" || isdig(c)) parse_number()
  else if (substr(s, p, 4) == "true") p += 4
  else if (substr(s, p, 5) == "false") p += 5
  else if (substr(s, p, 4) == "null") p += 4
  else fail()
}

BEGIN {
  s = ""
  while ((getline line) > 0) s = s line "\n"
  # Remove the "X\n" added by the wrapper (input is contents + "X").
  s = substr(s, 1, length(s) - 2)
  n = length(s)
  p = 1
  dep = 0
  vfound = 0
  vs = 0
  ve = 0
  ws()
  if (at(p) != "{") fail()
  parse_value()
  ws()
  if (p <= n) fail()
  if (!vfound) fail()
  out = substr(s, 1, vs - 1) "\"" ver "\"" substr(s, ve + 1)
  printf "%sX", out
  exit 0
}
AWKEOF
) || die "internal error"

ver_re='^[0-9]+(\.[0-9]+)*$'

if [ "$#" -ne 2 ]; then
  die "usage: $0 ROOT VERSION"
fi
root=$1
ver=$2

[[ $ver =~ $ver_re ]] || die "malformed version: $ver"
[ -d "$root" ] || die "not a directory: $root"

# Validate and compute new contents for both files before writing anything.
for name in app.json lib.json; do
  f="$root/$name"
  [ -f "$f" ] && [ ! -L "$f" ] && [ -r "$f" ] || die "not a readable regular file: $f"
  tr -d '\000' <"$f" | cmp -s - "$f" || die "NUL byte in $f"
  iconv -f UTF-8 -t UTF-8 <"$f" >/dev/null 2>&1 || die "invalid UTF-8 in $f"
  out=$({ cat -- "$f" && printf X; } | awk -v ver="$ver" "$AWK_PROG") \
    || die "invalid JSON or missing string version in $f"
  out=${out%X}
  case $name in
    app.json) app_out=$out ;;
    lib.json) lib_out=$out ;;
  esac
done

printf '%s' "$app_out" >"$root/app.json" || die "write failed: $root/app.json"
printf '%s' "$lib_out" >"$root/lib.json" || die "write failed: $root/lib.json"
exit 0

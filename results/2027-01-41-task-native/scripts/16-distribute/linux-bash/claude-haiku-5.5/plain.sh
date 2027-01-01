#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Copies bundle/'cover art.bin' and bundle/index.txt into ROOT/shelf when
# ROOT/release.json has publish=true and ROOT/approval.json has signed=true.
export LC_ALL=C

die() { printf '%s\n' "$*" >&2; exit 1; }

# Streaming JSON validator (strict RFC 8259 grammar). Prints the decoded
# top-level member value for `target` as true/false, or MISSING / NOTBOOL.
# Prints ERR and exits 1 on any syntax error or duplicate top-level key.
read -r -d '' JSON_PROG <<'AWK'
BEGIN {
  hx = "0123456789abcdef"
  esc["\""] = "\""; esc["\\"] = "\\"; esc["/"] = "/"
  esc["b"] = sprintf("%c", 8); esc["f"] = sprintf("%c", 12)
  esc["n"] = "\n"; esc["r"] = "\r"; esc["t"] = "\t"
}
{ s = s $0 "\n" }
function fail() { print "ERR"; exit 1 }
function skipws(  c) {
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") pos++
    else break
  }
}
function hexval(h,  i, d, v) {
  v = 0
  for (i = 1; i <= length(h); i++) {
    d = index(hx, tolower(substr(h, i, 1)))
    if (d == 0) fail()
    v = v * 16 + d - 1
  }
  return v
}
function parse_string(  out, c, e, code, h) {
  if (substr(s, pos, 1) != "\"") fail()
  pos++
  out = ""
  while (1) {
    if (pos > n) fail()
    c = substr(s, pos, 1)
    if (c == "\"") { pos++; break }
    if (c == "\\") {
      e = substr(s, pos + 1, 1)
      if (e == "u") {
        h = substr(s, pos + 2, 4)
        if (h !~ /^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$/) fail()
        code = hexval(h)
        if (code > 0 && code < 128) out = out sprintf("%c", code)
        else out = out "\003" h
        pos += 6
      } else if (e in esc) {
        out = out esc[e]; pos += 2
      } else fail()
    } else {
      if (c < " ") fail()
      out = out c; pos++
    }
  }
  return out
}
function parse_number(  r) {
  r = substr(s, pos)
  if (match(r, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) == 0) fail()
  pos += RLENGTH
}
function parse_array(  c) {
  pos++
  skipws()
  if (substr(s, pos, 1) == "]") { pos++; return }
  while (1) {
    parse_value()
    skipws()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "]") { pos++; return }
    fail()
  }
}
function parse_object(top,  k, c) {
  pos++
  skipws()
  if (substr(s, pos, 1) == "}") { pos++; return }
  while (1) {
    skipws()
    k = parse_string()
    skipws()
    if (substr(s, pos, 1) != ":") fail()
    pos++
    parse_value()
    if (top) {
      if (k in topseen) fail()
      topseen[k] = 1
      if (k == target) { gotT = 1; tType = lastType; tBool = lastBool }
    }
    skipws()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "}") { pos++; return }
    fail()
  }
}
function parse_value(  c) {
  skipws()
  if (pos > n) fail()
  c = substr(s, pos, 1)
  if (c == "{") { parse_object(0); lastType = "object"; return }
  if (c == "[") { parse_array(); lastType = "array"; return }
  if (c == "\"") { parse_string(); lastType = "string"; return }
  if (c == "-" || (c >= "0" && c <= "9")) { parse_number(); lastType = "number"; return }
  if (substr(s, pos, 4) == "true") { lastType = "bool"; lastBool = 1; pos += 4; return }
  if (substr(s, pos, 5) == "false") { lastType = "bool"; lastBool = 0; pos += 5; return }
  if (substr(s, pos, 4) == "null") { lastType = "null"; pos += 4; return }
  fail()
}
END {
  n = length(s); pos = 1
  skipws()
  if (substr(s, pos, 1) != "{") fail()
  parse_object(1)
  skipws()
  if (pos <= n) fail()
  if (!gotT) { print "MISSING"; exit 0 }
  if (tType != "bool") { print "NOTBOOL"; exit 0 }
  print (tBool ? "true" : "false")
}
AWK

json_get() {
  local out
  out=$(awk -v target="$2" "$JSON_PROG" "$1") || return 1
  printf '%s\n' "$out"
}

# ---- argument validation ----
[ $# -ge 1 ] || die "usage: solution.sh ROOT [ARGS...]"
ROOT=$1
[ -n "$ROOT" ] || die "empty ROOT"
[ -d "$ROOT" ] && [ ! -L "$ROOT" ] || die "ROOT is not a plain directory"

RELEASE="$ROOT/release.json"
[ -f "$RELEASE" ] && [ ! -L "$RELEASE" ] || die "release.json missing or not a regular file"
pub=$(json_get "$RELEASE" publish) || die "release.json is invalid JSON"
case $pub in
  true) ;;
  false) exit 0 ;;
  *) die "release.json: publish is missing or not boolean" ;;
esac

APPROVAL="$ROOT/approval.json"
[ -f "$APPROVAL" ] && [ ! -L "$APPROVAL" ] || die "approval.json missing or not a regular file"
sig=$(json_get "$APPROVAL" signed) || die "approval.json is invalid JSON"
[ "$sig" = true ] || die "approval.json: signed is not true"

BUNDLE="$ROOT/bundle"
SHELF="$ROOT/shelf"
[ -d "$BUNDLE" ] && [ ! -L "$BUNDLE" ] || die "bundle is not a plain directory"
[ -d "$SHELF" ] && [ ! -L "$SHELF" ] || die "shelf is not a plain directory"

names=('cover art.bin' 'index.txt')
for nm in "${names[@]}"; do
  [ -f "$BUNDLE/$nm" ] && [ ! -L "$BUNDLE/$nm" ] || die "source missing: $nm"
  if [ -e "$SHELF/$nm" ] || [ -L "$SHELF/$nm" ]; then
    die "target already exists: $nm"
  fi
done

# ---- copy with rollback ----
created=()
rollback() {
  local f
  for f in "${created[@]}"; do rm -f -- "$f"; done
  created=()
}
trap 'rollback; exit 1' INT TERM HUP

for nm in "${names[@]}"; do
  dst="$SHELF/$nm"
  created+=("$dst")
  if ! ( set -C; cat -- "$BUNDLE/$nm" > "$dst" ); then
    rollback
    die "copy failed: $nm"
  fi
done

for nm in "${names[@]}"; do
  if ! cmp -s -- "$BUNDLE/$nm" "$SHELF/$nm"; then
    rollback
    die "verification failed: $nm"
  fi
done

trap - INT TERM HUP
exit 0

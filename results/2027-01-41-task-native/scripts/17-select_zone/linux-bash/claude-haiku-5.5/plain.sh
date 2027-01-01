#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Reads "profile" from ROOT/context.json. For home/away, sets the existing
# string network.zone in ROOT/client.json to local/edge, changing only the
# bytes of that string literal. "hold" succeeds without touching client.json.
export LC_ALL=C

die() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

check_reg() {
  [ -f "$1" ] && [ ! -L "$1" ] || die "missing or non-regular file: $1"
}

# Strict JSON validator/extractor implemented in awk.
# Prints: "OK <found> <type> <startbyte> <endbyte> <sanitized-value>" or "ERR ...".
# path is a slash-separated key path; the value at that path is reported.
read -r -d '' AWK_PROG <<'AWK'
function die(m) { print "ERR " m; exit 1 }
function peek() { return substr(s, i, 1) }
function skipws() {
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == " " || c == "\t" || c == "\r" || c == "\n") i++
    else break
  }
}
function hexval(c,   p) {
  if (c == "") return -1
  p = index("0123456789abcdef", tolower(c))
  return p - 1
}
# Decodes a string at i into SV; sets ST (opening quote) and EN (closing quote).
function parse_string(   c, e, code, k, h, out) {
  if (peek() != "\"") die("string expected at " i)
  ST = i
  i++
  out = ""
  while (1) {
    if (i > n) die("unterminated string")
    c = substr(s, i, 1)
    if (c == "\"") { i++; break }
    if (index(CTRL, c) > 0) die("control character in string")
    if (c == "\\") {
      e = substr(s, i + 1, 1)
      if (e == "") die("bad escape")
      if (e == "u") {
        code = 0
        for (k = 2; k <= 5; k++) {
          h = hexval(substr(s, i + k, 1))
          if (h < 0) die("bad unicode escape")
          code = code * 16 + h
        }
        i += 6
        if (code > 0 && code < 128) out = out sprintf("%c", code)
        else out = out "\177"
        continue
      }
      if (index("\"\\/bfnrt", e) == 0) die("bad escape")
      if (e == "\"" || e == "\\" || e == "/") out = out e
      else out = out "?"
      i += 2
      continue
    }
    out = out c
    i++
  }
  SV = out
  EN = i - 1
}
function parse_number(   c) {
  if (peek() == "-") i++
  c = peek()
  if (c == "0") i++
  else if (c ~ /[1-9]/) { while (peek() ~ /[0-9]/) i++ }
  else die("bad number at " i)
  if (peek() == ".") {
    i++
    if (!(peek() ~ /[0-9]/)) die("bad fraction")
    while (peek() ~ /[0-9]/) i++
  }
  if (peek() == "e" || peek() == "E") {
    i++
    if (peek() == "+" || peek() == "-") i++
    if (!(peek() ~ /[0-9]/)) die("bad exponent")
    while (peek() ~ /[0-9]/) i++
  }
}
function parse_array(d,   t) {
  i++
  skipws()
  if (peek() == "]") { i++; return "A" }
  while (1) {
    t = parse_value(d + 1, 0)
    skipws()
    c = peek()
    if (c == ",") { i++; skipws(); continue }
    if (c == "]") { i++; return "A" }
    die("bad array at " i)
  }
}
function parse_object(d, on,   my, K, childon, t, c) {
  i++
  my = ++objid
  skipws()
  if (peek() == "}") { i++; return "O" }
  while (1) {
    skipws()
    if (peek() != "\"") die("key expected at " i)
    parse_string()
    K = SV
    if ((my SUBSEP K) in seen) die("duplicate key")
    seen[my SUBSEP K] = 1
    skipws()
    if (peek() != ":") die("colon expected at " i)
    i++
    skipws()
    childon = (on && d < pathn && K == P[d + 1])
    t = parse_value(d + 1, childon)
    if (childon && d + 1 == pathn) {
      found = 1; ftype = t; fs = ST; fe = EN; fval = SV
    }
    skipws()
    c = peek()
    if (c == ",") { i++; continue }
    if (c == "}") { i++; return "O" }
    die("bad object at " i)
  }
}
function parse_value(d, on,   c) {
  skipws()
  if (i > n) die("unexpected end")
  c = peek()
  if (c == "{") return parse_object(d, on)
  if (c == "[") return parse_array(d)
  if (c == "\"") { parse_string(); return "S" }
  if (c == "-" || c ~ /[0-9]/) { parse_number(); return "N" }
  if (substr(s, i, 4) == "true") { i += 4; return "L" }
  if (substr(s, i, 5) == "false") { i += 5; return "L" }
  if (substr(s, i, 4) == "null") { i += 4; return "L" }
  die("bad value at " i)
}
BEGIN {
  for (k = 1; k < 32; k++) CTRL = CTRL sprintf("%c", k)
  pathn = split(path, P, "/")
  objid = 0
  found = 0; ftype = "-"; fs = 0; fe = 0; fval = ""
  s = ""
}
{ s = s $0 "\n" }
END {
  n = length(s)
  i = 1
  if (n == 0) die("empty input")
  skipws()
  if (peek() != "{") die("root is not an object")
  parse_value(0, 1)
  skipws()
  if (i <= n) die("trailing data")
  gsub(/[^A-Za-z]/, "?", fval)
  if (fval == "") fval = "-"
  print "OK", found, ftype, fs, fe, fval
}
AWK

# parse_json FILE PATH -> sets PR_FOUND PR_TYPE PR_START PR_END PR_VAL
parse_json() {
  local file=$1 path=$2 out tag found type fs fe val
  tr -d '\000' < "$file" | cmp -s - "$file" || return 1
  iconv -f UTF-8 -t UTF-8 < "$file" >/dev/null 2>&1 || return 1
  out=$(awk -v path="$path" "$AWK_PROG" < "$file") || return 1
  IFS=' ' read -r tag found type fs fe val <<<"$out"
  [ "$tag" = OK ] || return 1
  PR_FOUND=$found
  PR_TYPE=$type
  PR_START=$fs
  PR_END=$fe
  PR_VAL=$val
  return 0
}

main() {
  local root ctx client profile target tmp
  [ "$#" -ge 1 ] || die "usage: solution.sh ROOT"
  root=$1
  [ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a real directory"

  ctx=$root/context.json
  check_reg "$ctx"
  parse_json "$ctx" profile || die "invalid context.json"
  [ "$PR_FOUND" = 1 ] && [ "$PR_TYPE" = S ] || die "profile missing or not a string"
  profile=$PR_VAL
  case $profile in
    hold) exit 0 ;;
    home) target=local ;;
    away) target=edge ;;
    *) die "unsupported profile" ;;
  esac

  client=$root/client.json
  check_reg "$client"
  parse_json "$client" network/zone || die "invalid client.json"
  [ "$PR_FOUND" = 1 ] && [ "$PR_TYPE" = S ] || die "network.zone missing or not a string"
  [ "$PR_VAL" = "$target" ] && exit 0
  local fs=$PR_START fe=$PR_END

  tmp=$(mktemp "$root/.client.json.XXXXXX") || die "cannot create temporary file"
  trap 'rm -f -- "$tmp"' EXIT
  {
    head -c "$((fs - 1))" < "$client" &&
    printf '"%s"' "$target" &&
    tail -c "+$((fe + 1))" < "$client"
  } > "$tmp" || die "cannot build updated content"

  parse_json "$tmp" network/zone || die "updated content is invalid"
  [ "$PR_FOUND" = 1 ] && [ "$PR_TYPE" = S ] && [ "$PR_VAL" = "$target" ] \
    || die "updated content verification failed"

  cat -- "$tmp" > "$client" || die "cannot write client.json"
  exit 0
}

main "$@"

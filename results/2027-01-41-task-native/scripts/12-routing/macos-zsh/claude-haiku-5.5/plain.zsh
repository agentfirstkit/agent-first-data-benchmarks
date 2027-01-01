#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Refreshes ROOT/routes.json from the selected primary/backup directory.
emulate -L zsh
export LC_ALL=C

typeset -gA JT JV
REPLY=""

die() { print -r -- "solution.zsh: $*" >&2; exit 1 }

# Strict-ish JSON object parser (awk). Prints one line per top-level member:
#   m <key-hex> <type> <value-hex-or->
# type: s string, t true, f false, n null, o other. Strings are hex of UTF-8 bytes.
read -r -d '' PARSE <<'AWK'
BEGIN {
  for (k = 1; k < 256; k++) ord[sprintf("%c", k)] = k
  EM["\""] = "22"; EM["\\"] = "5c"; EM["/"] = "2f"
  EM["b"] = "08"; EM["f"] = "0c"; EM["n"] = "0a"; EM["r"] = "0d"; EM["t"] = "09"
  HX = "0123456789abcdef"
  P = 1
}
{ s = s $0 "\n" }
function fail(m) { print m > "/dev/stderr"; exit 1 }
function ws() { while (P <= length(s) && index(" \t\r\n", substr(s, P, 1)) > 0) P++ }
function hex4(t,   i, v, d) {
  if (length(t) != 4) return -1
  v = 0
  for (i = 1; i <= 4; i++) {
    d = index(HX, tolower(substr(t, i, 1))) - 1
    if (d < 0) return -1
    v = v * 16 + d
  }
  return v
}
function enc(cp) {
  if (cp < 128) return sprintf("%02x", cp)
  if (cp < 2048) return sprintf("%02x%02x", 192 + int(cp / 64), 128 + cp % 64)
  if (cp < 65536) return sprintf("%02x%02x%02x", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
  return sprintf("%02x%02x%02x%02x", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}
function dstr(   out, c, e, cp, lo) {
  out = ""
  P++
  while (1) {
    if (P > length(s)) fail("unterminated string")
    c = substr(s, P, 1)
    if (c == "\"") { P++; return out }
    if (c == "\\") {
      e = substr(s, P + 1, 1)
      if (e in EM) { out = out EM[e]; P += 2 }
      else if (e == "u") {
        cp = hex4(substr(s, P + 2, 4))
        if (cp < 0) fail("bad escape")
        P += 6
        if (cp >= 55296 && cp <= 56319) {
          if (substr(s, P, 2) != "\\u") fail("lone surrogate")
          lo = hex4(substr(s, P + 2, 4))
          if (lo < 56320 || lo > 57343) fail("lone surrogate")
          cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
          P += 6
        } else if (cp >= 56320 && cp <= 57343) fail("lone surrogate")
        if (cp == 0) fail("NUL not allowed")
        out = out enc(cp)
      } else fail("bad escape")
    } else {
      if (ord[c] < 32) fail("control character in string")
      out = out sprintf("%02x", ord[c])
      P++
    }
  }
}
function val(   c, t) {
  ws()
  if (P > length(s)) fail("unexpected end")
  c = substr(s, P, 1)
  if (c == "\"") { VT = "s"; VV = dstr(); return }
  if (c == "{") { obj(0); VT = "o"; VV = "-"; return }
  if (c == "[") { arr(); VT = "o"; VV = "-"; return }
  if (substr(s, P, 4) == "true") { P += 4; VT = "t"; VV = "-"; return }
  if (substr(s, P, 5) == "false") { P += 5; VT = "f"; VV = "-"; return }
  if (substr(s, P, 4) == "null") { P += 4; VT = "n"; VV = "-"; return }
  t = substr(s, P)
  if (match(t, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][-+]?[0-9]+)?/)) { P += RLENGTH; VT = "o"; VV = "-"; return }
  fail("bad value")
}
function arr(   c) {
  P++
  ws()
  if (substr(s, P, 1) == "]") { P++; return }
  while (1) {
    val()
    ws()
    c = substr(s, P, 1)
    if (c == ",") { P++; continue }
    if (c == "]") { P++; return }
    fail("expected , or ]")
  }
}
function obj(top,   k, c) {
  P++
  ws()
  if (substr(s, P, 1) == "}") { P++; return }
  while (1) {
    ws()
    if (substr(s, P, 1) != "\"") fail("expected key")
    k = dstr()
    ws()
    if (substr(s, P, 1) != ":") fail("expected colon")
    P++
    val()
    if (top) print "m " (k == "" ? "-" : k) " " VT " " VV
    ws()
    c = substr(s, P, 1)
    if (c == ",") { P++; continue }
    if (c == "}") { P++; return }
    fail("expected , or }")
  }
}
END {
  ws()
  if (substr(s, P, 1) != "{") fail("top-level must be an object")
  obj(1)
  ws()
  if (P <= length(s)) fail("trailing data")
}
AWK

# hx STRING -> REPLY = hex of bytes
hx() {
  local str=$1 i h out=""
  for (( i = 1; i <= ${#str}; i++ )); do
    printf -v h '%02x' "'${str[i]}"
    out+=$h
  done
  REPLY=$out
}

# readjson PATH : fills JT (type) and JV (value) keyed by key-hex
readjson() {
  local jf=$1 out line
  local -a parts
  JT=(); JV=()
  [[ -f $jf && ! -L $jf ]] || return 1
  out=$(awk "$PARSE" "$jf") || return 1
  for line in "${(@f)out}"; do
    [[ -n $line ]] || continue
    parts=(${(s: :)line})
    JT[$parts[2]]=$parts[3]
    JV[$parts[2]]=$parts[4]
  done
  return 0
}

# boolfield NAME : REPLY = t|f for boolean member NAME
boolfield() {
  local k
  hx "$1"; k=$REPLY
  case ${JT[$k]-} in
    t) REPLY=t; return 0 ;;
    f) REPLY=f; return 0 ;;
  esac
  return 1
}

# strfield NAME : REPLY = hex of nonempty string member NAME
strfield() {
  local k
  hx "$1"; k=$REPLY
  [[ ${JT[$k]-} == s && -n ${JV[$k]-} ]] || return 1
  REPLY=${JV[$k]}
  return 0
}

(( $# == 1 )) || die "usage: solution.zsh ROOT"
root=$1
[[ -n $root ]] || die "empty ROOT"
[[ $root == /* ]] || root=./$root
[[ -d $root && ! -L $root ]] || die "ROOT is not a directory"

readjson "$root/policy.json" || die "policy.json missing or malformed"
boolfield enabled || die "enabled missing or not a boolean"
[[ $REPLY == f ]] && exit 0

readjson "$root/primary.json" || die "primary.json missing or malformed"
boolfield healthy || die "primary healthy missing or not a boolean"
if [[ $REPLY == t ]]; then
  sel=primary
else
  readjson "$root/backup.json" || die "backup.json missing or malformed"
  boolfield healthy || die "backup healthy missing or not a boolean"
  [[ $REPLY == t ]] || die "neither source is healthy"
  sel=backup
fi

dir=$root/$sel
[[ -d $dir && ! -L $dir ]] || die "$sel directory missing"
files=("$dir"/*.json(DN.))

names=()
for f in "${files[@]}"; do
  readjson "$f" || die "invalid JSON file: $f"
  boolfield live || die "live missing or not a boolean in $f"
  live=$REPLY
  strfield name || die "name missing or empty in $f"
  [[ $live == t ]] && names+=("$REPLY")
done

sorted=(${(ou)names})
parts=()
for h in "${sorted[@]}"; do
  s=""
  for (( i = 1; i <= ${#h}; i += 2 )); do
    b=${h[i,i+1]}
    code=$(( 16#$b ))
    case $code in
      34) s+='\"' ;;
      92) s+='\\' ;;
      8)  s+='\b' ;;
      12) s+='\f' ;;
      10) s+='\n' ;;
      13) s+='\r' ;;
      9)  s+='\t' ;;
      *)
        if (( code < 32 )); then
          printf -v c '\\u%04x' "$code"
        else
          printf -v c '\\x%s' "$b"
          c=$(printf "$c")
        fi
        s+=$c ;;
    esac
  done
  parts+=("\"$s\"")
done
json="[${(j:,:)parts}]"

dest=$root/routes.json
[[ ! -d $dest ]] || die "routes.json is a directory"
tmp=$root/.routes.json.tmp.$$
[[ ! -e $tmp && ! -L $tmp ]] || die "temporary path already exists"
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 1' INT TERM HUP
print -r -- "$json" > "$tmp" || die "cannot write temporary file"
mv -f -- "$tmp" "$dest" || die "cannot replace routes.json"
exit 0

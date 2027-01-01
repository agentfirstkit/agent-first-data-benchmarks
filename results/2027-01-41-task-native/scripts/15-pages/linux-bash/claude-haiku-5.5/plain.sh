#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads ROOT/feed.jsonl (protocol-v1 JSON Lines), validates it strictly and
# writes the sorted distinct active row names to ROOT/names.json.

LC_ALL=C
export LC_ALL

tmp=
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

fail() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

# Stage 1: strict per-line JSON parser + protocol validator (mawk).
# Prints one hex-encoded (UTF-8 bytes) record per distinct active name.
read -r -d '' PARSE_PROG <<'AWKEOF'
function die(m) {
  FAILED = 1
  print "feed error: " m " (line " NR ")" > "/dev/stderr"
  exit 3
}
function hexlit(s,   i, r) {
  r = ""
  for (i = 1; i <= length(s); i++) r = r sprintf("%02x", ORD[substr(s, i, 1)])
  return r
}
function has(id, k) { return ((id SUBSEP k) in KV) }
function ws() {
  while (P <= N) {
    c = substr(S, P, 1)
    if (c == " " || c == "\t" || c == "\r") P++
    else break
  }
}
function newnode(t) { NODE++; TY[NODE] = t; return NODE }
function addcp(cp) {
  if (cp < 128) ACC = ACC sprintf("%02x", cp)
  else if (cp < 2048) ACC = ACC sprintf("%02x%02x", 192 + int(cp / 64), 128 + cp % 64)
  else if (cp < 65536) ACC = ACC sprintf("%02x%02x%02x", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
  else ACC = ACC sprintf("%02x%02x%02x%02x", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}
function hex4(p,   t, v, i) {
  t = substr(S, p, 4)
  if (length(t) != 4 || t !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) return -1
  v = 0
  for (i = 1; i <= 4; i++) v = v * 16 + index("0123456789abcdef", tolower(substr(t, i, 1))) - 1
  return v
}
function asciihex(h,   j) {
  for (j = 1; j <= length(h); j += 2)
    if (substr(h, j, 1) >= "8") return 0
  return 1
}
# Returns decoded string as hex of its UTF-8 bytes. P is at opening quote.
function parse_string(   c, b, cp, lo, need, lo2, hi2, k, cb, clo, chi, c2) {
  ACC = ""
  P++
  while (1) {
    if (P > N) die("unterminated string")
    c = substr(S, P, 1)
    if (c == "\"") { P++; break }
    if (c == "\\") {
      c2 = substr(S, P + 1, 1)
      P += 2
      if (c2 == "\"") ACC = ACC "22"
      else if (c2 == "\\") ACC = ACC "5c"
      else if (c2 == "/") ACC = ACC "2f"
      else if (c2 == "b") ACC = ACC "08"
      else if (c2 == "f") ACC = ACC "0c"
      else if (c2 == "n") ACC = ACC "0a"
      else if (c2 == "r") ACC = ACC "0d"
      else if (c2 == "t") ACC = ACC "09"
      else if (c2 == "u") {
        cp = hex4(P)
        if (cp < 0) die("bad unicode escape")
        P += 4
        if (cp >= 55296 && cp <= 56319) {
          if (substr(S, P, 2) != "\\u") die("lone surrogate")
          lo = hex4(P + 2)
          if (lo < 56320 || lo > 57343) die("lone surrogate")
          P += 6
          cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
        } else if (cp >= 56320 && cp <= 57343) die("lone surrogate")
        addcp(cp)
      } else die("bad escape")
      continue
    }
    b = ORD[c]
    if (b < 32) die("control character in string")
    if (b < 128) { ACC = ACC sprintf("%02x", b); P++; continue }
    # strict UTF-8 validation of a raw multibyte sequence
    if (b >= 194 && b <= 223) { need = 1; lo2 = 128; hi2 = 191 }
    else if (b == 224) { need = 2; lo2 = 160; hi2 = 191 }
    else if ((b >= 225 && b <= 236) || b == 238 || b == 239) { need = 2; lo2 = 128; hi2 = 191 }
    else if (b == 237) { need = 2; lo2 = 128; hi2 = 159 }
    else if (b == 240) { need = 3; lo2 = 144; hi2 = 191 }
    else if (b >= 241 && b <= 243) { need = 3; lo2 = 128; hi2 = 191 }
    else if (b == 244) { need = 3; lo2 = 128; hi2 = 143 }
    else die("invalid UTF-8")
    ACC = ACC sprintf("%02x", b)
    for (k = 1; k <= need; k++) {
      cb = ORD[substr(S, P + k, 1)]
      clo = (k == 1) ? lo2 : 128
      chi = (k == 1) ? hi2 : 191
      if (cb < clo || cb > chi) die("invalid UTF-8")
      ACC = ACC sprintf("%02x", cb)
    }
    P += need + 1
  }
  return ACC
}
function parse_number(   rest) {
  rest = substr(S, P)
  if (match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][-+]?[0-9]+)?/) != 1) die("bad number")
  P += RLENGTH
}
function parse_object(   id, key, child, n, c) {
  id = newnode("o")
  NK[id] = 0
  P++
  ws()
  if (substr(S, P, 1) == "}") { P++; return id }
  while (1) {
    ws()
    if (substr(S, P, 1) != "\"") die("expected key")
    key = parse_string()
    if (!asciihex(key)) die("non-ASCII key")
    ws()
    if (substr(S, P, 1) != ":") die("expected colon")
    P++
    child = parse_value()
    if (has(id, key)) die("duplicate key")
    KV[id SUBSEP key] = child
    n = ++NK[id]
    KEYL[id SUBSEP n] = key
    ws()
    c = substr(S, P, 1)
    if (c == ",") { P++; continue }
    if (c == "}") { P++; return id }
    die("expected , or }")
  }
}
function parse_array(   id, n, child, c) {
  id = newnode("a")
  NE[id] = 0
  P++
  ws()
  if (substr(S, P, 1) == "]") { P++; return id }
  while (1) {
    child = parse_value()
    n = ++NE[id]
    EL[id SUBSEP n] = child
    ws()
    c = substr(S, P, 1)
    if (c == ",") { P++; continue }
    if (c == "]") { P++; return id }
    die("expected , or ]")
  }
}
function parse_value(   c, id) {
  ws()
  if (P > N) die("unexpected end of line")
  c = substr(S, P, 1)
  if (c == "{") return parse_object()
  if (c == "[") return parse_array()
  if (c == "\"") { id = newnode("s"); SV[id] = parse_string(); return id }
  if (substr(S, P, 4) == "true") { P += 4; return newnode("t") }
  if (substr(S, P, 5) == "false") { P += 5; return newnode("f") }
  if (substr(S, P, 4) == "null") { P += 4; return newnode("z") }
  if (c == "-" || (c >= "0" && c <= "9")) { parse_number(); return newnode("n") }
  die("unexpected character")
}
BEGIN {
  for (i = 0; i < 256; i++) ORD[sprintf("%c", i)] = i
  NODE = 0; RES = 0; AFTER = 0; FAILED = 0
  H_KIND = hexlit("kind")
  H_RESULT = hexlit("result")
  H_FINAL = hexlit("final")
  H_ROWS = hexlit("rows")
  H_ACTIVE = hexlit("active")
  H_NAME = hexlit("name")
  KN["log"] = hexlit("log"); KN["progress"] = hexlit("progress")
  KN["data"] = hexlit("data"); KN["result"] = hexlit("result")
  KN["error"] = hexlit("error")
}
{
  if (AFTER) die("content after final result")
  S = $0; N = length(S); P = 1
  root = parse_value()
  ws()
  if (P <= N) die("trailing characters")
  if (TY[root] != "o") die("line is not an object")
  if (NK[root] != 2) die("line must have exactly kind and payload")
  if (!has(root, H_KIND)) die("missing kind")
  kid = KV[root SUBSEP H_KIND]
  if (TY[kid] != "s") die("kind is not a string")
  kh = SV[kid]
  kn = ""
  for (k in KN) if (KN[k] == kh) kn = k
  if (kn == "") die("unknown kind")
  if (!has(root, KN[kn])) die("missing payload for kind")
  pid = KV[root SUBSEP KN[kn]]
  if (TY[pid] != "o") die("payload is not an object")
  if (kn == "error") die("error record present")
  if (kn == "result") {
    if (RES > 0) die("more than one result")
    RES = 1
    AFTER = 1
    if (has(pid, H_FINAL)) {
      fid = KV[pid SUBSEP H_FINAL]
      if (TY[fid] != "t") die("final is not true")
    }
  } else if (kn == "data") {
    rows = has(pid, H_ROWS) ? KV[pid SUBSEP H_ROWS] : 0
    if (!rows || TY[rows] != "a") die("data.rows must be an array")
    for (i = 1; i <= NE[rows]; i++) {
      row = EL[rows SUBSEP i]
      if (TY[row] != "o") die("row is not an object")
      if (!has(row, H_ACTIVE)) die("row without active")
      aid = KV[row SUBSEP H_ACTIVE]
      if (TY[aid] != "t" && TY[aid] != "f") die("active is not boolean")
      if (!has(row, H_NAME)) die("row without name")
      nid = KV[row SUBSEP H_NAME]
      if (TY[nid] != "s") die("name is not a string")
      if (length(SV[nid]) == 0) die("empty name")
      if (TY[aid] == "t" && !(SV[nid] in SEEN)) {
        SEEN[SV[nid]] = 1
        print SV[nid]
      }
    }
  }
}
END {
  if (FAILED) exit 3
  if (RES != 1) { print "feed error: need exactly one final result" > "/dev/stderr"; exit 3 }
}
AWKEOF

# Stage 2: hex records (sorted) -> JSON array of strings.
read -r -d '' EMIT_PROG <<'AWKEOF'
BEGIN { HEXD = "0123456789abcdef"; out = "["; n = 0 }
{
  s = "\""
  for (i = 1; i + 1 <= length($0); i += 2) {
    b = (index(HEXD, substr($0, i, 1)) - 1) * 16 + index(HEXD, substr($0, i + 1, 1)) - 1
    if (b == 34) s = s "\\\""
    else if (b == 92) s = s "\\\\"
    else if (b < 32) s = s sprintf("\\u%04x", b)
    else s = s sprintf("%c", b)
  }
  s = s "\""
  out = out (n++ ? "," : "") s
}
END { printf "%s]\n", out }
AWKEOF

[ $# -ge 1 ] || fail "usage: $0 ROOT [ARGS...]"
root=$1
case $root in
  /*) ;;
  *) root=./$root ;;
esac

[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory"
feed=$root/feed.jsonl
out=$root/names.json
[ -f "$feed" ] && [ ! -L "$feed" ] && [ -r "$feed" ] || fail "feed.jsonl missing or not a readable regular file"
if [ -e "$out" ] || [ -L "$out" ]; then
  [ -f "$out" ] && [ ! -L "$out" ] || fail "names.json is not a regular file"
fi

# Reject NUL bytes anywhere in the feed.
LC_ALL=C tr -d '\000' < "$feed" | cmp -s -- - "$feed" || fail "feed.jsonl contains NUL bytes"

hexnames=$(awk "$PARSE_PROG" "$feed") || fail "invalid feed.jsonl"

if [ -n "$hexnames" ]; then
  sorted=$(printf '%s\n' "$hexnames" | sort) || fail "sort failed"
  json=$(printf '%s\n' "$sorted" | awk "$EMIT_PROG") || fail "encoding failed"
else
  json='[]'
fi

tmp=$(mktemp -- "$root/.names.json.XXXXXX") || fail "cannot create temporary file"
printf '%s\n' "$json" > "$tmp" || fail "cannot write temporary file"
chmod 644 -- "$tmp" || fail "cannot chmod temporary file"
mv -f -- "$tmp" "$out" || fail "cannot replace names.json"
tmp=
exit 0

#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Reads ROOT/in/*.json (regular files, no recursion, dotfiles included),
# validates each report strictly, and writes ROOT/result.json containing the
# ids with ok == true, sorted by code point (ordinal), duplicates kept.
export LC_ALL=C
set -o pipefail
shopt -s dotglob nullglob

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

tmp=""
cleanup() {
  if [[ -n $tmp ]]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT

[[ $# -ge 1 ]] || die "usage: solution.sh ROOT"
root=$1
[[ -n $root ]] || die "empty ROOT"
case $root in
  /*) ;;
  *) root=./$root ;;
esac
[[ -d $root ]] || die "ROOT is not a directory"
indir=$root/in
[[ -d $indir ]] || die "missing input directory: in/"

# Strict JSON validator/decoder. Prints "<codepoint-key>\t<json-string>" for
# each report whose ok is true; prints nothing otherwise; exits 1 if invalid.
read -r -d '' AWK_PROG <<'AWKEOF'
function ws() {
  while (pos <= n) {
    c = substr(s, pos, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") pos++
    else break
  }
}
function hexval(h,   i, v, d) {
  v = 0
  for (i = 1; i <= length(h); i++) {
    d = index("0123456789abcdef", tolower(substr(h, i, 1)))
    if (d == 0) return -1
    v = v * 16 + d - 1
  }
  return v
}
function ishex4(h) {
  return (length(h) == 4 && h ~ /^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$/)
}
# Parses a string at pos; sets str to its code point key (7 digits per code point).
function pstr(   c, o, e, cp, b, L, k, cb, h, h2, lo) {
  if (substr(s, pos, 1) != "\"") return 0
  pos++
  o = ""
  while (1) {
    if (pos > n) return 0
    c = substr(s, pos, 1)
    if (c == "\"") { pos++; str = o; return 1 }
    b = ord[c] + 0
    if (c == "\\") {
      e = substr(s, pos + 1, 1)
      if (e == "\"") cp = 34
      else if (e == "\\") cp = 92
      else if (e == "/") cp = 47
      else if (e == "b") cp = 8
      else if (e == "f") cp = 12
      else if (e == "n") cp = 10
      else if (e == "r") cp = 13
      else if (e == "t") cp = 9
      else if (e == "u") {
        h = substr(s, pos + 2, 4)
        if (!ishex4(h)) return 0
        cp = hexval(h)
        pos += 6
        if (cp >= 55296 && cp <= 56319) {
          if (substr(s, pos, 2) != "\\u") return 0
          h2 = substr(s, pos + 2, 4)
          if (!ishex4(h2)) return 0
          lo = hexval(h2)
          if (lo < 56320 || lo > 57343) return 0
          cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
          pos += 6
        } else if (cp >= 56320 && cp <= 57343) {
          return 0
        }
        o = o sprintf("%07d", cp)
        continue
      }
      else return 0
      pos += 2
      o = o sprintf("%07d", cp)
      continue
    }
    if (b < 32 && b >= 0) return 0
    if (b == 0) return 0
    if (b < 128) {
      o = o sprintf("%07d", b)
      pos++
      continue
    }
    if (b >= 194 && b <= 223) L = 2
    else if (b >= 224 && b <= 239) L = 3
    else if (b >= 240 && b <= 244) L = 4
    else return 0
    cp = b - (L == 2 ? 192 : (L == 3 ? 224 : 240))
    for (k = 1; k < L; k++) {
      cb = ord[substr(s, pos + k, 1)] + 0
      if (cb < 128 || cb > 191) return 0
      cp = cp * 64 + (cb - 128)
    }
    if (L == 3 && (cp < 2048 || (cp >= 55296 && cp <= 57343))) return 0
    if (L == 4 && (cp < 65536 || cp > 1114111)) return 0
    o = o sprintf("%07d", cp)
    pos += L
  }
}
function pnum(   rest) {
  rest = substr(s, pos)
  if (match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) {
    if (RLENGTH <= 0) return 0
    pos += RLENGTH
    return 1
  }
  return 0
}
# Parses a value at pos; sets vt (type: s,b,n,o,a,x) and vs / vb.
function pval(   c) {
  c = substr(s, pos, 1)
  if (c == "{") { if (!pobj()) return 0; vt = "o"; return 1 }
  if (c == "[") { if (!parr()) return 0; vt = "a"; return 1 }
  if (c == "\"") { if (!pstr()) return 0; vt = "s"; vs = str; return 1 }
  if (substr(s, pos, 4) == "true") { pos += 4; vt = "b"; vb = 1; return 1 }
  if (substr(s, pos, 5) == "false") { pos += 5; vt = "b"; vb = 0; return 1 }
  if (substr(s, pos, 4) == "null") { pos += 4; vt = "n"; return 1 }
  if (pnum()) { vt = "x"; return 1 }
  return 0
}
function parr(   c) {
  if (substr(s, pos, 1) != "[") return 0
  pos++
  ws()
  if (substr(s, pos, 1) == "]") { pos++; return 1 }
  while (1) {
    ws()
    if (!pval()) return 0
    ws()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "]") { pos++; return 1 }
    return 0
  }
}
function pobj(   myid, k, c, hasid_here) {
  if (substr(s, pos, 1) != "{") return 0
  pos++
  myid = ++objc
  ws()
  if (substr(s, pos, 1) == "}") { pos++; return 1 }
  while (1) {
    ws()
    if (!pstr()) return 0
    k = str
    if ((myid, k) in seen) return 0
    seen[myid, k] = 1
    ws()
    if (substr(s, pos, 1) != ":") return 0
    pos++
    ws()
    if (!pval()) return 0
    if (myid == 1) {
      if (k == KID) {
        if (vt != "s" || vs == "") return 0
        idkey = vs
        hasid = 1
      } else if (k == KOK) {
        if (vt != "b") return 0
        okv = vb
        hasok = 1
      }
    }
    ws()
    c = substr(s, pos, 1)
    if (c == ",") { pos++; continue }
    if (c == "}") { pos++; return 1 }
    return 0
  }
}
function hex4(v) { return sprintf("%04x", v) }
function tojson(k,   out, i, cp, v) {
  out = ""
  for (i = 1; i <= length(k); i += 7) {
    cp = substr(k, i, 7) + 0
    if (cp == 34) out = out "\\\""
    else if (cp == 92) out = out "\\\\"
    else if (cp >= 32 && cp < 127) out = out chr[cp]
    else if (cp == 8) out = out "\\b"
    else if (cp == 9) out = out "\\t"
    else if (cp == 10) out = out "\\n"
    else if (cp == 12) out = out "\\f"
    else if (cp == 13) out = out "\\r"
    else if (cp < 65536) out = out "\\u" hex4(cp)
    else {
      v = cp - 65536
      out = out "\\u" hex4(55296 + int(v / 1024)) "\\u" hex4(56320 + v % 1024)
    }
  }
  return "\"" out "\""
}
BEGIN {
  for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i
  for (i = 32; i < 127; i++) chr[i] = sprintf("%c", i)
  KID = sprintf("%07d", 105) sprintf("%07d", 100)
  KOK = sprintf("%07d", 111) sprintf("%07d", 107)
  s = ""
  objc = 0
  hasid = 0
  hasok = 0
  okv = 0
}
{ s = s $0 "\n" }
END {
  n = length(s)
  pos = 1
  ws()
  if (!pobj()) { print "invalid JSON or not an object" > "/dev/stderr"; exit 1 }
  ws()
  if (pos <= n) { print "trailing data" > "/dev/stderr"; exit 1 }
  if (!hasid) { print "missing id" > "/dev/stderr"; exit 1 }
  if (!hasok) { print "missing ok" > "/dev/stderr"; exit 1 }
  if (okv == 1) printf "%s\t%s\n", idkey, tojson(idkey)
}
AWKEOF
[[ -n $AWK_PROG ]] || die "internal: awk program missing"

lines=""
for f in "$indir"/*.json; do
  [[ -L $f ]] && die "link not allowed: $f"
  [[ -f $f ]] || continue
  [[ -r $f ]] || die "unreadable: $f"
  out=$(awk "$AWK_PROG" "$f") || die "invalid report: $f"
  if [[ -n $out ]]; then
    lines+=$out$'\n'
  fi
done

json=$(printf '%s' "$lines" | sort | awk -F '\t' '
  BEGIN { printf "[" }
  NF >= 2 { if (c++) printf ","; printf "%s", $2 }
  END { print "]" }') || die "failed to build output"

tmp=$(mktemp "$root/.result.json.XXXXXX") || die "cannot create temporary file"
printf '%s\n' "$json" > "$tmp" || die "cannot write temporary file"
mode=$(( 0666 & ~8#$(umask) ))
chmod "$(printf '%03o' "$mode")" -- "$tmp" || die "cannot set permissions"
mv -f -- "$tmp" "$root/result.json" || die "cannot publish result.json"
tmp=""
exit 0

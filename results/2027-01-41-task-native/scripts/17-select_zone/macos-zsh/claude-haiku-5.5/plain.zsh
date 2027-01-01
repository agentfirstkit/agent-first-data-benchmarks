#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
#
# context.json "profile": "hold" -> no change (client.json not needed)
#                         "home" -> client.json network.zone = "local"
#                         "away" -> client.json network.zone = "edge"
# Only the bytes of the zone string literal are replaced; everything else is
# preserved byte-for-byte. Inputs are fully validated (JSON syntax, decoded
# key names, required keys and string types) before anything is written.
# Exit 0 on success, 1 on invalid input or failure, 2 on usage error.

emulate -L zsh
setopt NO_GLOB

typeset -g tmpfile=""

cleanup() {
  if [[ -n $tmpfile ]]; then
    rm -f -- "$tmpfile"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

die() {
  print -u2 -- "solution.zsh: error: $1"
  exit 1
}

# The JSON scanner and extractor, run with LC_ALL=C so that byte offsets
# match the file bytes. Modes: ctx, zone, write.
awk_prog() {
  cat <<'AWKSRC'
function skipws(   c) {
  while (P <= N) {
    c = substr(T, P, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") P++
    else break
  }
}
function isdig(c) { return (c ~ /^[0-9]$/) }
function ishex4(h) { return (h ~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) }
function hexval(h,   i, v, d) {
  v = 0
  for (i = 1; i <= 4; i++) {
    d = index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
    v = v * 16 + d
  }
  return v
}
function utf8(cp) {
  if (cp < 128) return sprintf("%c", cp)
  if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
  if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
  return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}
# Parses a string literal at P; sets SV to the decoded value.
function parse_string(   c, d, hx, cp, lo) {
  SV = ""
  if (substr(T, P, 1) != "\"") { ERR = 1; return }
  P++
  while (1) {
    if (P > N) { ERR = 1; return }
    c = substr(T, P, 1)
    if (c == "\"") { P++; return }
    if (c ~ /[\001-\037]/) { ERR = 1; return }
    if (c == "\\") {
      d = substr(T, P + 1, 1)
      if (d == "\"") SV = SV "\""
      else if (d == "\\") SV = SV "\\"
      else if (d == "/") SV = SV "/"
      else if (d == "b") SV = SV sprintf("%c", 8)
      else if (d == "f") SV = SV sprintf("%c", 12)
      else if (d == "n") SV = SV sprintf("%c", 10)
      else if (d == "r") SV = SV sprintf("%c", 13)
      else if (d == "t") SV = SV sprintf("%c", 9)
      else if (d == "u") {
        hx = substr(T, P + 2, 4)
        if (!ishex4(hx)) { ERR = 1; return }
        cp = hexval(hx)
        P += 6
        if (cp >= 55296 && cp <= 56319 && substr(T, P, 2) == "\\u" && ishex4(substr(T, P + 2, 4))) {
          lo = hexval(substr(T, P + 2, 4))
          if (lo >= 56320 && lo <= 57343) {
            cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
            P += 6
          }
        }
        SV = SV utf8(cp)
        continue
      }
      else { ERR = 1; return }
      P += 2
      continue
    }
    SV = SV c
    P++
  }
}
function parse_number(   c) {
  if (substr(T, P, 1) == "-") P++
  c = substr(T, P, 1)
  if (c == "0") P++
  else if (c ~ /^[1-9]$/) { while (isdig(substr(T, P, 1))) P++ }
  else { ERR = 1; return }
  if (substr(T, P, 1) == ".") {
    P++
    if (!isdig(substr(T, P, 1))) { ERR = 1; return }
    while (isdig(substr(T, P, 1))) P++
  }
  c = substr(T, P, 1)
  if (c == "e" || c == "E") {
    P++
    c = substr(T, P, 1)
    if (c == "+" || c == "-") P++
    if (!isdig(substr(T, P, 1))) { ERR = 1; return }
    while (isdig(substr(T, P, 1))) P++
  }
}
# Parses one value at P. Sets VT (o a s b z n), VS (start), VE (end), VV (string value).
# rec is "T" (top-level object), "N" (network object) or "" (not recorded).
function parse_value(rec,   c, s) {
  skipws()
  if (ERR || P > N) { ERR = 1; return }
  c = substr(T, P, 1)
  s = P
  if (c == "{") {
    parse_object(rec)
    if (ERR) return
    VT = "o"
  } else if (c == "[") {
    parse_array()
    if (ERR) return
    VT = "a"
  } else if (c == "\"") {
    parse_string()
    if (ERR) return
    VT = "s"
    VV = SV
  } else if (substr(T, P, 4) == "true") {
    P += 4; VT = "b"
  } else if (substr(T, P, 5) == "false") {
    P += 5; VT = "b"
  } else if (substr(T, P, 4) == "null") {
    P += 4; VT = "z"
  } else if (c == "-" || isdig(c)) {
    parse_number()
    if (ERR) return
    VT = "n"
  } else {
    ERR = 1; return
  }
  VS = s
  VE = P - 1
}
function parse_object(rec,   key, child, idx, c) {
  P++
  skipws()
  if (ERR) return
  if (substr(T, P, 1) == "}") { P++; return }
  while (1) {
    skipws()
    if (P > N || substr(T, P, 1) != "\"") { ERR = 1; return }
    parse_string()
    if (ERR) return
    key = SV
    skipws()
    if (substr(T, P, 1) != ":") { ERR = 1; return }
    P++
    child = (rec == "T" && key == "network") ? "N" : ""
    parse_value(child)
    if (ERR) return
    if (rec != "") {
      idx = rec SUBSEP key
      if (idx in TYPE) { ERR = 1; return }
      TYPE[idx] = VT
      STARTP[idx] = VS
      ENDP[idx] = VE
      VAL[idx] = VV
    }
    skipws()
    c = substr(T, P, 1)
    if (c == ",") { P++; continue }
    if (c == "}") { P++; return }
    ERR = 1; return
  }
}
function parse_array(   c) {
  P++
  skipws()
  if (ERR) return
  if (substr(T, P, 1) == "]") { P++; return }
  while (1) {
    parse_value("")
    if (ERR) return
    skipws()
    c = substr(T, P, 1)
    if (c == ",") { P++; continue }
    if (c == "]") { P++; return }
    ERR = 1; return
  }
}
function parse_doc() {
  P = 1
  skipws()
  if (P > N || substr(T, P, 1) != "{") { ERR = 1; return }
  parse_value("T")
  if (ERR) return
  if (VT != "o") { ERR = 1; return }
  skipws()
  if (P <= N) ERR = 1
}
BEGIN { RS = "\n"; T = ""; ERR = 0; P = 1; SV = "" }
{ T = T $0 "\n" }
END {
  N = length(T)
  parse_doc()
  if (ERR) exit 1
  if (mode == "ctx") {
    idx = "T" SUBSEP "profile"
    if (!(idx in TYPE) || TYPE[idx] != "s") exit 1
    v = VAL[idx]
    if (v == "hold" || v == "home" || v == "away") print v
    else print "invalid"
    exit 0
  }
  ti = "T" SUBSEP "network"
  if (!(ti in TYPE) || TYPE[ti] != "o") exit 1
  zi = "N" SUBSEP "zone"
  if (!(zi in TYPE) || TYPE[zi] != "s") exit 1
  if (mode == "zone") {
    if (VAL[zi] == target) print "same"
    else print "change"
    exit 0
  }
  if (mode == "write") {
    out = substr(T, 1, STARTP[zi] - 1) "\"" target "\"" substr(T, ENDP[zi] + 1)
    if (term == "0") out = substr(out, 1, length(out) - 1)
    printf "%s", out
    exit 0
  }
  exit 1
}
AWKSRC
}

# Prints 1 if the file ends with LF, 0 otherwise.
ends_with_lf() {
  local s
  s=$(tail -c 1 "$1"; printf x) || return 1
  if [[ $s == $'\n'x ]]; then print 1; else print 0; fi
}

(( $# == 1 )) || { print -u2 -- "usage: solution.zsh ROOT"; exit 2 }

root=$1
[[ -n $root ]] || die "ROOT is empty"
if [[ $root == -* ]]; then root="./$root"; fi
[[ -d $root ]] || die "ROOT is not a directory"

ctxf="$root/context.json"
clif="$root/client.json"
prog=$(awk_prog) || die "internal"

[[ -f $ctxf && ! -L $ctxf && -r $ctxf ]] || die "context.json missing or not a regular file"
profile=$(LC_ALL=C awk -v mode=ctx "$prog" "$ctxf") || die "context.json is invalid"

case $profile in
  hold) exit 0 ;;
  home) target=local ;;
  away) target=edge ;;
  *) die "unsupported profile" ;;
esac

[[ -f $clif && ! -L $clif && -r $clif ]] || die "client.json missing or not a regular file"
zterm=$(ends_with_lf "$clif") || die "cannot read client.json"
state=$(LC_ALL=C awk -v mode=zone -v target="$target" "$prog" "$clif") || die "client.json is invalid"

case $state in
  same) exit 0 ;;
  change) ;;
  *) die "unexpected state" ;;
esac

tmpfile=$(mktemp "$root/.client.json.XXXXXX") || die "cannot create temporary file"
LC_ALL=C awk -v mode=write -v target="$target" -v term="$zterm" "$prog" "$clif" >| "$tmpfile" || die "cannot build new client.json"
[[ -s $tmpfile ]] || die "empty rewrite"
cat "$tmpfile" >| "$clif" || die "cannot write client.json"
exit 0

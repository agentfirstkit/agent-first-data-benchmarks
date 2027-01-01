#!/bin/zsh -f
# Usage: solution.zsh ROOT
# Regenerates ROOT/failed.json from ROOT/jobs/*.json when ROOT/settings.json enables it.
emulate -L zsh
export LC_ALL=C

tmp=""
trap '[[ -n $tmp ]] && rm -f -- "$tmp"' EXIT
trap 'exit 1' INT TERM HUP

die() { print -r -- "error: $*" >&2; exit 1 }

# Single awk program with three modes:
#   settings : parse settings.json, print "true"/"false" for enabled
#   job      : parse a job file, print "<0|1> <name-as-hex-code-points>"
#   render   : read sorted hex names on stdin, print the JSON array
PROG=$(cat <<'AWKEOF'
function err(m) { print "error: " m > "/dev/stderr"; exit 1 }

function hexval(ch,   pos) {
  pos = index("0123456789ABCDEFabcdef", ch)
  if (pos == 0 || ch == "") return -1
  return (pos <= 16) ? pos - 1 : pos - 7
}

function hexnum(h,   v, j) {
  v = 0
  for (j = 1; j <= length(h); j++) v = v * 16 + hexval(substr(h, j, 1))
  return v
}

function ahex(str,   out, j) {
  out = ""
  for (j = 1; j <= length(str); j++) out = out sprintf("%08x", ORD[substr(str, j, 1)])
  return out
}

function isdig(x) { return (x >= 48 && x <= 57) }

function ws() { while (P <= N && (B[P] == 32 || B[P] == 9 || B[P] == 10 || B[P] == 13)) P++ }

function hex4(   h, j, v, d) {
  h = substr(S, P, 4)
  if (length(h) != 4) err("short unicode escape")
  v = 0
  for (j = 1; j <= 4; j++) {
    d = hexval(substr(h, j, 1))
    if (d < 0) err("bad unicode escape")
    v = v * 16 + d
  }
  P += 4
  return v
}

function utf8_at(   c, n, cp, i, lo, hi, x) {
  c = B[P]
  if (c >= 194 && c <= 223) { n = 1; cp = c - 192 }
  else if (c >= 224 && c <= 239) { n = 2; cp = c - 224 }
  else if (c >= 240 && c <= 244) { n = 3; cp = c - 240 }
  else err("invalid utf-8 byte")
  lo = 128; hi = 191
  if (c == 224) lo = 160
  if (c == 237) hi = 159
  if (c == 240) lo = 144
  if (c == 244) hi = 143
  for (i = 1; i <= n; i++) {
    x = B[P + i]
    if (i == 1) { if (x < lo || x > hi) err("invalid utf-8 sequence") }
    else if (x < 128 || x > 191) err("invalid utf-8 sequence")
    cp = cp * 64 + (x - 128)
  }
  P += n + 1
  return cp
}

# Sets RV to the hex code points of the decoded string.
function parse_string(   out, c, e, cp, lo) {
  if (P > N || B[P] != 34) err("expected string")
  P++
  out = ""
  while (1) {
    if (P > N) err("unterminated string")
    c = B[P]
    if (c == 34) { P++; break }
    if (c < 32) err("control character in string")
    if (c == 92) {
      if (P + 1 > N) err("bad escape")
      e = B[P + 1]
      P += 2
      if (e == 34) cp = 34
      else if (e == 92) cp = 92
      else if (e == 47) cp = 47
      else if (e == 98) cp = 8
      else if (e == 102) cp = 12
      else if (e == 110) cp = 10
      else if (e == 114) cp = 13
      else if (e == 116) cp = 9
      else if (e == 117) {
        cp = hex4()
        if (cp >= 55296 && cp <= 56319) {
          if (B[P] != 92 || B[P + 1] != 117) err("lone surrogate")
          P += 2
          lo = hex4()
          if (lo < 56320 || lo > 57343) err("bad surrogate pair")
          cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
        } else if (cp >= 56320 && cp <= 57343) err("lone surrogate")
      } else err("bad escape")
      out = out sprintf("%08x", cp)
      continue
    }
    if (c < 128) { cp = c; P++ }
    else cp = utf8_at()
    out = out sprintf("%08x", cp)
  }
  RV = out
}

function parse_number(   c) {
  if (B[P] == 45) P++
  if (B[P] == 48) P++
  else if (B[P] >= 49 && B[P] <= 57) { while (isdig(B[P])) P++ }
  else err("bad number")
  if (B[P] == 46) {
    P++
    if (!isdig(B[P])) err("bad fraction")
    while (isdig(B[P])) P++
  }
  if (B[P] == 101 || B[P] == 69) {
    P++
    if (B[P] == 43 || B[P] == 45) P++
    if (!isdig(B[P])) err("bad exponent")
    while (isdig(B[P])) P++
  }
}

# Sets VT (type) and RV (decoded string for strings).
function parse_value(   c) {
  ws()
  if (P > N) err("unexpected end of input")
  c = B[P]
  if (c == 123) { parse_object(); VT = "object" }
  else if (c == 91) { parse_array(); VT = "array" }
  else if (c == 34) { parse_string(); VT = "string" }
  else if (c == 45 || isdig(c)) { parse_number(); VT = "number" }
  else if (substr(S, P, 4) == "true") { P += 4; VT = "true" }
  else if (substr(S, P, 5) == "false") { P += 5; VT = "false" }
  else if (substr(S, P, 4) == "null") { P += 4; VT = "null" }
  else err("unexpected token")
}

function parse_array() {
  P++
  ws()
  if (B[P] == 93) { P++; return }
  while (1) {
    parse_value()
    ws()
    if (B[P] == 44) { P++; continue }
    if (B[P] == 93) { P++; return }
    err("bad array")
  }
}

# Top-level object (id 1) members are recorded in MT (type) and MS (string value).
function parse_object(   my, k) {
  P++
  OIDC++
  my = OIDC
  ws()
  if (B[P] == 125) { P++; return }
  while (1) {
    ws()
    parse_string()
    k = RV
    if ((my SUBSEP k) in SEEN) err("duplicate key")
    SEEN[my SUBSEP k] = 1
    ws()
    if (B[P] != 58) err("expected colon")
    P++
    parse_value()
    if (my == 1) {
      MT[k] = VT
      if (VT == "string") MS[k] = RV
    }
    ws()
    if (B[P] == 44) { P++; continue }
    if (B[P] == 125) { P++; return }
    err("bad object")
  }
}

function jstr(h,   out, i, cp, hi, lo) {
  out = "\""
  for (i = 1; i <= length(h); i += 8) {
    cp = hexnum(substr(h, i, 8))
    if (cp == 34) out = out "\\\""
    else if (cp == 92) out = out "\\\\"
    else if (cp >= 32 && cp < 127) out = out sprintf("%c", cp)
    else if (cp < 65536) out = out sprintf("\\u%04x", cp)
    else {
      cp -= 65536
      hi = 55296 + int(cp / 1024)
      lo = 56320 + cp % 1024
      out = out sprintf("\\u%04x\\u%04x", hi, lo)
    }
  }
  return out "\""
}

BEGIN {
  for (i = 1; i < 256; i++) ORD[sprintf("%c", i)] = i
  N = 0
  S = ""
}

{
  if (mode == "render") {
    if ($0 != "") L[++NL] = $0
  } else {
    S = S $0 "\n"
  }
}

END {
  if (mode == "render") {
    if (NL == 0) { print "[]"; exit 0 }
    print "["
    for (i = 1; i <= NL; i++) print jstr(L[i]) (i < NL ? "," : "")
    print "]"
    exit 0
  }

  K_enabled = ahex("enabled")
  K_failed = ahex("failed")
  K_name = ahex("name")

  N = length(S)
  for (k = 1; k <= N; k++) {
    B[k] = ORD[substr(S, k, 1)]
    if (B[k] == "") err("unsupported byte")
  }
  P = 1
  ws()
  if (B[P] != 123) err("top-level value must be an object")
  parse_object()
  ws()
  if (P <= N) err("trailing data after JSON value")

  if (mode == "settings") {
    if (!(K_enabled in MT)) err("enabled missing")
    t = MT[K_enabled]
    if (t != "true" && t != "false") err("enabled must be boolean")
    print t
    exit 0
  }

  if (mode == "job") {
    if (!(K_failed in MT)) err("failed missing")
    t = MT[K_failed]
    if (t != "true" && t != "false") err("failed must be boolean")
    if (!(K_name in MT)) err("name missing")
    if (MT[K_name] != "string") err("name must be a string")
    if (MS[K_name] == "") err("name must be nonempty")
    print (t == "true" ? 1 : 0), MS[K_name]
    exit 0
  }
  err("unknown mode")
}
AWKEOF
)

# Reject text that cannot be JSON (NUL bytes) before awk sees it.
check_nul() {
  LC_ALL=C tr -d '\000' < "$1" | LC_ALL=C cmp -s -- - "$1" || die "NUL byte in $1"
}

[[ $# -ge 1 ]] || die "usage: solution.zsh ROOT"
root=$1
[[ -n $root ]] || die "empty ROOT"
case $root in
  /*) ;;
  *) root=./$root ;;
esac
[[ -d $root ]] || die "ROOT is not a directory"

# settings.json
settings=$root/settings.json
[[ ! -L $settings ]] || die "settings.json must not be a link"
[[ -f $settings ]] || die "settings.json missing or not a regular file"
check_nul "$settings"
enabled=$(awk -v mode=settings "$PROG" "$settings") || die "invalid settings.json"
case $enabled in
  false) exit 0 ;;
  true) ;;
  *) die "enabled must be boolean" ;;
esac

# jobs/
jobs=$root/jobs
[[ ! -L $jobs ]] || die "jobs must not be a link"
[[ -d $jobs ]] || die "jobs/ missing"

allfiles=( "$jobs"/*(DN) )
jobfiles=()
for f in "${allfiles[@]}"; do
  [[ $f == *.json ]] || continue
  [[ ! -L $f ]] || die "link not allowed in jobs: $f"
  [[ -f $f ]] || continue
  jobfiles+=("$f")
done

# Validate every job before touching the output.
names=()
for f in "${jobfiles[@]}"; do
  check_nul "$f"
  line=$(awk -v mode=job "$PROG" "$f") || die "invalid job file: $f"
  flag=${line%% *}
  hex=${line#* }
  [[ -n $hex ]] || die "empty name in $f"
  if [[ $flag == 1 ]]; then
    names+=("$hex")
  fi
done

sorted=""
if (( ${#names[@]} )); then
  sorted=$(print -rl -- "${names[@]}" | LC_ALL=C sort) || die "sort failed"
fi

rendered=$(print -r -- "$sorted" | awk -v mode=render "$PROG") || die "render failed"

# Replace failed.json atomically.
failed=$root/failed.json
[[ ! -L $failed ]] || die "failed.json must not be a link"
if [[ -e $failed && ! -f $failed ]]; then die "failed.json is not a regular file"; fi

tmp=$(mktemp "$root/.failed.json.XXXXXX") || die "mktemp failed"
print -r -- "$rendered" > "$tmp" || die "write failed"
chmod 644 "$tmp" || die "chmod failed"
mv -f -- "$tmp" "$failed" || die "replace failed"
tmp=""
exit 0

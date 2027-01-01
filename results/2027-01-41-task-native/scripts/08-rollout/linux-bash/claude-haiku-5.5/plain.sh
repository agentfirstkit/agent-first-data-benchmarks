#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Upgrades legacy services (app.json, worker.json) to "modern" when
# release.json has authorized == true and every legacy service is ready.
export LC_ALL=C

# Recursive-descent JSON validator/extractor (awk). Reads one file and:
#   kind=release -> prints "true"/"false" for top-level "authorized".
#   kind=service -> prints "modern", or "legacy START END" where START/END
#                   are 1-based byte positions of the raw "mode" string token.
# Exits 2 on any invalid input.
PROG='
function fail() { exit 2 }
function skip(   c) {
  while (P <= N) {
    c = substr(S, P, 1)
    if (c == " " || c == "\t" || c == "\r" || c == "\n") P++
    else break
  }
}
function hexval(h,   i, v, ch) {
  v = 0
  h = tolower(h)
  for (i = 1; i <= 4; i++) {
    ch = substr(h, i, 1)
    v = v * 16 + index("0123456789abcdef", ch) - 1
  }
  return v
}
function parse_string(   out, c, e, code, h) {
  if (substr(S, P, 1) != "\"") fail()
  P++
  out = ""
  while (1) {
    if (P > N) fail()
    c = substr(S, P, 1)
    if (c == "\"") { P++; return out }
    if (c == "\\") {
      e = substr(S, P + 1, 1)
      if (e == "\"" || e == "\\" || e == "/") { out = out e; P += 2 }
      else if (e == "b") { out = out sprintf("%c", 8); P += 2 }
      else if (e == "f") { out = out sprintf("%c", 12); P += 2 }
      else if (e == "n") { out = out "\n"; P += 2 }
      else if (e == "r") { out = out "\r"; P += 2 }
      else if (e == "t") { out = out "\t"; P += 2 }
      else if (e == "u") {
        h = substr(S, P + 2, 4)
        if (h !~ /^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$/) fail()
        code = hexval(h)
        if (code >= 32 && code < 127) out = out sprintf("%c", code)
        else out = out "\\u" tolower(h)
        P += 6
      }
      else fail()
    }
    else if (c < " ") fail()
    else { out = out c; P++ }
  }
}
function parse_number(   rest) {
  rest = substr(S, P)
  if (match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) { P += RLENGTH; return }
  fail()
}
function parse_array(   c) {
  P++
  skip()
  if (substr(S, P, 1) == "]") { P++; return }
  while (1) {
    parse_value()
    skip()
    c = substr(S, P, 1)
    if (c == ",") P++
    else if (c == "]") { P++; return }
    else fail()
  }
}
function parse_object(top,   key, c) {
  P++
  skip()
  if (substr(S, P, 1) == "}") { P++; return }
  while (1) {
    skip()
    if (substr(S, P, 1) != "\"") fail()
    key = parse_string()
    skip()
    if (substr(S, P, 1) != ":") fail()
    P++
    parse_value()
    if (top) {
      if (key in T) fail()
      T[key] = VT; V[key] = VD; SS[key] = VS; EE[key] = VE
    }
    skip()
    c = substr(S, P, 1)
    if (c == ",") P++
    else if (c == "}") { P++; return }
    else fail()
  }
}
function parse_value(   c, st) {
  skip()
  if (P > N) fail()
  c = substr(S, P, 1)
  st = P
  if (c == "{") { parse_object(0); VT = "o"; VD = "" }
  else if (c == "[") { parse_array(); VT = "a"; VD = "" }
  else if (c == "\"") { VD = parse_string(); VT = "s" }
  else if (substr(S, P, 4) == "true") { P += 4; VT = "t"; VD = "true" }
  else if (substr(S, P, 5) == "false") { P += 5; VT = "f"; VD = "false" }
  else if (substr(S, P, 4) == "null") { P += 4; VT = "z"; VD = "null" }
  else { parse_number(); VT = "n"; VD = "" }
  VS = st
  VE = P - 1
}
{ S = S $0 "\n" }
END {
  P = 1
  N = length(S)
  skip()
  if (substr(S, P, 1) != "{") fail()
  parse_object(1)
  skip()
  if (P <= N) fail()
  if (kind == "release") {
    if (!("authorized" in T)) fail()
    if (T["authorized"] == "t") print "true"
    else if (T["authorized"] == "f") print "false"
    else fail()
  } else {
    if (!("mode" in T) || T["mode"] != "s") fail()
    if (VD_mode_is("modern")) print "modern"
    else if (VD_mode_is("legacy")) {
      if (!("ready" in T) || T["ready"] != "t") fail()
      print "legacy " SS["mode"] " " EE["mode"]
    }
    else fail()
  }
}
function VD_mode_is(x) { return V["mode"] == x }
'

TMPA=""
TMPB=""

die() {
  printf '%s\n' "$1" >&2
  exit "${2:-1}"
}

cleanup() {
  if [[ -n $TMPA ]]; then rm -f -- "$TMPA"; fi
  if [[ -n $TMPB ]]; then rm -f -- "$TMPB"; fi
  return 0
}
trap cleanup EXIT

# check_json KIND FILE -> stdout result, nonzero status if invalid
check_json() {
  awk -v kind="$1" "$PROG" "$2"
}

main() {
  (( $# >= 1 )) || die "usage: $0 ROOT [ARGS...]" 2
  local root=$1
  [[ $root == -* ]] && root=./$root
  [[ -d $root ]] || die "ROOT is not a directory: $1" 2

  local rel=$root/release.json app=$root/app.json worker=$root/worker.json f
  for f in "$rel" "$app" "$worker"; do
    [[ -f $f && ! -L $f ]] || die "missing or unsupported input: $f" 2
  done

  local out
  out=$(check_json release "$rel") || die "invalid release.json" 2
  [[ $out == true ]] || return 0

  local ra rb
  ra=$(check_json service "$app") || die "invalid app.json" 2
  rb=$(check_json service "$worker") || die "invalid worker.json" 2

  local ka sa ea kb sb eb
  read -r ka sa ea <<< "$ra"
  read -r kb sb eb <<< "$rb"

  if [[ $ka == legacy ]]; then
    TMPA=$(mktemp "$root/.upgrade.XXXXXX") || die "mktemp failed" 1
    {
      head -c "$((sa - 1))" "$app" &&
      printf '%s' '"modern"' &&
      tail -c "+$((ea + 1))" "$app"
    } > "$TMPA" || die "failed to build app.json" 1
    [[ $(check_json service "$TMPA") == modern ]] || die "internal check failed for app.json" 1
  fi
  if [[ $kb == legacy ]]; then
    TMPB=$(mktemp "$root/.upgrade.XXXXXX") || die "mktemp failed" 1
    {
      head -c "$((sb - 1))" "$worker" &&
      printf '%s' '"modern"' &&
      tail -c "+$((eb + 1))" "$worker"
    } > "$TMPB" || die "failed to build worker.json" 1
    [[ $(check_json service "$TMPB") == modern ]] || die "internal check failed for worker.json" 1
  fi

  if [[ $ka == legacy ]]; then
    cat "$TMPA" > "$app" || die "failed to write app.json" 1
  fi
  if [[ $kb == legacy ]]; then
    cat "$TMPB" > "$worker" || die "failed to write worker.json" 1
  fi
  return 0
}

main "$@"

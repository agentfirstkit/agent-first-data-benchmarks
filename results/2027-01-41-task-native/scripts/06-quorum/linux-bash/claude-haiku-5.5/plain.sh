#!/bin/bash
# Reconcile ROOT/state.json after a deployment vote.
# Usage: /bin/bash solution.sh ROOT [ARGS...]
export LC_ALL=C

# Strict JSON validator/inspector (awk). Top-level members only are recorded.
# mode=check  : print "name type" for each name in names (type or "missing")
# mode=replace: print the file with top-level string "chan" replaced by "stable"
PROG='
function fail() { ERR = 1; return 0 }
function hexv(h,   i, v, d) {
  if (length(h) != 4) return -1
  v = 0
  for (i = 1; i <= 4; i++) {
    d = index("0123456789abcdef", tolower(substr(h, i, 1)))
    if (d == 0) return -1
    v = v * 16 + d - 1
  }
  return v
}
function ws(   c) {
  while (P <= N) {
    c = substr(S, P, 1)
    if (c == " " || c == "\t" || c == "\n" || c == "\r") P++
    else break
  }
}
function pstr(   buf, c, e, h, code) {
  if (substr(S, P, 1) != "\"") return fail()
  P++
  buf = ""
  while (1) {
    if (P > N) return fail()
    c = substr(S, P, 1)
    if (c == "\"") { P++; DEC = buf; return 1 }
    if (c == "\\") {
      e = substr(S, P + 1, 1)
      if (e == "\"" || e == "\\" || e == "/") buf = buf e
      else if (e == "b") buf = buf "\010"
      else if (e == "f") buf = buf "\014"
      else if (e == "n") buf = buf "\012"
      else if (e == "r") buf = buf "\015"
      else if (e == "t") buf = buf "\011"
      else if (e == "u") {
        h = substr(S, P + 2, 4)
        code = hexv(h)
        if (code < 0) return fail()
        if (code >= 1 && code < 128) buf = buf sprintf("%c", code)
        else buf = buf "\002" h
        P += 4
      }
      else return fail()
      P += 2
    }
    else if (c in CTL) return fail()
    else { buf = buf c; P++ }
  }
}
function pnum(   r) {
  r = substr(S, P)
  if (match(r, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) { P += RLENGTH; return 1 }
  return fail()
}
function pval(   c) {
  ws()
  if (P > N) { ERR = 1; return "" }
  c = substr(S, P, 1)
  if (c == "{") return pobj() ? "object" : ""
  if (c == "[") return parr() ? "array" : ""
  if (c == "\"") return pstr() ? "string" : ""
  if (c == "-" || index("0123456789", c) > 0) return pnum() ? "number" : ""
  if (substr(S, P, 4) == "true") { P += 4; return "true" }
  if (substr(S, P, 5) == "false") { P += 5; return "false" }
  if (substr(S, P, 4) == "null") { P += 4; return "null" }
  ERR = 1
  return ""
}
function pobj(   key, t, st, c) {
  P++; DEPTH++
  ws()
  if (substr(S, P, 1) == "}") { P++; DEPTH--; return 1 }
  while (1) {
    ws()
    if (!pstr()) return 0
    key = DEC
    ws()
    if (substr(S, P, 1) != ":") return fail()
    P++
    ws()
    st = P
    t = pval()
    if (t == "") return 0
    if (DEPTH == 1) {
      if (key in TY) return fail()
      TY[key] = t; VS[key] = st; VE[key] = P - 1
    }
    ws()
    c = substr(S, P, 1)
    if (c == ",") P++
    else if (c == "}") { P++; DEPTH--; return 1 }
    else return fail()
  }
}
function parr(   t, c) {
  P++; DEPTH++
  ws()
  if (substr(S, P, 1) == "]") { P++; DEPTH--; return 1 }
  while (1) {
    t = pval()
    if (t == "") return 0
    ws()
    c = substr(S, P, 1)
    if (c == ",") P++
    else if (c == "]") { P++; DEPTH--; return 1 }
    else return fail()
  }
}
BEGIN {
  RS = "\001"
  for (i = 1; i < 32; i++) CTL[sprintf("%c", i)] = 1
}
{ S = $0; n++ }
END {
  N = length(S); P = 1; DEPTH = 0; ERR = 0
  if (n != 1) ERR = 1
  else {
    ws()
    if (substr(S, P, 1) != "{") ERR = 1
    else pobj()
    ws()
    if (!ERR && P <= N) ERR = 1
  }
  if (ERR) exit 1
  if (mode == "check") {
    k = split(names, arr, " ")
    for (i = 1; i <= k; i++)
      print arr[i], ((arr[i] in TY) ? TY[arr[i]] : "missing")
    exit 0
  }
  if (mode == "replace") {
    if (!(chan in TY) || TY[chan] != "string") exit 1
    printf "%s", substr(S, 1, VS[chan] - 1) "\"stable\"" substr(S, VE[chan] + 1)
    exit 0
  }
  exit 1
}
'

die() { exit 1; }

# inspect FILE NAMES: validate file, print "name type" lines
inspect() {
  local f=$ROOT/$1 nul out
  [ -f "$f" ] && [ ! -L "$f" ] && [ -r "$f" ] || return 1
  nul=$(tr -cd '\000\001' < "$f" | wc -c) || return 1
  case $nul in *[1-9]*) return 1 ;; esac
  out=$(awk -v mode=check -v names="$2" "$PROG" "$f") || return 1
  printf '%s\n' "$out"
}

[ $# -ge 1 ] || die
ROOT=$1
[ -d "$ROOT" ] || die

# 1. frozen flag
out=$(inspect state.json frozen) || die
case $out in
  "frozen true") exit 0 ;;
  "frozen false") ;;
  *) die ;;
esac

# 2. votes: validate all three before deciding
approvals=0
vetoes=0
for v in a.json b.json c.json; do
  out=$(inspect "$v" "approve veto") || die
  ap= ve=
  while read -r k t; do
    case $k in
      approve) ap=$t ;;
      veto) ve=$t ;;
    esac
  done <<< "$out"
  case $ap in true|false) ;; *) die ;; esac
  case $ve in true|false) ;; *) die ;; esac
  [ "$ap" = true ] && approvals=$((approvals + 1))
  [ "$ve" = true ] && vetoes=$((vetoes + 1))
done

[ "$vetoes" -eq 0 ] || die
[ "$approvals" -ge 2 ] || exit 0

# 3. majority: channel must be an existing string; set it to "stable"
out=$(inspect state.json channel) || die
[ "$out" = "channel string" ] || die

new=$(awk -v mode=replace -v names=channel -v chan=channel "$PROG" "$ROOT/state.json" || exit 1; printf x) || die
new=${new%x}
[ -n "$new" ] || die
printf '%s' "$new" > "$ROOT/state.json" || die
exit 0

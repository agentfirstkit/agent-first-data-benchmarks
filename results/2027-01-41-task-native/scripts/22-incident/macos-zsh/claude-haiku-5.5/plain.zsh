#!/bin/zsh
# Reconcile one alert in ROOT/ticket.json.
# Usage: /bin/zsh -f solution.zsh ROOT

typeset -g TMP=""
typeset -gA JT JV
typeset -g CUR=""
typeset -g REQ=""

cleanup() { [[ -n $TMP ]] && rm -f -- "$TMP"; }
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

fail() { print -r -- "solution.zsh: $*" >&2; exit 1 }

# run_awk MODE FILE [NEWTOK] [ENDS_NL]
# Strict JSON parser written in awk (byte-oriented, C locale).
# MODE get: print "key<TAB>type<TAB>value" for watched top-level keys.
# MODE replace: print FILE with top-level phase value token replaced by NEWTOK.
run_awk() {
  LC_ALL=C awk -v mode="$1" -v newtok="$3" -v ends_nl="$4" '
BEGIN {
  for (i = 1; i < 256; i++) ORD[sprintf("%c", i)] = i
  HEX = "0123456789abcdef"
  WATCH["phase"] = 1; WATCH["critical"] = 1; WATCH["muted"] = 1
  WATCH["acknowledged"] = 1; WATCH["down"] = 1
  split("phase critical muted acknowledged down", KL, " ")
}
{
  if (NR == 1) S = $0; else S = S "\n" $0
}
function die(msg) {
  print "solution.zsh: invalid JSON: " msg " (byte " p ")" > "/dev/stderr"
  exit 3
}
function ws() {
  while (p <= n) {
    c = substr(S, p, 1)
    if (c != " " && c != "\t" && c != "\n" && c != "\r") break
    p++
  }
}
function parse_string(   out, c, e, h, cp, k, i) {
  p++
  out = ""
  while (1) {
    if (p > n) die("unterminated string")
    c = substr(S, p, 1)
    if (c == "\"") { p++; return out }
    if (ORD[c] < 32) die("control character in string")
    if (c != "\\") { out = out c; p++; continue }
    e = substr(S, p + 1, 1)
    if (e == "\"" || e == "\\" || e == "/") { out = out e; p += 2 }
    else if (e == "b" || e == "f" || e == "n" || e == "r" || e == "t") { out = out "?"; p += 2 }
    else if (e == "u") {
      if (p + 5 > n) die("bad unicode escape")
      cp = 0
      for (i = 0; i < 4; i++) {
        h = tolower(substr(S, p + 2 + i, 1))
        k = index(HEX, h)
        if (k == 0) die("bad unicode escape")
        cp = cp * 16 + k - 1
      }
      if (cp >= 32 && cp < 127) out = out sprintf("%c", cp); else out = out "?"
      p += 6
    }
    else die("bad escape")
  }
}
function parse_value(   c, rest, t) {
  if (p > n) die("unexpected end of input")
  c = substr(S, p, 1)
  LASTVAL = ""
  if (c == "{") { parse_object(0); return "object" }
  if (c == "[") { parse_array(); return "array" }
  if (c == "\"") { LASTVAL = parse_string(); return "string" }
  if (substr(S, p, 4) == "true") { p += 4; LASTVAL = "true"; return "bool" }
  if (substr(S, p, 5) == "false") { p += 5; LASTVAL = "false"; return "bool" }
  if (substr(S, p, 4) == "null") { p += 4; return "null" }
  rest = substr(S, p)
  if (match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) { p += RLENGTH; return "number" }
  die("unexpected character")
}
function parse_array(   c) {
  p++
  ws()
  if (substr(S, p, 1) == "]") { p++; return }
  while (1) {
    parse_value()
    ws()
    c = substr(S, p, 1)
    if (c == ",") { p++; ws(); continue }
    if (c == "]") { p++; return }
    die("expected comma or bracket")
  }
}
function parse_object(top,   key, vs, t, c) {
  p++
  ws()
  if (substr(S, p, 1) == "}") { p++; return }
  while (1) {
    if (substr(S, p, 1) != "\"") die("expected object key")
    key = parse_string()
    ws()
    if (substr(S, p, 1) != ":") die("expected colon")
    p++
    ws()
    vs = p
    t = parse_value()
    if (top && (key in WATCH)) {
      if (key in KT) die("duplicate key " key)
      KT[key] = t; KS[key] = vs; KE[key] = p - 1; KV[key] = LASTVAL
    }
    ws()
    c = substr(S, p, 1)
    if (c == ",") { p++; ws(); continue }
    if (c == "}") { p++; return }
    die("expected comma or brace")
  }
}
END {
  n = length(S)
  p = 1
  ws()
  if (p > n || substr(S, p, 1) != "{") die("top-level value must be an object")
  parse_object(1)
  ws()
  if (p <= n) die("trailing data")
  if (mode == "get") {
    for (i = 1; i <= 5; i++) {
      k = KL[i]
      if (k in KT) printf "%s\t%s\t%s\n", k, KT[k], KV[k]
      else printf "%s\tabsent\t\n", k
    }
  } else if (mode == "replace") {
    if (!("phase" in KT) || KT["phase"] != "string") die("phase is not a string")
    printf "%s", substr(S, 1, KS["phase"] - 1) newtok substr(S, KE["phase"] + 1)
    if (ends_nl == "1") printf "\n"
  }
  exit 0
}
' < "$2"
}

# load_json FILE : validates and loads watched keys into JT (type) and JV (value)
load_json() {
  local f=$1 out line k rest t v
  [[ -f $f && ! -L $f ]] || fail "missing or non-regular file: $f"
  iconv -f UTF-8 -t UTF-8 < "$f" >/dev/null 2>&1 || fail "not valid UTF-8: $f"
  out=$(run_awk get "$f") || fail "malformed JSON: $f"
  JT=(); JV=()
  CUR=${f:t}
  for line in "${(@f)out}"; do
    k=${line%%$'\t'*}
    rest=${line#*$'\t'}
    t=${rest%%$'\t'*}
    v=${rest#*$'\t'}
    JT[$k]=$t
    JV[$k]=$v
  done
  return 0
}

# need_type KEY TYPE : sets REQ to the value; fails unless key has TYPE
need_type() {
  [[ ${JT[$1]} == $2 ]] || fail "$CUR: '$1' must be a $2"
  REQ=${JV[$1]}
}

ROOT=$1
(( $# >= 1 )) || fail "usage: solution.zsh ROOT"
[[ -d $ROOT ]] || fail "ROOT is not a directory: $ROOT"

TICKET=$ROOT/ticket.json
SIGNALS=$ROOT/signals.json
EAST=$ROOT/east.json
WEST=$ROOT/west.json

load_json "$TICKET"
need_type phase string
phase=$REQ
if [[ $phase == closed ]]; then
  exit 0
fi
[[ $phase == open || $phase == paged ]] || fail "unsupported phase: $phase"
ack_t=${JT[acknowledged]}
ack_v=${JV[acknowledged]}

load_json "$SIGNALS"
need_type critical bool; crit=$REQ
need_type muted bool; muted=$REQ

if [[ $muted == true ]]; then
  target=open
elif [[ $crit == true ]]; then
  target=paged
else
  load_json "$EAST"
  need_type down bool; down_e=$REQ
  load_json "$WEST"
  need_type down bool; down_w=$REQ
  if [[ $down_e == true && $down_w == true ]]; then
    target=paged
  else
    target=open
  fi
fi

if [[ $target == $phase ]]; then
  exit 0
fi

if [[ $phase == paged && $target == open ]]; then
  [[ $ack_t == bool && $ack_v == true ]] || fail "acknowledged must be boolean true before paged -> open"
fi

nl=$(tail -c 1 < "$TICKET" | od -An -tx1)
nl=${nl//[[:space:]]/}
ends=0
[[ $nl == 0a ]] && ends=1

TMP=$(mktemp) || fail "mktemp failed"
run_awk replace "$TICKET" "\"$target\"" "$ends" > "$TMP" || fail "rewrite failed"
cat < "$TMP" >| "$TICKET" || fail "write failed"
exit 0

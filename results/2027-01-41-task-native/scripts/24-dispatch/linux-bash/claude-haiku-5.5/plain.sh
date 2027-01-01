#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Validates ROOT/gate.jsonl (protocol v1 result gate) and ROOT/groups.json,
# then publishes ROOT/route.json with the two distinct primary names.
# Nothing is written unless every check passes.

fail() {
    printf 'error: %s\n' "$1" >&2
    exit 1
}

read -r -d '' AWK_PROG <<'AWK'
function fail(msg) {
    print "error: " msg > "/dev/stderr"
    exit 1
}

function ws() {
    while (P <= L) {
        ch = substr(S, P, 1)
        if (ch == " " || ch == "\t" || ch == "\n" || ch == "\r") P++
        else break
    }
}

function hexval(h,   v, i, d) {
    v = 0
    h = tolower(h)
    for (i = 1; i <= length(h); i++) {
        d = index("0123456789abcdef", substr(h, i, 1))
        if (d == 0) return -1
        v = v * 16 + d - 1
    }
    return v
}

function utf8(cp) {
    if (cp < 128) return sprintf("%c", cp)
    if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
    if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
    return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}

function parse_string(   out, c, e, hex, cp, hex2, lo) {
    P++
    out = ""
    while (1) {
        if (P > L) fail("unterminated string")
        c = substr(S, P, 1)
        if (c == "\"") { P++; return out }
        if (c == "\\") {
            e = substr(S, P + 1, 1)
            P += 2
            if (e in SIMPLE) {
                out = out SIMPLE[e]
            } else if (e == "u") {
                hex = substr(S, P, 4)
                if (hex !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) fail("bad \\u escape")
                P += 4
                cp = hexval(hex)
                if (cp >= 55296 && cp <= 56319) {
                    if (substr(S, P, 2) != "\\u") fail("lone high surrogate")
                    hex2 = substr(S, P + 2, 4)
                    if (hex2 !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) fail("bad \\u escape")
                    lo = hexval(hex2)
                    if (lo < 56320 || lo > 57343) fail("bad low surrogate")
                    P += 6
                    cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                } else if (cp >= 56320 && cp <= 57343) {
                    fail("lone low surrogate")
                }
                out = out utf8(cp)
            } else {
                fail("bad escape")
            }
            continue
        }
        if (c < " ") fail("control character in string")
        out = out c
        P++
    }
}

function parse_value(   c, id, cnt, k, j, rest, lit) {
    ws()
    if (P > L) fail("unexpected end of input")
    c = substr(S, P, 1)
    id = ++N
    if (c == "{") {
        TYPE[id] = "o"
        P++
        ws()
        if (substr(S, P, 1) == "}") { P++; CNT[id] = 0; return id }
        cnt = 0
        while (1) {
            ws()
            if (substr(S, P, 1) != "\"") fail("expected object key")
            k = parse_string()
            ws()
            if (substr(S, P, 1) != ":") fail("expected colon")
            P++
            cnt++
            for (j = 1; j < cnt; j++) if (KEY[id, j] == k) fail("duplicate key")
            KEY[id, cnt] = k
            CH[id, cnt] = parse_value()
            ws()
            c = substr(S, P, 1)
            if (c == ",") { P++; continue }
            if (c == "}") { P++; break }
            fail("expected , or } in object")
        }
        CNT[id] = cnt
        return id
    }
    if (c == "[") {
        TYPE[id] = "a"
        P++
        ws()
        if (substr(S, P, 1) == "]") { P++; CNT[id] = 0; return id }
        cnt = 0
        while (1) {
            cnt++
            CH[id, cnt] = parse_value()
            ws()
            c = substr(S, P, 1)
            if (c == ",") { P++; continue }
            if (c == "]") { P++; break }
            fail("expected , or ] in array")
        }
        CNT[id] = cnt
        return id
    }
    if (c == "\"") {
        TYPE[id] = "s"
        VAL[id] = parse_string()
        return id
    }
    lit = substr(S, P, 5)
    if (substr(lit, 1, 4) == "true") { TYPE[id] = "t"; VAL[id] = "true"; P += 4; return id }
    if (lit == "false") { TYPE[id] = "f"; VAL[id] = "false"; P += 5; return id }
    if (substr(lit, 1, 4) == "null") { TYPE[id] = "z"; VAL[id] = "null"; P += 4; return id }
    if (c == "-" || (c >= "0" && c <= "9")) {
        rest = substr(S, P)
        if (!match(rest, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) fail("bad number")
        TYPE[id] = "n"
        VAL[id] = substr(rest, 1, RLENGTH)
        P += RLENGTH
        return id
    }
    fail("unexpected character")
}

function parse_text(text) {
    S = text
    L = length(S)
    P = 1
    N = 0
    v = parse_value()
    ws()
    if (P <= L) fail("trailing data after JSON value")
    return v
}

function getkey(obj, key,   i) {
    for (i = 1; i <= CNT[obj]; i++) if (KEY[obj, i] == key) return CH[obj, i]
    return 0
}

function jesc(s,   out, i, c, n) {
    out = ""
    n = length(s)
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\"") out = out "\\\""
        else if (c == "\\") out = out "\\\\"
        else if (c < " ") {
            if (c in ESC) out = out ESC[c]
            else out = out sprintf("\\u%04x", ORD[c])
        } else out = out c
    }
    return out
}

function run_gate(   line, r, root, kind, kv, payload, rd, seen) {
    seen = 0
    while (1) {
        r = (getline line < AWK_FILE)
        if (r <= 0) break
        if (seen) fail("record after result record")
        root = parse_text(line)
        if (TYPE[root] != "o" || CNT[root] != 2) fail("gate record must be an object with kind and payload")
        kind = getkey(root, "kind")
        if (!kind || TYPE[kind] != "s") fail("gate record kind must be a string")
        kv = VAL[kind]
        if (kv != "log" && kv != "progress" && kv != "result") fail("unknown or disallowed gate kind")
        payload = getkey(root, kv)
        if (!payload || TYPE[payload] != "o") fail("gate payload missing or not an object")
        if (kv == "result") {
            rd = getkey(payload, "ready")
            if (!rd || TYPE[rd] != "t") fail("result.ready must be boolean true")
            seen = 1
        }
    }
    if (r < 0) fail("cannot read gate.jsonl")
    if (!seen) fail("no result record in gate.jsonl")
    exit 0
}

function run_groups(   text, line, r, root, i, g, mem, j, mm, en, pr, nm, nmv, a, b, out_names) {
    text = ""
    while (1) {
        r = (getline line < AWK_FILE)
        if (r <= 0) break
        text = text line "\n"
    }
    if (r < 0) fail("cannot read groups.json")
    root = parse_text(text)
    if (TYPE[root] != "a") fail("groups.json must be a JSON array")
    for (i = 1; i <= CNT[root]; i++) {
        g = CH[root, i]
        if (TYPE[g] != "o") fail("group must be an object")
        mem = getkey(g, "members")
        if (!mem || TYPE[mem] != "a") fail("group members must be an array")
        for (j = 1; j <= CNT[mem]; j++) {
            mm = CH[mem, j]
            if (TYPE[mm] != "o") fail("member must be an object")
            en = getkey(mm, "enabled")
            if (!en || (TYPE[en] != "t" && TYPE[en] != "f")) fail("member enabled must be boolean")
            if (TYPE[en] == "f") continue
            pr = getkey(mm, "primary")
            if (!pr || (TYPE[pr] != "t" && TYPE[pr] != "f")) fail("enabled member primary must be boolean")
            nm = getkey(mm, "name")
            if (!nm || TYPE[nm] != "s" || VAL[nm] == "") fail("enabled member name must be a nonempty string")
            if (TYPE[pr] == "t") {
                nmv = VAL[nm]
                if (!(nmv in SEEN)) {
                    SEEN[nmv] = 1
                    NN++
                    NAMES[NN] = nmv
                }
            }
        }
    }
    if (NN != 2) fail("expected exactly two distinct primary names")
    a = NAMES[1]
    b = NAMES[2]
    if ((a "") > (b "")) { t = a; a = b; b = t }
    printf "[\"%s\",\"%s\"]\n", jesc(a), jesc(b)
    exit 0
}

BEGIN {
    SIMPLE["\""] = "\""
    SIMPLE["\\"] = "\\"
    SIMPLE["/"] = "/"
    SIMPLE["b"] = sprintf("%c", 8)
    SIMPLE["f"] = sprintf("%c", 12)
    SIMPLE["n"] = sprintf("%c", 10)
    SIMPLE["r"] = sprintf("%c", 13)
    SIMPLE["t"] = sprintf("%c", 9)
    for (i = 0; i < 32; i++) ORD[sprintf("%c", i)] = i
    ESC[sprintf("%c", 8)] = "\\b"
    ESC[sprintf("%c", 12)] = "\\f"
    ESC[sprintf("%c", 10)] = "\\n"
    ESC[sprintf("%c", 13)] = "\\r"
    ESC[sprintf("%c", 9)] = "\\t"
    AWK_FILE = ENVIRON["AWK_FILE"]
    if (ENVIRON["AWK_MODE"] == "gate") run_gate()
    else run_groups()
    exit 1
}
AWK

if [[ $# -lt 1 ]]; then
    fail "usage: solution.sh ROOT [ARGS...]"
fi

ROOT=$1
[[ -d $ROOT ]] || fail "ROOT is not a directory"

GATE=$ROOT/gate.jsonl
GROUPS_F=$ROOT/groups.json
ROUTE=$ROOT/route.json

[[ -f $GATE && ! -L $GATE ]] || fail "gate.jsonl must be a regular file"
[[ -f $GROUPS_F && ! -L $GROUPS_F ]] || fail "groups.json must be a regular file"
if [[ -e $ROUTE || -L $ROUTE ]]; then
    [[ -f $ROUTE && ! -L $ROUTE ]] || fail "route.json must be a regular file if present"
fi

iconv -f UTF-8 -t UTF-8 < "$GATE" > /dev/null 2>&1 || fail "gate.jsonl is not valid UTF-8"
iconv -f UTF-8 -t UTF-8 < "$GROUPS_F" > /dev/null 2>&1 || fail "groups.json is not valid UTF-8"

LC_ALL=C AWK_MODE=gate AWK_FILE=$GATE awk "$AWK_PROG" > /dev/null || fail "gate check failed"

OUT=$(LC_ALL=C AWK_MODE=groups AWK_FILE=$GROUPS_F awk "$AWK_PROG")
rc=$?
[[ $rc -eq 0 ]] || fail "groups check failed"
[[ -n $OUT ]] || fail "empty route output"

printf '%s\n' "$OUT" > "$ROUTE" || fail "cannot write route.json"
exit 0

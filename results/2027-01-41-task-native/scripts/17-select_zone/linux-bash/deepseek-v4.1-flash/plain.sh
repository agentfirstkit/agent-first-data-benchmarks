#!/bin/bash
export LC_ALL=C
set -u

if [ "$#" -ne 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ] || [ ! -d "$root" ]; then
    exit 1
fi

ctx="$root/context.json"
if [ ! -f "$ctx" ] || [ -L "$ctx" ]; then
    exit 1
fi

awk_prog='
BEGIN {
    RS = "\001\002\003"
    for (i = 0; i < 256; i++) {
        c = sprintf("%c", i)
        if (length(c) == 1) ORD[c] = i
    }
    KEY_PROFILE = ascii_canon("profile")
    KEY_NETWORK = ascii_canon("network")
    KEY_ZONE = ascii_canon("zone")
    C_HOLD = ascii_canon("hold")
    C_HOME = ascii_canon("home")
    C_AWAY = ascii_canon("away")
    if (MODE == "client") TARGET_CANON = ascii_canon(TARGET)
}

function ascii_canon(str,    i, res, ch) {
    res = ""
    for (i = 1; i <= length(str); i++) {
        ch = substr(str, i, 1)
        res = res ORD[ch] ","
    }
    return res
}

function code_at(pos,    ch) {
    if (pos < 1 || pos > N) return -1
    ch = substr(S, pos, 1)
    if (ch in ORD) return ORD[ch]
    return 0
}

function skip_ws(    ch) {
    while (P <= N) {
        ch = code_at(P)
        if (ch == 32 || ch == 9 || ch == 10 || ch == 13) {
            P++
        } else {
            break
        }
    }
}

function hex4_at(pos,    i, ch, v, h) {
    v = 0
    for (i = 0; i < 4; i++) {
        if (pos + i > N) return -1
        ch = code_at(pos + i)
        if (ch >= 48 && ch <= 57) h = ch - 48
        else if (ch >= 65 && ch <= 70) h = ch - 55
        else if (ch >= 97 && ch <= 102) h = ch - 87
        else return -1
        v = v * 16 + h
    }
    return v
}

function parse_hex4(    v) {
    v = hex4_at(P)
    if (v < 0) return -1
    P += 4
    return v
}

function parse_utf8_at(pos,    b1, b2, len, cp, i, b) {
    b1 = code_at(pos)
    if (b1 >= 194 && b1 <= 223) {
        len = 2
        cp = b1 - 192
    } else if (b1 >= 224 && b1 <= 239) {
        len = 3
        cp = b1 - 224
    } else if (b1 >= 240 && b1 <= 244) {
        len = 4
        cp = b1 - 240
    } else {
        UTF_LEN = 0
        return -1
    }
    if (pos + len - 1 > N) {
        UTF_LEN = 0
        return -1
    }
    for (i = 1; i < len; i++) {
        b = code_at(pos + i)
        if (b < 128 || b > 191) {
            UTF_LEN = 0
            return -1
        }
        cp = cp * 64 + (b - 128)
    }
    if (len == 2) {
        if (cp < 128) {
            UTF_LEN = 0
            return -1
        }
    } else if (len == 3) {
        if (cp < 2048 || (cp >= 55296 && cp <= 57343)) {
            UTF_LEN = 0
            return -1
        }
    } else {
        if (cp < 65536 || cp > 1114111) {
            UTF_LEN = 0
            return -1
        }
    }
    UTF_LEN = len
    return cp
}

function parse_string(    start, ch, cp, canon, u2) {
    if (P > N || code_at(P) != 34) return 0
    start = P
    P++
    canon = ""
    while (P <= N) {
        ch = code_at(P)
        if (ch == 34) {
            P++
            STR_START = start
            STR_END = P
            STR_CANON = canon
            return 1
        }
        if (ch == 92) {
            P++
            if (P > N) return 0
            ch = code_at(P)
            if (ch == 34 || ch == 92 || ch == 47) {
                canon = canon ch ","
                P++
            } else if (ch == 98) {
                canon = canon "8,"
                P++
            } else if (ch == 102) {
                canon = canon "12,"
                P++
            } else if (ch == 110) {
                canon = canon "10,"
                P++
            } else if (ch == 114) {
                canon = canon "13,"
                P++
            } else if (ch == 116) {
                canon = canon "9,"
                P++
            } else if (ch == 117) {
                P++
                cp = parse_hex4()
                if (cp < 0) return 0
                if (cp >= 55296 && cp <= 56319) {
                    if (P + 5 <= N && code_at(P) == 92 && code_at(P + 1) == 117) {
                        u2 = hex4_at(P + 2)
                        if (u2 >= 56320 && u2 <= 57343) {
                            cp = 65536 + (cp - 55296) * 1024 + (u2 - 56320)
                            P += 6
                        }
                    }
                }
                canon = canon cp ","
            } else {
                return 0
            }
        } else if (ch < 32) {
            return 0
        } else if (ch < 128) {
            canon = canon ch ","
            P++
        } else {
            cp = parse_utf8_at(P)
            if (cp < 0) return 0
            canon = canon cp ","
            P += UTF_LEN
        }
    }
    return 0
}

function parse_number(    ch) {
    if (P <= N && code_at(P) == 45) P++
    if (P > N) return 0
    ch = code_at(P)
    if (ch == 48) {
        P++
    } else if (ch >= 49 && ch <= 57) {
        P++
        while (P <= N) {
            ch = code_at(P)
            if (ch >= 48 && ch <= 57) P++
            else break
        }
    } else {
        return 0
    }
    if (P <= N && code_at(P) == 46) {
        P++
        if (P > N) return 0
        ch = code_at(P)
        if (ch < 48 || ch > 57) return 0
        while (P <= N) {
            ch = code_at(P)
            if (ch >= 48 && ch <= 57) P++
            else break
        }
    }
    if (P <= N) {
        ch = code_at(P)
        if (ch == 101 || ch == 69) {
            P++
            if (P <= N) {
                ch = code_at(P)
                if (ch == 43 || ch == 45) P++
            }
            if (P > N) return 0
            ch = code_at(P)
            if (ch < 48 || ch > 57) return 0
            while (P <= N) {
                ch = code_at(P)
                if (ch >= 48 && ch <= 57) P++
                else break
            }
        }
    }
    return 1
}

function parse_value(    ch) {
    skip_ws()
    if (P > N) return 0
    ch = code_at(P)
    if (ch == 123) return parse_object_generic()
    if (ch == 91) return parse_array()
    if (ch == 34) {
        if (!parse_string()) return 0
        VAL_TYPE = "string"
        VAL_START = STR_START
        VAL_END = STR_END
        VAL_CANON = STR_CANON
        return 1
    }
    if (ch == 45 || (ch >= 48 && ch <= 57)) {
        if (!parse_number()) return 0
        VAL_TYPE = "number"
        return 1
    }
    if (ch == 116) {
        if (P + 3 > N || substr(S, P, 4) != "true") return 0
        P += 4
        VAL_TYPE = "boolean"
        return 1
    }
    if (ch == 102) {
        if (P + 4 > N || substr(S, P, 5) != "false") return 0
        P += 5
        VAL_TYPE = "boolean"
        return 1
    }
    if (ch == 110) {
        if (P + 3 > N || substr(S, P, 4) != "null") return 0
        P += 4
        VAL_TYPE = "null"
        return 1
    }
    return 0
}

function parse_object_generic(    seen, keycanon, ch, closed) {
    P++
    skip_ws()
    closed = 0
    if (P <= N && code_at(P) == 125) {
        P++
        closed = 1
    }
    while (!closed) {
        skip_ws()
        if (P > N || code_at(P) != 34) return 0
        if (!parse_string()) return 0
        keycanon = STR_CANON
        if (keycanon in seen) return 0
        seen[keycanon] = 1
        skip_ws()
        if (P > N || code_at(P) != 58) return 0
        P++
        if (!parse_value()) return 0
        skip_ws()
        if (P > N) return 0
        ch = code_at(P)
        if (ch == 44) {
            P++
            skip_ws()
            if (P > N || code_at(P) == 125) return 0
        } else if (ch == 125) {
            P++
            closed = 1
        } else {
            return 0
        }
    }
    VAL_TYPE = "object"
    return 1
}

function parse_array(    ch, closed) {
    P++
    skip_ws()
    closed = 0
    if (P <= N && code_at(P) == 93) {
        P++
        closed = 1
    }
    while (!closed) {
        if (!parse_value()) return 0
        skip_ws()
        if (P > N) return 0
        ch = code_at(P)
        if (ch == 44) {
            P++
            skip_ws()
            if (P > N || code_at(P) == 93) return 0
        } else if (ch == 93) {
            P++
            closed = 1
        } else {
            return 0
        }
    }
    VAL_TYPE = "array"
    return 1
}

function parse_context(    seen, keycanon, ch, closed, have_profile) {
    skip_ws()
    if (P > N || code_at(P) != 123) return 0
    P++
    skip_ws()
    closed = 0
    have_profile = 0
    if (P <= N && code_at(P) == 125) {
        P++
        closed = 1
    }
    while (!closed) {
        skip_ws()
        if (P > N || code_at(P) != 34) return 0
        if (!parse_string()) return 0
        keycanon = STR_CANON
        if (keycanon in seen) return 0
        seen[keycanon] = 1
        skip_ws()
        if (P > N || code_at(P) != 58) return 0
        P++
        if (keycanon == KEY_PROFILE) {
            if (!parse_value()) return 0
            if (VAL_TYPE != "string") return 0
            PROFILE_CANON = VAL_CANON
            have_profile = 1
        } else {
            if (!parse_value()) return 0
        }
        skip_ws()
        if (P > N) return 0
        ch = code_at(P)
        if (ch == 44) {
            P++
            skip_ws()
            if (P > N || code_at(P) == 125) return 0
        } else if (ch == 125) {
            P++
            closed = 1
        } else {
            return 0
        }
    }
    if (!have_profile) return 0
    return 1
}

function parse_network(    seen, keycanon, ch, closed, have_zone) {
    skip_ws()
    if (P > N || code_at(P) != 123) return 0
    P++
    skip_ws()
    closed = 0
    have_zone = 0
    if (P <= N && code_at(P) == 125) {
        P++
        closed = 1
    }
    while (!closed) {
        skip_ws()
        if (P > N || code_at(P) != 34) return 0
        if (!parse_string()) return 0
        keycanon = STR_CANON
        if (keycanon in seen) return 0
        seen[keycanon] = 1
        skip_ws()
        if (P > N || code_at(P) != 58) return 0
        P++
        if (keycanon == KEY_ZONE) {
            if (!parse_value()) return 0
            if (VAL_TYPE != "string") return 0
            ZONE_CANON = VAL_CANON
            ZONE_START = VAL_START
            ZONE_END = VAL_END
            have_zone = 1
        } else {
            if (!parse_value()) return 0
        }
        skip_ws()
        if (P > N) return 0
        ch = code_at(P)
        if (ch == 44) {
            P++
            skip_ws()
            if (P > N || code_at(P) == 125) return 0
        } else if (ch == 125) {
            P++
            closed = 1
        } else {
            return 0
        }
    }
    if (!have_zone) return 0
    return 1
}

function parse_client(    seen, keycanon, ch, closed, have_network) {
    skip_ws()
    if (P > N || code_at(P) != 123) return 0
    P++
    skip_ws()
    closed = 0
    have_network = 0
    if (P <= N && code_at(P) == 125) {
        P++
        closed = 1
    }
    while (!closed) {
        skip_ws()
        if (P > N || code_at(P) != 34) return 0
        if (!parse_string()) return 0
        keycanon = STR_CANON
        if (keycanon in seen) return 0
        seen[keycanon] = 1
        skip_ws()
        if (P > N || code_at(P) != 58) return 0
        P++
        if (keycanon == KEY_NETWORK) {
            if (!parse_network()) return 0
            have_network = 1
        } else {
            if (!parse_value()) return 0
        }
        skip_ws()
        if (P > N) return 0
        ch = code_at(P)
        if (ch == 44) {
            P++
            skip_ws()
            if (P > N || code_at(P) == 125) return 0
        } else if (ch == 125) {
            P++
            closed = 1
        } else {
            return 0
        }
    }
    if (!have_network) return 0
    return 1
}

{
    if (NR == 1) S = $0
    else MULTI = 1
}

END {
    if (NR != 1 || MULTI) exit 1
    N = length(S)
    P = 1
    if (MODE == "context") {
        if (!parse_context()) exit 1
        skip_ws()
        if (P != N + 1) exit 1
        if (PROFILE_CANON == C_HOLD) print "hold"
        else if (PROFILE_CANON == C_HOME) print "home"
        else if (PROFILE_CANON == C_AWAY) print "away"
        else exit 1
    } else if (MODE == "client") {
        if (!parse_client()) exit 1
        skip_ws()
        if (P != N + 1) exit 1
        if (ZONE_CANON == TARGET_CANON) print "ok"
        else print "change " ZONE_START " " ZONE_END
    } else {
        exit 1
    }
}
'

profile=$(awk -v MODE=context "$awk_prog" < "$ctx")
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 1
fi

case "$profile" in
    hold)
        exit 0
        ;;
    home)
        target=local
        ;;
    away)
        target=edge
        ;;
    *)
        exit 1
        ;;
esac

client="$root/client.json"
if [ ! -f "$client" ] || [ -L "$client" ]; then
    exit 1
fi

meta=$(awk -v MODE=client -v TARGET="$target" "$awk_prog" < "$client")
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 1
fi

case "$meta" in
    ok)
        exit 0
        ;;
    "change "*)
        rest=${meta#change }
        start=${rest%% *}
        end=${rest#* }
        ;;
    *)
        exit 1
        ;;
esac

case "$start" in
    ""|*[!0-9]*)
        exit 1
        ;;
esac
case "$end" in
    ""|*[!0-9]*)
        exit 1
        ;;
esac

tmp=""
cleanup() {
    if [ -n "$tmp" ]; then
        rm -f -- "$tmp" 2>/dev/null || true
    fi
}
trap cleanup EXIT HUP INT TERM

tmp=$(mktemp -- "$root/.solution.tmp.XXXXXX")
rc=$?
if [ "$rc" -ne 0 ] || [ -z "$tmp" ]; then
    tmp=""
    exit 1
fi

awk -v START="$start" -v ENDPOS="$end" -v REPL="$target" '
BEGIN { RS = "\001\002\003" }
{
    if (NR == 1) {
        printf "%s", substr($0, 1, START - 1) "\"" REPL "\"" substr($0, ENDPOS)
    } else {
        BAD = 1
    }
}
END {
    if (NR != 1 || BAD) exit 1
}
' < "$client" > "$tmp"
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 1
fi

cat < "$tmp" > "$client"
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 1
fi

rm -f -- "$tmp"
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 1
fi
tmp=""
exit 0

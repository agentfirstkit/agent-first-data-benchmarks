#!/bin/bash

set -o pipefail
export LC_ALL=C

if [ "$#" -lt 1 ]; then
    exit 1
fi

ROOT=$1
engine="$ROOT/engine.json"

if [ ! -d "$ROOT" ]; then
    exit 1
fi
if [ ! -f "$engine" ]; then
    exit 1
fi

AWK_PROG='
BEGIN {
    RS = "\001"
    BSEQ = ""
    for (i = 0; i <= 255; i++) {
        BSEQ = BSEQ sprintf("%c", i)
    }
    ERR = 0
    POS = 1
    N = 0
    BAD = 0
    SENT = sprintf("%c", 1)
    LIMITS_SEEN = 0
    WORKER_SEEN = 0
    WORKER_TYPE = ""
    WORKER_ISINT = 0
    WORKER_START = 0
    WORKER_END = 0
    WORKER_RAW = ""
    LAST_TYPE = ""
    LAST_ISINT = 0
    LAST_START = 0
    LAST_END = 0
    LAST_RAW = ""
    STR = ""
}
function bval(c) {
    return index(BSEQ, c) - 1
}
function byteat(i, c) {
    if (i < 1 || i > N) return -1
    c = substr(DATA, i, 1)
    return index(BSEQ, c) - 1
}
function iscont(v) {
    return (v >= 128 && v <= 191)
}
function isdig(c, v) {
    v = bval(c)
    return (v >= 48 && v <= 57)
}
function hexval(c, v) {
    v = bval(c)
    if (v >= 48 && v <= 57) return v - 48
    if (v >= 65 && v <= 70) return v - 55
    if (v >= 97 && v <= 102) return v - 87
    return -1
}
function skip_ws(c) {
    while (POS <= N) {
        c = substr(DATA, POS, 1)
        if (c == " " || c == "\t" || c == "\n" || c == "\r") {
            POS++
        } else {
            break
        }
    }
}
function parse_string(decode, c, b, e, d1, d2, d3, d4, code, b1, b2, b3) {
    if (ERR) return
    STR = ""
    if (POS > N || substr(DATA, POS, 1) != "\"") {
        ERR = 1
        return
    }
    POS++
    while (POS <= N) {
        c = substr(DATA, POS, 1)
        if (c == "\"") {
            POS++
            return
        }
        if (c == "\\") {
            POS++
            if (POS > N) {
                ERR = 1
                return
            }
            e = substr(DATA, POS, 1)
            POS++
            if (e == "\"" || e == "\\" || e == "/") {
                if (decode) STR = STR e
            } else if (e == "b" || e == "f" || e == "n" || e == "r" || e == "t") {
                if (decode) STR = STR SENT
            } else if (e == "u") {
                if (POS + 3 > N) {
                    ERR = 1
                    return
                }
                d1 = hexval(substr(DATA, POS, 1))
                d2 = hexval(substr(DATA, POS + 1, 1))
                d3 = hexval(substr(DATA, POS + 2, 1))
                d4 = hexval(substr(DATA, POS + 3, 1))
                if (d1 < 0 || d2 < 0 || d3 < 0 || d4 < 0) {
                    ERR = 1
                    return
                }
                code = d1 * 4096 + d2 * 256 + d3 * 16 + d4
                POS += 4
                if (decode) {
                    if (code >= 32 && code <= 126) {
                        STR = STR sprintf("%c", code)
                    } else {
                        STR = STR SENT
                    }
                }
            } else {
                ERR = 1
                return
            }
        } else {
            b = bval(c)
            if (b < 32) {
                ERR = 1
                return
            }
            if (b < 128) {
                if (decode) STR = STR c
                POS++
            } else {
                if (b >= 194 && b <= 223) {
                    b1 = byteat(POS + 1)
                    if (!iscont(b1)) {
                        ERR = 1
                        return
                    }
                    POS += 2
                } else if (b >= 224 && b <= 239) {
                    b1 = byteat(POS + 1)
                    b2 = byteat(POS + 2)
                    if (b == 224) {
                        if (!(b1 >= 160 && b1 <= 191)) {
                            ERR = 1
                            return
                        }
                    } else if (b == 237) {
                        if (!(b1 >= 128 && b1 <= 159)) {
                            ERR = 1
                            return
                        }
                    } else {
                        if (!(b1 >= 128 && b1 <= 191)) {
                            ERR = 1
                            return
                        }
                    }
                    if (!iscont(b2)) {
                        ERR = 1
                        return
                    }
                    POS += 3
                } else if (b >= 240 && b <= 244) {
                    b1 = byteat(POS + 1)
                    b2 = byteat(POS + 2)
                    b3 = byteat(POS + 3)
                    if (b == 240) {
                        if (!(b1 >= 144 && b1 <= 191)) {
                            ERR = 1
                            return
                        }
                    } else if (b == 244) {
                        if (!(b1 >= 128 && b1 <= 143)) {
                            ERR = 1
                            return
                        }
                    } else {
                        if (!(b1 >= 128 && b1 <= 191)) {
                            ERR = 1
                            return
                        }
                    }
                    if (!iscont(b2) || !iscont(b3)) {
                        ERR = 1
                        return
                    }
                    POS += 4
                } else {
                    ERR = 1
                    return
                }
                if (decode) STR = STR SENT
            }
        }
    }
    ERR = 1
}
function parse_number(c, start, v) {
    start = POS
    if (POS <= N && substr(DATA, POS, 1) == "-") POS++
    if (POS > N) {
        ERR = 1
        return
    }
    c = substr(DATA, POS, 1)
    if (c == "0") {
        POS++
        if (POS <= N && isdig(substr(DATA, POS, 1))) {
            ERR = 1
            return
        }
    } else if (isdig(c)) {
        POS++
        while (POS <= N && isdig(substr(DATA, POS, 1))) POS++
    } else {
        ERR = 1
        return
    }
    LAST_ISINT = 1
    if (POS <= N && substr(DATA, POS, 1) == ".") {
        LAST_ISINT = 0
        POS++
        if (POS > N || !isdig(substr(DATA, POS, 1))) {
            ERR = 1
            return
        }
        while (POS <= N && isdig(substr(DATA, POS, 1))) POS++
    }
    if (POS <= N) {
        c = substr(DATA, POS, 1)
        if (c == "e" || c == "E") {
            LAST_ISINT = 0
            POS++
            if (POS <= N) {
                c = substr(DATA, POS, 1)
                if (c == "+" || c == "-") POS++
            }
            if (POS > N || !isdig(substr(DATA, POS, 1))) {
                ERR = 1
                return
            }
            while (POS <= N && isdig(substr(DATA, POS, 1))) POS++
        }
    }
    LAST_TYPE = "number"
    LAST_START = start
    LAST_END = POS
    LAST_RAW = substr(DATA, start, POS - start)
}
function parse_value(ctx, c, st) {
    if (ERR) return
    skip_ws()
    if (POS > N) {
        ERR = 1
        return
    }
    LAST_TYPE = ""
    LAST_ISINT = 0
    LAST_START = 0
    LAST_END = 0
    LAST_RAW = ""
    st = POS
    c = substr(DATA, POS, 1)
    if (c == "{") {
        parse_object(ctx)
        if (ERR) return
        LAST_TYPE = "object"
        LAST_START = st
        LAST_END = POS
        LAST_ISINT = 0
        LAST_RAW = ""
    } else if (c == "[") {
        parse_array()
        if (ERR) return
        LAST_TYPE = "array"
        LAST_START = st
        LAST_END = POS
        LAST_ISINT = 0
        LAST_RAW = ""
    } else if (c == "\"") {
        parse_string(0)
        if (ERR) return
        LAST_TYPE = "string"
        LAST_START = st
        LAST_END = POS
        LAST_ISINT = 0
        LAST_RAW = ""
    } else if (c == "t") {
        if (substr(DATA, POS, 4) != "true") {
            ERR = 1
            return
        }
        POS += 4
        LAST_TYPE = "bool"
        LAST_START = st
        LAST_END = POS
        LAST_ISINT = 0
        LAST_RAW = "true"
    } else if (c == "f") {
        if (substr(DATA, POS, 5) != "false") {
            ERR = 1
            return
        }
        POS += 5
        LAST_TYPE = "bool"
        LAST_START = st
        LAST_END = POS
        LAST_ISINT = 0
        LAST_RAW = "false"
    } else if (c == "n") {
        if (substr(DATA, POS, 4) != "null") {
            ERR = 1
            return
        }
        POS += 4
        LAST_TYPE = "null"
        LAST_START = st
        LAST_END = POS
        LAST_ISINT = 0
        LAST_RAW = "null"
    } else if (c == "-" || isdig(c)) {
        parse_number()
    } else {
        ERR = 1
        return
    }
}
function parse_array(c) {
    POS++
    skip_ws()
    if (POS > N) {
        ERR = 1
        return
    }
    if (substr(DATA, POS, 1) == "]") {
        POS++
        return
    }
    while (!ERR) {
        parse_value(-1)
        if (ERR) return
        skip_ws()
        if (POS > N) {
            ERR = 1
            return
        }
        c = substr(DATA, POS, 1)
        if (c == ",") {
            POS++
            skip_ws()
            if (POS > N) {
                ERR = 1
                return
            }
        } else if (c == "]") {
            POS++
            return
        } else {
            ERR = 1
            return
        }
    }
}
function parse_object(ctx, k, childctx, c) {
    POS++
    skip_ws()
    if (POS > N) {
        ERR = 1
        return
    }
    if (substr(DATA, POS, 1) == "}") {
        POS++
        return
    }
    while (!ERR) {
        skip_ws()
        if (POS > N || substr(DATA, POS, 1) != "\"") {
            ERR = 1
            return
        }
        parse_string(1)
        if (ERR) return
        k = STR
        skip_ws()
        if (POS > N || substr(DATA, POS, 1) != ":") {
            ERR = 1
            return
        }
        POS++
        childctx = -1
        if (ctx == 0 && k == "limits") {
            LIMITS_SEEN++
            childctx = 1
        } else if (ctx == 1 && k == "workers") {
            WORKER_SEEN++
            childctx = 2
        }
        parse_value(childctx)
        if (ERR) return
        if (ctx == 1 && k == "workers") {
            if (LAST_TYPE == "number") {
                WORKER_TYPE = "number"
                WORKER_ISINT = LAST_ISINT
                WORKER_START = LAST_START
                WORKER_END = LAST_END
                WORKER_RAW = LAST_RAW
            } else {
                WORKER_TYPE = LAST_TYPE
                WORKER_ISINT = 0
                WORKER_START = 0
                WORKER_END = 0
                WORKER_RAW = ""
            }
        }
        skip_ws()
        if (POS > N) {
            ERR = 1
            return
        }
        c = substr(DATA, POS, 1)
        if (c == ",") {
            POS++
            skip_ws()
            if (POS > N) {
                ERR = 1
                return
            }
        } else if (c == "}") {
            POS++
            return
        } else {
            ERR = 1
            return
        }
    }
}
{
    if (NR == 1) {
        DATA = $0
    } else {
        BAD = 1
    }
}
END {
    if (NR != 1 || BAD) exit 1
    N = length(DATA)
    if (mode == "transform") {
        if (OLDSTART < 1 || OLDEND <= OLDSTART || OLDEND > N + 1) exit 1
        printf "%s%s%s", substr(DATA, 1, OLDSTART - 1), "12", substr(DATA, OLDEND)
        exit 0
    }
    POS = 1
    parse_value(0)
    if (!ERR) {
        skip_ws()
        if (POS <= N) ERR = 1
    }
    if (ERR) exit 2
    if (WORKER_SEEN != 1) exit 3
    if (WORKER_TYPE != "number" || WORKER_ISINT != 1) exit 4
    if (WORKER_RAW == "12") {
        print "UNCHANGED"
        exit 0
    }
    printf "REPLACE %d %d\n", WORKER_START, WORKER_END
    exit 0
}
'

result=$(
    { cat -- "$engine" || exit 1; printf '\001'; } |
        LC_ALL=C awk -v mode=validate "$AWK_PROG"
)
status=$?
if [ "$status" -ne 0 ]; then
    exit 1
fi

start=""
end=""
read -r tag start end <<< "$result" || exit 1

if [ "$tag" = "UNCHANGED" ]; then
    if [ -n "$start" ] || [ -n "$end" ]; then
        exit 1
    fi
    exit 0
fi

if [ "$tag" != "REPLACE" ] || [ -z "$start" ] || [ -z "$end" ]; then
    exit 1
fi

case "$start" in
    ''|*[!0-9]*) exit 1 ;;
esac
case "$end" in
    ''|*[!0-9]*) exit 1 ;;
esac

tmp=""
cleanup() {
    if [ -n "$tmp" ] && [ -e "$tmp" ]; then
        rm -f -- "$tmp" || true
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp -- "$ROOT/.engine.json.XXXXXX") || {
    tmp=""
    exit 1
}

{
    cat -- "$engine" || exit 1
    printf '\001'
} | LC_ALL=C awk -v mode=transform -v OLDSTART="$start" -v OLDEND="$end" "$AWK_PROG" > "$tmp"
status=$?
if [ "$status" -ne 0 ]; then
    exit 1
fi

if ! chmod --reference="$engine" -- "$tmp"; then
    exit 1
fi

if ! mv -f -- "$tmp" "$engine"; then
    exit 1
fi
tmp=""
exit 0

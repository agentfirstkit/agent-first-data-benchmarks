#!/bin/bash
set -u
set -o pipefail

if [ "$#" -lt 1 ]; then
    exit 2
fi

ROOT=$1
if [ -z "$ROOT" ]; then
    exit 2
fi

if ! [ -d "$ROOT" ]; then
    exit 2
fi
root_check=$ROOT
while [ -n "$root_check" ] && [ "${root_check%/}" != "$root_check" ]; do
    root_check=${root_check%/}
done
if [ -n "$root_check" ] && [ -L "$root_check" ]; then
    exit 2
fi

ticket="$ROOT/ticket.json"
if ! [ -f "$ticket" ] || [ -L "$ticket" ]; then
    exit 2
fi
if ! [ -r "$ticket" ]; then
    exit 2
fi

nul_count=$(LC_ALL=C tr -cd '\000' < "$ticket" | LC_ALL=C wc -c) || exit 2
nul_count=${nul_count//[[:space:]]/}
if [ -z "$nul_count" ] || [ "$nul_count" != "0" ]; then
    exit 2
fi

if ! iconv -f UTF-8 -t UTF-8 < "$ticket" > /dev/null 2>&1; then
    exit 2
fi

size=$(LC_ALL=C wc -c < "$ticket") || exit 2
size=${size//[[:space:]]/}
if [ -z "$size" ]; then
    exit 2
fi

AWK_SCRIPT=$(cat <<'AWK_EOF'
function fail() {
    exit 2
}

function lit_hex(str,    i, out) {
    out = ""
    for (i = 1; i <= length(str); i++) {
        out = out hexbyte[ord[substr(str, i, 1)]]
    }
    return out
}

function utf8_hex(cp,    b1, b2, b3, b4) {
    if (cp < 128) {
        return hexbyte[cp]
    }
    if (cp < 2048) {
        b1 = 192 + int(cp / 64)
        b2 = 128 + (cp % 64)
        return hexbyte[b1] hexbyte[b2]
    }
    if (cp < 65536) {
        b1 = 224 + int(cp / 4096)
        b2 = 128 + (int(cp / 64) % 64)
        b3 = 128 + (cp % 64)
        return hexbyte[b1] hexbyte[b2] hexbyte[b3]
    }
    b1 = 240 + int(cp / 262144)
    b2 = 128 + (int(cp / 4096) % 64)
    b3 = 128 + (int(cp / 64) % 64)
    b4 = 128 + (cp % 64)
    return hexbyte[b1] hexbyte[b2] hexbyte[b3] hexbyte[b4]
}

function hex4_at(pos,    i, ch, v) {
    v = 0
    for (i = 0; i < 4; i++) {
        ch = substr(s, pos + i, 1)
        if (!(ch in hexv)) {
            return -1
        }
        v = v * 16 + hexv[ch]
    }
    return v
}

function parse4(    v) {
    v = hex4_at(p)
    if (v < 0) {
        fail()
    }
    p += 4
    return v
}

function skipws(    ch) {
    while (p <= N) {
        ch = substr(s, p, 1)
        if (ch == " " || ch == "\t" || ch == "\n" || ch == "\r") {
            p++
        } else {
            break
        }
    }
}

function parse_string(    id, ch, esc, u, lv, cp, b) {
    if (substr(s, p, 1) != "\"") {
        fail()
    }
    id = ++nodeN
    type[id] = "string"
    rawstart[id] = p
    p++
    canon[id] = ""
    while (1) {
        if (p > N) {
            fail()
        }
        ch = substr(s, p, 1)
        if (ch == "\"") {
            p++
            rawend[id] = p - 1
            return id
        }
        if (!(ch in ord)) {
            fail()
        }
        b = ord[ch]
        if (b < 32) {
            fail()
        }
        if (ch == "\\") {
            p++
            if (p > N) {
                fail()
            }
            esc = substr(s, p, 1)
            p++
            if (esc == "\"") {
                canon[id] = canon[id] "22"
            } else if (esc == "\\") {
                canon[id] = canon[id] "5c"
            } else if (esc == "/") {
                canon[id] = canon[id] "2f"
            } else if (esc == "b") {
                canon[id] = canon[id] "08"
            } else if (esc == "f") {
                canon[id] = canon[id] "0c"
            } else if (esc == "n") {
                canon[id] = canon[id] "0a"
            } else if (esc == "r") {
                canon[id] = canon[id] "0d"
            } else if (esc == "t") {
                canon[id] = canon[id] "09"
            } else if (esc == "u") {
                u = parse4()
                if (u >= 55296 && u <= 56319) {
                    cp = u
                    if (substr(s, p, 2) == "\\u") {
                        lv = hex4_at(p + 2)
                        if (lv >= 56320 && lv <= 57343) {
                            cp = 65536 + (u - 55296) * 1024 + (lv - 56320)
                            p += 6
                        }
                    }
                } else {
                    cp = u
                }
                canon[id] = canon[id] utf8_hex(cp)
            } else {
                fail()
            }
        } else {
            canon[id] = canon[id] hexbyte[b]
            p++
        }
    }
}

function parse_number(    id, st, ch) {
    id = ++nodeN
    type[id] = "number"
    st = p
    if (substr(s, p, 1) == "-") {
        p++
    }
    if (p > N) {
        fail()
    }
    ch = substr(s, p, 1)
    if (ch == "0") {
        p++
        if (p <= N) {
            ch = substr(s, p, 1)
            if (ch >= "0" && ch <= "9") {
                fail()
            }
        }
    } else if (ch >= "1" && ch <= "9") {
        p++
        while (p <= N) {
            ch = substr(s, p, 1)
            if (ch >= "0" && ch <= "9") {
                p++
            } else {
                break
            }
        }
    } else {
        fail()
    }
    if (p <= N && substr(s, p, 1) == ".") {
        p++
        ch = substr(s, p, 1)
        if (!(ch >= "0" && ch <= "9")) {
            fail()
        }
        while (p <= N) {
            ch = substr(s, p, 1)
            if (ch >= "0" && ch <= "9") {
                p++
            } else {
                break
            }
        }
    }
    if (p <= N) {
        ch = substr(s, p, 1)
        if (ch == "e" || ch == "E") {
            p++
            ch = substr(s, p, 1)
            if (ch == "+" || ch == "-") {
                p++
            }
            ch = substr(s, p, 1)
            if (!(ch >= "0" && ch <= "9")) {
                fail()
            }
            while (p <= N) {
                ch = substr(s, p, 1)
                if (ch >= "0" && ch <= "9") {
                    p++
                } else {
                    break
                }
            }
        }
    }
    rawstart[id] = st
    rawend[id] = p - 1
    return id
}

function parse_value(    id, ch) {
    skipws()
    if (p > N) {
        fail()
    }
    ch = substr(s, p, 1)
    if (ch == "{") {
        return parse_object()
    }
    if (ch == "[") {
        return parse_array()
    }
    if (ch == "\"") {
        return parse_string()
    }
    if (ch == "t") {
        if (substr(s, p, 4) == "true") {
            id = ++nodeN
            type[id] = "true"
            rawstart[id] = p
            p += 4
            rawend[id] = p - 1
            return id
        }
        fail()
    }
    if (ch == "f") {
        if (substr(s, p, 5) == "false") {
            id = ++nodeN
            type[id] = "false"
            rawstart[id] = p
            p += 5
            rawend[id] = p - 1
            return id
        }
        fail()
    }
    if (ch == "n") {
        if (substr(s, p, 4) == "null") {
            id = ++nodeN
            type[id] = "null"
            rawstart[id] = p
            p += 4
            rawend[id] = p - 1
            return id
        }
        fail()
    }
    if (ch == "-" || (ch >= "0" && ch <= "9")) {
        return parse_number()
    }
    fail()
}

function parse_object(    id, kcount, kid, vid, key, ch) {
    id = ++nodeN
    type[id] = "object"
    rawstart[id] = p
    mcount[id] = 0
    p++
    skipws()
    if (p > N) {
        fail()
    }
    if (substr(s, p, 1) == "}") {
        p++
        rawend[id] = p - 1
        return id
    }
    kcount = 0
    while (1) {
        skipws()
        if (substr(s, p, 1) != "\"") {
            fail()
        }
        kid = parse_string()
        skipws()
        if (substr(s, p, 1) != ":") {
            fail()
        }
        p++
        vid = parse_value()
        key = id SUBSEP canon[kid]
        if (key in seen) {
            fail()
        }
        seen[key] = 1
        kcount++
        mcount[id] = kcount
        mraws[id, kcount] = rawstart[kid]
        mrawe[id, kcount] = rawend[kid]
        mval[id, kcount] = vid
        mcanon[id, kcount] = canon[kid]
        skipws()
        if (p > N) {
            fail()
        }
        ch = substr(s, p, 1)
        if (ch == ",") {
            p++
            continue
        }
        if (ch == "}") {
            p++
            break
        }
        fail()
    }
    rawend[id] = p - 1
    return id
}

function parse_array(    id, ecount, vid, ch) {
    id = ++nodeN
    type[id] = "array"
    rawstart[id] = p
    acount[id] = 0
    p++
    skipws()
    if (p > N) {
        fail()
    }
    if (substr(s, p, 1) == "]") {
        p++
        rawend[id] = p - 1
        return id
    }
    ecount = 0
    while (1) {
        vid = parse_value()
        ecount++
        acount[id] = ecount
        aval[id, ecount] = vid
        skipws()
        if (p > N) {
            fail()
        }
        ch = substr(s, p, 1)
        if (ch == ",") {
            p++
            continue
        }
        if (ch == "]") {
            p++
            break
        }
        fail()
    }
    rawend[id] = p - 1
    return id
}

BEGIN {
    for (i = 1; i < 256; i++) {
        ch = sprintf("%c", i)
        if (length(ch) != 1) {
            exit 2
        }
        ord[ch] = i
        hexbyte[i] = sprintf("%02x", i)
    }
    hexbyte[0] = "00"
    h = "0123456789abcdef"
    for (i = 0; i < 16; i++) {
        hexv[substr(h, i + 1, 1)] = i
    }
    h2 = "0123456789ABCDEF"
    for (i = 0; i < 16; i++) {
        hexv[substr(h2, i + 1, 1)] = i
    }

    H_APPROVED = lit_hex("approved")
    H_STATE = lit_hex("state")
    H_HISTORY = lit_hex("history")
    H_DRAFT = lit_hex("draft")
    H_READY = lit_hex("ready")

    file = ENVIRON["TICKET"]
    s = ""
    while (1) {
        rc = (getline line < file)
        if (rc > 0) {
            s = s line "\n"
            continue
        }
        if (rc < 0) {
            fail()
        }
        break
    }
    close(file)

    if (length(s) > fsize) {
        s = substr(s, 1, length(s) - 1)
    }
    if (length(s) != fsize) {
        fail()
    }
    N = length(s)
    if (N == 0) {
        fail()
    }
    p = 1
    nodeN = 0
    root = parse_value()
    skipws()
    if (p != N + 1) {
        fail()
    }

    if (type[root] != "object") {
        fail()
    }
    approved_id = 0
    state_id = 0
    history_id = 0
    draft_id = 0
    for (i = 1; i <= mcount[root]; i++) {
        kc = mcanon[root, i]
        vid = mval[root, i]
        if (kc == H_APPROVED) {
            approved_id = vid
        } else if (kc == H_STATE) {
            state_id = vid
        } else if (kc == H_HISTORY) {
            history_id = vid
        } else if (kc == H_DRAFT) {
            draft_id = vid
        }
    }
    if (approved_id == 0 || state_id == 0 || history_id == 0) {
        fail()
    }
    if (type[approved_id] != "true") {
        fail()
    }
    if (type[state_id] != "string" || canon[state_id] != H_READY) {
        fail()
    }
    if (type[history_id] != "array") {
        fail()
    }

    if (mode == "check") {
        exit 0
    }

    out = "{"
    first = 1
    for (i = 1; i <= mcount[root]; i++) {
        kc = mcanon[root, i]
        if (kc == H_DRAFT) {
            continue
        }
        if (!first) {
            out = out ","
        }
        first = 0
        rk = substr(s, mraws[root, i], mrawe[root, i] - mraws[root, i] + 1)
        out = out rk ":"
        vid = mval[root, i]
        if (kc == H_STATE) {
            out = out "\"active\""
        } else if (kc == H_HISTORY) {
            out = out "["
            cnt = acount[vid]
            for (j = 1; j <= cnt; j++) {
                ev = aval[vid, j]
                if (j > 1) {
                    out = out ","
                }
                out = out substr(s, rawstart[ev], rawend[ev] - rawstart[ev] + 1)
            }
            if (cnt > 0) {
                out = out ","
            }
            out = out "\"active\""
            out = out "]"
        } else {
            out = out substr(s, rawstart[vid], rawend[vid] - rawstart[vid] + 1)
        }
    }
    out = out "}"
    print out
    exit 0
}
AWK_EOF
) || exit 2
if [ -z "$AWK_SCRIPT" ]; then
    exit 2
fi

if ! TICKET="$ticket" LC_ALL=C awk -v fsize="$size" -v mode="check" "$AWK_SCRIPT" > /dev/null; then
    exit 2
fi

tmp=""
cleanup() {
    if [ -n "$tmp" ] && [ -e "$tmp" ]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp -- "$ROOT/.ticket.json.XXXXXX") || exit 1
if ! TICKET="$ticket" LC_ALL=C awk -v fsize="$size" -v mode="write" "$AWK_SCRIPT" > "$tmp"; then
    exit 1
fi
if ! chmod --reference="$ticket" -- "$tmp"; then
    exit 1
fi
if ! mv -f -- "$tmp" "$ticket"; then
    exit 1
fi
tmp=""
trap - EXIT
trap - HUP INT TERM
exit 0

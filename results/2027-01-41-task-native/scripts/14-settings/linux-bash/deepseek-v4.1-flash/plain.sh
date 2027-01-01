LC_ALL=C
export LC_ALL

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ] || [ ! -d "$root" ]; then
    exit 1
fi

file=$root/settings.json
if [ ! -f "$file" ] || [ -L "$file" ]; then
    exit 1
fi

size=$(wc -c < "$file") || exit 1

SETTINGS_FILE="$file" awk -v expected_size="$size" '
BEGIN {
    for (i = 1; i < 256; i++) {
        ord_map[sprintf("%c", i)] = i
    }

    N = 0
    p = 1
    objseq = 0
    sync_seen = 0
    target_seen = 0
    target_false = 0
    target_start = 0
    target_end = 0

    RS = "\0"
    f = ENVIRON["SETTINGS_FILE"]
    r = (getline data < f)
    close(f)
    if (r < 0) exit 1
    N = length(data)
    if (N + 0 != expected_size + 0) exit 1
    if (N == 0) exit 1

    parse_value("root")
    skip_ws()
    if (p != N + 1) fail()
    if (!sync_seen || !target_seen) fail()

    if (target_false) {
        out = substr(data, 1, target_start - 1) "true" substr(data, target_end + 1)
        printf "%s", out > f
        if (close(f) != 0) exit 1
    }
    exit 0
}

function fail() {
    exit 1
}

function skip_ws(   c) {
    while (p <= N) {
        c = substr(data, p, 1)
        if (c == " " || c == "\t" || c == "\n" || c == "\r") {
            p++
        } else {
            break
        }
    }
}

function is_digit(c) {
    return (length(c) == 1 && c >= "0" && c <= "9")
}

function is_hex(c) {
    return (length(c) == 1 && ((c >= "0" && c <= "9") || (c >= "a" && c <= "f") || (c >= "A" && c <= "F")))
}

function hexval(c,   n) {
    n = ord_map[c]
    if (n >= 48 && n <= 57) return n - 48
    if (n >= 65 && n <= 70) return n - 55
    if (n >= 97 && n <= 102) return n - 87
    return -1
}

function read_hex4(   i, c, v, h) {
    v = 0
    for (i = 0; i < 4; i++) {
        c = substr(data, p, 1)
        if (!is_hex(c)) fail()
        h = hexval(c)
        v = v * 16 + h
        p++
    }
    return v
}

function append_byte(n) {
    return sprintf("%c", n)
}

function encode_cp(cp) {
    if (cp <= 127) {
        return sprintf("%c", cp)
    } else if (cp <= 2047) {
        return sprintf("%c%c", 192 + int(cp / 64), 128 + (cp % 64))
    } else if (cp <= 65535) {
        return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + (int(cp / 64) % 64), 128 + (cp % 64))
    } else {
        return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + (int(cp / 4096) % 64), 128 + (int(cp / 64) % 64), 128 + (cp % 64))
    }
}

function check_raw_utf8(pos,   b1, b2, b3, b4) {
    b1 = ord_map[substr(data, pos, 1)]
    if (b1 >= 194 && b1 <= 223) {
        b2 = ord_map[substr(data, pos + 1, 1)]
        if (b2 >= 128 && b2 <= 191) return 2
        return 0
    }
    if (b1 >= 224 && b1 <= 239) {
        b2 = ord_map[substr(data, pos + 1, 1)]
        b3 = ord_map[substr(data, pos + 2, 1)]
        if (!(b2 >= 128 && b2 <= 191 && b3 >= 128 && b3 <= 191)) return 0
        if (b1 == 224 && b2 < 160) return 0
        if (b1 == 237 && b2 > 159) return 0
        return 3
    }
    if (b1 >= 240 && b1 <= 244) {
        b2 = ord_map[substr(data, pos + 1, 1)]
        b3 = ord_map[substr(data, pos + 2, 1)]
        b4 = ord_map[substr(data, pos + 3, 1)]
        if (!(b2 >= 128 && b2 <= 191 && b3 >= 128 && b3 <= 191 && b4 >= 128 && b4 <= 191)) return 0
        if (b1 == 240 && b2 < 144) return 0
        if (b1 == 244 && b2 > 143) return 0
        return 4
    }
    return 0
}

function parse_string(   c, o, e, cp, hi, lo, n, raw) {
    if (substr(data, p, 1) != "\"") fail()
    p++
    out = ""
    while (p <= N) {
        c = substr(data, p, 1)
        if (c == "\"") {
            p++
            return out
        }
        if (c == "\\") {
            p++
            if (p > N) fail()
            e = substr(data, p, 1)
            p++
            if (e == "\"") out = out "\""
            else if (e == "\\") out = out "\\"
            else if (e == "/") out = out "/"
            else if (e == "b") out = out sprintf("%c", 8)
            else if (e == "f") out = out sprintf("%c", 12)
            else if (e == "n") out = out sprintf("%c", 10)
            else if (e == "r") out = out sprintf("%c", 13)
            else if (e == "t") out = out sprintf("%c", 9)
            else if (e == "u") {
                cp = read_hex4()
                if (cp >= 55296 && cp <= 56319) {
                    if (substr(data, p, 2) != "\\u") fail()
                    p += 2
                    lo = read_hex4()
                    if (lo < 56320 || lo > 57343) fail()
                    cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                } else if (cp >= 56320 && cp <= 57343) {
                    fail()
                }
                out = out encode_cp(cp)
            } else {
                fail()
            }
        } else {
            o = ord_map[c]
            if (o < 32) fail()
            if (o < 128) {
                out = out c
                p++
            } else {
                n = check_raw_utf8(p)
                if (n == 0) fail()
                out = out substr(data, p, n)
                p += n
            }
        }
    }
    fail()
}

function parse_number(   c) {
    if (substr(data, p, 1) == "-") p++
    c = substr(data, p, 1)
    if (c == "0") {
        p++
        c = substr(data, p, 1)
        if (is_digit(c)) fail()
    } else if (c >= "1" && c <= "9" && length(c) == 1) {
        p++
        while (p <= N && is_digit(substr(data, p, 1))) p++
    } else {
        fail()
    }
    if (substr(data, p, 1) == ".") {
        p++
        if (!is_digit(substr(data, p, 1))) fail()
        while (p <= N && is_digit(substr(data, p, 1))) p++
    }
    c = substr(data, p, 1)
    if (c == "e" || c == "E") {
        p++
        c = substr(data, p, 1)
        if (c == "+" || c == "-") p++
        if (!is_digit(substr(data, p, 1))) fail()
        while (p <= N && is_digit(substr(data, p, 1))) p++
    }
}

function expect_literal(lit) {
    if (substr(data, p, length(lit)) != lit) fail()
    p += length(lit)
}

function parse_array(   c) {
    p++
    skip_ws()
    if (substr(data, p, 1) == "]") {
        p++
        return
    }
    while (1) {
        parse_value("other")
        skip_ws()
        c = substr(data, p, 1)
        if (c == ",") {
            p++
            skip_ws()
            if (substr(data, p, 1) == "]") fail()
        } else if (c == "]") {
            p++
            return
        } else {
            fail()
        }
    }
}

function parse_object(ctx,   objid, c, key, childctx, st) {
    objid = ++objseq
    p++
    skip_ws()
    if (substr(data, p, 1) == "}") {
        p++
        return
    }
    while (1) {
        skip_ws()
        if (substr(data, p, 1) != "\"") fail()
        key = parse_string()
        if ((objid, key) in seen) fail()
        seen[objid, key] = 1
        skip_ws()
        if (substr(data, p, 1) != ":") fail()
        p++
        childctx = "other"
        if (ctx == "root" && key == "sync") childctx = "sync"
        else if (ctx == "sync" && key == "enabled") childctx = "sync/enabled"
        parse_value(childctx)
        skip_ws()
        c = substr(data, p, 1)
        if (c == ",") {
            p++
            skip_ws()
            if (substr(data, p, 1) == "}") fail()
        } else if (c == "}") {
            p++
            return
        } else {
            fail()
        }
    }
}

function parse_value(ctx,   c, st) {
    skip_ws()
    if (ctx == "sync/enabled") {
        st = p
        c = substr(data, p, 1)
        if (c == "t") {
            expect_literal("true")
            target_seen = 1
            target_false = 0
            target_start = st
            target_end = p - 1
        } else if (c == "f") {
            expect_literal("false")
            target_seen = 1
            target_false = 1
            target_start = st
            target_end = p - 1
        } else {
            fail()
        }
        return
    }
    if (ctx == "sync") {
        if (substr(data, p, 1) != "{") fail()
        sync_seen = 1
        parse_object("sync")
        return
    }
    if (ctx == "root") {
        if (substr(data, p, 1) != "{") fail()
        parse_object("root")
        return
    }

    c = substr(data, p, 1)
    if (c == "{") parse_object("other")
    else if (c == "[") parse_array()
    else if (c == "\"") { parse_string() }
    else if (c == "t") expect_literal("true")
    else if (c == "f") expect_literal("false")
    else if (c == "n") expect_literal("null")
    else if (c == "-" || (length(c) == 1 && c >= "0" && c <= "9")) parse_number()
    else fail()
}
'
status=$?
if [ "$status" -ne 0 ]; then
    exit 1
fi
exit 0

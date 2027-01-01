#!/bin/bash
# Enable delivery.alerts.enabled in ROOT/monitor.toml, preserving all other bytes.

if [ "$#" -lt 1 ]; then
    printf '%s\n' 'usage: solution.sh ROOT [ARGS...]' >&2
    exit 1
fi

ROOT=$1
case "$ROOT" in
    /*) rootdir=$ROOT ;;
    *)  rootdir=./$ROOT ;;
esac

if [ ! -d "$rootdir" ]; then
    printf '%s\n' 'monitor.toml: root directory not found' >&2
    exit 1
fi

file="$rootdir/monitor.toml"
if [ ! -f "$file" ]; then
    printf '%s\n' 'monitor.toml: file not found' >&2
    exit 1
fi

bytes=$(wc -c < "$file")
st=$?
if [ "$st" -ne 0 ]; then
    printf '%s\n' 'monitor.toml: cannot read file' >&2
    exit 1
fi
bytes=${bytes//[[:space:]]/}
case "$bytes" in
    ''|*[!0-9]*)
        printf '%s\n' 'monitor.toml: cannot determine file size' >&2
        exit 1
        ;;
esac

tmp=""
cleanup() {
    if [ -n "$tmp" ] && [ -e "$tmp" ]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT HUP INT TERM

result=$(
LC_ALL=C awk -v expected="$bytes" '
BEGIN {
    RS = "\0"
    for (k = 1; k < 256; k++) ordmap[sprintf("%c", k)] = k
    target_path = ktok("delivery") ktok("alerts") ktok("enabled")
    next_tid = 1
    root_tid = 1
    tlogical[1] = ""
    tkind[1] = "root"
    tarr[1] = 0
    bad = 0
    errmsg = ""
    errpos = 0
    current_tid = 1
    found_total = 0
    found_true = 0
    found_false = 0
    false_pos = 0
    false_len = 0
    KCNT = 0
    exp_len = expected + 0
}
{
    if (NR == 1) {
        src = $0
        recs = 1
    } else {
        recs++
    }
}
END {
    if (exp_len == 0) {
        if (recs != 0) {
            report("invalid NUL byte")
            exit 1
        }
        src = ""
    } else {
        if (recs != 1 || length(src) != exp_len) {
            report("invalid NUL byte or unreadable content")
            exit 1
        }
    }
    N = length(src)
    i = 1
    validate_utf8()
    if (!bad) parse_doc()
    if (bad) {
        report(errmsg " at byte " errpos)
        exit 1
    }
    if (found_total != 1) {
        report("missing or ambiguous delivery.alerts.enabled")
        exit 1
    }
    if (found_true == 1) {
        printf "SAME\n"
        exit 0
    }
    if (found_false == 1 && false_len == 5) {
        printf "CHANGE %d\n", false_pos
        exit 0
    }
    report("delivery.alerts.enabled is not boolean")
    exit 1
}
function report(msg) {
    print "monitor.toml: " msg > "/dev/stderr"
}
function ktok(s) {
    return length(s) ":" s
}
function fail(msg) {
    if (!bad) {
        bad = 1
        errmsg = msg
        errpos = i
    }
}
function byteat(p) {
    return ordmap[substr(src, p, 1)] + 0
}
function iscont(b) {
    return b >= 128 && b <= 191
}
function validate_utf8(   p, n, b, b1, b2, b3) {
    p = 1
    n = N
    while (p <= n && !bad) {
        b = byteat(p)
        if (b < 128) { p++; continue }
        if (b >= 194 && b <= 223) {
            b1 = byteat(p + 1)
            if (!iscont(b1)) { i = p; fail("invalid UTF-8"); return }
            p += 2
        } else if (b == 224) {
            b1 = byteat(p + 1); b2 = byteat(p + 2)
            if (!(b1 >= 160 && b1 <= 191) || !iscont(b2)) { i = p; fail("invalid UTF-8"); return }
            p += 3
        } else if ((b >= 225 && b <= 236) || (b >= 238 && b <= 239)) {
            b1 = byteat(p + 1); b2 = byteat(p + 2)
            if (!iscont(b1) || !iscont(b2)) { i = p; fail("invalid UTF-8"); return }
            p += 3
        } else if (b == 237) {
            b1 = byteat(p + 1); b2 = byteat(p + 2)
            if (!(b1 >= 128 && b1 <= 159) || !iscont(b2)) { i = p; fail("invalid UTF-8"); return }
            p += 3
        } else if (b == 240) {
            b1 = byteat(p + 1); b2 = byteat(p + 2); b3 = byteat(p + 3)
            if (!(b1 >= 144 && b1 <= 191) || !iscont(b2) || !iscont(b3)) { i = p; fail("invalid UTF-8"); return }
            p += 4
        } else if (b >= 241 && b <= 243) {
            b1 = byteat(p + 1); b2 = byteat(p + 2); b3 = byteat(p + 3)
            if (!iscont(b1) || !iscont(b2) || !iscont(b3)) { i = p; fail("invalid UTF-8"); return }
            p += 4
        } else if (b == 244) {
            b1 = byteat(p + 1); b2 = byteat(p + 2); b3 = byteat(p + 3)
            if (!(b1 >= 128 && b1 <= 143) || !iscont(b2) || !iscont(b3)) { i = p; fail("invalid UTF-8"); return }
            p += 4
        } else {
            i = p
            fail("invalid UTF-8")
            return
        }
    }
}
function ch(p) {
    return substr(src, p, 1)
}
function skip_hws(   c) {
    while (i <= N) {
        c = substr(src, i, 1)
        if (c == " " || c == "\t") i++
        else break
    }
}
function is_ctrl(c,   o) {
    o = ordmap[c] + 0
    return (o < 32 && o != 9) || o == 127
}
function skip_comment(   c) {
    i++
    while (i <= N && !bad) {
        c = substr(src, i, 1)
        if (c == "\n") return
        if (c == "\r") {
            if (substr(src, i + 1, 1) == "\n") return
            fail("bare CR in comment")
            return
        }
        if (is_ctrl(c)) {
            fail("control character in comment")
            return
        }
        i++
    }
}
function consume_nl() {
    if (i > N) return
    if (substr(src, i, 1) == "\n") {
        i++
        return
    }
    if (substr(src, i, 1) == "\r" && substr(src, i + 1, 1) == "\n") {
        i += 2
        return
    }
    fail("expected newline")
}
function finish_line() {
    skip_hws()
    if (i <= N && substr(src, i, 1) == "#") skip_comment()
    if (bad) return
    if (i > N) return
    if (substr(src, i, 1) == "\n") {
        i++
        return
    }
    if (substr(src, i, 1) == "\r" && substr(src, i + 1, 1) == "\n") {
        i += 2
        return
    }
    fail("unexpected trailing character")
}
function skip_ws_nl_comments(   c) {
    while (i <= N && !bad) {
        skip_hws()
        if (i > N) break
        c = substr(src, i, 1)
        if (c == "\n") { i++; continue }
        if (c == "\r") {
            if (substr(src, i + 1, 1) == "\n") { i += 2; continue }
            fail("bare CR")
            return
        }
        if (c == "#") { skip_comment(); continue }
        break
    }
}
function new_table(kind, logical,   id) {
    next_tid++
    id = next_tid
    tkind[id] = kind
    tlogical[id] = logical
    return id
}
function parse_doc(   c) {
    while (i <= N && !bad) {
        skip_hws()
        if (i > N) break
        c = substr(src, i, 1)
        if (c == "\n") { i++; continue }
        if (c == "\r") {
            if (substr(src, i + 1, 1) == "\n") { i += 2; continue }
            fail("bare CR")
            return
        }
        if (c == "#") {
            skip_comment()
            if (bad) return
            if (i <= N) consume_nl()
            continue
        }
        if (c == "[") {
            parse_header()
            if (bad) return
            finish_line()
            if (bad) return
        } else {
            parse_keyval(current_tid)
            if (bad) return
            finish_line()
            if (bad) return
        }
    }
}
function hexval(c,   o) {
    if (c == "") return -1
    o = ordmap[c] + 0
    if (o >= 48 && o <= 57) return o - 48
    if (o >= 65 && o <= 70) return o - 55
    if (o >= 97 && o <= 102) return o - 87
    return -1
}
function read_hex(len,   k, c, v, cp) {
    cp = 0
    for (k = 0; k < len; k++) {
        c = substr(src, i + k, 1)
        v = hexval(c)
        if (v < 0) {
            fail("invalid unicode escape")
            return 0
        }
        cp = cp * 16 + v
    }
    i += len
    return cp
}
function utf8(cp) {
    if (cp < 128) return sprintf("%c", cp)
    if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + (cp % 64))
    if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int((cp % 4096) / 64), 128 + (cp % 64))
    return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int((cp % 262144) / 4096), 128 + int((cp % 4096) / 64), 128 + (cp % 64))
}
function parse_basic_escape(ml, dec,   e, len, cp, c) {
    e = substr(src, i, 1)
    if (e == "b") { i++; return dec ? sprintf("%c", 8) : "" }
    if (e == "t") { i++; return dec ? sprintf("%c", 9) : "" }
    if (e == "n") { i++; return dec ? sprintf("%c", 10) : "" }
    if (e == "f") { i++; return dec ? sprintf("%c", 12) : "" }
    if (e == "r") { i++; return dec ? sprintf("%c", 13) : "" }
    if (e == "\"") { i++; return dec ? "\"" : "" }
    if (e == "\\") { i++; return dec ? "\\" : "" }
    if (e == "u" || e == "U") {
        len = (e == "u") ? 4 : 8
        i++
        cp = read_hex(len)
        if (bad) return ""
        if (cp > 1114111 || (cp >= 55296 && cp <= 57343)) {
            fail("invalid unicode scalar")
            return ""
        }
        if (dec) {
            if (cp == 0) {
                fail("invalid NUL in key")
                return ""
            }
            return utf8(cp)
        }
        return ""
    }
    if (ml && (e == " " || e == "\t" || e == "\n" || e == "\r")) {
        while (i <= N) {
            c = substr(src, i, 1)
            if (c == " " || c == "\t") i++
            else break
        }
        if (i <= N && substr(src, i, 1) == "\n") {
            i++
        } else if (i <= N && substr(src, i, 1) == "\r" && substr(src, i + 1, 1) == "\n") {
            i += 2
        } else {
            fail("invalid line-ending backslash")
            return ""
        }
        while (i <= N) {
            c = substr(src, i, 1)
            if (c == " " || c == "\t" || c == "\n") {
                i++
            } else if (c == "\r" && substr(src, i + 1, 1) == "\n") {
                i += 2
            } else {
                break
            }
        }
        return ""
    }
    fail("invalid escape sequence")
    return ""
}
function parse_basic_string(ml, dec,   res, c, q, j, k) {
    res = ""
    if (ml) {
        i += 3
        if (i <= N) {
            c = substr(src, i, 1)
            if (c == "\n") i++
            else if (c == "\r" && substr(src, i + 1, 1) == "\n") i += 2
        }
        while (i <= N && !bad) {
            c = substr(src, i, 1)
            if (c == "\"") {
                q = 0
                while (i + q <= N && substr(src, i + q, 1) == "\"") q++
                if (q >= 3) {
                    if (q > 5) {
                        fail("too many quotes in multiline string")
                        return res
                    }
                    if (dec && q > 3) res = res substr(src, i, q - 3)
                    i += q
                    return res
                }
                if (dec) res = res substr(src, i, q)
                i += q
                continue
            }
            if (c == "\\") {
                i++
                if (i > N) { fail("unterminated escape"); return res }
                res = res parse_basic_escape(ml, dec)
                if (bad) return res
                continue
            }
            if (c == "\n") {
                i++
                if (dec) res = res c
                continue
            }
            if (c == "\r") {
                if (substr(src, i + 1, 1) == "\n") {
                    i += 2
                    if (dec) res = res "\n"
                    continue
                }
                fail("bare CR in multiline string")
                return res
            }
            if (is_ctrl(c)) {
                fail("control character in string")
                return res
            }
            if (dec) res = res c
            i++
        }
        if (!bad) fail("unterminated multiline string")
        return res
    }
    i++
    while (i <= N && !bad) {
        c = substr(src, i, 1)
        if (c == "\"") { i++; return res }
        if (c == "\\") {
            i++
            if (i > N) { fail("unterminated escape"); return res }
            res = res parse_basic_escape(0, dec)
            if (bad) return res
            continue
        }
        if (c == "\n" || c == "\r") {
            fail("newline in basic string")
            return res
        }
        if (is_ctrl(c)) {
            fail("control character in string")
            return res
        }
        if (dec) res = res c
        i++
    }
    if (!bad) fail("unterminated string")
    return res
}
function parse_literal_string(ml, dec,   res, c, q) {
    res = ""
    if (ml) {
        i += 3
        if (i <= N) {
            c = substr(src, i, 1)
            if (c == "\n") i++
            else if (c == "\r" && substr(src, i + 1, 1) == "\n") i += 2
        }
        while (i <= N && !bad) {
            c = substr(src, i, 1)
            if (c == "\x27") {
                q = 0
                while (i + q <= N && substr(src, i + q, 1) == "\x27") q++
                if (q >= 3) {
                    if (q > 5) {
                        fail("too many quotes in multiline literal string")
                        return res
                    }
                    if (dec && q > 3) res = res substr(src, i, q - 3)
                    i += q
                    return res
                }
                if (dec) res = res substr(src, i, q)
                i += q
                continue
            }
            if (c == "\n") {
                i++
                if (dec) res = res c
                continue
            }
            if (c == "\r") {
                if (substr(src, i + 1, 1) == "\n") {
                    i += 2
                    if (dec) res = res "\n"
                    continue
                }
                fail("bare CR in multiline literal string")
                return res
            }
            if (is_ctrl(c)) {
                fail("control character in literal string")
                return res
            }
            if (dec) res = res c
            i++
        }
        if (!bad) fail("unterminated multiline literal string")
        return res
    }
    i++
    while (i <= N && !bad) {
        c = substr(src, i, 1)
        if (c == "\x27") { i++; return res }
        if (c == "\n" || c == "\r") {
            fail("newline in literal string")
            return res
        }
        if (is_ctrl(c)) {
            fail("control character in literal string")
            return res
        }
        if (dec) res = res c
        i++
    }
    if (!bad) fail("unterminated literal string")
    return res
}
function parse_simple_key(   c, start) {
    if (i > N) {
        fail("expected key")
        return ""
    }
    c = substr(src, i, 1)
    if (c == "\"") return parse_basic_string(0, 1)
    if (c == "\x27") return parse_literal_string(0, 1)
    start = i
    while (i <= N) {
        c = substr(src, i, 1)
        if (c ~ /^[A-Za-z0-9_-]$/) i++
        else break
    }
    if (i == start) {
        fail("invalid key")
        return ""
    }
    return substr(src, start, i - start)
}
function parse_key_path(   seg) {
    KCNT = 0
    while (!bad) {
        skip_hws()
        seg = parse_simple_key()
        if (bad) return
        KCNT++
        KSEG[KCNT] = seg
        skip_hws()
        if (i <= N && substr(src, i, 1) == ".") {
            i++
            continue
        }
        break
    }
}
function valid_date(part,   y, m, d, dim, leap) {
    y = substr(part, 1, 4) + 0
    m = substr(part, 6, 2) + 0
    d = substr(part, 9, 2) + 0
    if (m < 1 || m > 12) return 0
    if (m == 2) {
        leap = ((y % 4 == 0) && (y % 100 != 0)) || (y % 400 == 0)
        dim = leap ? 29 : 28
    } else if (m == 4 || m == 6 || m == 9 || m == 11) {
        dim = 30
    } else {
        dim = 31
    }
    return d >= 1 && d <= dim
}
function valid_time(part,   h, m, s) {
    h = substr(part, 1, 2) + 0
    m = substr(part, 4, 2) + 0
    s = substr(part, 7, 2) + 0
    if (h > 23 || m > 59 || s > 60) return 0
    return 1
}
function is_integer(t) {
    if (t ~ /^[+-]?(0|[1-9](_?[0-9])*)$/) return 1
    if (t ~ /^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$/) return 1
    if (t ~ /^0o[0-7](_?[0-7])*$/) return 1
    if (t ~ /^0b[01](_?[01])*$/) return 1
    return 0
}
function is_float(t) {
    if (t ~ /^[+-]?(inf|nan)$/) return 1
    if (t ~ /^[+-]?(0|[1-9](_?[0-9])*)(\.[0-9](_?[0-9])*([eE][+-]?[0-9](_?[0-9])*)?|[eE][+-]?[0-9](_?[0-9])*)$/) return 1
    return 0
}
function is_datetime(t,   sign, oh, om) {
    if (t ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) {
        return valid_date(t)
    }
    if (t ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?$/) {
        return valid_time(t)
    }
    if (t ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][Tt ][0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?([Zz]|[+-][0-9][0-9]:[0-9][0-9])?$/) {
        if (!valid_date(substr(t, 1, 10))) return 0
        if (!valid_time(substr(t, 12, 8))) return 0
        sign = substr(t, length(t) - 5, 1)
        if (sign == "+" || sign == "-") {
            oh = substr(t, length(t) - 4, 2) + 0
            om = substr(t, length(t) - 1, 2) + 0
            if (oh > 23 || om > 59) return 0
        }
        return 1
    }
    return 0
}
function parse_bare(   start, j, c, tok) {
    start = i
    j = i
    while (j <= N) {
        c = substr(src, j, 1)
        if (c == "\n" || c == "\r" || c == "#" || c == "," || c == "]" || c == "}") break
        j++
    }
    tok = substr(src, start, j - start)
    sub(/[ \t]+$/, "", tok)
    if (tok == "") {
        fail("missing value")
        return
    }
    i = start + length(tok)
    if (tok == "true" || tok == "false") {
        VTYPE = "bool"
        VBOOL = tok
        VSTART = start
        VLEN = length(tok)
        return
    }
    if (is_integer(tok)) {
        VTYPE = "integer"
        return
    }
    if (is_float(tok)) {
        VTYPE = "float"
        return
    }
    if (is_datetime(tok)) {
        VTYPE = "datetime"
        return
    }
    fail("invalid value")
}
function parse_array(vpath, arrflag,   ep, c) {
    i++
    ep = vpath ktok("\001array")
    while (!bad) {
        skip_ws_nl_comments()
        if (bad) return
        if (i > N) { fail("unterminated array"); return }
        if (substr(src, i, 1) == "]") { i++; return }
        parse_value(ep, 1)
        if (bad) return
        skip_ws_nl_comments()
        if (bad) return
        if (i > N) { fail("unterminated array"); return }
        c = substr(src, i, 1)
        if (c == ",") { i++; continue }
        if (c == "]") { i++; return }
        fail("expected comma or closing bracket in array")
        return
    }
}
function parse_inline_table(vpath, arrflag,   nid, c) {
    i++
    nid = new_table("inline", vpath)
    tarr[nid] = arrflag
    skip_hws()
    if (i > N) { fail("unterminated inline table"); return }
    if (substr(src, i, 1) == "}") { i++; return }
    while (!bad) {
        skip_hws()
        if (i > N) { fail("unterminated inline table"); return }
        parse_keyval(nid)
        if (bad) return
        skip_hws()
        if (i > N) { fail("unterminated inline table"); return }
        c = substr(src, i, 1)
        if (c == ",") {
            i++
            skip_hws()
            if (i > N) { fail("unterminated inline table"); return }
            if (substr(src, i, 1) == "}") {
                fail("trailing comma in inline table")
                return
            }
            continue
        }
        if (c == "}") { i++; return }
        fail("expected comma or closing brace in inline table")
        return
    }
}
function parse_value(vpath, arrflag,   c) {
    if (i > N) { fail("missing value"); return }
    c = substr(src, i, 1)
    if (c == "\"") {
        if (substr(src, i, 3) == "\"\"\"") parse_basic_string(1, 0)
        else parse_basic_string(0, 0)
        if (!bad) VTYPE = "string"
        return
    }
    if (c == "\x27") {
        if (substr(src, i, 3) == "\x27\x27\x27") parse_literal_string(1, 0)
        else parse_literal_string(0, 0)
        if (!bad) VTYPE = "string"
        return
    }
    if (c == "[") {
        VSTART = i
        parse_array(vpath, arrflag)
        if (!bad) VTYPE = "array"
        return
    }
    if (c == "{") {
        VSTART = i
        parse_inline_table(vpath, arrflag)
        if (!bad) VTYPE = "inline_table"
        return
    }
    parse_bare()
}
function parse_keyval(tid,   j, seg, ctid, full, desc, nid) {
    parse_key_path()
    if (bad) return
    skip_hws()
    if (i > N || substr(src, i, 1) != "=") {
        fail("expected equals sign")
        return
    }
    i++
    skip_hws()
    ctid = tid
    full = tlogical[tid]
    for (j = 1; j <= KCNT && !bad; j++) {
        seg = KSEG[j]
        full = full ktok(seg)
        if (j < KCNT) {
            desc = child[ctid, seg]
            if (desc == "") {
                nid = new_table("dotted", full)
                tarr[nid] = tarr[ctid]
                child[ctid, seg] = "T" nid
                ctid = nid
            } else if (substr(desc, 1, 1) == "T") {
                ctid = substr(desc, 2) + 0
            } else {
                fail("key path conflicts with value")
                return
            }
        } else {
            if (child[ctid, seg] != "") {
                fail("duplicate key")
                return
            }
            parse_value(full, tarr[ctid])
            if (bad) return
            child[ctid, seg] = "V"
            if (full == target_path && !tarr[ctid]) {
                if (VTYPE != "bool") {
                    fail("delivery.alerts.enabled is not boolean")
                    return
                }
                found_total++
                if (VBOOL == "true") {
                    found_true++
                } else {
                    found_false++
                    false_pos = VSTART
                    false_len = VLEN
                }
            }
        }
    }
}
function parse_header(   is_array, ctid, full, j, seg, desc, nid, key, parent, latest_id) {
    i++
    is_array = 0
    if (i <= N && substr(src, i, 1) == "[") {
        is_array = 1
        i++
    }
    skip_hws()
    parse_key_path()
    if (bad) return
    skip_hws()
    if (is_array) {
        if (substr(src, i, 2) != "]]") {
            fail("expected closing double bracket")
            return
        }
        i += 2
    } else {
        if (substr(src, i, 1) != "]") {
            fail("expected closing bracket")
            return
        }
        i++
    }
    ctid = root_tid
    full = ""
    for (j = 1; j <= KCNT && !bad; j++) {
        seg = KSEG[j]
        full = full ktok(seg)
        desc = child[ctid, seg]
        if (j < KCNT) {
            if (desc == "") {
                nid = new_table("implicit", full)
                tarr[nid] = tarr[ctid]
                child[ctid, seg] = "T" nid
                ctid = nid
            } else if (substr(desc, 1, 1) == "T") {
                ctid = substr(desc, 2) + 0
            } else if (desc == "A") {
                ctid = latest[ctid, seg]
                if (ctid == "") {
                    fail("invalid array table path")
                    return
                }
            } else {
                fail("table path conflicts with value")
                return
            }
        } else {
            if (!is_array) {
                if (desc == "") {
                    nid = new_table("explicit", full)
                    tarr[nid] = tarr[ctid]
                    child[ctid, seg] = "T" nid
                    current_tid = nid
                } else if (substr(desc, 1, 1) == "T") {
                    nid = substr(desc, 2) + 0
                    if (tkind[nid] == "implicit") {
                        tkind[nid] = "explicit"
                        current_tid = nid
                    } else {
                        fail("duplicate table")
                        return
                    }
                } else if (desc == "A") {
                    fail("array table cannot be redefined as table")
                    return
                } else {
                    fail("table conflicts with value")
                    return
                }
            } else {
                if (desc == "") {
                    nid = new_table("array", full)
                    tarr[nid] = 1
                    child[ctid, seg] = "A"
                    latest[ctid, seg] = nid
                    current_tid = nid
                } else if (desc == "A") {
                    nid = new_table("array", full)
                    tarr[nid] = 1
                    latest[ctid, seg] = nid
                    current_tid = nid
                } else if (substr(desc, 1, 1) == "T") {
                    fail("table cannot be redefined as array table")
                    return
                } else {
                    fail("array table conflicts with value")
                    return
                }
            }
        }
    }
}
' < "$file"
)
st=$?
if [ "$st" -ne 0 ]; then
    exit 1
fi

case "$result" in
    SAME)
        exit 0
        ;;
    "CHANGE "*)
        false_pos=${result#CHANGE }
        ;;
    *)
        printf '%s\n' 'monitor.toml: internal validation result error' >&2
        exit 1
        ;;
esac

case "$false_pos" in
    ''|*[!0-9]*)
        printf '%s\n' 'monitor.toml: invalid value position' >&2
        exit 1
        ;;
esac
if [ "$false_pos" -lt 1 ] || [ $((false_pos + 4)) -gt "$bytes" ]; then
    printf '%s\n' 'monitor.toml: invalid value position' >&2
    exit 1
fi

tmp=$(mktemp "$rootdir/.monitor.toml.tmp.XXXXXX")
st=$?
if [ "$st" -ne 0 ] || [ -z "$tmp" ]; then
    tmp=""
    printf '%s\n' 'monitor.toml: cannot create temporary file' >&2
    exit 1
fi

{
    head -c "$((false_pos - 1))" -- "$file" || exit 1
    printf 'true' || exit 1
    tail -c "+$((false_pos + 5))" -- "$file" || exit 1
} > "$tmp"
st=$?
if [ "$st" -ne 0 ]; then
    rm -f -- "$tmp"
    tmp=""
    exit 1
fi

chmod --reference="$file" -- "$tmp"
st=$?
if [ "$st" -ne 0 ]; then
    rm -f -- "$tmp"
    tmp=""
    exit 1
fi

mv -f -- "$tmp" "$file"
st=$?
if [ "$st" -ne 0 ]; then
    rm -f -- "$tmp"
    tmp=""
    exit 1
fi
tmp=""
exit 0

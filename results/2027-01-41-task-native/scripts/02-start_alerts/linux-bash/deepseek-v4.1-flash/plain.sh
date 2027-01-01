# Enable delivery.alerts.enabled in ROOT/monitor.toml, preserving all other bytes.
set -u
set -o pipefail
export LC_ALL=C

if [ "$#" -lt 1 ]; then
    exit 1
fi
root=$1
file=$root/monitor.toml

# Validate the path before touching anything.
if [ ! -d "$root" ]; then
    exit 1
fi
if [ ! -f "$file" ] || [ ! -r "$file" ]; then
    exit 1
fi

# Reject NUL bytes (not valid TOML text and not storable through shell variables).
size=$(wc -c < "$file") || exit 1
nonsize=$(tr -d '\000' < "$file" | wc -c) || exit 1
if [ "$size" -ne "$nonsize" ]; then
    exit 1
fi

# Reject invalid UTF-8 TOML input.
if ! iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null; then
    exit 1
fi

sentinel='__TOML_ENABLE_DONE_7f3a__'

if ! out=$(
LC_ALL=C awk -v file="$file" -v size="$size" -v sentinel="$sentinel" '
function fail(msg) {
    print "error: " msg > "/dev/stderr"
    exit 1
}
function ch(i) {
    return substr(s, i, 1)
}
function is_digit(c) {
    return (c >= "0" && c <= "9")
}
function is_ws(c) {
    return (c == " " || c == "\t")
}
function is_key_char(c) {
    return ((c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || is_digit(c) || c == "_" || c == "-")
}
function is_hex(c) {
    return (is_digit(c) || (c >= "a" && c <= "f") || (c >= "A" && c <= "F"))
}
function hex_val(c) {
    if (c >= "0" && c <= "9") return c - 0
    if (c >= "a" && c <= "f") return 10 + index("abcdef", c) - 1
    if (c >= "A" && c <= "F") return 10 + index("ABCDEF", c) - 1
    return -1
}
function utf8_chr(cp) {
    if (cp < 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343)) {
        fail("invalid unicode escape")
    }
    if (cp < 128) return sprintf("%c", cp)
    if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + (cp % 64))
    if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + (cp % 64))
    return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + (cp % 64))
}
function skip_ws() {
    while (p <= n && is_ws(ch(p))) p++
}
function consume_newline() {
    if (p > n) return 0
    if (ch(p) == "\n") {
        p++
        return 1
    }
    if (ch(p) == "\r") {
        if (ch(p + 1) == "\n") {
            p += 2
            return 1
        }
        fail("bare CR")
    }
    return 0
}
function skip_comment() {
    # p points at '#'
    p++
    while (p <= n) {
        c = ch(p)
        if (c == "\n" || c == "\r") break
        if ((c < " " && c != "\t") || c == "\177") fail("control character in comment")
        p++
    }
}
function skip_array_ws() {
    while (p <= n) {
        c = ch(p)
        if (is_ws(c) || c == "\n") {
            p++
        } else if (c == "\r") {
            if (ch(p + 1) == "\n") p += 2
            else fail("bare CR")
        } else if (c == "#") {
            skip_comment()
        } else {
            break
        }
    }
}
function finish_line() {
    skip_ws()
    if (p <= n && ch(p) == "#") skip_comment()
    if (p > n) return
    if (ch(p) == "\n") {
        p++
        return
    }
    if (ch(p) == "\r" && ch(p + 1) == "\n") {
        p += 2
        return
    }
    fail("expected end of line")
}
function parse_escape_body(   c, code, i, h) {
    c = ch(p)
    if (p > n) fail("unterminated escape")
    p++
    if (c == "b") return sprintf("%c", 8)
    if (c == "t") return sprintf("%c", 9)
    if (c == "n") return sprintf("%c", 10)
    if (c == "f") return sprintf("%c", 12)
    if (c == "r") return sprintf("%c", 13)
    if (c == "\"") return "\""
    if (c == "\\") return "\\"
    if (c == "u" || c == "U") {
        if (c == "u") {
            if (p + 3 > n) fail("short unicode escape")
            code = 0
            for (i = 0; i < 4; i++) {
                h = hex_val(ch(p + i))
                if (h < 0) fail("bad unicode escape")
                code = code * 16 + h
            }
            p += 4
        } else {
            if (p + 7 > n) fail("short unicode escape")
            code = 0
            for (i = 0; i < 8; i++) {
                h = hex_val(ch(p + i))
                if (h < 0) fail("bad unicode escape")
                code = code * 16 + h
            }
            p += 8
        }
        return utf8_chr(code)
    }
    fail("invalid escape")
}
function parse_basic_string(   c, out) {
    # p points at opening double quote
    p++
    out = ""
    while (1) {
        if (p > n) fail("unterminated basic string")
        c = ch(p)
        if (c == "\"") {
            p++
            return out
        }
        if (c == "\\") {
            p++
            out = out parse_escape_body()
            continue
        }
        if (c == "\n" || c == "\r") fail("newline in basic string")
        if ((c < " " && c != "\t") || c == "\177") fail("control in basic string")
        out = out c
        p++
    }
}
function parse_ml_basic_string(   c, out, q, j, c2) {
    p += 3
    out = ""
    # Trim an immediate newline after opening delimiter.
    if (p <= n && ch(p) == "\n") p++
    else if (p <= n && ch(p) == "\r" && ch(p + 1) == "\n") p += 2
    else if (p <= n && ch(p) == "\r") fail("bare CR")
    while (1) {
        if (p > n) fail("unterminated multiline basic string")
        c = ch(p)
        if (c == "\"") {
            q = 0
            while (p + q <= n && ch(p + q) == "\"") q++
            if (q >= 3) {
                if (q > 5) fail("too many quotes closing multiline string")
                if (q > 3) out = out substr(s, p, q - 3)
                p += q
                return out
            }
            out = out substr(s, p, q)
            p += q
            continue
        }
        if (c == "\\") {
            # Check for line-ending backslash.
            j = p + 1
            while (j <= n && (ch(j) == " " || ch(j) == "\t")) j++
            if (j <= n && (ch(j) == "\n" || (ch(j) == "\r" && ch(j + 1) == "\n"))) {
                p = j
                consume_newline()
                while (p <= n) {
                    c2 = ch(p)
                    if (c2 == " " || c2 == "\t" || c2 == "\n") {
                        p++
                    } else if (c2 == "\r") {
                        if (ch(p + 1) == "\n") p += 2
                        else fail("bare CR")
                    } else {
                        break
                    }
                }
                continue
            }
            p++
            out = out parse_escape_body()
            continue
        }
        if (c == "\n") {
            out = out "\n"
            p++
            continue
        }
        if (c == "\r") {
            if (ch(p + 1) == "\n") {
                out = out "\n"
                p += 2
                continue
            }
            fail("bare CR")
        }
        if ((c < " " && c != "\t") || c == "\177") fail("control in multiline basic string")
        out = out c
        p++
    }
}
function parse_literal_string(   c, out) {
    p++
    out = ""
    while (1) {
        if (p > n) fail("unterminated literal string")
        c = ch(p)
        if (c == "'\''") {
            p++
            return out
        }
        if (c == "\n" || c == "\r") fail("newline in literal string")
        if ((c < " " && c != "\t") || c == "\177") fail("control in literal string")
        out = out c
        p++
    }
}
function parse_ml_literal_string(   c, out, q) {
    p += 3
    out = ""
    if (p <= n && ch(p) == "\n") p++
    else if (p <= n && ch(p) == "\r" && ch(p + 1) == "\n") p += 2
    else if (p <= n && ch(p) == "\r") fail("bare CR")
    while (1) {
        if (p > n) fail("unterminated multiline literal string")
        c = ch(p)
        if (c == "'\''") {
            q = 0
            while (p + q <= n && ch(p + q) == "'\''") q++
            if (q >= 3) {
                if (q > 5) fail("too many quotes closing multiline literal string")
                if (q > 3) out = out substr(s, p, q - 3)
                p += q
                return out
            }
            out = out substr(s, p, q)
            p += q
            continue
        }
        if (c == "\n") {
            out = out "\n"
            p++
            continue
        }
        if (c == "\r") {
            if (ch(p + 1) == "\n") {
                out = out "\n"
                p += 2
                continue
            }
            fail("bare CR")
        }
        if ((c < " " && c != "\t") || c == "\177") fail("control in multiline literal string")
        out = out c
        p++
    }
}
function parse_key_segment(   c, start) {
    if (p > n) fail("missing key")
    c = ch(p)
    if (c == "\"") return parse_basic_string()
    if (c == "'\''") return parse_literal_string()
    start = p
    while (p <= n && is_key_char(ch(p))) p++
    if (p == start) fail("invalid key")
    return substr(s, start, p - start)
}
function parse_dotted_key(arr,   k) {
    k = 0
    skip_ws()
    arr[++k] = parse_key_segment()
    skip_ws()
    while (p <= n && ch(p) == ".") {
        p++
        skip_ws()
        arr[++k] = parse_key_segment()
        skip_ws()
    }
    return k
}
function all_digits_at(t, pos, len,   i, c) {
    if (pos < 1 || pos + len - 1 > length(t)) return 0
    for (i = 0; i < len; i++) {
        c = substr(t, pos + i, 1)
        if (!is_digit(c)) return 0
    }
    return 1
}
function valid_date_at(t, pos,   y, mo, d, md, leap) {
    if (pos + 9 > length(t)) return 0
    if (substr(t, pos + 4, 1) != "-" || substr(t, pos + 7, 1) != "-") return 0
    if (!all_digits_at(t, pos, 4) || !all_digits_at(t, pos + 5, 2) || !all_digits_at(t, pos + 8, 2)) return 0
    y = substr(t, pos, 4) + 0
    mo = substr(t, pos + 5, 2) + 0
    d = substr(t, pos + 8, 2) + 0
    if (mo < 1 || mo > 12) return 0
    if (mo == 2) {
        leap = ((y % 4 == 0) && ((y % 100 != 0) || (y % 400 == 0)))
        md = leap ? 29 : 28
    } else if (mo == 4 || mo == 6 || mo == 9 || mo == 11) {
        md = 30
    } else {
        md = 31
    }
    return (d >= 1 && d <= md)
}
function scan_time(t, pos,   len, h, m, sec, j, start) {
    len = length(t)
    if (pos + 7 > len) return 0
    if (!all_digits_at(t, pos, 2) || substr(t, pos + 2, 1) != ":" ||
        !all_digits_at(t, pos + 3, 2) || substr(t, pos + 5, 1) != ":" ||
        !all_digits_at(t, pos + 6, 2)) return 0
    h = substr(t, pos, 2) + 0
    m = substr(t, pos + 3, 2) + 0
    sec = substr(t, pos + 6, 2) + 0
    if (h > 23 || m > 59 || sec > 60) return 0
    j = pos + 8
    if (j <= len && substr(t, j, 1) == ".") {
        j++
        start = j
        while (j <= len && is_digit(substr(t, j, 1))) j++
        if (j == start) return 0
    }
    return j
}
function valid_datetime_token(t,   len, j, c, oh, om) {
    len = length(t)
    if (len >= 10 && substr(t, 5, 1) == "-" && substr(t, 8, 1) == "-" &&
        all_digits_at(t, 1, 4)) {
        if (!valid_date_at(t, 1)) return 0
        if (len == 10) return "datetime"
        c = substr(t, 11, 1)
        if (c != "T" && c != "t" && c != " ") return 0
        j = scan_time(t, 12)
        if (j == 0) return 0
        if (j <= len) {
            c = substr(t, j, 1)
            if (c == "Z" || c == "z") {
                j++
            } else if (c == "+" || c == "-") {
                if (j + 5 > len) return 0
                if (!all_digits_at(t, j + 1, 2) || substr(t, j + 3, 1) != ":" ||
                    !all_digits_at(t, j + 4, 2)) return 0
                oh = substr(t, j + 1, 2) + 0
                om = substr(t, j + 4, 2) + 0
                if (oh > 23 || om > 59) return 0
                j += 6
            } else {
                return 0
            }
        }
        if (j != len + 1) return 0
        return "datetime"
    }
    if (index(t, ":") > 0) {
        j = scan_time(t, 1)
        if (j == 0 || j != len + 1) return 0
        return "time"
    }
    return 0
}
function scan_dec_seq(t, start, maxlen, allow_leading_zero,   j, c, seg, slen) {
    j = start
    while (j <= maxlen) {
        c = substr(t, j, 1)
        if (is_digit(c) || c == "_") j++
        else break
    }
    if (j == start) return 0
    seg = substr(t, start, j - start)
    slen = length(seg)
    if (substr(seg, 1, 1) == "_" || substr(seg, slen, 1) == "_") return 0
    if (index(seg, "__") > 0) return 0
    if (!allow_leading_zero && substr(seg, 1, 1) == "0" && slen > 1) return 0
    scan_i = j
    return 1
}
function scan_base_seq(t, start, maxlen, base,   j, c, ok, seg, slen) {
    j = start
    while (j <= maxlen) {
        c = substr(t, j, 1)
        ok = 0
        if (c == "_") ok = 1
        else if (base == 16 && is_hex(c)) ok = 1
        else if (base == 8 && c >= "0" && c <= "7") ok = 1
        else if (base == 2 && (c == "0" || c == "1")) ok = 1
        if (!ok) break
        j++
    }
    if (j == start) return 0
    seg = substr(t, start, j - start)
    slen = length(seg)
    if (substr(seg, 1, 1) == "_" || substr(seg, slen, 1) == "_") return 0
    if (index(seg, "__") > 0) return 0
    scan_i = j
    return 1
}
function valid_number_token(t,   len, pos, has_frac, has_exp) {
    len = length(t)
    pos = 1
    if (len == 0) return 0
    if (substr(t, 1, 1) == "+" || substr(t, 1, 1) == "-") pos = 2
    if (pos > len) return 0
    if (pos == 1 && len >= 3 && substr(t, 1, 2) == "0x") {
        if (!scan_base_seq(t, 3, len, 16)) return 0
        if (scan_i != len + 1) return 0
        return "integer"
    }
    if (pos == 1 && len >= 3 && substr(t, 1, 2) == "0o") {
        if (!scan_base_seq(t, 3, len, 8)) return 0
        if (scan_i != len + 1) return 0
        return "integer"
    }
    if (pos == 1 && len >= 3 && substr(t, 1, 2) == "0b") {
        if (!scan_base_seq(t, 3, len, 2)) return 0
        if (scan_i != len + 1) return 0
        return "integer"
    }
    if (!scan_dec_seq(t, pos, len, 0)) return 0
    pos = scan_i
    has_frac = 0
    has_exp = 0
    if (pos <= len && substr(t, pos, 1) == ".") {
        pos++
        if (!scan_dec_seq(t, pos, len, 1)) return 0
        pos = scan_i
        has_frac = 1
    }
    if (pos <= len && (substr(t, pos, 1) == "e" || substr(t, pos, 1) == "E")) {
        pos++
        if (pos <= len && (substr(t, pos, 1) == "+" || substr(t, pos, 1) == "-")) pos++
        if (!scan_dec_seq(t, pos, len, 1)) return 0
        pos = scan_i
        has_exp = 1
    }
    if (pos != len + 1) return 0
    if (has_frac || has_exp) return "float"
    return "integer"
}
function validate_bare_token(t,   r) {
    if (t == "true" || t == "false") return "bool"
    if (t == "inf" || t == "+inf" || t == "-inf" || t == "nan" || t == "+nan" || t == "-nan") return "float"
    r = valid_datetime_token(t)
    if (r != 0) return r
    r = valid_number_token(t)
    if (r != 0) return r
    return 0
}
function parse_bare_value(   start, tok, c, typ) {
    start = p
    while (p <= n) {
        c = ch(p)
        if (c == " " || c == "\t" || c == "\n" || c == "\r" || c == "," || c == "]" || c == "}" || c == "#") break
        p++
    }
    if (p == start) fail("missing value")
    tok = substr(s, start, p - start)
    # A single space may separate a date and time in a datetime literal.
    if (length(tok) == 10 && valid_date_at(tok, 1) && p <= n && ch(p) == " " && is_digit(ch(p + 1))) {
        p++
        while (p <= n) {
            c = ch(p)
            if (c == " " || c == "\t" || c == "\n" || c == "\r" || c == "," || c == "]" || c == "}" || c == "#") break
            p++
        }
        tok = substr(s, start, p - start)
    }
    typ = validate_bare_token(tok)
    if (typ == 0) fail("invalid scalar value")
    last_token = tok
    last_start = start
    last_end = p
    return typ
}
function key_enc(seg) {
    return "K" length(seg) ":" seg ";"
}
function elem_enc(idx) {
    return "E" idx ";"
}
function parse_value(base_id,   c, vtype) {
    if (p > n) fail("missing value")
    c = ch(p)
    if (c == "\"") {
        if (ch(p + 1) == "\"" && ch(p + 2) == "\"") {
            parse_ml_basic_string()
        } else {
            parse_basic_string()
        }
        return "string"
    }
    if (c == "'\''") {
        if (ch(p + 1) == "'\''" && ch(p + 2) == "'\''") {
            parse_ml_literal_string()
        } else {
            parse_literal_string()
        }
        return "string"
    }
    if (c == "[") {
        parse_array(base_id)
        return "array"
    }
    if (c == "{") {
        node_kind[base_id] = "table"
        dotted[base_id] = 1
        parse_inline_table(base_id)
        node_kind[base_id] = "inline"
        return "inline"
    }
    return parse_bare_value()
}
function parse_array(base_id,   seq, c) {
    p++
    skip_array_ws()
    if (p <= n && ch(p) == "]") {
        p++
        return
    }
    while (1) {
        arr_seq++
        seq = arr_seq
        parse_value(base_id "A" seq ";")
        skip_array_ws()
        if (p > n) fail("unterminated array")
        c = ch(p)
        if (c == ",") {
            p++
            skip_array_ws()
            if (p <= n && ch(p) == "]") {
                p++
                return
            }
            continue
        }
        if (c == "]") {
            p++
            return
        }
        fail("expected comma or closing bracket in array")
    }
}
function parse_inline_table(base_id,   keys, nk, c) {
    p++
    skip_ws()
    if (p <= n && ch(p) == "}") {
        p++
        return
    }
    while (1) {
        skip_ws()
        if (p > n) fail("unterminated inline table")
        if (ch(p) == "\n" || ch(p) == "\r" || ch(p) == "#") fail("newline or comment in inline table")
        nk = parse_dotted_key(keys)
        skip_ws()
        if (p > n || ch(p) != "=") fail("expected = in inline table")
        p++
        handle_keyval(base_id, keys, nk)
        skip_ws()
        if (p > n) fail("unterminated inline table")
        c = ch(p)
        if (c == ",") {
            p++
            skip_ws()
            if (p <= n && ch(p) == "}") fail("trailing comma in inline table")
            continue
        }
        if (c == "}") {
            p++
            return
        }
        fail("expected comma or closing brace in inline table")
    }
}
function handle_keyval(base_id, keys, nk,   cur, i, child, k, lastid, vtype) {
    cur = base_id
    if (cur != "" && node_kind[cur] != "table") fail("key-value in non-table")
    for (i = 1; i < nk; i++) {
        child = cur key_enc(keys[i])
        if (node_kind[child] != "") {
            k = node_kind[child]
            if (k != "table") fail("conflicting dotted key path")
            if (header_def[child] == 1) fail("dotted key redefines table")
            dotted[child] = 1
        } else {
            node_kind[child] = "table"
            dotted[child] = 1
        }
        cur = child
    }
    lastid = cur key_enc(keys[nk])
    if (node_kind[lastid] != "") fail("duplicate or conflicting key")
    skip_ws()
    val_start_pos = p
    vtype = parse_value(lastid)
    if (lastid == target_id) {
        target_seen++
        if (vtype != "bool") fail("delivery.alerts.enabled is not a boolean")
        if (last_token == "true") {
            target_true = 1
        } else if (last_token == "false") {
            target_false = 1
            target_start = last_start
            target_end = last_end
        } else {
            fail("invalid boolean")
        }
    }
    if (vtype != "inline") {
        node_kind[lastid] = "scalar"
    }
}
function process_header(keys, nk, is_arr,   cur, i, seg, child, k, cnt, ep) {
    cur = ""
    for (i = 1; i <= nk; i++) {
        if (cur != "" && node_kind[cur] == "arraytable") {
            cnt = arr_count[cur]
            if (cnt < 1) fail("missing array table element")
            cur = cur elem_enc(cnt)
            if (node_kind[cur] != "table") fail("bad array table element")
        }
        if (cur != "" && node_kind[cur] != "table") fail("table path conflicts")
        seg = keys[i]
        child = cur key_enc(seg)
        if (i < nk) {
            if (node_kind[child] == "") {
                node_kind[child] = "table"
                header_def[child] = 0
                dotted[child] = 0
            } else {
                k = node_kind[child]
                if (k != "table" && k != "arraytable") fail("table path conflicts")
            }
            cur = child
        } else {
            if (is_arr) {
                if (node_kind[child] == "") {
                    node_kind[child] = "arraytable"
                    arr_count[child] = 1
                    ep = child elem_enc(1)
                    node_kind[ep] = "table"
                    ctx = ep
                } else {
                    if (node_kind[child] != "arraytable") fail("array table conflict")
                    arr_count[child]++
                    ep = child elem_enc(arr_count[child])
                    node_kind[ep] = "table"
                    ctx = ep
                }
            } else {
                if (node_kind[child] == "") {
                    node_kind[child] = "table"
                    header_def[child] = 1
                    dotted[child] = 0
                    ctx = child
                } else {
                    k = node_kind[child]
                    if (k != "table") fail("table conflicts with existing value")
                    if (header_def[child] == 1 || dotted[child] == 1) fail("duplicate table")
                    header_def[child] = 1
                    ctx = child
                }
            }
        }
    }
}
BEGIN {
    # Read the whole file exactly, preserving CRLF and final-newline state.
    nlines = 0
    sumlen = 0
    rc = 0
    while ((rc = (getline ln < file)) > 0) {
        if (nlines > 0) s = s "\n"
        s = s ln
        sumlen += length(ln)
        nlines++
    }
    close(file)
    if (rc < 0) fail("cannot read file")
    if (nlines > 0) {
        diff = size - (sumlen + nlines - 1)
        if (diff == 1) s = s "\n"
        else if (diff != 0) fail("unexpected file read result")
    } else if (size != 0) {
        fail("unexpected file read result")
    }
    n = length(s)
    p = 1
    target_id = key_enc("delivery") key_enc("alerts") key_enc("enabled")
    target_seen = 0
    target_true = 0
    target_false = 0
    arr_seq = 0
    ctx = ""
    last_start = 0
    last_end = 0
    last_token = ""

    while (p <= n) {
        skip_ws()
        if (p > n) break
        c = ch(p)
        keys[1] = ""
        if (c == "#") {
            skip_comment()
            finish_line()
        } else if (c == "\n" || c == "\r") {
            if (!consume_newline()) fail("expected newline")
        } else if (c == "[") {
            p++
            is_arr = 0
            if (p <= n && ch(p) == "[") {
                is_arr = 1
                p++
            }
            nk = parse_dotted_key(keys)
            skip_ws()
            if (is_arr) {
                if (p > n || ch(p) != "]" || ch(p + 1) != "]") fail("bad array table header")
                p += 2
            } else {
                if (p > n || ch(p) != "]") fail("bad table header")
                p++
            }
            process_header(keys, nk, is_arr)
            finish_line()
        } else {
            nk = parse_dotted_key(keys)
            skip_ws()
            if (p > n || ch(p) != "=") fail("expected =")
            p++
            handle_keyval(ctx, keys, nk)
            finish_line()
        }
    }
    if (target_seen == 0) fail("delivery.alerts.enabled is missing")
    if (target_seen > 1) fail("delivery.alerts.enabled duplicated")
    if (target_true) fail("delivery.alerts.enabled is already true")
    if (!target_false) fail("delivery.alerts.enabled is not false")
    if (target_start < 1 || target_end <= target_start) fail("internal target span error")
    new_s = substr(s, 1, target_start - 1) "true" substr(s, target_end)
    printf "%s%s", new_s, sentinel
    exit 0
}
' ) ; then
    exit 1
fi

# Remove only the appended sentinel; all file bytes, including trailing newlines, remain.
new_content=${out%"$sentinel"}
printf '%s' "$new_content" > "$file" || exit 1
exit 0

# Standalone solution for extracting project.name from pyproject.toml files.

export LC_ALL=C
set -o pipefail

if [ "$#" -lt 1 ]; then
    exit 2
fi

root=$1

if [ -z "$root" ] || [ ! -d "$root" ]; then
    exit 1
fi

rbase=${root%/}
src="$rbase/src"
out="$rbase/names.json"

if [ ! -d "$src" ] || [ -L "$src" ]; then
    exit 1
fi

files=()

collect_files() {
    local dir=$1
    local entry
    local base

    if [ ! -r "$dir" ] || [ ! -x "$dir" ]; then
        return 1
    fi

    for entry in "$dir"/*; do
        if [ -d "$entry" ]; then
            collect_files "$entry" || return 1
        elif [ -f "$entry" ]; then
            base=${entry##*/}
            if [ "$base" = "pyproject.toml" ]; then
                files+=("$entry")
            fi
        fi
    done
    return 0
}

shopt -s dotglob nullglob
collect_files "$src" || exit 1

awk_program='
BEGIN {
    DQ = sprintf("%c", 34)
    SQ = sprintf("%c", 39)
    BS = sprintf("%c", 92)
    D3DQ = DQ DQ DQ
    D3SQ = SQ SQ SQ
    PROJHEX = "70726f6a656374"
    NAMEHEX = "6e616d65"

    for (i = 0; i < 256; i++) {
        ch = sprintf("%c", i)
        ORD[ch] = i
        hx = sprintf("%02x", i)
        HEXBYTE[hx] = ch
        HEXVAL[hx] = i
        BYTEHEX[i] = hx
    }

    NODES = 0
    NCOUNT = 0
    FAILED = 0
    CUR = 0
}

function fail(msg) {
    FAILED = 1
    ERRMSG = msg
    exit 1
}

function hexval_char(c,    b) {
    b = ORD[c]
    if (b >= 48 && b <= 57) return b - 48
    if (b >= 97 && b <= 102) return b - 87
    if (b >= 65 && b <= 70) return b - 55
    return -1
}

function encode_utf8_hex(cp,    b1, b2, b3, b4) {
    if (cp >= 0 && cp <= 127) {
        return BYTEHEX[cp]
    } else if (cp <= 2047) {
        b1 = 192 + int(cp / 64)
        b2 = 128 + (cp % 64)
        return BYTEHEX[b1] BYTEHEX[b2]
    } else if (cp <= 65535) {
        b1 = 224 + int(cp / 4096)
        b2 = 128 + int((cp % 4096) / 64)
        b3 = 128 + (cp % 64)
        return BYTEHEX[b1] BYTEHEX[b2] BYTEHEX[b3]
    } else {
        b1 = 240 + int(cp / 262144)
        b2 = 128 + int((cp % 262144) / 4096)
        b3 = 128 + int((cp % 4096) / 64)
        b4 = 128 + (cp % 64)
        return BYTEHEX[b1] BYTEHEX[b2] BYTEHEX[b3] BYTEHEX[b4]
    }
}

function decode_hex(h,    n, i, out) {
    n = length(h)
    if ((n % 2) != 0) fail("odd hex length")
    out = ""
    for (i = 1; i <= n; i += 2) {
        hx = substr(h, i, 2)
        if (!(hx in HEXBYTE)) fail("bad hex")
        out = out HEXBYTE[hx]
    }
    return out
}

function validate_utf8(s,    n, i, b, b2, b3, b4) {
    n = length(s)
    i = 1
    while (i <= n) {
        b = ORD[substr(s, i, 1)]
        if (b < 128) {
            i++
        } else if (b >= 194 && b <= 223) {
            if (i + 1 > n) return 0
            b2 = ORD[substr(s, i + 1, 1)]
            if (b2 < 128 || b2 > 191) return 0
            i += 2
        } else if (b == 224) {
            if (i + 2 > n) return 0
            b2 = ORD[substr(s, i + 1, 1)]
            b3 = ORD[substr(s, i + 2, 1)]
            if (b2 < 160 || b2 > 191 || b3 < 128 || b3 > 191) return 0
            i += 3
        } else if (b >= 225 && b <= 236) {
            if (i + 2 > n) return 0
            b2 = ORD[substr(s, i + 1, 1)]
            b3 = ORD[substr(s, i + 2, 1)]
            if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) return 0
            i += 3
        } else if (b == 237) {
            if (i + 2 > n) return 0
            b2 = ORD[substr(s, i + 1, 1)]
            b3 = ORD[substr(s, i + 2, 1)]
            if (b2 < 128 || b2 > 159 || b3 < 128 || b3 > 191) return 0
            i += 3
        } else if (b >= 238 && b <= 239) {
            if (i + 2 > n) return 0
            b2 = ORD[substr(s, i + 1, 1)]
            b3 = ORD[substr(s, i + 2, 1)]
            if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191) return 0
            i += 3
        } else if (b == 240) {
            if (i + 3 > n) return 0
            b2 = ORD[substr(s, i + 1, 1)]
            b3 = ORD[substr(s, i + 2, 1)]
            b4 = ORD[substr(s, i + 3, 1)]
            if (b2 < 144 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) return 0
            i += 4
        } else if (b >= 241 && b <= 243) {
            if (i + 3 > n) return 0
            b2 = ORD[substr(s, i + 1, 1)]
            b3 = ORD[substr(s, i + 2, 1)]
            b4 = ORD[substr(s, i + 3, 1)]
            if (b2 < 128 || b2 > 191 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) return 0
            i += 4
        } else if (b == 244) {
            if (i + 3 > n) return 0
            b2 = ORD[substr(s, i + 1, 1)]
            b3 = ORD[substr(s, i + 2, 1)]
            b4 = ORD[substr(s, i + 3, 1)]
            if (b2 < 128 || b2 > 143 || b3 < 128 || b3 > 191 || b4 < 128 || b4 > 191) return 0
            i += 4
        } else {
            return 0
        }
    }
    return 1
}

function consume_newline(    c) {
    if (P > LEN) fail("missing newline")
    c = substr(S, P, 1)
    if (c == "\n") {
        P++
        return
    }
    if (c == "\r") {
        if (substr(S, P + 1, 1) == "\n") {
            P += 2
            return
        }
        fail("bare CR")
    }
    fail("expected newline")
}

function skip_ws(    c) {
    while (P <= LEN) {
        c = substr(S, P, 1)
        if (c == " " || c == "\t") {
            P++
        } else {
            break
        }
    }
}

function skip_comment(    c, b) {
    P++
    while (P <= LEN) {
        c = substr(S, P, 1)
        b = ORD[c]
        if (b == 10) break
        if (b == 13) {
            if (substr(S, P + 1, 1) == "\n") break
            fail("bare CR in comment")
        }
        if (!(b == 9 || (b >= 32 && b <= 126) || b >= 128)) fail("control in comment")
        P++
    }
}

function skip_ws_nl_comments(    c, b) {
    while (P <= LEN) {
        c = substr(S, P, 1)
        b = ORD[c]
        if (c == " " || c == "\t") {
            P++
        } else if (b == 10) {
            P++
        } else if (b == 13) {
            if (substr(S, P + 1, 1) == "\n") {
                P += 2
            } else {
                fail("bare CR")
            }
        } else if (c == "#") {
            skip_comment()
        } else {
            break
        }
    }
}

function parse_basic_string(multi,    hex, c, b, count, k, j, c2, esc, nhex, cp, d, saveP) {
    hex = ""
    if (multi) {
        P += 3
        if (P <= LEN) {
            c = substr(S, P, 1)
            if (c == "\n") {
                P++
            } else if (c == "\r") {
                if (substr(S, P + 1, 1) == "\n") {
                    P += 2
                } else {
                    fail("bare CR after opening delimiter")
                }
            }
        }
    } else {
        P++
    }

    while (1) {
        if (P > LEN) fail("unterminated basic string")
        c = substr(S, P, 1)
        b = ORD[c]

        if (c == DQ) {
            if (!multi) {
                P++
                return hex
            }
            count = 0
            while (P + count <= LEN && substr(S, P + count, 1) == DQ) count++
            if (count >= 3) {
                if (count > 5) fail("too many closing quotes")
                for (k = 1; k <= count - 3; k++) hex = hex "22"
                P += count
                return hex
            } else {
                for (k = 1; k <= count; k++) hex = hex "22"
                P += count
                continue
            }
        }

        if (c == BS) {
            if (multi) {
                j = P + 1
                while (j <= LEN) {
                    c2 = substr(S, j, 1)
                    if (c2 == " " || c2 == "\t") j++
                    else break
                }
                if (j <= LEN && (substr(S, j, 1) == "\n" || substr(S, j, 1) == "\r")) {
                    if (substr(S, j, 1) == "\r" && substr(S, j + 1, 1) != "\n") fail("bare CR in line continuation")
                    P = j
                    consume_newline()
                    while (P <= LEN) {
                        c2 = substr(S, P, 1)
                        if (c2 == " " || c2 == "\t" || c2 == "\n") {
                            P++
                        } else if (c2 == "\r") {
                            if (substr(S, P + 1, 1) == "\n") {
                                P += 2
                            } else {
                                fail("bare CR in line continuation")
                            }
                        } else {
                            break
                        }
                    }
                    continue
                }
            }

            P++
            if (P > LEN) fail("bad escape")
            esc = substr(S, P, 1)
            P++
            if (esc == DQ) hex = hex "22"
            else if (esc == BS) hex = hex "5c"
            else if (esc == "b") hex = hex "08"
            else if (esc == "f") hex = hex "0c"
            else if (esc == "n") hex = hex "0a"
            else if (esc == "r") hex = hex "0d"
            else if (esc == "t") hex = hex "09"
            else if (esc == "u" || esc == "U") {
                nhex = (esc == "u") ? 4 : 8
                if (P + nhex - 1 > LEN) fail("short unicode escape")
                cp = 0
                for (k = 0; k < nhex; k++) {
                    d = hexval_char(substr(S, P + k, 1))
                    if (d < 0) fail("bad unicode hex")
                    cp = cp * 16 + d
                }
                P += nhex
                if (cp > 1114111 || (cp >= 55296 && cp <= 57343)) fail("bad codepoint")
                hex = hex encode_utf8_hex(cp)
            } else {
                fail("bad escape")
            }
            continue
        }

        if (c == "\n" || c == "\r") {
            if (!multi) fail("newline in basic string")
            if (c == "\n") {
                hex = hex "0a"
                P++
            } else {
                if (substr(S, P + 1, 1) != "\n") fail("bare CR in basic string")
                hex = hex "0a"
                P += 2
            }
            continue
        }

        if (b == 9 || (b >= 32 && b <= 33) || (b >= 35 && b <= 91) || (b >= 93 && b <= 126)) {
            hex = hex BYTEHEX[b]
            P++
        } else if (b >= 128) {
            hex = hex BYTEHEX[b]
            P++
        } else {
            fail("control character in basic string")
        }
    }
}

function parse_literal_string(multi,    hex, c, b, count, k) {
    hex = ""
    if (multi) {
        P += 3
        if (P <= LEN) {
            c = substr(S, P, 1)
            if (c == "\n") {
                P++
            } else if (c == "\r") {
                if (substr(S, P + 1, 1) == "\n") {
                    P += 2
                } else {
                    fail("bare CR after opening delimiter")
                }
            }
        }
    } else {
        P++
    }

    while (1) {
        if (P > LEN) fail("unterminated literal string")
        c = substr(S, P, 1)
        b = ORD[c]

        if (c == SQ) {
            if (!multi) {
                P++
                return hex
            }
            count = 0
            while (P + count <= LEN && substr(S, P + count, 1) == SQ) count++
            if (count >= 3) {
                if (count > 5) fail("too many closing quotes")
                for (k = 1; k <= count - 3; k++) hex = hex "27"
                P += count
                return hex
            } else {
                for (k = 1; k <= count; k++) hex = hex "27"
                P += count
                continue
            }
        }

        if (c == "\n" || c == "\r") {
            if (!multi) fail("newline in literal string")
            if (c == "\n") {
                hex = hex "0a"
                P++
            } else {
                if (substr(S, P + 1, 1) != "\n") fail("bare CR in literal string")
                hex = hex "0a"
                P += 2
            }
            continue
        }

        if (b == 9 || (b >= 32 && b <= 38) || (b >= 40 && b <= 126) || b >= 128) {
            hex = hex BYTEHEX[b]
            P++
        } else {
            fail("control character in literal string")
        }
    }
}

function parse_simple_key(    c, b, hex, start) {
    if (P > LEN) fail("missing key")
    c = substr(S, P, 1)
    if (c == DQ) {
        return parse_basic_string(0)
    }
    if (c == SQ) {
        return parse_literal_string(0)
    }
    start = P
    hex = ""
    while (P <= LEN) {
        c = substr(S, P, 1)
        b = ORD[c]
        if ((b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 95) {
            hex = hex BYTEHEX[b]
            P++
        } else {
            break
        }
    }
    if (P == start) fail("invalid key")
    return hex
}

function parse_key(    path, seg, enc, c, first) {
    path = ""
    first = 1
    while (1) {
        seg = parse_simple_key()
        if (seg == "") enc = "-"
        else enc = seg
        if (first) {
            path = enc
            first = 0
        } else {
            path = path ":" enc
        }
        skip_ws()
        c = substr(S, P, 1)
        if (c == ".") {
            P++
            skip_ws()
            continue
        }
        return path
    }
}

function is_digits_at(s, start, count,    i, c, b) {
    if (start < 1 || start + count - 1 > length(s)) return 0
    for (i = 0; i < count; i++) {
        c = substr(s, start + i, 1)
        b = ORD[c]
        if (b < 48 || b > 57) return 0
    }
    return 1
}

function valid_digit_seq(s, base,    n, i, c, d, prev, has, b) {
    n = length(s)
    if (n == 0) return 0
    prev = 0
    has = 0
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "_") {
            if (!prev) return 0
            prev = 0
            continue
        }
        b = ORD[c]
        d = -1
        if (b >= 48 && b <= 57) d = b - 48
        else if (base == 16 && b >= 65 && b <= 70) d = b - 55
        else if (base == 16 && b >= 97 && b <= 102) d = b - 87
        if (d < 0 || d >= base) return 0
        prev = 1
        has = 1
    }
    if (!prev || !has) return 0
    return 1
}

function valid_unsigned_dec(s,    t, b, c) {
    if (s == "") return 0
    b = ORD[substr(s, 1, 1)]
    if (b < 48 || b > 57) return 0
    if (b == 48) {
        return length(s) == 1
    }
    return valid_digit_seq(s, 10)
}

function is_integer(s,    n, t, c0) {
    n = length(s)
    if (n == 0) return 0
    if (n >= 3 && substr(s, 1, 2) == "0x") {
        return valid_digit_seq(substr(s, 3), 16)
    }
    if (n >= 3 && substr(s, 1, 2) == "0o") {
        return valid_digit_seq(substr(s, 3), 8)
    }
    if (n >= 3 && substr(s, 1, 2) == "0b") {
        return valid_digit_seq(substr(s, 3), 2)
    }
    c0 = substr(s, 1, 1)
    if (c0 == "+" || c0 == "-") {
        t = substr(s, 2)
    } else {
        t = s
    }
    return valid_unsigned_dec(t)
}

function is_float(s,    n, i, c, sign, start, intpart, frac, expo) {
    if (s == "inf" || s == "+inf" || s == "-inf" || s == "nan" || s == "+nan" || s == "-nan") return 1
    n = length(s)
    if (n == 0) return 0
    i = 1
    c = substr(s, i, 1)
    if (c == "+" || c == "-") i++
    start = i
    while (i <= n) {
        c = substr(s, i, 1)
        if ((c >= "0" && c <= "9") || c == "_") i++
        else break
    }
    intpart = substr(s, start, i - start)
    if (!valid_unsigned_dec(intpart)) return 0
    hasfrac = 0
    hasexp = 0
    if (i <= n && substr(s, i, 1) == ".") {
        hasfrac = 1
        i++
        start = i
        while (i <= n) {
            c = substr(s, i, 1)
            if ((c >= "0" && c <= "9") || c == "_") i++
            else break
        }
        frac = substr(s, start, i - start)
        if (!valid_digit_seq(frac, 10)) return 0
    }
    if (i <= n && (substr(s, i, 1) == "e" || substr(s, i, 1) == "E")) {
        hasexp = 1
        i++
        if (i <= n) {
            c = substr(s, i, 1)
            if (c == "+" || c == "-") i++
        }
        start = i
        while (i <= n) {
            c = substr(s, i, 1)
            if ((c >= "0" && c <= "9") || c == "_") i++
            else break
        }
        expo = substr(s, start, i - start)
        if (!valid_digit_seq(expo, 10)) return 0
    }
    if (i <= n) return 0
    if (!hasfrac && !hasexp) return 0
    return 1
}

function valid_date_at(s,    n, y, m, d, days, yy, mm, dd) {
    n = length(s)
    if (n < 10) return 0
    if (!is_digits_at(s, 1, 4)) return 0
    if (substr(s, 5, 1) != "-") return 0
    if (!is_digits_at(s, 6, 2)) return 0
    if (substr(s, 8, 1) != "-") return 0
    if (!is_digits_at(s, 9, 2)) return 0
    yy = substr(s, 1, 4) + 0
    mm = substr(s, 6, 2) + 0
    dd = substr(s, 9, 2) + 0
    if (yy < 1 || mm < 1 || mm > 12) return 0
    days = 31
    if (mm == 4 || mm == 6 || mm == 9 || mm == 11) days = 30
    else if (mm == 2) {
        days = 28
        if ((yy % 4 == 0 && yy % 100 != 0) || yy % 400 == 0) days = 29
    }
    if (dd < 1 || dd > days) return 0
    return 1
}

function local_time_len(s, pos,    n, hh, mm, ss, i, c, startfrac) {
    n = length(s)
    if (pos + 7 > n) return 0
    if (!is_digits_at(s, pos, 2)) return 0
    if (substr(s, pos + 2, 1) != ":") return 0
    if (!is_digits_at(s, pos + 3, 2)) return 0
    if (substr(s, pos + 5, 1) != ":") return 0
    if (!is_digits_at(s, pos + 6, 2)) return 0
    hh = substr(s, pos, 2) + 0
    mm = substr(s, pos + 3, 2) + 0
    ss = substr(s, pos + 6, 2) + 0
    if (hh > 23 || mm > 59 || ss > 59) return 0
    i = pos + 8
    if (i <= n && substr(s, i, 1) == ".") {
        i++
        startfrac = i
        while (i <= n && is_digits_at(s, i, 1)) i++
        if (i == startfrac) return 0
    }
    return i - pos
}

function offset_len(s, pos,    n, hh, mm) {
    n = length(s)
    if (pos > n) return 0
    c = substr(s, pos, 1)
    if (c == "Z" || c == "z") return 1
    if (c != "+" && c != "-") return 0
    if (pos + 5 > n) return 0
    if (!is_digits_at(s, pos + 1, 2)) return 0
    if (substr(s, pos + 3, 1) != ":") return 0
    if (!is_digits_at(s, pos + 4, 2)) return 0
    hh = substr(s, pos + 1, 2) + 0
    mm = substr(s, pos + 4, 2) + 0
    if (hh > 23 || mm > 59) return 0
    return 6
}

function is_datetime(s,    n, tlen, olen, c) {
    n = length(s)
    if (n < 10) return 0
    if (!valid_date_at(s)) return 0
    if (n == 10) return 1
    c = substr(s, 11, 1)
    if (c != "T" && c != "t" && c != " ") return 0
    tlen = local_time_len(s, 12)
    if (tlen <= 0) return 0
    if (12 + tlen == n + 1) return 1
    olen = offset_len(s, 12 + tlen)
    if (olen <= 0) return 0
    if (12 + tlen + olen == n + 1) return 1
    return 0
}

function is_local_time(s,    tlen) {
    tlen = local_time_len(s, 1)
    return tlen > 0 && (1 + tlen == length(s) + 1)
}

function is_date_shape(s) {
    return length(s) == 10 && valid_date_at(s)
}

function is_value_delimiter(c,    b) {
    if (c == "") return 1
    b = ORD[c]
    return (b == 32 || b == 9 || b == 10 || b == 13 || b == 44 || b == 93 || b == 125 || b == 35)
}

function read_bare_token(    start, c) {
    start = P
    while (P <= LEN) {
        c = substr(S, P, 1)
        if (is_value_delimiter(c)) break
        P++
    }
    return substr(S, start, P - start)
}

function parse_bare_value(    tok, tok2, saveP, start2, combined, c) {
    tok = read_bare_token()
    if (tok == "") fail("missing value")
    if (is_date_shape(tok) && P <= LEN && substr(S, P, 1) == " ") {
        saveP = P
        start2 = P + 1
        if (start2 <= LEN) {
            c = substr(S, start2, 1)
            if (!is_value_delimiter(c)) {
                P = start2
                tok2 = read_bare_token()
                combined = tok " " tok2
                if (is_datetime(combined)) {
                    tok = combined
                } else {
                    P = saveP
                }
            }
        }
    }
    if (tok == "true" || tok == "false") return
    if (is_integer(tok)) return
    if (is_float(tok)) return
    if (is_datetime(tok)) return
    if (is_local_time(tok)) return
    fail("invalid value")
}

function parse_value(    c) {
    if (P > LEN) fail("missing value")
    c = substr(S, P, 1)
    if (c == DQ) {
        if (substr(S, P, 3) == D3DQ) {
            VHEX = parse_basic_string(1)
        } else {
            VHEX = parse_basic_string(0)
        }
        VKIND = "string"
        return
    }
    if (c == SQ) {
        if (substr(S, P, 3) == D3SQ) {
            VHEX = parse_literal_string(1)
        } else {
            VHEX = parse_literal_string(0)
        }
        VKIND = "string"
        return
    }
    if (c == "[") {
        parse_array()
        VKIND = "other"
        return
    }
    if (c == "{") {
        VTBL = parse_inline_table()
        VKIND = "table"
        return
    }
    parse_bare_value()
    VKIND = "other"
}

function parse_array(    c) {
    P++
    skip_ws_nl_comments()
    if (P > LEN) fail("unterminated array")
    if (substr(S, P, 1) == "]") {
        P++
        return
    }
    while (1) {
        parse_value()
        skip_ws_nl_comments()
        if (P > LEN) fail("unterminated array")
        c = substr(S, P, 1)
        if (c == ",") {
            P++
            skip_ws_nl_comments()
            if (P > LEN) fail("unterminated array")
            if (substr(S, P, 1) == "]") {
                P++
                return
            }
        } else if (c == "]") {
            P++
            return
        } else {
            fail("expected comma or closing bracket")
        }
    }
}

function parse_inline_table(    tbl, path, c) {
    P++
    tbl = ++NODES
    NTYPE[tbl] = "table"
    ORIGIN[tbl] = 3
    SEALED[tbl] = 1
    skip_ws()
    if (P > LEN) fail("unterminated inline table")
    if (substr(S, P, 1) == "}") {
        P++
        return tbl
    }
    while (1) {
        if (P > LEN) fail("unterminated inline table")
        path = parse_key()
        skip_ws()
        if (substr(S, P, 1) != "=") fail("expected equals")
        P++
        skip_ws()
        parse_value()
        sem_attach(tbl, path, VKIND, VHEX, VTBL)
        skip_ws()
        if (P > LEN) fail("unterminated inline table")
        c = substr(S, P, 1)
        if (c == ",") {
            P++
            skip_ws()
            if (P > LEN) fail("unterminated inline table")
            if (substr(S, P, 1) == "}") fail("trailing comma in inline table")
        } else if (c == "}") {
            P++
            return tbl
        } else {
            fail("expected comma or closing brace")
        }
    }
}

function sem_attach(tbl, path, kind, hex, tblid,    segs, n, i, enc, key, idx, cid, nid) {
    n = split(path, segs, ":")
    for (i = 1; i < n; i++) {
        enc = segs[i]
        if (enc == "-") key = ""
        else key = enc
        idx = tbl SUBSEP key
        if (idx in CHILD) {
            cid = CHILD[idx]
            if (NTYPE[cid] != "table") fail("key conflict with non-table")
            if (SEALED[cid]) fail("extending sealed table")
            if (ORIGIN[cid] == 1) fail("dotted key redefines header table")
            if (ORIGIN[cid] == 0) ORIGIN[cid] = 2
            else if (ORIGIN[cid] != 2) fail("dotted key redefines sealed table")
            tbl = cid
        } else {
            cid = ++NODES
            NTYPE[cid] = "table"
            ORIGIN[cid] = 2
            SEALED[cid] = 0
            CHILD[idx] = cid
            tbl = cid
        }
    }
    enc = segs[n]
    if (enc == "-") key = ""
    else key = enc
    idx = tbl SUBSEP key
    if (idx in CHILD) fail("duplicate key")
    if (kind == "table") {
        nid = tblid
        NTYPE[nid] = "table"
        SEALED[nid] = 1
    } else if (kind == "string") {
        nid = ++NODES
        NTYPE[nid] = "string"
        VALHEX[nid] = hex
    } else {
        nid = ++NODES
        NTYPE[nid] = "other"
    }
    CHILD[idx] = nid
}

function resolve_header(path, isarr,    segs, n, i, enc, key, idx, cid, tbl, elem) {
    n = split(path, segs, ":")
    tbl = ROOTNODE
    for (i = 1; i < n; i++) {
        enc = segs[i]
        if (enc == "-") key = ""
        else key = enc
        idx = tbl SUBSEP key
        if (idx in CHILD) {
            cid = CHILD[idx]
            if (NTYPE[cid] == "aot") {
                tbl = LASTEL[cid]
            } else if (NTYPE[cid] == "table") {
                if (SEALED[cid]) fail("extending sealed table")
                tbl = cid
            } else {
                fail("table path conflict")
            }
        } else {
            cid = ++NODES
            NTYPE[cid] = "table"
            ORIGIN[cid] = 0
            SEALED[cid] = 0
            CHILD[idx] = cid
            tbl = cid
        }
    }
    enc = segs[n]
    if (enc == "-") key = ""
    else key = enc
    idx = tbl SUBSEP key
    if (isarr) {
        if (idx in CHILD) {
            cid = CHILD[idx]
            if (NTYPE[cid] != "aot") fail("array table conflicts with existing key")
            elem = ++NODES
            NTYPE[elem] = "table"
            ORIGIN[elem] = 0
            SEALED[elem] = 0
            LASTEL[cid] = elem
            CUR = elem
        } else {
            cid = ++NODES
            NTYPE[cid] = "aot"
            SEALED[cid] = 0
            elem = ++NODES
            NTYPE[elem] = "table"
            ORIGIN[elem] = 0
            SEALED[elem] = 0
            LASTEL[cid] = elem
            CHILD[idx] = cid
            CUR = elem
        }
    } else {
        if (idx in CHILD) {
            cid = CHILD[idx]
            if (NTYPE[cid] != "table") fail("table conflicts with existing key")
            if (SEALED[cid]) fail("table conflicts with inline table")
            if (ORIGIN[cid] == 1) fail("duplicate table")
            if (ORIGIN[cid] == 2) fail("table redefines dotted table")
            ORIGIN[cid] = 1
            CUR = cid
        } else {
            cid = ++NODES
            NTYPE[cid] = "table"
            ORIGIN[cid] = 1
            SEALED[cid] = 0
            CHILD[idx] = cid
            CUR = cid
        }
    }
}

function parse_table_header(    isarr, path) {
    P++
    isarr = 0
    if (P <= LEN && substr(S, P, 1) == "[") {
        isarr = 1
        P++
    }
    skip_ws()
    path = parse_key()
    skip_ws()
    if (isarr) {
        if (substr(S, P, 2) != "]]") fail("bad array table header")
        P += 2
    } else {
        if (substr(S, P, 1) != "]") fail("bad table header")
        P++
    }
    resolve_header(path, isarr)
}

function parse_keyval(tbl,    path) {
    path = parse_key()
    skip_ws()
    if (substr(S, P, 1) != "=") fail("expected equals")
    P++
    skip_ws()
    parse_value()
    sem_attach(tbl, path, VKIND, VHEX, VTBL)
}

function parse_document(    c) {
    P = 1
    while (P <= LEN) {
        skip_ws()
        if (P > LEN) break
        c = substr(S, P, 1)
        if (c == "\n") {
            P++
            continue
        }
        if (c == "\r") {
            consume_newline()
            continue
        }
        if (c == "#") {
            skip_comment()
            if (P <= LEN) consume_newline()
            continue
        }
        if (c == "[") {
            parse_table_header()
        } else {
            parse_keyval(CUR)
        }
        skip_ws()
        if (P <= LEN) {
            c = substr(S, P, 1)
            if (c == "#") skip_comment()
            if (P <= LEN) consume_newline()
        }
    }
}

function parse_file(    root, idx, proj, nameidx, nm) {
    if (!validate_utf8(S)) fail("invalid utf8")
    root = ++NODES
    NTYPE[root] = "table"
    ROOTNODE = root
    ORIGIN[root] = 1
    SEALED[root] = 0
    CUR = root
    parse_document()
    idx = root SUBSEP PROJHEX
    if (!(idx in CHILD)) fail("missing project table")
    proj = CHILD[idx]
    if (NTYPE[proj] != "table") fail("project is not a table")
    nameidx = proj SUBSEP NAMEHEX
    if (!(nameidx in CHILD)) fail("missing project.name")
    nm = CHILD[nameidx]
    if (NTYPE[nm] != "string") fail("project.name not a string")
    if (VALHEX[nm] == "") fail("project.name empty")
    NCOUNT++
    NAMES[NCOUNT] = VALHEX[nm]
}

function hexcmp(a, b,    la, lb, n, i, ca, cb) {
    la = length(a)
    lb = length(b)
    n = (la < lb) ? la : lb
    for (i = 1; i <= n; i++) {
        ca = substr(a, i, 1)
        cb = substr(b, i, 1)
        if (ca != cb) {
            if (ca < cb) return -1
            return 1
        }
    }
    if (la < lb) return -1
    if (la > lb) return 1
    return 0
}

function sort_names(    width, left, mid, right, i, j, k, k2) {
    width = 1
    while (width < NCOUNT) {
        left = 1
        while (left <= NCOUNT) {
            mid = left + width - 1
            right = left + 2 * width - 1
            if (mid > NCOUNT) mid = NCOUNT
            if (right > NCOUNT) right = NCOUNT
            i = left
            j = mid + 1
            k = left
            while (i <= mid && j <= right) {
                if (hexcmp(NAMES[i], NAMES[j]) <= 0) {
                    TMP[k] = NAMES[i]
                    i++
                    k++
                } else {
                    TMP[k] = NAMES[j]
                    j++
                    k++
                }
            }
            while (i <= mid) {
                TMP[k] = NAMES[i]
                i++
                k++
            }
            while (j <= right) {
                TMP[k] = NAMES[j]
                j++
                k++
            }
            for (k2 = left; k2 <= right; k2++) NAMES[k2] = TMP[k2]
            left += 2 * width
        }
        width *= 2
    }
}

function hex_to_json_string(h,    out, n, i, hx, b, val) {
    out = ""
    n = length(h)
    for (i = 1; i <= n; i += 2) {
        hx = substr(h, i, 2)
        b = HEXVAL[hx]
        if (b == 34) {
            out = out BS DQ
        } else if (b == 92) {
            out = out BS BS
        } else if (b < 32) {
            out = out BS "u00" hx
        } else {
            out = out HEXBYTE[hx]
        }
    }
    return DQ out DQ
}

{
    if (!FAILED) {
        S = decode_hex($0)
        LEN = length(S)
        parse_file()
    }
}

END {
    if (FAILED) exit 1
    sort_names()
    out = "["
    for (i = 1; i <= NCOUNT; i++) {
        if (i > 1) out = out ","
        out = out hex_to_json_string(NAMES[i])
    }
    out = out "]"
    print out
}
'

if ! json=$(
    for f in "${files[@]}"; do
        hex=$(od -An -tx1 -v -- "$f") || exit 1
        hex=${hex//$'\n'/}
        hex=${hex//$'\r'/}
        hex=${hex//$'\t'/}
        hex=${hex// /}
        printf '%s\n' "$hex" || exit 1
    done | awk "$awk_program"
); then
    exit 1
fi

if [ -e "$out" ] || [ -L "$out" ]; then
    if [ ! -f "$out" ] || [ -L "$out" ]; then
        exit 1
    fi
fi

tmp=$(mktemp -- "$rbase/.names.json.XXXXXX") || exit 1
cleanup() {
    if [ -n "$tmp" ] && [ -e "$tmp" ]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT HUP INT TERM

printf '%s\n' "$json" > "$tmp" || exit 1
mv -f -- "$tmp" "$out" || exit 1
trap - EXIT HUP INT TERM
exit 0

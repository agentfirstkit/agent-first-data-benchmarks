#!/bin/zsh -f
# Parse all src/**/pyproject.toml as UTF-8 TOML and emit names.json.

setopt LOCAL_OPTIONS
setopt PIPE_FAIL
setopt NO_UNSET

if (( $# != 1 )); then
    print -ru2 -- "usage: solution.zsh ROOT"
    exit 2
fi

root=$1
if [[ -z $root || ! -d $root || -L $root ]]; then
    print -ru2 -- "invalid ROOT"
    exit 1
fi

# Do not follow links below ROOT/src.
src=$root/src
if [[ ! -d $src || -L $src ]]; then
    print -ru2 -- "missing src directory"
    exit 1
fi

# Collect regular files named exactly pyproject.toml, including hidden dirs.
setopt GLOB_DOTS NULL_GLOB
files=( "$src"/**/pyproject.toml(N.) )
for f in "${files[@]}"; do
    if [[ -L $f || ! -f $f ]]; then
        print -ru2 -- "invalid project file: $f"
        exit 1
    fi
done

# AWK program: reads byte values from od -An -v -tu1, parses TOML 1.0,
# and prints a JSON-quoted project.name on success.
if ! TOML_AWK=$(cat <<'AWK_EOF'
function die(msg) {
    printf("toml error: %s\n", msg) > "/dev/stderr"
    exit 1
}

function hexcp(cp) {
    return sprintf("%08x", cp)
}

function isdig(b) {
    return (b >= 48 && b <= 57)
}

function ishex(b) {
    return ((b >= 48 && b <= 57) || (b >= 65 && b <= 70) || (b >= 97 && b <= 102))
}

function hexval(b) {
    if (b >= 48 && b <= 57) return b - 48
    if (b >= 65 && b <= 70) return b - 55
    if (b >= 97 && b <= 102) return b - 87
    return -1
}

function digits_val(p, len,    v, i, b) {
    v = 0
    for (i = 0; i < len; i++) {
        if (p + i > N) return -1
        b = B[p + i]
        if (b < 48 || b > 57) return -1
        v = v * 10 + (b - 48)
    }
    return v
}

function validate_utf8(    i, b, need, cp, k, cont, lo, hi) {
    i = 1
    while (i <= N) {
        b = B[i]
        CLEN[i] = 1
        CP[i] = b
        if (b < 128) {
            i++
            continue
        }
        if (b >= 194 && b <= 223) {
            need = 1
            cp = b - 192
        } else if (b >= 224 && b <= 239) {
            need = 2
            cp = b - 224
        } else if (b >= 240 && b <= 244) {
            need = 3
            cp = b - 240
        } else {
            die("invalid UTF-8")
        }
        if (i + need > N) die("truncated UTF-8")
        for (k = 1; k <= need; k++) {
            cont = B[i + k]
            if (cont < 128 || cont > 191) die("invalid UTF-8 continuation")
            cp = cp * 64 + (cont - 128)
        }
        if (need == 2) {
            if (cp < 1280) die("overlong UTF-8")
            if (cp >= 55296 && cp <= 57343) die("UTF-8 surrogate")
        } else if (need == 3) {
            if (cp < 65536 || cp > 1114111) die("invalid UTF-8 codepoint")
        }
        CP[i] = cp
        CLEN[i] = need + 1
        for (k = 1; k <= need; k++) {
            CP[i + k] = 0
            CLEN[i + k] = 0
        }
        i += need + 1
    }
}

function skip_ws(    b) {
    while (POS <= N) {
        b = B[POS]
        if (b == 32 || b == 9) POS++
        else break
    }
}

function consume_comment(    b, cp) {
    POS++ # '#'
    while (POS <= N) {
        b = B[POS]
        if (b == 10 || b == 13) break
        if (b == 9) {
            POS++
        } else if (b < 32 || b == 127) {
            die("control character in comment")
        } else if (b < 128) {
            POS++
        } else {
            POS += CLEN[POS]
        }
    }
}

function consume_newline(    b) {
    b = B[POS]
    if (b == 10) {
        POS++
        return 1
    }
    if (b == 13) {
        if (POS < N && B[POS + 1] == 10) {
            POS += 2
            return 1
        }
        die("bare carriage return")
    }
    return 0
}

function finish_line(    b) {
    skip_ws()
    if (POS <= N && B[POS] == 35) consume_comment()
    if (POS > N) return
    if (!consume_newline()) die("expected end of line")
}

function skip_array_ws(    b) {
    while (POS <= N) {
        b = B[POS]
        if (b == 32 || b == 9) {
            POS++
        } else if (b == 10) {
            POS++
        } else if (b == 13) {
            if (!consume_newline()) die("expected end of line")
        } else if (b == 35) {
            consume_comment()
        } else {
            break
        }
    }
}

function read_hex_n(n,    i, b, d, v) {
    v = 0
    for (i = 0; i < n; i++) {
        if (POS > N) die("unterminated unicode escape")
        b = B[POS]
        d = hexval(b)
        if (d < 0) die("invalid unicode escape")
        v = v * 16 + d
        POS++
    }
    return v
}

function validate_scalar(cp) {
    if (cp > 1114111) die("unicode escape out of range")
    if (cp >= 55296 && cp <= 57343) die("unicode surrogate escape")
}

function parse_escape(multiline,    b, p, cp) {
    if (POS > N) die("unterminated escape")
    b = B[POS]
    if (b == 98)  { POS++; return hexcp(8) }      # \b
    if (b == 116) { POS++; return hexcp(9) }      # \t
    if (b == 110) { POS++; return hexcp(10) }     # \n
    if (b == 102) { POS++; return hexcp(12) }     # \f
    if (b == 114) { POS++; return hexcp(13) }     # \r
    if (b == 34)  { POS++; return hexcp(34) }     # \"
    if (b == 92)  { POS++; return hexcp(92) }     # \\
    if (b == 117) {                               # \uXXXX
        POS++
        cp = read_hex_n(4)
        validate_scalar(cp)
        return hexcp(cp)
    }
    if (b == 85) {                                # \UXXXXXXXX
        POS++
        cp = read_hex_n(8)
        validate_scalar(cp)
        return hexcp(cp)
    }
    if (multiline) {
        # Line-ending backslash: optional spaces/tabs then a newline.
        p = POS
        while (p <= N && (B[p] == 32 || B[p] == 9)) p++
        if (p <= N && (B[p] == 10 || (B[p] == 13 && p < N && B[p + 1] == 10))) {
            POS = p
            if (!consume_newline()) die("bad line-ending backslash")
            # Trim following whitespace and newlines.
            while (POS <= N) {
                b = B[POS]
                if (b == 32 || b == 9 || b == 10) {
                    POS++
                } else if (b == 13) {
                    if (POS < N && B[POS + 1] == 10) POS += 2
                    else die("bare carriage return")
                } else {
                    break
                }
            }
            return ""
        }
    }
    die("invalid escape sequence")
}

function parse_basic_single(    s, b, cp, esc) {
    POS++ # opening quote
    s = ""
    while (1) {
        if (POS > N) die("unterminated basic string")
        b = B[POS]
        if (b == 34) {
            POS++
            return s
        }
        if (b == 10 || b == 13) die("newline in basic string")
        if (b == 92) {
            POS++
            esc = parse_escape(0)
            s = s esc
        } else if (b < 32 || b == 127) {
            if (b == 9) {
                s = s hexcp(9)
                POS++
            } else {
                die("control character in basic string")
            }
        } else if (b < 128) {
            s = s hexcp(b)
            POS++
        } else {
            cp = CP[POS]
            s = s hexcp(cp)
            POS += CLEN[POS]
        }
    }
}

function parse_basic_multi(    s, b, cp, esc, run, p, j, q) {
    POS += 3 # opening """
    if (POS <= N && B[POS] == 10) {
        POS++
    } else if (POS < N && B[POS] == 13 && B[POS + 1] == 10) {
        POS += 2
    }
    s = ""
    while (1) {
        if (POS > N) die("unterminated multiline basic string")
        b = B[POS]
        if (b == 34) {
            p = POS
            run = 0
            while (p <= N && B[p] == 34) { run++; p++ }
            if (run >= 3) {
                if (run > 5) die("too many quotes in multiline string")
                for (j = 1; j <= run - 3; j++) s = s hexcp(34)
                POS += run
                return s
            }
            for (j = 1; j <= run; j++) s = s hexcp(34)
            POS += run
            continue
        }
        if (b == 92) {
            POS++
            esc = parse_escape(1)
            s = s esc
        } else if (b == 10) {
            s = s hexcp(10)
            POS++
        } else if (b == 13) {
            if (POS < N && B[POS + 1] == 10) {
                s = s hexcp(13) hexcp(10)
                POS += 2
            } else {
                die("bare carriage return in multiline string")
            }
        } else if (b < 32 || b == 127) {
            if (b == 9) {
                s = s hexcp(9)
                POS++
            } else {
                die("control character in multiline string")
            }
        } else if (b < 128) {
            s = s hexcp(b)
            POS++
        } else {
            cp = CP[POS]
            s = s hexcp(cp)
            POS += CLEN[POS]
        }
    }
}

function parse_literal_single(    s, b, cp) {
    POS++ # opening apostrophe
    s = ""
    while (1) {
        if (POS > N) die("unterminated literal string")
        b = B[POS]
        if (b == 39) {
            POS++
            return s
        }
        if (b == 10 || b == 13) die("newline in literal string")
        if (b < 32 || b == 127) {
            if (b == 9) {
                s = s hexcp(9)
                POS++
            } else {
                die("control character in literal string")
            }
        } else if (b < 128) {
            s = s hexcp(b)
            POS++
        } else {
            cp = CP[POS]
            s = s hexcp(cp)
            POS += CLEN[POS]
        }
    }
}

function parse_literal_multi(    s, b, cp, run, p, j) {
    POS += 3 # opening '''
    if (POS <= N && B[POS] == 10) {
        POS++
    } else if (POS < N && B[POS] == 13 && B[POS + 1] == 10) {
        POS += 2
    }
    s = ""
    while (1) {
        if (POS > N) die("unterminated multiline literal string")
        b = B[POS]
        if (b == 39) {
            p = POS
            run = 0
            while (p <= N && B[p] == 39) { run++; p++ }
            if (run >= 3) {
                if (run > 5) die("too many apostrophes in multiline string")
                for (j = 1; j <= run - 3; j++) s = s hexcp(39)
                POS += run
                return s
            }
            for (j = 1; j <= run; j++) s = s hexcp(39)
            POS += run
            continue
        }
        if (b == 10) {
            s = s hexcp(10)
            POS++
        } else if (b == 13) {
            if (POS < N && B[POS + 1] == 10) {
                s = s hexcp(13) hexcp(10)
                POS += 2
            } else {
                die("bare carriage return in multiline string")
            }
        } else if (b < 32 || b == 127) {
            if (b == 9) {
                s = s hexcp(9)
                POS++
            } else {
                die("control character in multiline string")
            }
        } else if (b < 128) {
            s = s hexcp(b)
            POS++
        } else {
            cp = CP[POS]
            s = s hexcp(cp)
            POS += CLEN[POS]
        }
    }
}

function new_node(type,    id) {
    NODE_COUNT++
    id = NODE_COUNT
    NTYPE[id] = type
    return id
}

function new_table(kind,    id) {
    id = new_node("table")
    TKIND[id] = kind
    return id
}

function parse_simple_key(    s, b, cp) {
    if (POS > N) die("missing key")
    b = B[POS]
    if (b == 34) {
        return parse_basic_single()
    }
    if (b == 39) {
        return parse_literal_single()
    }
    s = ""
    while (POS <= N) {
        b = B[POS]
        if ((b >= 48 && b <= 57) || (b >= 65 && b <= 90) ||
            (b >= 97 && b <= 122) || b == 45 || b == 95) {
            s = s hexcp(b)
            POS++
        } else {
            break
        }
    }
    if (s == "") die("invalid key")
    return s
}

function parse_key_path(    pid, cnt, k) {
    PATH_SEQ++
    pid = PATH_SEQ
    cnt = 0
    while (1) {
        k = parse_simple_key()
        cnt++
        PKEY[pid, cnt] = k
        skip_ws()
        if (POS <= N && B[POS] == 46) {
            POS++
            skip_ws()
            if (POS > N) die("incomplete dotted key")
        } else {
            break
        }
    }
    PLEN[pid] = cnt
    return pid
}

function validate_date(y, mo, d,    dim, leap) {
    if (y < 0 || mo < 1 || mo > 12 || d < 1) die("invalid date")
    leap = ((y % 4 == 0) && (y % 100 != 0)) || (y % 400 == 0)
    if (mo == 1 || mo == 3 || mo == 5 || mo == 7 || mo == 8 || mo == 10 || mo == 12) dim = 31
    else if (mo == 4 || mo == 6 || mo == 9 || mo == 11) dim = 30
    else if (leap) dim = 29
    else dim = 28
    if (d > dim) die("invalid day of month")
}

function is_time_start(p) {
    if (p + 4 > N) return 0
    if (!isdig(B[p]) || !isdig(B[p + 1])) return 0
    if (B[p + 2] != 58) return 0
    if (!isdig(B[p + 3]) || !isdig(B[p + 4])) return 0
    return 1
}

function parse_time_part(    h, m, s, b) {
    if (POS + 7 > N) die("incomplete time")
    h = digits_val(POS, 2)
    if (B[POS + 2] != 58) die("invalid time")
    m = digits_val(POS + 3, 2)
    if (B[POS + 5] != 58) die("invalid time")
    s = digits_val(POS + 6, 2)
    if (h < 0 || h > 23 || m < 0 || m > 59 || s < 0 || s > 59) die("invalid time value")
    POS += 8
    if (POS <= N && B[POS] == 46) {
        POS++
        if (POS > N || !isdig(B[POS])) die("invalid fractional seconds")
        while (POS <= N && isdig(B[POS])) POS++
    }
}

function parse_datetime_value(    y, mo, d, b, has_time, oh, om) {
    y = digits_val(POS, 4)
    if (y < 0 || B[POS + 4] != 45) die("invalid date")
    mo = digits_val(POS + 5, 2)
    if (mo < 0 || B[POS + 7] != 45) die("invalid date")
    d = digits_val(POS + 8, 2)
    if (d < 0) die("invalid date")
    validate_date(y, mo, d)
    POS += 10

    has_time = 0
    if (POS <= N) {
        b = B[POS]
        if (b == 84 || b == 116) { # T or t
            POS++
            has_time = 1
        } else if (b == 32 && is_time_start(POS + 1)) {
            POS++
            has_time = 1
        }
    }
    if (has_time) {
        parse_time_part()
        if (POS <= N) {
            b = B[POS]
            if (b == 90 || b == 122) { # Z or z
                POS++
            } else if (b == 43 || b == 45) { # + or -
                if (POS + 5 > N) die("incomplete timezone offset")
                if (!isdig(B[POS + 1]) || !isdig(B[POS + 2]) ||
                    B[POS + 3] != 58 ||
                    !isdig(B[POS + 4]) || !isdig(B[POS + 5])) die("invalid timezone offset")
                oh = digits_val(POS + 1, 2)
                om = digits_val(POS + 4, 2)
                if (oh < 0 || oh > 23 || om < 0 || om > 59) die("invalid timezone offset")
                POS += 6
            }
        }
    }
    return new_node("datetime")
}

function strip_underscores(s,    r, i, c) {
    r = ""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c != "_") r = r c
    }
    return r
}

function strip_leading_zeroes(s,    r) {
    r = s
    while (length(r) > 1 && substr(r, 1, 1) == "0") r = substr(r, 2)
    return r
}

function leq_digits(s, maxs,    ls, lm) {
    ls = length(s)
    lm = length(maxs)
    if (ls < lm) return 1
    if (ls > lm) return 0
    return (s <= maxs) ? 1 : 0
}

function validate_integer_range(tok,    s, neg, mag, d) {
    if (tok ~ /^0[xX]/) {
        d = tolower(strip_underscores(substr(tok, 3)))
        d = strip_leading_zeroes(d)
        if (length(d) > 16) die("integer out of range")
        if (length(d) == 16 && substr(d, 1, 1) > "7") die("integer out of range")
        return
    }
    if (tok ~ /^0o/) {
        d = strip_underscores(substr(tok, 3))
        d = strip_leading_zeroes(d)
        if (length(d) > 21) die("integer out of range")
        return
    }
    if (tok ~ /^0b/) {
        d = strip_underscores(substr(tok, 3))
        d = strip_leading_zeroes(d)
        if (length(d) > 63) die("integer out of range")
        return
    }
    s = strip_underscores(tok)
    neg = 0
    if (substr(s, 1, 1) == "-") { neg = 1; s = substr(s, 2) }
    else if (substr(s, 1, 1) == "+") { s = substr(s, 2) }
    if (neg) {
        if (!leq_digits(s, "9223372036854775808")) die("integer out of range")
    } else {
        if (!leq_digits(s, "9223372036854775807")) die("integer out of range")
    }
}

function parse_number_token(tok,    cp) {
    if (tok == "true" || tok == "false") return new_node("bool")
    if (tok == "inf" || tok == "+inf" || tok == "-inf" ||
        tok == "nan" || tok == "+nan" || tok == "-nan") return new_node("float")

    if (tok ~ /^0x[0-9a-fA-F](_?[0-9a-fA-F])*$/ ||
        tok ~ /^0o[0-7](_?[0-7])*$/ ||
        tok ~ /^0b[01](_?[01])*$/) {
        validate_integer_range(tok)
        return new_node("integer")
    }
    if (tok ~ /^[+-]?(0|[1-9](_?[0-9])*)$/) {
        validate_integer_range(tok)
        return new_node("integer")
    }
    if (tok ~ /^[+-]?(0|[1-9](_?[0-9])*)((\.[0-9](_?[0-9])*)([eE][+-]?[0-9](_?[0-9])*)?|([eE][+-]?[0-9](_?[0-9])*))$/) {
        return new_node("float")
    }
    die("invalid value: " tok)
}

function parse_scalar_value(    b, tok, p, i) {
    if (POS > N) die("missing value")
    b = B[POS]

    # Date / time forms.
    if (POS + 9 <= N &&
        isdig(B[POS]) && isdig(B[POS + 1]) && isdig(B[POS + 2]) && isdig(B[POS + 3]) &&
        B[POS + 4] == 45 &&
        isdig(B[POS + 5]) && isdig(B[POS + 6]) &&
        B[POS + 7] == 45 &&
        isdig(B[POS + 8]) && isdig(B[POS + 9])) {
        return parse_datetime_value()
    }
    if (POS + 2 <= N && B[POS + 2] == 58 && isdig(B[POS]) && isdig(B[POS + 1])) {
        parse_time_part()
        return new_node("datetime")
    }

    # Bare token: boolean, special float, or number.
    tok = ""
    while (POS <= N) {
        b = B[POS]
        if (b == 32 || b == 9 || b == 10 || b == 13 || b == 35 ||
            b == 44 || b == 93 || b == 125) {
            break
        }
        if (b < 32 || b >= 127) die("invalid value")
        tok = tok sprintf("%c", b)
        POS++
    }
    if (tok == "") die("missing value")
    return parse_number_token(tok)
}

function parse_array(    node) {
    POS++ # '['
    node = new_node("array")
    skip_array_ws()
    if (POS > N) die("unterminated array")
    if (B[POS] == 93) {
        POS++
        return node
    }
    while (1) {
        parse_value()
        skip_array_ws()
        if (POS > N) die("unterminated array")
        if (B[POS] == 44) { # comma
            POS++
            skip_array_ws()
            if (POS > N) die("unterminated array")
            if (B[POS] == 93) {
                POS++
                return node
            }
            continue
        }
        if (B[POS] == 93) {
            POS++
            return node
        }
        die("expected comma or closing bracket")
    }
}

function parse_inline_table(    tbl, b) {
    POS++ # '{'
    tbl = new_table("inline")
    FROZEN[tbl] = 1
    skip_ws()
    if (POS > N) die("unterminated inline table")
    if (B[POS] == 125) {
        POS++
        return tbl
    }
    while (1) {
        parse_keyval(tbl)
        skip_ws()
        if (POS > N) die("unterminated inline table")
        if (B[POS] == 44) {
            POS++
            skip_ws()
            if (POS > N) die("unterminated inline table")
            if (B[POS] == 125) die("trailing comma in inline table")
            continue
        }
        if (B[POS] == 125) {
            POS++
            return tbl
        }
        die("expected comma or closing brace")
    }
}

function parse_value(    b) {
    if (POS > N) die("missing value")
    b = B[POS]
    if (b == 34) {
        if (POS + 2 <= N && B[POS + 1] == 34 && B[POS + 2] == 34) {
            return new_string_node(parse_basic_multi())
        }
        return new_string_node(parse_basic_single())
    }
    if (b == 39) {
        if (POS + 2 <= N && B[POS + 1] == 39 && B[POS + 2] == 39) {
            return new_string_node(parse_literal_multi())
        }
        return new_string_node(parse_literal_single())
    }
    if (b == 91) return parse_array()
    if (b == 123) return parse_inline_table()
    return parse_scalar_value()
}

function new_string_node(hexstr,    id) {
    id = new_node("string")
    SVAL[id] = hexstr
    return id
}

function assign_value(tbl, pid, val,    cur, i, k, idx, child, newid, n) {
    cur = tbl
    n = PLEN[pid]
    for (i = 1; i < n; i++) {
        k = PKEY[pid, i]
        idx = cur SUBSEP k
        if (!(idx in CHILD)) {
            newid = new_table("defined")
            CHILD[idx] = newid
            cur = newid
        } else {
            child = CHILD[idx]
            if (NTYPE[child] != "table") die("key path traverses non-table")
            if (FROZEN[child] || TKIND[child] == "inline") die("cannot extend inline table")
            if (TKIND[child] == "implicit") TKIND[child] = "defined"
            cur = child
        }
    }
    k = PKEY[pid, n]
    idx = cur SUBSEP k
    if (idx in CHILD) die("duplicate key")
    CHILD[idx] = val
}

function parse_keyval(tbl,    pid, b, val) {
    pid = parse_key_path()
    # parse_key_path has consumed trailing whitespace after the last simple key
    if (POS > N || B[POS] != 61) die("expected =")
    POS++
    skip_ws()
    val = parse_value()
    assign_value(tbl, pid, val)
}

function traverse_header_path(pid, is_array,    cur, i, k, idx, node, n, newid, elem, aot) {
    cur = ROOT_ID
    n = PLEN[pid]
    for (i = 1; i < n; i++) {
        k = PKEY[pid, i]
        idx = cur SUBSEP k
        if (!(idx in CHILD)) {
            newid = new_table("implicit")
            CHILD[idx] = newid
            cur = newid
        } else {
            node = CHILD[idx]
            if (NTYPE[node] == "table") {
                if (FROZEN[node] || TKIND[node] == "inline") die("cannot extend inline table")
                cur = node
            } else if (NTYPE[node] == "aot") {
                cur = AOT_LAST[node]
            } else {
                die("header traverses non-table")
            }
        }
    }
    k = PKEY[pid, n]
    idx = cur SUBSEP k
    if (is_array) {
        if (!(idx in CHILD)) {
            aot = new_node("aot")
            elem = new_table("aot_elem")
            AOT_LAST[aot] = elem
            AOT_COUNT[aot] = 1
            CHILD[idx] = aot
            CUR = elem
        } else {
            node = CHILD[idx]
            if (NTYPE[node] != "aot") die("array-of-tables conflicts with existing key")
            elem = new_table("aot_elem")
            AOT_COUNT[node]++
            AOT_LAST[node] = elem
            CUR = elem
        }
    } else {
        if (!(idx in CHILD)) {
            newid = new_table("defined")
            CHILD[idx] = newid
            CUR = newid
        } else {
            node = CHILD[idx]
            if (NTYPE[node] == "table" && TKIND[node] == "implicit") {
                TKIND[node] = "defined"
                CUR = node
            } else {
                die("table redefined")
            }
        }
    }
}

function parse_header(    is_array, pid, b) {
    if (B[POS] != 91) die("expected header")
    POS++
    is_array = 0
    if (POS <= N && B[POS] == 91) {
        is_array = 1
        POS++
    }
    skip_ws()
    pid = parse_key_path()
    skip_ws()
    if (is_array) {
        if (POS + 1 > N || B[POS] != 93 || B[POS + 1] != 93) die("expected ]]")
        POS += 2
    } else {
        if (POS > N || B[POS] != 93) die("expected ]")
        POS++
    }
    traverse_header_path(pid, is_array)
}

function json_hex_to_cp(h,    i, d, v) {
    v = 0
    for (i = 1; i <= 8; i++) {
        d = hexval_at(h, i)
        v = v * 16 + d
    }
    return v
}

function hexval_at(h, i,    b) {
    b = index("0123456789abcdef", substr(h, i, 1))
    return b - 1
}

function encode_utf8(cp,    b) {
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

function json_escape_hex(hexstr,    out, n, i, cp) {
    out = "\""
    n = length(hexstr)
    for (i = 1; i <= n; i += 8) {
        cp = json_hex_to_cp(substr(hexstr, i, 8))
        if (cp == 34) out = out "\\\""
        else if (cp == 92) out = out "\\\\"
        else if (cp == 8) out = out "\\b"
        else if (cp == 9) out = out "\\t"
        else if (cp == 10) out = out "\\n"
        else if (cp == 12) out = out "\\f"
        else if (cp == 13) out = out "\\r"
        else if (cp < 32) out = out sprintf("\\u%04x", cp)
        else out = out encode_utf8(cp)
    }
    out = out "\""
    return out
}

{
    for (i = 1; i <= NF; i++) {
        B[++N] = $i + 0
    }
}

END {
    NODE_COUNT = 0
    PATH_SEQ = 0
    POS = 1
    validate_utf8()

    ROOT_ID = new_table("root")
    CUR = ROOT_ID

    while (POS <= N) {
        skip_ws()
        if (POS > N) break
        b = B[POS]
        if (b == 10 || b == 13) {
            if (!consume_newline()) die("bare carriage return")
            continue
        }
        if (b == 35) {
            consume_comment()
            finish_line()
            continue
        }
        if (b == 91) {
            parse_header()
            finish_line()
            continue
        }
        parse_keyval(CUR)
        finish_line()
    }

    # Look up root key "project", then child key "name".
    proj_hex = hexcp(112) hexcp(114) hexcp(111) hexcp(106) hexcp(101) hexcp(99) hexcp(116)
    name_hex = hexcp(110) hexcp(97) hexcp(109) hexcp(101)
    pidx = ROOT_ID SUBSEP proj_hex
    if (!(pidx in CHILD)) die("missing project.name")
    proj = CHILD[pidx]
    if (NTYPE[proj] != "table") die("project is not a table")
    nidx = proj SUBSEP name_hex
    if (!(nidx in CHILD)) die("missing project.name")
    name_node = CHILD[nidx]
    if (NTYPE[name_node] != "string") die("project.name is not a string")
    if (SVAL[name_node] == "") die("project.name is empty")
    print SVAL[name_node] "\t" json_escape_hex(SVAL[name_node])
}
AWK_EOF
); then
    print -ru2 -- "cannot initialize parser"
    exit 1
fi

records=()
for f in "${files[@]}"; do
    # od emits exact decimal bytes; -v prevents '*' abbreviation.
    if ! bytes=$(od -An -v -tu1 -- "$f"); then
        print -ru2 -- "cannot read: $f"
        exit 1
    fi
    if ! out=$(print -r -- "$bytes" | LC_ALL=C awk "$TOML_AWK"); then
        print -ru2 -- "invalid project: $f"
        exit 1
    fi
    # out is: canonical codepoint hex, TAB, complete JSON string.
    records+=("$out")
done

# The fixed-width lowercase hex prefix sorts in exact ordinal order and
# avoids comparing JSON-escaped spellings. Duplicates are retained.
if (( ${#records} > 0 )); then
    sorted=( ${(f)"$(print -rl -- "${records[@]}" | LC_ALL=C sort)"} )
else
    sorted=()
fi

json='['
for (( i = 1; i <= ${#sorted}; i++ )); do
    (( i > 1 )) && json+=','
    json+=${sorted[i]#*$'\t'}
done
json+=']'

# All input is valid; now change only ROOT/names.json.
if [[ -e $root/names.json || -L $root/names.json ]]; then
    if [[ ! -f $root/names.json || -L $root/names.json ]]; then
        print -ru2 -- "names.json is not a regular file"
        exit 1
    fi
fi

if ! tmp=$(mktemp -- "$root/.names.json.XXXXXX"); then
    print -ru2 -- "cannot create temporary file"
    exit 1
fi
trap 'rm -f -- "$tmp" 2>/dev/null' EXIT HUP INT TERM
if ! print -r -- "$json" > "$tmp"; then
    print -ru2 -- "cannot write names.json"
    exit 1
fi
chmod_target=$tmp
[[ $chmod_target != /* ]] && chmod_target=./$chmod_target
if ! chmod 644 "$chmod_target"; then
    print -ru2 -- "cannot set names.json permissions"
    exit 1
fi
if ! mv -f -- "$tmp" "$root/names.json"; then
    print -ru2 -- "cannot replace names.json"
    exit 1
fi
trap - EXIT HUP INT TERM
exit 0

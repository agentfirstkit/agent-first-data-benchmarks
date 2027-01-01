set -u
set -o pipefail

if [ "$#" -lt 1 ]; then
    exit 2
fi

root=$1
if [ -z "$root" ] || [ ! -d "$root" ]; then
    exit 2
fi

file="$root/recording.yaml"
if [ ! -f "$file" ]; then
    exit 2
fi

# Validate that the input is UTF-8 before touching anything.
iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>/dev/null
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 3
fi

lastnl=0
if [ -s "$file" ]; then
    lastbyte=$(tail -c 1 -- "$file" | od -An -tu1 | tr -d ' \n')
    rc=$?
    if [ "$rc" -ne 0 ]; then
        exit 4
    fi
    if [ "$lastbyte" = "10" ]; then
        lastnl=1
    fi
fi

awk_prog=$(cat <<'AWK_SCRIPT'
function die(msg) {
    if (!reported) {
        print "invalid recording.yaml: " msg > "/dev/stderr"
        reported = 1
    }
    bad = 1
    exit 1
}

function emit(s) {
    if (!first) {
        printf "\n"
    }
    first = 0
    printf "%s", s
}

function hexval(s,    i, c, v, d) {
    v = 0
    for (i = 1; i <= length(s); i++) {
        c = tolower(substr(s, i, 1))
        d = index("0123456789abcdef", c)
        if (d == 0) {
            return -1
        }
        v = v * 16 + (d - 1)
    }
    return v
}

function cp_utf8(cp,    b1, b2, b3, b4) {
    if (cp < 0) {
        return ""
    }
    if (cp < 128) {
        return sprintf("%c", cp)
    }
    if (cp < 2048) {
        b1 = 192 + int(cp / 64)
        b2 = 128 + (cp % 64)
        return sprintf("%c%c", b1, b2)
    }
    if (cp < 65536) {
        b1 = 224 + int(cp / 4096)
        b2 = 128 + int((cp % 4096) / 64)
        b3 = 128 + (cp % 64)
        return sprintf("%c%c%c", b1, b2, b3)
    }
    if (cp <= 1114111) {
        b1 = 240 + int(cp / 262144)
        b2 = 128 + int((cp % 262144) / 4096)
        b3 = 128 + int((cp % 4096) / 64)
        b4 = 128 + (cp % 64)
        return sprintf("%c%c%c%c", b1, b2, b3, b4)
    }
    return ""
}

function parse_quoted(line, p,    q, n, i, c, out, digits, h, cp) {
    n = length(line)
    q = substr(line, p, 1)
    out = ""
    if (q == "'") {
        i = p + 1
        while (i <= n) {
            c = substr(line, i, 1)
            if (c == "'") {
                if (substr(line, i + 1, 1) == "'") {
                    out = out "'"
                    i += 2
                    continue
                }
                qtext = out
                qend = i + 1
                return
            }
            out = out c
            i++
        }
        die("unterminated single-quoted scalar")
    }
    if (q == "\"") {
        i = p + 1
        while (i <= n) {
            c = substr(line, i, 1)
            if (c == "\"") {
                qtext = out
                qend = i + 1
                return
            }
            if (c == "\\") {
                i++
                if (i > n) {
                    die("unterminated escape sequence")
                }
                c = substr(line, i, 1)
                if (c == "0") {
                    out = out sprintf("%c", 0)
                } else if (c == "a") {
                    out = out sprintf("%c", 7)
                } else if (c == "b") {
                    out = out sprintf("%c", 8)
                } else if (c == "t" || c == "\t") {
                    out = out sprintf("%c", 9)
                } else if (c == "n") {
                    out = out sprintf("%c", 10)
                } else if (c == "v") {
                    out = out sprintf("%c", 11)
                } else if (c == "f") {
                    out = out sprintf("%c", 12)
                } else if (c == "r") {
                    out = out sprintf("%c", 13)
                } else if (c == "e") {
                    out = out sprintf("%c", 27)
                } else if (c == " ") {
                    out = out " "
                } else if (c == "\"") {
                    out = out "\""
                } else if (c == "/") {
                    out = out "/"
                } else if (c == "\\") {
                    out = out "\\"
                } else if (c == "N") {
                    out = out cp_utf8(133)
                } else if (c == "_") {
                    out = out cp_utf8(160)
                } else if (c == "L") {
                    out = out cp_utf8(8232)
                } else if (c == "P") {
                    out = out cp_utf8(8233)
                } else if (c == "x" || c == "u" || c == "U") {
                    if (c == "x") {
                        digits = 2
                    } else if (c == "u") {
                        digits = 4
                    } else {
                        digits = 8
                    }
                    h = substr(line, i + 1, digits)
                    if (length(h) != digits) {
                        die("short hexadecimal escape")
                    }
                    cp = hexval(h)
                    if (cp < 0) {
                        die("invalid hexadecimal escape")
                    }
                    if (c == "x") {
                        out = out sprintf("%c", cp)
                    } else {
                        if (cp >= 55296 && cp <= 57343) {
                            die("invalid unicode surrogate escape")
                        }
                        out = out cp_utf8(cp)
                    }
                    i += digits
                } else {
                    die("invalid escape sequence")
                }
                i++
            } else {
                out = out c
                i++
            }
        }
        die("unterminated double-quoted scalar")
    }
    die("internal quoted scalar error")
}

function parse_mapping_line(line, start,    n, p, c, keyend, prev) {
    n = length(line)
    p = start
    c = substr(line, p, 1)
    if (c == "'" || c == "\"") {
        parse_quoted(line, p)
        mkey = qtext
        p = qend
        while (p <= n && (substr(line, p, 1) == " " || substr(line, p, 1) == "\t")) {
            p++
        }
        if (p > n || substr(line, p, 1) != ":") {
            die("expected colon after quoted key")
        }
        mcolon = p
        if (p < n) {
            c = substr(line, p + 1, 1)
            if (c != " " && c != "\t") {
                die("mapping colon not followed by whitespace")
            }
        }
        return
    }
    if ((c == "-" || c == "?") && (start == n || substr(line, start + 1, 1) == " " || substr(line, start + 1, 1) == "\t")) {
        die("expected a block mapping entry")
    }
    if (index("[]{}&*!|>%@`,", c) > 0) {
        die("invalid mapping key")
    }
    mcolon = 0
    prev = ""
    for (p = start; p <= n; p++) {
        c = substr(line, p, 1)
        if (c == "#" && (p == start || prev == " " || prev == "\t")) {
            die("expected mapping colon")
        }
        if (c == ":" && (p == n || substr(line, p + 1, 1) == " " || substr(line, p + 1, 1) == "\t")) {
            mcolon = p
            break
        }
        prev = c
    }
    if (mcolon == 0) {
        die("expected mapping colon")
    }
    keyend = mcolon - 1
    while (keyend >= start && (substr(line, keyend, 1) == " " || substr(line, keyend, 1) == "\t")) {
        keyend--
    }
    if (keyend < start) {
        die("empty mapping key")
    }
    mkey = substr(line, start, keyend - start + 1)
}

function parse_value(line, colon,    n, p, j, c, prev, dend, sval, k, ln) {
    n = length(line)
    p = colon + 1
    while (p <= n && (substr(line, p, 1) == " " || substr(line, p, 1) == "\t")) {
        p++
    }
    vstart = p
    if (p > n) {
        vkind = "empty"
        vtext = ""
        vend = n
        return
    }
    c = substr(line, p, 1)
    if (c == "#") {
        vkind = "empty"
        vtext = ""
        vend = p
        return
    }
    if (c == "'" || c == "\"") {
        parse_quoted(line, p)
        vkind = "string"
        vtext = qtext
        vstart = p
        vend = qend - 1
        j = qend
        if (j <= n) {
            c = substr(line, j, 1)
            if (c != " " && c != "\t") {
                die("unexpected text after quoted scalar")
            }
            while (j <= n && (substr(line, j, 1) == " " || substr(line, j, 1) == "\t")) {
                j++
            }
            if (j <= n && substr(line, j, 1) != "#") {
                die("unexpected text after quoted scalar")
            }
        }
        return
    }
    if (index("[]{},&*!|>@`%", c) > 0) {
        die("unsupported scalar or collection")
    }
    if ((c == "-" || c == "?") && (p == n || substr(line, p + 1, 1) == " " || substr(line, p + 1, 1) == "\t")) {
        die("sequence or complex scalar not supported")
    }
    j = p
    prev = ""
    while (j <= n) {
        c = substr(line, j, 1)
        if (c == "#" && (j == p || prev == " " || prev == "\t")) {
            break
        }
        prev = c
        j++
    }
    dend = j - 1
    while (dend >= p && (substr(line, dend, 1) == " " || substr(line, dend, 1) == "\t")) {
        dend--
    }
    if (dend < p) {
        die("empty plain scalar")
    }
    sval = substr(line, p, dend - p + 1)
    ln = length(sval)
    for (k = 1; k <= ln; k++) {
        if (substr(sval, k, 1) == ":" && (k == ln || substr(sval, k + 1, 1) == " " || substr(sval, k + 1, 1) == "\t")) {
            die("invalid colon in plain scalar")
        }
    }
    vkind = "plain"
    vtext = sval
    vstart = p
    vend = dend
}

BEGIN {
    first = 1
    bad = 0
    reported = 0
    sp = -1
    fid = 0
    found = 0
    root_started = 0
    doc_started = 0
    doc_ended = 0
    BOM = sprintf("%c%c%c", 239, 187, 191)
}

{
    raw = $0
    line = raw
    hadcr = 0
    l = length(line)
    if (l > 0 && substr(line, l, 1) == "\r") {
        hadcr = 1
        line = substr(line, 1, l - 1)
    }
    if (index(line, "\r") > 0) {
        die("stray carriage return")
    }

    bom = ""
    if (NR == 1 && length(line) >= 3 && substr(line, 1, 3) == BOM) {
        bom = BOM
        line = substr(line, 4)
    }

    ln = length(line)
    i = 1
    while (i <= ln && substr(line, i, 1) == " ") {
        i++
    }
    if (i <= ln && substr(line, i, 1) == "\t") {
        die("tab in indentation")
    }
    ind = i - 1
    if (i > ln) {
        emit(raw)
        next
    }
    c = substr(line, i, 1)
    if (c == "#") {
        emit(raw)
        next
    }
    start = i

    content = substr(line, start)
    if (ind == 0 && (substr(content, 1, 3) == "---" || substr(content, 1, 3) == "...")) {
        marker = substr(content, 1, 3)
        rest = substr(content, 4)
        if (rest == "" || substr(rest, 1, 1) == " " || substr(rest, 1, 1) == "\t") {
            if (rest != "") {
                j = 1
                while (j <= length(rest) && (substr(rest, j, 1) == " " || substr(rest, j, 1) == "\t")) {
                    j++
                }
                if (j <= length(rest) && substr(rest, j, 1) != "#") {
                    die("unsupported content after document marker")
                }
            }
            if (marker == "---") {
                if (root_started || doc_started || doc_ended) {
                    die("multiple documents not supported")
                }
                doc_started = 1
            } else {
                if (!root_started || doc_ended) {
                    die("unexpected document end marker")
                }
                doc_ended = 1
            }
            emit(raw)
            next
        }
    }
    if (doc_ended) {
        die("content after document end marker")
    }

    if (sp < 0) {
        fid++
        sp = 0
        f_ind[0] = ind
        f_id[0] = fid
        f_audio[0] = 0
        f_pending[0] = 0
        f_pkey[0] = ""
        root_started = 1
    } else if (ind > f_ind[sp]) {
        if (!f_pending[sp]) {
            die("unexpected indentation")
        }
        isaud = 0
        if (sp == 0 && f_pkey[sp] == "audio") {
            isaud = 1
        }
        f_pending[sp] = 0
        sp++
        fid++
        f_ind[sp] = ind
        f_id[sp] = fid
        f_audio[sp] = isaud
        f_pending[sp] = 0
        f_pkey[sp] = ""
    } else if (ind < f_ind[sp]) {
        while (sp >= 0 && ind < f_ind[sp]) {
            sp--
        }
        if (sp < 0) {
            die("invalid dedent")
        }
        if (ind != f_ind[sp]) {
            die("invalid indentation")
        }
    }
    if (ind != f_ind[sp]) {
        die("invalid indentation")
    }

    parse_mapping_line(line, start)
    key = mkey
    colon = mcolon

    skey = "K" f_id[sp] "\034" key
    if (skey in seen) {
        die("duplicate mapping key")
    }
    seen[skey] = 1

    parse_value(line, colon)

    if (f_audio[sp] == 1 && key == "capture") {
        if (found) {
            die("duplicate audio.capture")
        }
        if (vkind != "plain") {
            die("audio.capture is not boolean true")
        }
        if (vtext == "true" || vtext == "True" || vtext == "TRUE") {
            found = 1
            modline = substr(line, 1, vstart - 1) "false" substr(line, vend + 1)
            processed = bom modline
            if (hadcr) {
                processed = processed "\r"
            }
            emit(processed)
            f_pending[sp] = 0
            f_pkey[sp] = ""
            next
        } else {
            die("audio.capture is not boolean true")
        }
    }

    if (vkind == "empty") {
        f_pending[sp] = 1
        f_pkey[sp] = key
    } else {
        f_pending[sp] = 0
        f_pkey[sp] = ""
        if (sp == 0 && key == "audio") {
            die("audio must be a block mapping")
        }
    }
    emit(raw)
}

END {
    if (bad) {
        exit 1
    }
    if (!found) {
        print "invalid recording.yaml: audio.capture not found" > "/dev/stderr"
        exit 1
    }
    if (!first && lastnl) {
        printf "\n"
    }
}
AWK_SCRIPT
)
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 6
fi

tmp=""
cleanup() {
    if [ -n "$tmp" ]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT HUP INT TERM

tmp=$(mktemp "$root/.recording.yaml.tmp.XXXXXX")
rc=$?
if [ "$rc" -ne 0 ]; then
    tmp=""
    exit 5
fi

awk -v lastnl="$lastnl" "$awk_prog" "$file" > "$tmp"
rc=$?
if [ "$rc" -ne 0 ]; then
    exit "$rc"
fi

chmod --reference="$file" "$tmp"
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 7
fi

mv -f -- "$tmp" "$file"
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 8
fi
tmp=""
exit 0

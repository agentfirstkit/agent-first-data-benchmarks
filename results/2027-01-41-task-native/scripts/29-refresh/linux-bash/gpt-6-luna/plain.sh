#!/bin/bash
# Recurring JSON failure report generator.

if (( $# < 1 )); then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 2
fi

root=$1
if ! cd -- "$root"; then
    printf '%s\n' 'invalid ROOT' >&2
    exit 1
fi

set -o pipefail

if [[ ! -f ./settings.json || -L ./settings.json ]]; then
    printf '%s\n' 'settings.json must be a regular file' >&2
    exit 1
fi

# The parser consumes decimal bytes from od, so it is independent of the
# current locale and can validate UTF-8 and decode JSON escapes exactly.
JSON_AWK='
function fail() { bad = 1 }
function isws(x) { return x == 9 || x == 10 || x == 13 || x == 32 }
function digit(x) { return x >= 48 && x <= 57 }
function hexval(x,    c) {
    c = tolower(x)
    if (c >= "0" && c <= "9") return c + 0
    if (c >= "a" && c <= "f") return index("abcdef", c) + 9
    return -1
}
function putbyte(x) { strhex = strhex sprintf("%02X", x) }
function read4(    j, h, v) {
    v = 0
    for (j = 0; j < 4; j++) {
        if (i > n) { fail(); return 0 }
        h = hexval(sprintf("%c", b[i]))
        if (h < 0) { fail(); return 0 }
        v = v * 16 + h
        i++
    }
    codeunit = v
    return 1
}
function parse_string(    c, d, e, cp, lo, x, need, k) {
    strhex = ""
    if (b[i] != 34) { fail(); return }
    i++
    while (i <= n && !bad) {
        c = b[i]
        i++
        if (c == 34) return
        if (c == 92) {
            if (i > n) { fail(); return }
            c = b[i]
            i++
            if (c == 34 || c == 92 || c == 47) putbyte(c)
            else if (c == 98) putbyte(8)
            else if (c == 102) putbyte(12)
            else if (c == 110) putbyte(10)
            else if (c == 114) putbyte(13)
            else if (c == 116) putbyte(9)
            else if (c == 117) {
                if (!read4()) return
                cp = codeunit
                if (cp >= 55296 && cp <= 56319) {
                    if (i + 5 > n || b[i] != 92 || b[i+1] != 117) { fail(); return }
                    i += 2
                    if (!read4()) return
                    lo = codeunit
                    if (lo < 56320 || lo > 57343) { fail(); return }
                    cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                } else if (cp >= 56320 && cp <= 57343) { fail(); return }
                if (cp < 128) putbyte(cp)
                else if (cp < 2048) {
                    putbyte(192 + int(cp / 64)); putbyte(128 + cp % 64)
                } else if (cp < 65536) {
                    putbyte(224 + int(cp / 4096)); putbyte(128 + int(cp / 64) % 64); putbyte(128 + cp % 64)
                } else {
                    putbyte(240 + int(cp / 262144)); putbyte(128 + int(cp / 4096) % 64); putbyte(128 + int(cp / 64) % 64); putbyte(128 + cp % 64)
                }
            } else { fail(); return }
            continue
        }
        if (c < 32) { fail(); return }
        if (c < 128) { putbyte(c); continue }
        # Validate one shortest-form UTF-8 scalar, then preserve its bytes.
        if (c >= 194 && c <= 223) need = 1
        else if (c >= 224 && c <= 239) need = 2
        else if (c >= 240 && c <= 244) need = 3
        else { fail(); return }
        x[1] = c
        for (k = 1; k <= need; k++) {
            if (i > n) { fail(); return }
            d = b[i]
            if (d < 128 || d > 191) { fail(); return }
            if (k == 1 && ((c == 224 && d < 160) || (c == 237 && d > 159) || (c == 240 && d < 144) || (c == 244 && d > 143))) { fail(); return }
            x[k+1] = d
            i++
        }
        for (k = 1; k <= need + 1; k++) putbyte(x[k])
    }
    fail()
}
function skipws() { while (i <= n && isws(b[i])) i++ }
function parse_number(    start, c) {
    start = i
    if (b[i] == 45) i++
    if (i > n) { fail(); return }
    if (b[i] == 48) i++
    else {
        if (b[i] < 49 || b[i] > 57) { fail(); return }
        while (i <= n && digit(b[i])) i++
    }
    if (i <= n && b[i] == 46) {
        i++
        if (i > n || !digit(b[i])) { fail(); return }
        while (i <= n && digit(b[i])) i++
    }
    if (i <= n && (b[i] == 69 || b[i] == 101)) {
        i++
        if (i <= n && (b[i] == 43 || b[i] == 45)) i++
        if (i > n || !digit(b[i])) { fail(); return }
        while (i <= n && digit(b[i])) i++
    }
    if (i == start) fail()
    vt = "number"
}
function literal(word,    j, ch) {
    for (j = 1; j <= length(word); j++) {
        ch = substr(word, j, 1)
        if (i > n || b[i] != ord(ch)) { fail(); return 0 }
        i++
    }
    return 1
}
function ord(ch,    v) {
    # Literal words used here are ASCII.
    if (ch == "t") return 116; if (ch == "r") return 114; if (ch == "u") return 117; if (ch == "e") return 101
    if (ch == "f") return 102; if (ch == "a") return 97; if (ch == "l") return 108; if (ch == "s") return 115; if (ch == "n") return 110
    return 0
}
function parse_value(depth,    c, key, keyhex, comma) {
    if (bad) return
    skipws()
    if (i > n) { fail(); return }
    c = b[i]
    if (c == 34) { parse_string(); vt = "string"; vs = strhex; return }
    if (c == 123) {
        i++; vt = "object"; skipws()
        if (i <= n && b[i] == 125) { i++; vt = "object"; return }
        while (!bad) {
            skipws()
            if (i > n || b[i] != 34) { fail(); return }
            parse_string(); keyhex = strhex
            skipws()
            if (i > n || b[i] != 58) { fail(); return }
            i++
            parse_value(depth + 1)
            if (bad) return
            if (depth == 0) {
                if (keyhex == "656E61626C6564") { if (have_enabled) fail(); have_enabled = 1; enabled_type = vt; enabled_value = vb }
                if (keyhex == "6661696C6564") { if (have_failed) fail(); have_failed = 1; failed_type = vt; failed_value = vb }
                if (keyhex == "6E616D65") { if (have_name) fail(); have_name = 1; name_type = vt; name_value = vs }
            }
            skipws()
            if (i <= n && b[i] == 125) { i++; vt = "object"; return }
            if (i > n || b[i] != 44) { fail(); return }
            i++
        }
        return
    }
    if (c == 91) {
        i++; vt = "array"; skipws()
        if (i <= n && b[i] == 93) { i++; vt = "array"; return }
        while (!bad) {
            parse_value(depth + 1)
            if (bad) return
            skipws()
            if (i <= n && b[i] == 93) { i++; vt = "array"; return }
            if (i > n || b[i] != 44) { fail(); return }
            i++
        }
        return
    }
    if (c == 116) { if (literal("true")) { vt = "boolean"; vb = 1 }; return }
    if (c == 102) { if (literal("false")) { vt = "boolean"; vb = 0 }; return }
    if (c == 110) { if (literal("null")) vt = "null"; return }
    if (c == 45 || digit(c)) { parse_number(); return }
    fail()
}
{
    for (j = 1; j <= NF; j++) b[++n] = $j + 0
}
END {
    i = 1
    parse_value(0)
    skipws()
    if (i <= n) fail()
    if (vt != "object") fail()
    if (mode == "settings") {
        if (!have_enabled || enabled_type != "boolean") fail()
        if (!bad) print enabled_value
    } else {
        if (!have_failed || failed_type != "boolean" || !have_name || name_type != "string" || name_value == "") fail()
        if (!bad && failed_value) print name_value
    }
    if (bad) exit 1
}
'

# Parse settings first. Disabled mode deliberately never inspects jobs or report.
if enabled=$(od -An -v -tu1 -- ./settings.json | LC_ALL=C awk "$JSON_AWK" mode=settings); then
    :
else
    printf '%s\n' 'invalid settings.json' >&2
    exit 1
fi
if [[ $enabled != 1 ]]; then
    exit 0
fi

if [[ ! -d ./jobs || -L ./jobs ]]; then
    printf '%s\n' 'jobs must be a directory' >&2
    exit 1
fi
if [[ -e ./failed.json || -L ./failed.json ]]; then
    if [[ ! -f ./failed.json || -L ./failed.json ]]; then
        printf '%s\n' 'failed.json must be a regular file if it exists' >&2
        exit 1
    fi
fi

records=
report_tmp=
cleanup() {
    if [[ -n $records ]]; then rm -f -- "$records"; fi
    if [[ -n $report_tmp ]]; then rm -f -- "$report_tmp"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if records=$(mktemp ./.failed.json.records.XXXXXXXXXX); then
    :
else
    printf '%s\n' 'cannot create temporary file' >&2
    exit 1
fi

shopt -s dotglob nullglob
for f in ./jobs/*; do
    [[ $f == *.json ]] || continue
    [[ -f $f && ! -L $f ]] || continue
    if name_hex=$(od -An -v -tu1 -- "$f" | LC_ALL=C awk "$JSON_AWK" mode=job); then
        if [[ -n $name_hex ]]; then
            if ! printf '%s\n' "$name_hex" >> "$records"; then
                printf '%s\n' 'cannot write temporary data' >&2
                exit 1
            fi
        fi
    else
        printf 'invalid job input: %s\n' "$f" >&2
        exit 1
    fi
done

if report_tmp=$(mktemp ./.failed.json.output.XXXXXXXXXX); then
    :
else
    printf '%s\n' 'cannot create temporary report' >&2
    exit 1
fi
if LC_ALL=C sort -- "$records" | LC_ALL=C awk '
function bytefromhex(h,    a, b) {
    a = index("0123456789ABCDEF", substr(h, 1, 1)) - 1
    b = index("0123456789ABCDEF", substr(h, 2, 1)) - 1
    return a * 16 + b
}
function quoted(h,    out, j, n, x, hx) {
    out = "\""
    for (j = 1; j <= length(h); j += 2) {
        hx = substr(h, j, 2)
        n = bytefromhex(hx)
        if (n == 34) out = out "\\\""
        else if (n == 92) out = out "\\\\"
        else if (n < 32) {
            x = sprintf("%02X", n)
            out = out "\\u00" x
        } else out = out sprintf("%c", n)
    }
    return out "\""
}
BEGIN { printf "["; first = 1 }
{ if (!first) printf ","; printf "%s", quoted($0); first = 0 }
END { print "]" }
' > "$report_tmp"; then
    :
else
    printf '%s\n' 'cannot build report' >&2
    exit 1
fi
if ! mv -f -- "$report_tmp" ./failed.json; then
    printf '%s\n' 'cannot install report' >&2
    exit 1
fi
report_tmp=
exit 0

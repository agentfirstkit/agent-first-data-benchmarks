export LC_ALL=C

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ]; then
    exit 1
fi

if [ "$root" = "/" ]; then
    json="/worker.json"
else
    json="${root%/}/worker.json"
fi

if [ ! -f "$json" ] || [ -L "$json" ]; then
    exit 1
fi

if ! cmp -s "$json" <(tr -d '\000' < "$json"); then
    exit 1
fi

res=$(awk '
BEGIN {
    RS = "\034"
    data = ""
}
{
    if (NR > 1) data = data RS
    data = data $0
}
function is_ws(c) {
    return c == " " || c == "\t" || c == "\n" || c == "\r"
}
function skip_ws(   c) {
    while (pos <= n) {
        c = substr(s, pos, 1)
        if (!is_ws(c)) break
        pos++
    }
}
function is_digit(c) {
    return c ~ /^[0-9]$/
}
function is_ident_char(c) {
    return c ~ /^[A-Za-z0-9_]$/
}
function hex_digit(c,   idx) {
    idx = index("0123456789abcdef", tolower(c))
    return idx - 1
}
function parse_key(   c, e, h, code, ch, c0, c1, c2, c3) {
    pos++
    decoded = ""
    while (!bad) {
        if (pos > n) { bad = 1; break }
        c = substr(s, pos, 1)
        if (c == "\"") {
            pos++
            if (decoded == "") { bad = 1; break }
            c0 = substr(decoded, 1, 1)
            if (c0 !~ /^[A-Za-z_]$/) { bad = 1; break }
            return decoded
        }
        if (c == "\\") {
            pos++
            if (pos > n) { bad = 1; break }
            e = substr(s, pos, 1)
            pos++
            if (e == "u") {
                if (pos + 3 > n) { bad = 1; break }
                c0 = substr(s, pos, 1)
                c1 = substr(s, pos + 1, 1)
                c2 = substr(s, pos + 2, 1)
                c3 = substr(s, pos + 3, 1)
                pos += 4
                if (c0 !~ /^[0-9A-Fa-f]$/ || c1 !~ /^[0-9A-Fa-f]$/ || c2 !~ /^[0-9A-Fa-f]$/ || c3 !~ /^[0-9A-Fa-f]$/) {
                    bad = 1; break
                }
                code = hex_digit(c0) * 4096 + hex_digit(c1) * 256 + hex_digit(c2) * 16 + hex_digit(c3)
                if (code < 1 || code > 127) { bad = 1; break }
                ch = sprintf("%c", code)
                if (!is_ident_char(ch)) { bad = 1; break }
                decoded = decoded ch
            } else {
                bad = 1; break
            }
        } else {
            if (!is_ident_char(c)) { bad = 1; break }
            decoded = decoded c
            pos++
        }
    }
    return ""
}
function parse_string_value(   c) {
    pos++
    while (!bad) {
        if (pos > n) { bad = 1; break }
        c = substr(s, pos, 1)
        if (c == "\"") { pos++; return }
        if (c == "\\") { bad = 1; break }
        if (c !~ /^[A-Za-z0-9]$/) { bad = 1; break }
        pos++
    }
}
function parse_number(   c) {
    if (substr(s, pos, 1) == "-") pos++
    if (pos > n) { bad = 1; return }
    c = substr(s, pos, 1)
    if (c == "0") {
        pos++
    } else if (c ~ /^[1-9]$/) {
        pos++
        while (pos <= n && is_digit(substr(s, pos, 1))) pos++
    } else {
        bad = 1; return
    }
    val_is_int = 1
    if (pos <= n && substr(s, pos, 1) == ".") {
        val_is_int = 0
        pos++
        if (pos > n || !is_digit(substr(s, pos, 1))) { bad = 1; return }
        while (pos <= n && is_digit(substr(s, pos, 1))) pos++
    }
    if (pos <= n && (substr(s, pos, 1) == "e" || substr(s, pos, 1) == "E")) {
        val_is_int = 0
        pos++
        if (pos <= n && (substr(s, pos, 1) == "+" || substr(s, pos, 1) == "-")) pos++
        if (pos > n || !is_digit(substr(s, pos, 1))) { bad = 1; return }
        while (pos <= n && is_digit(substr(s, pos, 1))) pos++
    }
}
function parse_value(   c) {
    val_is_int = 0
    if (pos > n) { bad = 1; return "bad" }
    c = substr(s, pos, 1)
    if (c == "\"") {
        parse_string_value()
        return "string"
    }
    if (c == "t") {
        if (substr(s, pos, 4) == "true") { pos += 4; return "bool" }
        bad = 1; return "bad"
    }
    if (c == "f") {
        if (substr(s, pos, 5) == "false") { pos += 5; return "bool" }
        bad = 1; return "bad"
    }
    if (c == "n") {
        if (substr(s, pos, 4) == "null") { pos += 4; return "null" }
        bad = 1; return "bad"
    }
    if (c == "-" || is_digit(c)) {
        parse_number()
        return "number"
    }
    bad = 1
    return "bad"
}
END {
    s = data
    n = length(s)
    pos = 1
    bad = 0
    active_seen = 0
    active_type = ""
    active_token = ""
    attempts_seen = 0
    attempts_is_int = 0
    attempts_token = ""
    attempts_start = 0
    attempts_end = 0

    skip_ws()
    if (pos > n || substr(s, pos, 1) != "{") exit 1
    pos++
    skip_ws()
    if (pos <= n && substr(s, pos, 1) == "}") {
        pos++
    } else {
        while (!bad) {
            skip_ws()
            if (pos > n || substr(s, pos, 1) != "\"") { bad = 1; break }
            key = parse_key()
            if (bad) break
            if (key in seen) { bad = 1; break }
            seen[key] = 1
            skip_ws()
            if (pos > n || substr(s, pos, 1) != ":") { bad = 1; break }
            pos++
            skip_ws()
            vstart = pos
            vtype = parse_value()
            if (bad) break
            vend = pos - 1
            vtoken = substr(s, vstart, pos - vstart)
            if (key == "active") {
                active_seen = 1
                active_type = vtype
                active_token = vtoken
            }
            if (key == "attempts") {
                attempts_seen = 1
                attempts_is_int = (vtype == "number" && val_is_int == 1)
                attempts_token = vtoken
                attempts_start = vstart
                attempts_end = vend
            }
            skip_ws()
            if (pos > n) { bad = 1; break }
            c = substr(s, pos, 1)
            if (c == ",") { pos++; continue }
            if (c == "}") { pos++; break }
            bad = 1; break
        }
    }

    if (!bad) {
        skip_ws()
        if (pos <= n) bad = 1
    }
    if (!bad) {
        if (!active_seen || active_type != "bool") bad = 1
    }
    if (bad) exit 1

    if (active_token == "false") {
        printf "%s", "Nx"
        exit 0
    }

    if (!attempts_seen || !attempts_is_int) exit 1
    if (attempts_token == "6") {
        printf "%s", "Nx"
        exit 0
    }

    newdata = substr(s, 1, attempts_start - 1) "6" substr(s, attempts_end + 1)
    printf "%s", "C"
    printf "%s", newdata
    printf "%s", "x"
    exit 0
}
' "$json")
rc=$?
if [ "$rc" -ne 0 ]; then
    exit 1
fi

if [ -z "$res" ]; then
    exit 1
fi
last=${res:$((${#res} - 1)):1}
if [ "$last" != "x" ]; then
    exit 1
fi
res=${res%x}
mode=${res:0:1}
payload=${res:1}

case "$mode" in
    N)
        exit 0
        ;;
    C)
        printf '%s' "$payload" > "$json" || exit 1
        exit 0
        ;;
    *)
        exit 1
        ;;
esac

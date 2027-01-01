#!/usr/bin/env bash
set -u

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

if [ "$#" -ne 1 ]; then
    fail "usage: solution.sh ROOT"
fi

root=$1
if [ -z "$root" ]; then
    fail "ROOT is empty"
fi
if [ ! -d "$root" ]; then
    fail "ROOT is not a directory"
fi
if [ -L "$root" ]; then
    fail "ROOT must not be a link"
fi

file="$root/build.yaml"
if [ ! -f "$file" ]; then
    fail "build.yaml is missing or not a regular file"
fi
if [ -L "$file" ]; then
    fail "build.yaml must not be a link"
fi

path="/jobs/test/strategy/matrix/retry"

old_type=$(afdata type "$file" "$path" --input-format yaml --source --raw 2>/dev/null) || fail "invalid YAML or missing retry key"
if [ "$old_type" != "integer" ]; then
    fail "retry is not an integer"
fi

if ! afdata assert equals "$file" "$path" --equals-json 2 --input-format yaml >/dev/null 2>&1; then
    fail "retry is not 2"
fi

if ! LC_ALL=C awk -v sq="'" '
function bad(msg) {
    print "invalid build.yaml: " msg > "/dev/stderr"
    failed = 1
    exit 1
}
function parse_quote(s, start, q,    i, n, ch) {
    n = length(s)
    if (q == sq) {
        i = start + 1
        while (i <= n) {
            ch = substr(s, i, 1)
            if (ch == sq) {
                if (i < n && substr(s, i + 1, 1) == sq) {
                    i += 2
                    continue
                }
                return i
            }
            i++
        }
        return 0
    } else {
        i = start + 1
        while (i <= n) {
            ch = substr(s, i, 1)
            if (ch == "\\") {
                if (i == n) return 0
                i += 2
                continue
            }
            if (ch == "\"") return i
            i++
        }
        return 0
    }
}
{
    line = $0
    if (NR == 1 && substr(line, 1, 3) == "\357\273\277") {
        line = substr(line, 4)
    }
    sub(/\r$/, "", line)
    if (index(line, "\r") > 0) bad("carriage return inside a line")
    if (index(line, "\000") > 0) bad("NUL byte in input")
    n = length(line)
    p = 1
    while (p <= n && substr(line, p, 1) == " ") p++
    if (p > n) next
    c = substr(line, p, 1)
    if (line == "---" || line == "...") next
    if (c == "#") next
    if (c == "\t") bad("tab indentation or tab outside quotes")
    if (c == "-" && (p == n || substr(line, p + 1, 1) == " " || substr(line, p + 1, 1) == "\t")) {
        bad("sequence entry is not allowed")
    }
    if (c == "?" && (p == n || substr(line, p + 1, 1) == " " || substr(line, p + 1, 1) == "\t")) {
        bad("explicit key is not allowed")
    }

    colon = 0
    if (c == sq || c == "\"") {
        e = parse_quote(line, p, c)
        if (e == 0) bad("unterminated or multiline quoted key")
        j = e + 1
        while (j <= n && substr(line, j, 1) == " ") j++
        if (j > n || substr(line, j, 1) != ":") bad("quoted key is not followed by a mapping colon")
        colon = j
    } else {
        j = p
        while (j <= n) {
            ch = substr(line, j, 1)
            if (ch == "\t") bad("tab outside quotes")
            if (ch == ":") {
                if (j == n || substr(line, j + 1, 1) == " " || substr(line, j + 1, 1) == "\t") {
                    colon = j
                    break
                }
            }
            if (ch == "#" && (j == p || substr(line, j - 1, 1) == " " || substr(line, j - 1, 1) == "\t")) {
                bad("comment before mapping colon")
            }
            j++
        }
        if (colon == 0) bad("line is not a mapping entry")
    }

    keyraw = substr(line, p, colon - p)
    while (length(keyraw) > 0 && substr(keyraw, length(keyraw), 1) == " ") {
        keyraw = substr(keyraw, 1, length(keyraw) - 1)
    }
    if (keyraw == "") bad("empty key")
    if (c != sq && c != "\"") {
        kc = substr(keyraw, 1, 1)
        if (kc == "&" || kc == "*" || kc == "!" || kc == "|" || kc == ">" ||
            kc == "{" || kc == "[" || kc == "}" || kc == "]" || kc == "," ||
            kc == "@" || kc == "`" || kc == "%") {
            bad("unsupported key or anchor/alias")
        }
    }

    if (colon < n) {
        nx = substr(line, colon + 1, 1)
        if (nx != " " && nx != "\t") bad("mapping colon is not followed by a space or line end")
    }

    v = colon + 1
    while (v <= n && substr(line, v, 1) == " ") v++
    if (v <= n && substr(line, v, 1) == "\t") bad("tab outside quotes")
    if (v > n) next
    vc = substr(line, v, 1)
    if (vc == "#") next

    if (vc == sq || vc == "\"") {
        e = parse_quote(line, v, vc)
        if (e == 0) bad("unterminated or multiline quoted scalar")
        k = e + 1
        while (k <= n) {
            ch = substr(line, k, 1)
            if (ch == " ") {
                k++
                continue
            }
            if (ch == "\t") bad("tab outside quotes")
            if (ch == "#") {
                if (k == e + 1) bad("comment is not separated from quoted scalar")
                break
            }
            bad("unexpected text after quoted scalar")
        }
        next
    }

    if (vc == "&" || vc == "*" || vc == "!" || vc == "|" || vc == ">" ||
        vc == "{" || vc == "[" || vc == "}" || vc == "]" || vc == "," ||
        vc == "@" || vc == "`" || vc == "%") {
        bad("unsupported value, anchor/alias, flow collection, or multiline scalar")
    }
    if (vc == "-" && (v == n || substr(line, v + 1, 1) == " " || substr(line, v + 1, 1) == "\t")) {
        bad("sequence indicator in value")
    }
    if (vc == "?" && (v == n || substr(line, v + 1, 1) == " " || substr(line, v + 1, 1) == "\t")) {
        bad("explicit value indicator is not allowed")
    }
    if (vc == ":" && (v == n || substr(line, v + 1, 1) == " " || substr(line, v + 1, 1) == "\t")) {
        bad("invalid plain scalar start")
    }

    k = v
    while (k <= n) {
        ch = substr(line, k, 1)
        if (ch == "\t") bad("tab outside quotes")
        if (ch == "#" && (k == v || substr(line, k - 1, 1) == " " || substr(line, k - 1, 1) == "\t")) {
            break
        }
        if (ch == ":" && (k == n || substr(line, k + 1, 1) == " " || substr(line, k + 1, 1) == "\t")) {
            bad("plain scalar contains a mapping separator")
        }
        k++
    }
    next
}
END {
    if (failed) exit 1
}
' "$file" >/dev/null; then
    exit 1
fi

if ! afdata set "$file" "$path" --json 3 --require-type integer \
    --expect "$path" --equals-json 2 --input-format yaml >/dev/null 2>&1; then
    fail "failed to update retry"
fi

exit 0

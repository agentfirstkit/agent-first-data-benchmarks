#!/bin/bash
# Update the top-level string "version" member of app.json and lib.json in ROOT.
set -u
set -o pipefail
export LC_ALL=C

if [ "$#" -ne 2 ]; then
    exit 1
fi

ROOT=$1
VERSION=$2

# A dotted version: non-empty digit components separated by dots.
if ! [[ $VERSION =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
    exit 1
fi

# Make relative ROOT paths safe to pass to ordinary utilities.
case "$ROOT" in
    /*) ;;
    ./*) ;;
    *) ROOT="./$ROOT" ;;
esac

if [ ! -e "$ROOT" ] || [ -L "$ROOT" ] || [ ! -d "$ROOT" ]; then
    exit 1
fi

APP="$ROOT/app.json"
LIB="$ROOT/lib.json"

for f in "$APP" "$LIB"; do
    if [ ! -e "$f" ] || [ -L "$f" ] || [ ! -f "$f" ] || [ ! -r "$f" ] || [ ! -w "$f" ]; then
        exit 1
    fi
done

# Parse and fully validate one JSON file.  On success, set P_START and P_END
# to the byte offsets (1-based, inclusive) of the top-level version string
# token, including its surrounding quotes.
parse_file() {
    local file=$1
    local out
    local status

    # JSON text must be valid UTF-8 and cannot contain a raw NUL byte.
    if ! iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null; then
        return 1
    fi
    if ! tr -d '\000' < "$file" | cmp -s - "$file"; then
        return 1
    fi

    out=$(
        { cat -- "$file" || exit 1; printf '\001'; } |
        awk '
        BEGIN {
            RS = "\001"
            recs = 0
            first = ""
            P = 1
            L = 0
            found = 0
            vstart = 0
            vend = 0
            STR_DEC = ""
        }
        {
            recs++
            if (recs == 1) {
                first = $0
            }
        }
        function is_digit(c) {
            return (c >= "0" && c <= "9")
        }
        function skipws(   c) {
            while (P <= L) {
                c = substr(S, P, 1)
                if (c == " " || c == "\t" || c == "\n" || c == "\r") {
                    P++
                } else {
                    break
                }
            }
        }
        function hexval(h,   i, ch, v, res) {
            res = 0
            for (i = 1; i <= 4; i++) {
                ch = substr(h, i, 1)
                v = index("0123456789abcdef", tolower(ch))
                res = res * 16 + (v - 1)
            }
            return res
        }
        function encode_cp(cp,   b1, b2, b3, b4) {
            if (cp < 32) {
                # Raw control bytes cannot occur in valid JSON strings, so
                # this marker uniquely represents an escaped control char.
                return sprintf("\003%02X", cp)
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
            b1 = 240 + int(cp / 262144)
            b2 = 128 + int((cp % 262144) / 4096)
            b3 = 128 + int((cp % 4096) / 64)
            b4 = 128 + (cp % 64)
            return sprintf("%c%c%c%c", b1, b2, b3, b4)
        }
        function parse_string(want,   dec, c, e, h, cp, cp2, ch, v, i, b1, b2, b3, b4) {
            dec = ""
            P++  # opening quote
            while (P <= L) {
                c = substr(S, P, 1)
                if (c == "\"") {
                    P++
                    if (want) STR_DEC = dec
                    return 1
                }
                if (c == "\\") {
                    P++
                    if (P > L) return 0
                    e = substr(S, P, 1)
                    if (e == "\"" || e == "\\" || e == "/") {
                        if (want) dec = dec e
                        P++
                        continue
                    }
                    if (e == "b") {
                        if (want) dec = dec encode_cp(8)
                        P++
                        continue
                    }
                    if (e == "f") {
                        if (want) dec = dec encode_cp(12)
                        P++
                        continue
                    }
                    if (e == "n") {
                        if (want) dec = dec encode_cp(10)
                        P++
                        continue
                    }
                    if (e == "r") {
                        if (want) dec = dec encode_cp(13)
                        P++
                        continue
                    }
                    if (e == "t") {
                        if (want) dec = dec encode_cp(9)
                        P++
                        continue
                    }
                    if (e == "u") {
                        P++
                        if (P + 3 > L) return 0
                        h = substr(S, P, 4)
                        if (h !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) {
                            return 0
                        }
                        cp = hexval(h)
                        P += 4
                        if (want && cp >= 55296 && cp <= 56319) {
                            if (P + 5 <= L && substr(S, P, 2) == "\\u") {
                                h = substr(S, P + 2, 4)
                                if (h ~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) {
                                    cp2 = hexval(h)
                                    if (cp2 >= 56320 && cp2 <= 57343) {
                                        cp = 65536 + (cp - 55296) * 1024 + (cp2 - 56320)
                                        P += 6
                                    }
                                }
                            }
                        }
                        if (want) dec = dec encode_cp(cp)
                        continue
                    }
                    return 0
                }
                # Any raw C0 control character is invalid in a JSON string.
                if (c < " ") return 0
                if (want) dec = dec c
                P++
            }
            return 0
        }
        function parse_number(   c) {
            if (P <= L && substr(S, P, 1) == "-") P++
            if (P > L) return 0
            c = substr(S, P, 1)
            if (c == "0") {
                P++
            } else if (c >= "1" && c <= "9") {
                while (P <= L && is_digit(substr(S, P, 1))) P++
            } else {
                return 0
            }
            if (P <= L && substr(S, P, 1) == ".") {
                P++
                if (P > L || !is_digit(substr(S, P, 1))) return 0
                while (P <= L && is_digit(substr(S, P, 1))) P++
            }
            if (P <= L) {
                c = substr(S, P, 1)
                if (c == "e" || c == "E") {
                    P++
                    if (P <= L) {
                        c = substr(S, P, 1)
                        if (c == "+" || c == "-") P++
                    }
                    if (P > L || !is_digit(substr(S, P, 1))) return 0
                    while (P <= L && is_digit(substr(S, P, 1))) P++
                }
            }
            return 1
        }
        function parse_value(depth,   c) {
            if (depth > 1000) return 0
            skipws()
            if (P > L) return 0
            c = substr(S, P, 1)
            if (c == "{") return parse_obj(0, depth + 1)
            if (c == "[") return parse_arr(depth + 1)
            if (c == "\"") return parse_string(0)
            if (c == "-" || is_digit(c)) return parse_number()
            if (c == "t") {
                if (substr(S, P, 4) == "true") { P += 4; return 1 }
                return 0
            }
            if (c == "f") {
                if (substr(S, P, 5) == "false") { P += 5; return 1 }
                return 0
            }
            if (c == "n") {
                if (substr(S, P, 4) == "null") { P += 4; return 1 }
                return 0
            }
            return 0
        }
        function parse_arr(depth,   c) {
            if (depth > 1000) return 0
            P++
            skipws()
            if (P <= L && substr(S, P, 1) == "]") {
                P++
                return 1
            }
            while (1) {
                if (!parse_value(depth + 1)) return 0
                skipws()
                if (P > L) return 0
                c = substr(S, P, 1)
                if (c == ",") {
                    P++
                    skipws()
                    if (P > L) return 0
                    if (substr(S, P, 1) == "]") return 0
                    continue
                }
                if (c == "]") {
                    P++
                    return 1
                }
                return 0
            }
        }
        function parse_obj(isroot, depth,   key, c) {
            if (depth > 1000) return 0
            P++
            skipws()
            if (P <= L && substr(S, P, 1) == "}") {
                P++
                return 1
            }
            while (1) {
                if (P > L || substr(S, P, 1) != "\"") return 0
                if (!parse_string(1)) return 0
                key = STR_DEC
                if (isroot) {
                    if (key in topkeys) return 0
                    topkeys[key] = 1
                }
                skipws()
                if (P > L || substr(S, P, 1) != ":") return 0
                P++
                skipws()
                if (isroot && key == "version") {
                    if (P > L || substr(S, P, 1) != "\"") return 0
                    vstart = P
                    if (!parse_string(0)) return 0
                    vend = P - 1
                    found = 1
                } else {
                    if (!parse_value(depth + 1)) return 0
                }
                skipws()
                if (P > L) return 0
                c = substr(S, P, 1)
                if (c == ",") {
                    P++
                    skipws()
                    if (P > L) return 0
                    if (substr(S, P, 1) == "}") return 0
                    continue
                }
                if (c == "}") {
                    P++
                    return 1
                }
                return 0
            }
        }
        END {
            if (recs != 1) exit 1
            S = first
            L = length(S)
            P = 1
            found = 0
            vstart = 0
            vend = 0
            skipws()
            if (P > L || substr(S, P, 1) != "{") exit 1
            if (!parse_obj(1, 0)) exit 1
            skipws()
            if (P <= L) exit 1
            if (!found) exit 1
            if (vstart < 1 || vend < vstart) exit 1
            printf "%d %d\n", vstart, vend
            exit 0
        }
        ' 
    )
    status=$?
    if [ "$status" -ne 0 ]; then
        return 1
    fi
    if ! [[ $out =~ ^[0-9]+\ [0-9]+$ ]]; then
        return 1
    fi
    if ! read -r P_START P_END <<< "$out"; then
        return 1
    fi
    if [ -z "${P_START:-}" ] || [ -z "${P_END:-}" ]; then
        return 1
    fi
    return 0
}

# Validate both files completely before making any changes.
if ! parse_file "$APP"; then
    exit 1
fi
APP_START=$P_START
APP_END=$P_END

if ! parse_file "$LIB"; then
    exit 1
fi
LIB_START=$P_START
LIB_END=$P_END

TMP1=
TMP2=
cleanup() {
    if [ -n "${TMP1:-}" ]; then
        rm -f -- "$TMP1"
    fi
    if [ -n "${TMP2:-}" ]; then
        rm -f -- "$TMP2"
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if ! TMP1=$(mktemp "$ROOT/.version_tmp.XXXXXX"); then
    exit 1
fi
if ! TMP2=$(mktemp "$ROOT/.version_tmp.XXXXXX"); then
    exit 1
fi

make_replacement() {
    local src=$1
    local start=$2
    local end=$3
    local dst=$4
    local prefix_len
    local suffix_start

    prefix_len=$((start - 1))
    suffix_start=$((end + 1))

    head -c "$prefix_len" < "$src" > "$dst" || return 1
    printf '"%s"' "$VERSION" >> "$dst" || return 1
    tail -c "+$suffix_start" < "$src" >> "$dst" || return 1
    return 0
}

if ! make_replacement "$APP" "$APP_START" "$APP_END" "$TMP1"; then
    exit 1
fi
if ! make_replacement "$LIB" "$LIB_START" "$LIB_END" "$TMP2"; then
    exit 1
fi

# Both replacement files are complete; now update the two real files in place.
if ! cat -- "$TMP1" > "$APP"; then
    exit 1
fi
if ! cat -- "$TMP2" > "$LIB"; then
    exit 1
fi

if ! rm -f -- "$TMP1"; then
    exit 1
fi
TMP1=
if ! rm -f -- "$TMP2"; then
    exit 1
fi
TMP2=
exit 0

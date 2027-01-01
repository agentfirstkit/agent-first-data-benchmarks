set -o pipefail

fail() {
    exit 1
}

if [ "$#" -ne 1 ]; then
    fail
fi

root=$1
if [ -z "$root" ]; then
    fail
fi

while [ "$root" != "/" ] && [ "${root%/}" != "$root" ]; do
    root=${root%/}
done

if [ -L "$root" ] || [ ! -d "$root" ]; then
    fail
fi

cfg="$root/config.json"
docs="$root/docs"
target="$docs/quick start.md"

if [ -L "$cfg" ] || [ ! -f "$cfg" ]; then
    fail
fi
if [ -L "$docs" ] || [ ! -d "$docs" ]; then
    fail
fi
if [ -L "$target" ] || [ ! -f "$target" ]; then
    fail
fi

if ! LC_ALL=C iconv -f UTF-8 -t UTF-16LE < "$cfg" > /dev/null 2>&1; then
    fail
fi
if ! LC_ALL=C iconv -f UTF-8 -t UTF-16LE < "$target" > /dev/null 2>&1; then
    fail
fi

LC_ALL=C od -An -v -tu1 < "$cfg" | LC_ALL=C awk '
BEGIN {
    p = 1
    n = 0
    objid = 0
    mode_local = 0
    canon_mode = "6d,6f,64,65,"
    canon_local = "6c,6f,63,61,6c,"
}
{
    for (i = 1; i <= NF; i++) {
        b[++n] = $i + 0
    }
}
function hv(c) {
    if (c >= 48 && c <= 57) return c - 48
    if (c >= 65 && c <= 70) return c - 55
    if (c >= 97 && c <= 102) return c - 87
    return -1
}
function append_cp(cp) {
    strcanon = strcanon sprintf("%x,", cp)
}
function parse_string(   c, e, d1, d2, d3, d4, cp, hi, lo) {
    p++
    strcanon = ""
    while (1) {
        if (p > n) exit 1
        c = b[p]
        if (c == 34) {
            p++
            return
        }
        if (c == 92) {
            p++
            if (p > n) exit 1
            e = b[p]
            p++
            if (e == 34 || e == 47 || e == 92) {
                append_cp(e)
            } else if (e == 98) {
                append_cp(8)
            } else if (e == 102) {
                append_cp(12)
            } else if (e == 110) {
                append_cp(10)
            } else if (e == 114) {
                append_cp(13)
            } else if (e == 116) {
                append_cp(9)
            } else if (e == 117) {
                if (p + 3 > n) exit 1
                d1 = hv(b[p])
                d2 = hv(b[p + 1])
                d3 = hv(b[p + 2])
                d4 = hv(b[p + 3])
                if (d1 < 0 || d2 < 0 || d3 < 0 || d4 < 0) exit 1
                p += 4
                cp = ((d1 * 16 + d2) * 16 + d3) * 16 + d4
                if (cp >= 55296 && cp <= 56319) {
                    if (p + 5 > n) exit 1
                    if (b[p] != 92 || b[p + 1] != 117) exit 1
                    d1 = hv(b[p + 2])
                    d2 = hv(b[p + 3])
                    d3 = hv(b[p + 4])
                    d4 = hv(b[p + 5])
                    if (d1 < 0 || d2 < 0 || d3 < 0 || d4 < 0) exit 1
                    lo = ((d1 * 16 + d2) * 16 + d3) * 16 + d4
                    if (lo < 56320 || lo > 57343) exit 1
                    p += 6
                    hi = cp
                    cp = 65536 + (hi - 55296) * 1024 + (lo - 56320)
                } else if (cp >= 56320 && cp <= 57343) {
                    exit 1
                }
                append_cp(cp)
            } else {
                exit 1
            }
        } else if (c < 32) {
            exit 1
        } else if (c < 128) {
            append_cp(c)
            p++
        } else if (c >= 194 && c <= 223) {
            if (p + 1 > n) exit 1
            if (b[p + 1] < 128 || b[p + 1] > 191) exit 1
            cp = (c - 192) * 64 + (b[p + 1] - 128)
            p += 2
            append_cp(cp)
        } else if (c >= 224 && c <= 239) {
            if (p + 2 > n) exit 1
            e = b[p + 1]
            if (e < 128 || e > 191) exit 1
            if (c == 224 && e < 160) exit 1
            if (c == 237 && e > 159) exit 1
            if (b[p + 2] < 128 || b[p + 2] > 191) exit 1
            cp = (c - 224) * 4096 + (e - 128) * 64 + (b[p + 2] - 128)
            p += 3
            append_cp(cp)
        } else if (c >= 240 && c <= 244) {
            if (p + 3 > n) exit 1
            e = b[p + 1]
            if (e < 128 || e > 191) exit 1
            if (c == 240 && e < 144) exit 1
            if (c == 244 && e > 143) exit 1
            if (b[p + 2] < 128 || b[p + 2] > 191) exit 1
            if (b[p + 3] < 128 || b[p + 3] > 191) exit 1
            cp = (c - 240) * 262144 + (e - 128) * 4096 + (b[p + 2] - 128) * 64 + (b[p + 3] - 128)
            p += 4
            append_cp(cp)
        } else {
            exit 1
        }
    }
}
function skipws(   c) {
    while (p <= n) {
        c = b[p]
        if (c == 32 || c == 9 || c == 10 || c == 13) {
            p++
        } else {
            return
        }
    }
}
function parse_number(   c) {
    if (p <= n && b[p] == 45) p++
    if (p > n) exit 1
    c = b[p]
    if (c == 48) {
        p++
    } else if (c >= 49 && c <= 57) {
        p++
        while (p <= n && b[p] >= 48 && b[p] <= 57) p++
    } else {
        exit 1
    }
    if (p <= n && b[p] == 46) {
        p++
        if (p > n || b[p] < 48 || b[p] > 57) exit 1
        while (p <= n && b[p] >= 48 && b[p] <= 57) p++
    }
    if (p <= n && (b[p] == 101 || b[p] == 69)) {
        p++
        if (p <= n && (b[p] == 43 || b[p] == 45)) p++
        if (p > n || b[p] < 48 || b[p] > 57) exit 1
        while (p <= n && b[p] >= 48 && b[p] <= 57) p++
    }
}
function parse_value(depth,   c) {
    if (depth > 1000) exit 1
    skipws()
    if (p > n) exit 1
    c = b[p]
    if (c == 123) {
        parse_object(depth + 1, 0)
    } else if (c == 91) {
        parse_array(depth + 1)
    } else if (c == 34) {
        parse_string()
    } else if (c == 116) {
        if (p + 3 > n || b[p + 1] != 114 || b[p + 2] != 117 || b[p + 3] != 101) exit 1
        p += 4
    } else if (c == 102) {
        if (p + 4 > n || b[p + 1] != 97 || b[p + 2] != 108 || b[p + 3] != 115 || b[p + 4] != 101) exit 1
        p += 5
    } else if (c == 110) {
        if (p + 3 > n || b[p + 1] != 117 || b[p + 2] != 108 || b[p + 3] != 108) exit 1
        p += 4
    } else if (c == 45 || (c >= 48 && c <= 57)) {
        parse_number()
    } else {
        exit 1
    }
}
function parse_array(depth,   c) {
    p++
    skipws()
    if (p <= n && b[p] == 93) {
        p++
        return
    }
    while (1) {
        parse_value(depth)
        skipws()
        if (p > n) exit 1
        c = b[p]
        if (c == 44) {
            p++
        } else if (c == 93) {
            p++
            return
        } else {
            exit 1
        }
    }
}
function parse_object(depth, isroot,   id, keycanon, c) {
    p++
    id = ++objid
    skipws()
    if (p <= n && b[p] == 125) {
        p++
        return
    }
    while (1) {
        skipws()
        if (p > n || b[p] != 34) exit 1
        parse_string()
        keycanon = strcanon
        if ((id SUBSEP keycanon) in seen) exit 1
        seen[id SUBSEP keycanon] = 1
        skipws()
        if (p > n || b[p] != 58) exit 1
        p++
        skipws()
        if (isroot && keycanon == canon_mode) {
            if (p <= n && b[p] == 34) {
                parse_string()
                if (strcanon == canon_local) {
                    mode_local = 1
                } else {
                    mode_local = 0
                }
            } else {
                parse_value(depth)
                mode_local = 0
            }
        } else {
            parse_value(depth)
        }
        skipws()
        if (p > n) exit 1
        c = b[p]
        if (c == 44) {
            p++
        } else if (c == 125) {
            p++
            return
        } else {
            exit 1
        }
    }
}
END {
    skipws()
    if (p > n) exit 1
    if (b[p] != 123) {
        parse_value(1)
        skipws()
        if (p <= n) exit 1
        exit 1
    }
    parse_object(1, 1)
    skipws()
    if (p <= n) exit 1
    if (!mode_local) exit 1
    exit 0
}
' || fail

matches=$(LC_ALL=C grep -aobF -- '--color=auto' < "$target")
grep_st=$?
if [ "$grep_st" -ne 0 ]; then
    fail
fi
case "$matches" in
    *$'\n'*)
        fail
        ;;
    *':--color=auto')
        ;;
    *)
        fail
        ;;
esac
offset=${matches%%:*}
case "$offset" in
    ''|*[!0-9]*)
        fail
        ;;
esac

size=$(LC_ALL=C wc -c < "$target")
wc_st=$?
if [ "$wc_st" -ne 0 ]; then
    fail
fi
size=${size//[[:space:]]/}
if [ -z "$size" ]; then
    fail
fi

match_len=12
if [ "$offset" -gt "$size" ]; then
    fail
fi
suffix_start=$((offset + match_len))
if [ "$suffix_start" -gt "$size" ]; then
    fail
fi

tmp=
cleanup() {
    if [ -n "$tmp" ]; then
        rm -f -- "$tmp" 2>/dev/null
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp -- "$docs/.quick-start.XXXXXX")
mktemp_st=$?
if [ "$mktemp_st" -ne 0 ] || [ -z "$tmp" ]; then
    tmp=
    fail
fi

if [ "$offset" -gt 0 ]; then
    if ! head -c "$offset" < "$target" > "$tmp"; then
        fail
    fi
fi
if ! printf '%s' '--color=always' >> "$tmp"; then
    fail
fi
if [ "$suffix_start" -lt "$size" ]; then
    if ! tail -c "+$((suffix_start + 1))" < "$target" >> "$tmp"; then
        fail
    fi
fi

if ! chmod --reference="$target" -- "$tmp"; then
    fail
fi
if ! mv -f -- "$tmp" "$target"; then
    fail
fi
tmp=
exit 0

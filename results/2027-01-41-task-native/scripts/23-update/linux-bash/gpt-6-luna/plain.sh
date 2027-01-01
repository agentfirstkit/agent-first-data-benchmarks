set -o pipefail

if (( $# != 2 )); then
    printf '%s\n' 'usage: solution.sh ROOT VERSION' >&2
    exit 1
fi
root=$1
version=$2

if [[ ! -d $root || ! $version =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
    printf '%s\n' 'invalid ROOT or VERSION' >&2
    exit 1
fi
app=$root/app.json
lib=$root/lib.json
if [[ ! -f $app || -L $app || ! -f $lib || -L $lib ]]; then
    printf '%s\n' 'app.json and lib.json must be regular files' >&2
    exit 1
fi

temps=()
cleanup() {
    local t
    for t in "${temps[@]}"; do
        rm -f -- "$t"
    done
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

new_temp() {
    local t
    t=$(mktemp -- "$root/.solution-XXXXXX") || return 1
    temps+=("$t")
    REPLY=$t
}

transform() {
    local src=$1 copy output
    new_temp || return 1
    copy=$REPLY
    new_temp || return 1
    output=$REPLY
    cp -p -- "$src" "$copy" || return 1

    od -An -v -tu1 -- "$src" | awk -v ver="$version" '
function fail() { bad = 1 }
function ws(    c) {
    while (p <= n) {
        c = b[p] + 0
        if (c == 32 || c == 9 || c == 10 || c == 13) p++
        else break
    }
}
function hexval(c) {
    if (c >= 48 && c <= 57) return c - 48
    if (c >= 65 && c <= 70) return c - 55
    if (c >= 97 && c <= 102) return c - 87
    return -1
}
function addkey(c) { decodedKey = decodedKey sprintf("%c", c) }
function parseString(isk,    start,c,e,h,j,cp,need,c2,c3,c4,valid) {
    if ((b[p] + 0) != 34) { fail(); return 0 }
    start = p
    p++
    decodedKey = ""
    keyNonAscii = 0
    while (p <= n) {
        c = b[p] + 0
        if (c == 34) {
            p++
            stringStart = start
            stringEnd = p - 1
            return 1
        }
        if (c < 32) { fail(); return 0 }
        if (c == 92) {
            p++
            if (p > n) { fail(); return 0 }
            e = b[p] + 0
            if (e == 34 || e == 92 || e == 47) {
                if (isk) addkey(e)
                p++
            } else if (e == 98 || e == 102 || e == 110 || e == 114 || e == 116) {
                if (isk) {
                    if (e == 98) addkey(8)
                    else if (e == 102) addkey(12)
                    else if (e == 110) addkey(10)
                    else if (e == 114) addkey(13)
                    else addkey(9)
                }
                p++
            } else if (e == 117) {
                if (p + 4 > n) { fail(); return 0 }
                cp = 0
                for (j = 1; j <= 4; j++) {
                    h = hexval(b[p + j] + 0)
                    if (h < 0) { fail(); return 0 }
                    cp = cp * 16 + h
                }
                if (isk) {
                    if (cp < 128) addkey(cp)
                    else keyNonAscii = 1
                }
                p += 5
            } else { fail(); return 0 }
        } else if (c < 128) {
            if (isk) addkey(c)
            p++
        } else {
            # Reject malformed, overlong, surrogate, and out-of-range UTF-8.
            if (c >= 194 && c <= 223) {
                need = 1
                if (p + need > n || (b[p + 1] + 0) < 128 || (b[p + 1] + 0) > 191) { fail(); return 0 }
            } else if (c >= 224 && c <= 239) {
                need = 2
                c2 = b[p + 1] + 0
                c3 = b[p + 2] + 0
                if (p + need > n || c3 < 128 || c3 > 191 || c2 < 128 || c2 > 191 || (c == 224 && c2 < 160) || (c == 237 && c2 > 159)) { fail(); return 0 }
            } else if (c >= 240 && c <= 244) {
                need = 3
                c2 = b[p + 1] + 0
                c3 = b[p + 2] + 0
                c4 = b[p + 3] + 0
                if (p + need > n || c2 < 128 || c2 > 191 || c3 < 128 || c3 > 191 || c4 < 128 || c4 > 191 || (c == 240 && c2 < 144) || (c == 244 && c2 > 143)) { fail(); return 0 }
            } else { fail(); return 0 }
            if (isk) keyNonAscii = 1
            p += need + 1
        }
    }
    fail()
    return 0
}
function parseNumber(    c,digits) {
    if ((b[p] + 0) == 45) p++
    if (p > n) { fail(); return }
    c = b[p] + 0
    if (c == 48) {
        p++
        if (p <= n && (b[p] + 0) >= 48 && (b[p] + 0) <= 57) { fail(); return }
    } else if (c >= 49 && c <= 57) {
        while (p <= n && (b[p] + 0) >= 48 && (b[p] + 0) <= 57) p++
    } else { fail(); return }
    if (p <= n && (b[p] + 0) == 46) {
        p++
        digits = 0
        while (p <= n && (b[p] + 0) >= 48 && (b[p] + 0) <= 57) { p++; digits++ }
        if (!digits) { fail(); return }
    }
    if (p <= n && ((b[p] + 0) == 101 || (b[p] + 0) == 69)) {
        p++
        if (p <= n && ((b[p] + 0) == 43 || (b[p] + 0) == 45)) p++
        digits = 0
        while (p <= n && (b[p] + 0) >= 48 && (b[p] + 0) <= 57) { p++; digits++ }
        if (!digits) { fail(); return }
    }
}
function parseLiteral(word,    j,s) {
    s = ""
    for (j = 0; j < length(word); j++) {
        if (p + j > n) { fail(); return }
        s = s sprintf("%c", b[p + j] + 0)
    }
    if (s != word) { fail(); return }
    p += length(word)
}
function parseArray(depth,    c) {
    p++
    ws()
    if (p <= n && (b[p] + 0) == 93) { p++; return }
    while (!bad) {
        parseValue(depth + 1)
        if (bad) return
        ws()
        if (p <= n && (b[p] + 0) == 93) { p++; return }
        if (p > n || (b[p] + 0) != 44) { fail(); return }
        p++
        ws()
    }
}
function parseObject(rootObject, depth,    key,nonascii,isver,c) {
    p++
    ws()
    if (p <= n && (b[p] + 0) == 125) { p++; return }
    while (!bad) {
        if (!parseString(1)) return
        key = decodedKey
        nonascii = keyNonAscii
        ws()
        if (p > n || (b[p] + 0) != 58) { fail(); return }
        p++
        ws()
        isver = rootObject && !nonascii && key == "version"
        if (isver) {
            versionSeen = 1
            if (p > n || (b[p] + 0) != 34) {
                versionString = 0
                parseValue(depth + 1)
            } else {
                versionString = 1
                if (!parseString(0)) return
                targetStart = stringStart
                targetEnd = stringEnd
            }
        } else parseValue(depth + 1)
        if (bad) return
        ws()
        if (p <= n && (b[p] + 0) == 125) { p++; return }
        if (p > n || (b[p] + 0) != 44) { fail(); return }
        p++
        ws()
    }
}
function parseValue(depth,    c) {
    if (bad) return
    if (depth > 1000) { fail(); return }
    ws()
    if (p > n) { fail(); return }
    c = b[p] + 0
    if (c == 34) parseString(0)
    else if (c == 123) parseObject(0, depth)
    else if (c == 91) parseArray(depth)
    else if (c == 116) parseLiteral("true")
    else if (c == 102) parseLiteral("false")
    else if (c == 110) parseLiteral("null")
    else if (c == 45 || (c >= 48 && c <= 57)) parseNumber()
    else fail()
}
{
    for (i = 1; i <= NF; i++) b[++n] = $i + 0
}
END {
    if (bad) exit 1
    p = 1
    ws()
    if (p > n || (b[p] + 0) != 123) exit 1
    parseObject(1, 0)
    ws()
    if (bad || p <= n || !versionSeen || !versionString || !targetStart || !targetEnd) exit 1
    for (i = 1; i <= n; ) {
        if (i == targetStart) {
            printf "\"%s\"", ver
            i = targetEnd + 1
        } else {
            printf "%c", b[i] + 0
            i++
        }
    }
}' > "$output" || return 1

    cat -- "$output" > "$copy" || return 1
    REPLY=$copy
}

transform "$app" || { printf '%s\n' 'invalid app.json or staging failure' >&2; exit 1; }
appcopy=$REPLY
transform "$lib" || { printf '%s\n' 'invalid lib.json or staging failure' >&2; exit 1; }
libcopy=$REPLY

mv -f -- "$appcopy" "$app" || { printf '%s\n' 'failed to replace app.json' >&2; exit 1; }
mv -f -- "$libcopy" "$lib" || { printf '%s\n' 'failed to replace lib.json' >&2; exit 1; }
exit 0

#!/bin/bash

export LC_ALL=C

if [ "$#" -ne 2 ]; then
    exit 2
fi

root=$1
version=$2

case "$version" in
    ''|.*|*.|*..*|*[!0-9.]*)
        exit 1
        ;;
esac
case "$version" in
    *.*) ;;
    *) exit 1 ;;
esac

if [ -z "$root" ] || [ ! -d "$root" ] || [ -L "$root" ]; then
    exit 1
fi

pkg="$root/package.json"

if [ ! -f "$pkg" ] || [ -L "$pkg" ] || [ ! -r "$pkg" ]; then
    exit 1
fi

set -o pipefail

result=$(
    od -An -v -tx1 -- "$pkg" |
    awk '
        function fail() { exit 1 }
        function skip_ws(  c) {
            while (i <= n) {
                c = B[i]
                if (c == 32 || c == 9 || c == 10 || c == 13)
                    i++
                else
                    break
            }
        }
        function hval(c) {
            if (c >= 48 && c <= 57) return c - 48
            if (c >= 65 && c <= 70) return c - 55
            if (c >= 97 && c <= 102) return c - 87
            fail()
        }
        function hex4(p,  a, b, c, d) {
            return hval(B[p]) * 4096 + hval(B[p+1]) * 256 + hval(B[p+2]) * 16 + hval(B[p+3])
        }
        function utf8_cp(  c, c2, c3, c4, cp) {
            c = B[i]
            if (c >= 194 && c <= 223) {
                if (i + 1 > n) fail()
                c2 = B[i+1]
                if (c2 < 128 || c2 > 191) fail()
                cp = (c - 192) * 64 + (c2 - 128)
                i += 2
                return cp
            }
            if (c >= 224 && c <= 239) {
                if (i + 2 > n) fail()
                c2 = B[i+1]
                c3 = B[i+2]
                if (c == 224) {
                    if (c2 < 160 || c2 > 191) fail()
                } else if (c == 237) {
                    if (c2 < 128 || c2 > 159) fail()
                } else {
                    if (c2 < 128 || c2 > 191) fail()
                }
                if (c3 < 128 || c3 > 191) fail()
                cp = (c - 224) * 4096 + (c2 - 128) * 64 + (c3 - 128)
                i += 3
                return cp
            }
            if (c >= 240 && c <= 244) {
                if (i + 3 > n) fail()
                c2 = B[i+1]
                c3 = B[i+2]
                c4 = B[i+3]
                if (c == 240) {
                    if (c2 < 144 || c2 > 191) fail()
                } else if (c == 244) {
                    if (c2 < 128 || c2 > 143) fail()
                } else {
                    if (c2 < 128 || c2 > 191) fail()
                }
                if (c3 < 128 || c3 > 191) fail()
                if (c4 < 128 || c4 > 191) fail()
                cp = (c - 240) * 262144 + (c2 - 128) * 4096 + (c3 - 128) * 64 + (c4 - 128)
                i += 4
                return cp
            }
            fail()
        }
        function parse_string(wantkey,  rep, c, e, v, lo, cp) {
            if (i > n || B[i] != 34) fail()
            i++
            rep = ""
            while (1) {
                if (i > n) fail()
                c = B[i]
                if (c == 34) {
                    i++
                    return rep
                }
                if (c == 92) {
                    i++
                    if (i > n) fail()
                    e = B[i]
                    if (e == 117) {
                        if (i + 4 > n) fail()
                        v = hex4(i + 1)
                        i += 5
                        if (v >= 55296 && v <= 56319) {
                            if (i + 5 > n) fail()
                            if (B[i] != 92 || B[i+1] != 117) fail()
                            lo = hex4(i + 2)
                            if (lo < 56320 || lo > 57343) fail()
                            cp = 65536 + (v - 55296) * 1024 + (lo - 56320)
                            i += 6
                        } else if (v >= 56320 && v <= 57343) {
                            fail()
                        } else {
                            cp = v
                        }
                    } else {
                        if (e == 34) cp = 34
                        else if (e == 92) cp = 92
                        else if (e == 47) cp = 47
                        else if (e == 98) cp = 8
                        else if (e == 102) cp = 12
                        else if (e == 110) cp = 10
                        else if (e == 114) cp = 13
                        else if (e == 116) cp = 9
                        else fail()
                        i++
                    }
                    if (wantkey) rep = rep ";" cp
                } else if (c < 32) {
                    fail()
                } else if (c < 128) {
                    if (wantkey) rep = rep ";" c
                    i++
                } else {
                    cp = utf8_cp()
                    if (wantkey) rep = rep ";" cp
                }
            }
        }
        function parse_number(  c) {
            if (i > n) fail()
            if (B[i] == 45) i++
            if (i > n) fail()
            c = B[i]
            if (c == 48) {
                i++
            } else if (c >= 49 && c <= 57) {
                i++
                while (i <= n && B[i] >= 48 && B[i] <= 57) i++
            } else {
                fail()
            }
            if (i <= n && B[i] == 46) {
                i++
                if (i > n || B[i] < 48 || B[i] > 57) fail()
                while (i <= n && B[i] >= 48 && B[i] <= 57) i++
            }
            if (i <= n && (B[i] == 101 || B[i] == 69)) {
                i++
                if (i <= n && (B[i] == 43 || B[i] == 45)) i++
                if (i > n || B[i] < 48 || B[i] > 57) fail()
                while (i <= n && B[i] >= 48 && B[i] <= 57) i++
            }
        }
        function parse_true( ) {
            if (i + 3 > n || B[i] != 116 || B[i+1] != 114 || B[i+2] != 117 || B[i+3] != 101) fail()
            i += 4
        }
        function parse_false( ) {
            if (i + 4 > n || B[i] != 102 || B[i+1] != 97 || B[i+2] != 108 || B[i+3] != 115 || B[i+4] != 101) fail()
            i += 5
        }
        function parse_null( ) {
            if (i + 3 > n || B[i] != 110 || B[i+1] != 117 || B[i+2] != 108 || B[i+3] != 108) fail()
            i += 4
        }
        function parse_value(depth,  c) {
            if (depth > 1000) fail()
            skip_ws()
            if (i > n) fail()
            c = B[i]
            if (c == 123) {
                parse_object(depth + 1)
                return 1
            }
            if (c == 91) {
                parse_array(depth + 1)
                return 2
            }
            if (c == 34) {
                parse_string(0)
                return 3
            }
            if (c == 116) {
                parse_true()
                return 5
            }
            if (c == 102) {
                parse_false()
                return 6
            }
            if (c == 110) {
                parse_null()
                return 7
            }
            if (c == 45 || (c >= 48 && c <= 57)) {
                parse_number()
                return 4
            }
            fail()
        }
        function parse_array(depth,  c) {
            i++
            skip_ws()
            if (i <= n && B[i] == 93) {
                i++
                return
            }
            while (1) {
                skip_ws()
                if (i > n) fail()
                parse_value(depth)
                skip_ws()
                if (i > n) fail()
                c = B[i]
                if (c == 44) {
                    i++
                    continue
                }
                if (c == 93) {
                    i++
                    return
                }
                fail()
            }
        }
        function parse_object(depth,  oid, keyrep, type, vstart, c) {
            i++
            oid = ++obj_count
            skip_ws()
            if (i <= n && B[i] == 125) {
                i++
                return
            }
            while (1) {
                skip_ws()
                if (i > n || B[i] != 34) fail()
                keyrep = parse_string(1)
                if ((oid SUBSEP keyrep) in seen) fail()
                seen[oid SUBSEP keyrep] = 1
                skip_ws()
                if (i > n || B[i] != 58) fail()
                i++
                skip_ws()
                if (i > n) fail()
                vstart = i
                type = parse_value(depth)
                if (depth == 1) {
                    if (keyrep == ";112;114;105;118;97;116;101") {
                        has_private = 1
                        if (type != 5) fail()
                    } else if (keyrep == ";118;101;114;115;105;111;110") {
                        has_version = 1
                        if (type != 3) fail()
                        version_start = vstart
                        version_end = i - 1
                    }
                }
                skip_ws()
                if (i > n) fail()
                c = B[i]
                if (c == 44) {
                    i++
                    continue
                }
                if (c == 125) {
                    i++
                    return
                }
                fail()
            }
        }
        BEGIN {
            CONVFMT = "%.0f"
            OFMT = "%.0f"
            for (k = 0; k < 16; k++) hv[sprintf("%x", k)] = k
            n = 0
            has_private = 0
            has_version = 0
            version_start = 0
            version_end = 0
            obj_count = 0
        }
        {
            for (j = 1; j <= NF; j++) {
                s = $j
                n++
                B[n] = hv[substr(s, 1, 1)] * 16 + hv[substr(s, 2, 1)]
            }
        }
        END {
            if (n == 0) fail()
            i = 1
            skip_ws()
            if (i > n || B[i] != 123) fail()
            parse_object(1)
            skip_ws()
            if (i != n + 1) fail()
            if (!has_private || !has_version) fail()
            if (version_start < 1 || version_end < version_start) fail()
            printf "%d %d\n", version_start, version_end
        }
    '
)
parse_status=$?
if [ "$parse_status" -ne 0 ]; then
    exit 1
fi

if ! read -r version_start version_end extra <<< "$result"; then
    exit 1
fi
if [ -n "$extra" ]; then
    exit 1
fi
case "$version_start" in
    ''|*[!0-9]*) exit 1 ;;
esac
case "$version_end" in
    ''|*[!0-9]*) exit 1 ;;
esac
if [ "$version_start" -lt 1 ] || [ "$version_end" -lt "$version_start" ]; then
    exit 1
fi

tmp=""
cleanup() {
    if [ -n "$tmp" ]; then
        rm -f -- "$tmp"
        tmp=""
    fi
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

if ! tmp=$(mktemp -- "$root/.package.json.tmp.XXXXXX"); then
    tmp=""
    exit 1
fi

if ! head -c $((version_start - 1)) -- "$pkg" > "$tmp"; then
    exit 1
fi
if ! printf '"%s"' "$version" >> "$tmp"; then
    exit 1
fi
if ! tail -c +$((version_end + 1)) -- "$pkg" >> "$tmp"; then
    exit 1
fi

if ! chmod --reference="$pkg" -- "$tmp"; then
    exit 1
fi
if ! mv -f -- "$tmp" "$pkg"; then
    exit 1
fi
tmp=""
exit 0

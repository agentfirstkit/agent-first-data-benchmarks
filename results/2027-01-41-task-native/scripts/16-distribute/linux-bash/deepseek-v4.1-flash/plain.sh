set -u

die() {
    printf 'error: %s\n' "$1" >&2
    exit 1
}

json_bool() {
    local file=$1 key=$2 out rc
    out=$(awk -v target="$key" '
    BEGIN {
        s = ""
        bad = 0
        pos = 1
        found = 0
        target_val = ""
        last_kind = ""
        last_bool = ""
        key_dec = ""
        ctrl = ""
        for (i = 0; i < 32; i++) ctrl = ctrl sprintf("%c", i)
    }
    { s = s $0 "\n" }

    function fail() {
        bad = 1
    }

    function skip_ws(   c) {
        while (pos <= len) {
            c = substr(s, pos, 1)
            if (c == " " || c == "\t" || c == "\n" || c == "\r") pos++
            else break
        }
    }

    function is_digit(c) {
        return c != "" && index("0123456789", c) > 0
    }

    function hexval(h,   i, c, v, d) {
        v = 0
        for (i = 1; i <= 4; i++) {
            c = tolower(substr(h, i, 1))
            d = index("0123456789abcdef", c) - 1
            v = v * 16 + d
        }
        return v
    }

    function parse_string(want,   c, e, h, code) {
        if (pos > len || substr(s, pos, 1) != "\"") {
            fail()
            return 0
        }
        pos++
        if (want) key_dec = ""
        while (pos <= len) {
            c = substr(s, pos, 1)
            if (c == "") {
                fail()
                return 0
            }
            if (c == "\"") {
                pos++
                return 1
            }
            if (c == "\\") {
                pos++
                if (pos > len) {
                    fail()
                    return 0
                }
                e = substr(s, pos, 1)
                pos++
                if (e == "\"" || e == "\\" || e == "/") {
                    if (want) key_dec = key_dec "\001"
                } else if (e == "b" || e == "f" || e == "n" || e == "r" || e == "t") {
                    if (want) key_dec = key_dec "\001"
                } else if (e == "u") {
                    if (pos + 3 > len) {
                        fail()
                        return 0
                    }
                    h = substr(s, pos, 4)
                    if (h !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) {
                        fail()
                        return 0
                    }
                    code = hexval(h)
                    pos += 4
                    if (want) {
                        if (code >= 32 && code <= 126) key_dec = key_dec sprintf("%c", code)
                        else key_dec = key_dec "\001"
                    }
                } else {
                    fail()
                    return 0
                }
            } else {
                if (index(ctrl, c) > 0) {
                    fail()
                    return 0
                }
                if (want) key_dec = key_dec c
                pos++
            }
        }
        fail()
        return 0
    }

    function parse_number(   c) {
        if (pos > len) {
            fail()
            return 0
        }
        c = substr(s, pos, 1)
        if (c == "-") {
            pos++
            if (pos > len) {
                fail()
                return 0
            }
            c = substr(s, pos, 1)
        }
        if (c == "0") {
            pos++
        } else if (is_digit(c) && c != "0") {
            pos++
            while (pos <= len) {
                c = substr(s, pos, 1)
                if (is_digit(c)) pos++
                else break
            }
        } else {
            fail()
            return 0
        }
        if (pos <= len && substr(s, pos, 1) == ".") {
            pos++
            if (pos > len || !is_digit(substr(s, pos, 1))) {
                fail()
                return 0
            }
            while (pos <= len && is_digit(substr(s, pos, 1))) pos++
        }
        if (pos <= len && (substr(s, pos, 1) == "e" || substr(s, pos, 1) == "E")) {
            pos++
            if (pos <= len && (substr(s, pos, 1) == "+" || substr(s, pos, 1) == "-")) pos++
            if (pos > len || !is_digit(substr(s, pos, 1))) {
                fail()
                return 0
            }
            while (pos <= len && is_digit(substr(s, pos, 1))) pos++
        }
        return 1
    }

    function parse_value(cap,   c) {
        skip_ws()
        if (bad) return 0
        if (pos > len) {
            fail()
            return 0
        }
        if (cap) {
            last_kind = "other"
            last_bool = ""
        }
        c = substr(s, pos, 1)
        if (c == "{") return parse_object()
        if (c == "[") return parse_array()
        if (c == "\"") return parse_string(0)
        if (c == "-") return parse_number()
        if (is_digit(c)) return parse_number()
        if (c == "t") {
            if (substr(s, pos, 4) != "true") {
                fail()
                return 0
            }
            pos += 4
            if (cap) {
                last_kind = "bool"
                last_bool = "true"
            }
            return 1
        }
        if (c == "f") {
            if (substr(s, pos, 5) != "false") {
                fail()
                return 0
            }
            pos += 5
            if (cap) {
                last_kind = "bool"
                last_bool = "false"
            }
            return 1
        }
        if (c == "n") {
            if (substr(s, pos, 4) != "null") {
                fail()
                return 0
            }
            pos += 4
            return 1
        }
        fail()
        return 0
    }

    function parse_object(   c) {
        pos++
        skip_ws()
        if (pos > len) {
            fail()
            return 0
        }
        if (substr(s, pos, 1) == "}") {
            pos++
            return 1
        }
        while (!bad) {
            skip_ws()
            if (pos > len || substr(s, pos, 1) != "\"") {
                fail()
                return 0
            }
            if (!parse_string(0)) return 0
            skip_ws()
            if (pos > len || substr(s, pos, 1) != ":") {
                fail()
                return 0
            }
            pos++
            if (!parse_value(0)) return 0
            skip_ws()
            if (pos > len) {
                fail()
                return 0
            }
            c = substr(s, pos, 1)
            if (c == ",") {
                pos++
                skip_ws()
                if (pos > len || substr(s, pos, 1) != "\"") {
                    fail()
                    return 0
                }
            } else if (c == "}") {
                pos++
                return 1
            } else {
                fail()
                return 0
            }
        }
        return 0
    }

    function parse_array(   c) {
        pos++
        skip_ws()
        if (pos > len) {
            fail()
            return 0
        }
        if (substr(s, pos, 1) == "]") {
            pos++
            return 1
        }
        while (!bad) {
            if (!parse_value(0)) return 0
            skip_ws()
            if (pos > len) {
                fail()
                return 0
            }
            c = substr(s, pos, 1)
            if (c == ",") {
                pos++
                skip_ws()
                if (pos > len || substr(s, pos, 1) == "]") {
                    fail()
                    return 0
                }
            } else if (c == "]") {
                pos++
                return 1
            } else {
                fail()
                return 0
            }
        }
        return 0
    }

    function parse_top(   c, key, cap) {
        skip_ws()
        if (pos > len || substr(s, pos, 1) != "{") {
            fail()
            return 0
        }
        pos++
        skip_ws()
        if (pos > len) {
            fail()
            return 0
        }
        if (substr(s, pos, 1) == "}") {
            pos++
        } else {
            while (!bad) {
                skip_ws()
                if (pos > len || substr(s, pos, 1) != "\"") {
                    fail()
                    return 0
                }
                if (!parse_string(1)) return 0
                key = key_dec
                skip_ws()
                if (pos > len || substr(s, pos, 1) != ":") {
                    fail()
                    return 0
                }
                pos++
                cap = (key == target)
                if (!parse_value(cap)) return 0
                if (cap) {
                    if (found) {
                        fail()
                        return 0
                    }
                    found = 1
                    if (last_kind == "bool") target_val = last_bool
                    else target_val = "nonbool"
                }
                skip_ws()
                if (pos > len) {
                    fail()
                    return 0
                }
                c = substr(s, pos, 1)
                if (c == ",") {
                    pos++
                    skip_ws()
                    if (pos > len || substr(s, pos, 1) != "\"") {
                        fail()
                        return 0
                    }
                } else if (c == "}") {
                    pos++
                    break
                } else {
                    fail()
                    return 0
                }
            }
        }
        skip_ws()
        if (pos <= len) {
            fail()
            return 0
        }
        return !bad
    }

    END {
        len = length(s)
        pos = 1
        if (len == 0) bad = 1
        else parse_top()
        if (!bad && found && (target_val == "true" || target_val == "false")) {
            print target_val
            exit 0
        }
        exit 2
    }
    ' "$file")
    rc=$?
    if [ "$rc" -ne 0 ]; then
        return 1
    fi
    case "$out" in
        true|false)
            printf '%s\n' "$out"
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

if [ "$#" -lt 1 ]; then
    die "missing ROOT"
fi

root=$1
if [ -z "$root" ]; then
    die "empty ROOT"
fi

root_trim=$root
while [ "${root_trim%/}" != "$root_trim" ]; do
    root_trim=${root_trim%/}
done
if [ -z "$root_trim" ]; then
    root="/"
else
    case "$root_trim" in
        /*) root=$root_trim ;;
        *) root="./$root_trim" ;;
    esac
fi

if [ ! -d "$root" ] || [ -L "$root" ]; then
    die "ROOT is not a directory"
fi

release_file="$root/release.json"
if [ ! -f "$release_file" ] || [ -L "$release_file" ]; then
    die "release.json is not a regular file"
fi

publish=$(json_bool "$release_file" publish)
status=$?
if [ "$status" -ne 0 ]; then
    die "invalid release.json"
fi

if [ "$publish" = "false" ]; then
    exit 0
fi

if [ "$publish" != "true" ]; then
    die "invalid publish value"
fi

approval_file="$root/approval.json"
if [ ! -f "$approval_file" ] || [ -L "$approval_file" ]; then
    die "approval.json is not a regular file"
fi

signed=$(json_bool "$approval_file" signed)
status=$?
if [ "$status" -ne 0 ]; then
    die "invalid approval.json"
fi

if [ "$signed" != "true" ]; then
    die "not signed"
fi

bundle_dir="$root/bundle"
shelf_dir="$root/shelf"
if [ ! -d "$bundle_dir" ] || [ -L "$bundle_dir" ]; then
    die "bundle is not a directory"
fi
if [ ! -d "$shelf_dir" ] || [ -L "$shelf_dir" ]; then
    die "shelf is not a directory"
fi

src1="$bundle_dir/cover art.bin"
src2="$bundle_dir/index.txt"
tgt1="$shelf_dir/cover art.bin"
tgt2="$shelf_dir/index.txt"

if [ ! -f "$src1" ] || [ -L "$src1" ] || [ ! -r "$src1" ]; then
    die "cover art.bin is not a readable regular file"
fi
if [ ! -f "$src2" ] || [ -L "$src2" ] || [ ! -r "$src2" ]; then
    die "index.txt is not a readable regular file"
fi

if [ -e "$tgt1" ] || [ -L "$tgt1" ]; then
    die "target cover art.bin already exists"
fi
if [ -e "$tgt2" ] || [ -L "$tgt2" ]; then
    die "target index.txt already exists"
fi

cleanup_targets() {
    rm -f -- "$tgt1" "$tgt2"
}

cp -- "$src1" "$tgt1"
status=$?
if [ "$status" -ne 0 ]; then
    cleanup_targets
    die "copy failed for cover art.bin"
fi

cmp -s -- "$src1" "$tgt1"
status=$?
if [ "$status" -ne 0 ]; then
    cleanup_targets
    die "verification failed for cover art.bin"
fi

cp -- "$src2" "$tgt2"
status=$?
if [ "$status" -ne 0 ]; then
    cleanup_targets
    die "copy failed for index.txt"
fi

cmp -s -- "$src2" "$tgt2"
status=$?
if [ "$status" -ne 0 ]; then
    cleanup_targets
    die "verification failed for index.txt"
fi

exit 0

#!/bin/bash

# Build ROOT/index.json without relying on external JSON tooling.

if (( $# < 1 )); then
    exit 1
fi
arg_root=$1
if [[ -z $arg_root ]]; then
    exit 1
fi
if [[ $arg_root == /* ]]; then
    root=$arg_root
else
    root=$PWD/$arg_root
fi
if [[ ! -d $root || -L $root ]]; then
    exit 1
fi

# JSON strings and filenames are processed bytewise; UTF-8 byte order is
# Unicode code-point order for valid UTF-8 strings.
export LC_ALL=C

parse_json() {
    local mode=$1 file=$2
    if iconv -f UTF-8 -t UTF-8 "$file" > /dev/null; then
        :
    else
        return 1
    fi
    awk -v mode="$mode" '
    function ws( c) {
        while (p <= n) {
            c = substr(data, p, 1)
            if (c == " " || c == "\t" || c == "\r" || c == "\n") p++
            else break
        }
    }
    function hexval(c) {
        if (c >= "0" && c <= "9") return c + 0
        if (c >= "a" && c <= "f") return index("abcdef", c) + 9
        if (c >= "A" && c <= "F") return index("ABCDEF", c) + 9
        return -1
    }
    function parse_string(    c,e,h,j,v,lo,out) {
        if (substr(data, p, 1) != "\"") return 0
        p++
        out = ""
        while (p <= n) {
            c = substr(data, p++, 1)
            if (c == "\"") {
                laststr = out
                return 1
            }
            if (c ~ /[[:cntrl:]]/) return 0
            if (c != "\\") {
                if (c ~ /[^\001-\177]/) out = out "\001"
                else out = out c
                continue
            }
            if (p > n) return 0
            e = substr(data, p++, 1)
            if (e == "\"" || e == "\\" || e == "/") out = out e
            else if (e == "b" || e == "f" || e == "n" || e == "r" || e == "t") out = out "\001"
            else if (e == "u") {
                if (p + 3 > n) return 0
                h = substr(data, p, 4)
                v = 0
                for (j = 1; j <= 4; j++) {
                    e = hexval(substr(h, j, 1))
                    if (e < 0) return 0
                    v = v * 16 + e
                }
                p += 4
                if (v >= 55296 && v <= 56319) {
                    if (substr(data, p, 2) != "\\u" || p + 5 > n) return 0
                    p += 2
                    h = substr(data, p, 4)
                    lo = 0
                    for (j = 1; j <= 4; j++) {
                        e = hexval(substr(h, j, 1))
                        if (e < 0) return 0
                        lo = lo * 16 + e
                    }
                    if (lo < 56320 || lo > 57343) return 0
                    p += 4
                    out = out "\001"
                } else if (v >= 56320 && v <= 57343) return 0
                else if (v < 32 || v > 126) out = out "\001"
                else out = out sprintf("%c", v)
            } else return 0
        }
        return 0
    }
    function parse_array(    t,c) {
        p++
        ws()
        if (substr(data, p, 1) == "]") { p++; return 1 }
        while (1) {
            t = parse_value()
            if (t == "") return 0
            ws()
            c = substr(data, p++, 1)
            if (c == "]") return 1
            if (c != ",") return 0
            ws()
        }
    }
    function parse_object(isroot,    t,c,k) {
        p++
        ws()
        if (substr(data, p, 1) == "}") { p++; return 1 }
        while (1) {
            if (!parse_string()) return 0
            k = laststr
            ws()
            if (substr(data, p++, 1) != ":") return 0
            ws()
            t = parse_value()
            if (t == "") return 0
            if (isroot) {
                if (mode == "policy" && k == "paused") {
                    have_paused = 1; paused_type = t; paused_value = lastbool
                } else if (mode == "policy" && k == "recursive") {
                    have_recursive = 1; recursive_type = t; recursive_value = lastbool
                } else if (mode == "policy" && k == "scope") {
                    have_scope = 1; scope_type = t; scope_value = laststr
                } else if (mode == "consent" && k == "granted") {
                    have_granted = 1; granted_type = t; granted_value = lastbool
                }
            }
            ws()
            c = substr(data, p++, 1)
            if (c == "}") return 1
            if (c != ",") return 0
            ws()
        }
    }
    function parse_number(    c) {
        if (substr(data, p, 1) == "-") p++
        c = substr(data, p, 1)
        if (c == "0") p++
        else {
            if (c < "1" || c > "9") return 0
            while ((c = substr(data, p, 1)) >= "0" && c <= "9") p++
        }
        if (substr(data, p, 1) == ".") {
            p++
            c = substr(data, p, 1)
            if (c < "0" || c > "9") return 0
            while ((c = substr(data, p, 1)) >= "0" && c <= "9") p++
        }
        c = substr(data, p, 1)
        if (c == "e" || c == "E") {
            p++
            c = substr(data, p, 1)
            if (c == "+" || c == "-") p++
            c = substr(data, p, 1)
            if (c < "0" || c > "9") return 0
            while ((c = substr(data, p, 1)) >= "0" && c <= "9") p++
        }
        return 1
    }
    function parse_value(    c) {
        ws()
        c = substr(data, p, 1)
        lastbool = ""
        if (c == "\"") return parse_string() ? "string" : ""
        if (c == "{") return parse_object(0) ? "object" : ""
        if (c == "[") return parse_array() ? "array" : ""
        if (c == "t" && substr(data, p, 4) == "true") { p += 4; lastbool = "true"; return "boolean" }
        if (c == "f" && substr(data, p, 5) == "false") { p += 5; lastbool = "false"; return "boolean" }
        if (c == "n" && substr(data, p, 4) == "null") { p += 4; return "null" }
        return parse_number() ? "number" : ""
    }
    {
        data = data $0 "\n"
    }
    END {
        n = length(data); p = 1; ws()
        if (substr(data, p, 1) != "{" || !parse_object(1)) exit 1
        ws()
        if (p <= n) exit 1
        if (mode == "policy") {
            if (!have_paused || paused_type != "boolean") exit 1
            if (paused_value == "true") { print "paused"; exit 0 }
            if (!have_recursive || recursive_type != "boolean" || !have_scope || scope_type != "string") exit 1
            if (scope_value != "team" && scope_value != "public") exit 1
            printf "active\t%s\t%s\n", recursive_value, scope_value
        } else {
            if (!have_granted || granted_type != "boolean") exit 1
            print granted_value
        }
    }
    ' "$file"
}

if [[ ! -f $root/policy.json || -L $root/policy.json ]]; then
    exit 1
fi
if policy=$(parse_json policy "$root/policy.json"); then
    :
else
    exit 1
fi
if [[ $policy == paused ]]; then
    exit 0
fi
IFS=$'\t' read -r active recursive scope <<< "$policy"
if [[ $active != active || ( $recursive != true && $recursive != false ) ]]; then
    exit 1
fi

if [[ $scope == team ]]; then
    selected=$root/team
else
    if [[ ! -f $root/consent.json || -L $root/consent.json ]]; then
        exit 1
    fi
    if consent=$(parse_json consent "$root/consent.json"); then
        :
    else
        exit 1
    fi
    if [[ $consent != true ]]; then
        exit 1
    fi
    selected=$root/public
fi
if [[ ! -d $selected || -L $selected ]]; then
    exit 1
fi
if [[ -e $root/index.json || -L $root/index.json ]]; then
    if [[ ! -f $root/index.json || -L $root/index.json ]]; then
        exit 1
    fi
fi

tmp=$(mktemp -- "$root/.index.json.tmp.XXXXXX")
if [[ -z $tmp ]]; then
    exit 1
fi

json_string() {
    local s=$1 i c n
    printf '"'
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case $c in
            '"') printf '\\"' ;;
            '\\') printf '\\\\' ;;
            $'\b') printf '\\b' ;;
            $'\f') printf '\\f' ;;
            $'\n') printf '\\n' ;;
            $'\r') printf '\\r' ;;
            $'\t') printf '\\t' ;;
            *)
                printf -v n '%d' "'$c"
                if (( n < 32 )); then
                    printf '\\u%04x' "$n"
                else
                    printf '%s' "$c"
                fi
                ;;
        esac
    done
    printf '"'
}

if (
    set -e
    set -o pipefail
    cd -- "$selected"
    printf '['
    emit_paths() {
        local path first=1
        while IFS= read -r -d '' path; do
            path=${path#./}
            if (( first )); then first=0; else printf ','; fi
            json_string "$path"
        done
    }
    if [[ $recursive == true ]]; then
        find . -type f -name '*.md' -print0 | LC_ALL=C sort -z | emit_paths
    else
        find . -mindepth 1 -maxdepth 1 -type f -name '*.md' -print0 | LC_ALL=C sort -z | emit_paths
    fi
    printf ']\n'
) > "$tmp"; then
    :
else
    rm -f -- "$tmp"
    exit 1
fi

if iconv -f UTF-8 -t UTF-8 "$tmp" > /dev/null; then
    :
else
    rm -f -- "$tmp"
    exit 1
fi

if mv -f -- "$tmp" "$root/index.json"; then
    exit 0
else
    rm -f -- "$tmp"
    exit 1
fi

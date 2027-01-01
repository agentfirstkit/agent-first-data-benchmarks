export LC_ALL=C
set -o pipefail

if [[ $# -lt 1 || -z ${1+x} || -z "$1" ]]; then
    exit 1
fi
root=$1

if [[ ! -d $root ]]; then
    exit 1
fi

json_query() {
    local mode=$1 file=$2
    awk -v mode="$mode" '
    BEGIN {
        ok = 1
        pos = 1
        n = 0
        s = ""
        val_type = ""
        val_bool = 0
        val_str = ""
        p_seen = 0; p_type = ""; p_bool = 0
        r_seen = 0; r_type = ""; r_bool = 0
        s_seen = 0; s_type = ""; s_str = ""
        g_seen = 0; g_type = ""; g_bool = 0
        ctrlchars = ""
        for (i = 1; i < 32; i++) ctrlchars = ctrlchars sprintf("%c", i)
    }

    function is_digit(c) {
        return (c >= "0" && c <= "9")
    }

    function hexval(ch, low) {
        low = tolower(ch)
        return index("0123456789abcdef", low) - 1
    }

    function skip_ws(   c) {
        while (pos <= n) {
            c = substr(s, pos, 1)
            if (c == " " || c == "\t" || c == "\n" || c == "\r") {
                pos++
            } else {
                break
            }
        }
    }

    function parse_string(   c, out, h, j, code, d, ch, k) {
        if (!ok) return
        if (substr(s, pos, 1) != "\"") {
            ok = 0
            return
        }
        pos++
        out = ""
        while (pos <= n) {
            c = substr(s, pos, 1)
            if (c == "\"") {
                pos++
                str_val = out
                return
            }
            if (c == "\\") {
                pos++
                if (pos > n) {
                    ok = 0
                    return
                }
                c = substr(s, pos, 1)
                pos++
                if (c == "\"") out = out "\""
                else if (c == "\\") out = out "\\"
                else if (c == "/") out = out "/"
                else if (c == "b") out = out "\b"
                else if (c == "f") out = out "\f"
                else if (c == "n") out = out "\n"
                else if (c == "r") out = out "\r"
                else if (c == "t") out = out "\t"
                else if (c == "u") {
                    if (pos + 3 > n) {
                        ok = 0
                        return
                    }
                    h = substr(s, pos, 4)
                    code = 0
                    for (j = 1; j <= 4; j++) {
                        d = hexval(substr(h, j, 1))
                        if (d < 0) {
                            ok = 0
                            return
                        }
                        code = code * 16 + d
                    }
                    pos += 4
                    if (code >= 32 && code <= 126) {
                        out = out sprintf("%c", code)
                    } else {
                        out = out "\001"
                    }
                } else {
                    ok = 0
                    return
                }
            } else {
                if (c == "\0" || index(ctrlchars, c) > 0) {
                    ok = 0
                    return
                }
                out = out c
                pos++
            }
        }
        ok = 0
    }

    function parse_number(   c) {
        if (!ok) return
        c = substr(s, pos, 1)
        if (c == "-") {
            pos++
            c = substr(s, pos, 1)
        }
        if (c == "0") {
            pos++
        } else if (c >= "1" && c <= "9") {
            pos++
            while (pos <= n) {
                c = substr(s, pos, 1)
                if (is_digit(c)) pos++
                else break
            }
        } else {
            ok = 0
            return
        }
        c = substr(s, pos, 1)
        if (c == ".") {
            pos++
            c = substr(s, pos, 1)
            if (!is_digit(c)) {
                ok = 0
                return
            }
            while (pos <= n) {
                c = substr(s, pos, 1)
                if (is_digit(c)) pos++
                else break
            }
        }
        c = substr(s, pos, 1)
        if (c == "e" || c == "E") {
            pos++
            c = substr(s, pos, 1)
            if (c == "+" || c == "-") pos++
            c = substr(s, pos, 1)
            if (!is_digit(c)) {
                ok = 0
                return
            }
            while (pos <= n) {
                c = substr(s, pos, 1)
                if (is_digit(c)) pos++
                else break
            }
        }
        val_type = "number"
    }

    function parse_literal(word, bval) {
        if (!ok) return
        if (substr(s, pos, length(word)) != word) {
            ok = 0
            return
        }
        pos += length(word)
        val_type = "boolean"
        val_bool = bval
    }

    function record_top(k) {
        if (k == "paused") {
            p_seen = 1; p_type = val_type; p_bool = val_bool
        } else if (k == "recursive") {
            r_seen = 1; r_type = val_type; r_bool = val_bool
        } else if (k == "scope") {
            s_seen = 1; s_type = val_type; s_str = val_str
        } else if (k == "granted") {
            g_seen = 1; g_type = val_type; g_bool = val_bool
        }
    }

    function parse_value(   c) {
        if (!ok) return
        skip_ws()
        if (!ok || pos > n) {
            ok = 0
            return
        }
        c = substr(s, pos, 1)
        if (c == "\"") {
            parse_string()
            val_type = "string"
            val_str = str_val
        } else if (c == "{") {
            parse_object(0)
            val_type = "object"
        } else if (c == "[") {
            parse_array()
            val_type = "array"
        } else if (c == "t") {
            parse_literal("true", 1)
        } else if (c == "f") {
            parse_literal("false", 0)
        } else if (c == "n") {
            parse_literal("null", 0)
            if (ok) {
                val_type = "null"
                val_bool = 0
            }
        } else if (c == "-" || is_digit(c)) {
            parse_number()
        } else {
            ok = 0
        }
    }

    function parse_array(   c) {
        if (!ok) return
        if (substr(s, pos, 1) != "[") {
            ok = 0
            return
        }
        pos++
        skip_ws()
        if (substr(s, pos, 1) == "]") {
            pos++
            return
        }
        while (ok) {
            parse_value()
            if (!ok) return
            skip_ws()
            c = substr(s, pos, 1)
            if (c == ",") {
                pos++
                skip_ws()
                continue
            } else if (c == "]") {
                pos++
                return
            } else {
                ok = 0
                return
            }
        }
    }

    function parse_object(istop,   c, key, k) {
        if (!ok) return
        if (substr(s, pos, 1) != "{") {
            ok = 0
            return
        }
        pos++
        skip_ws()
        if (substr(s, pos, 1) == "}") {
            pos++
            return
        }
        while (ok) {
            skip_ws()
            if (substr(s, pos, 1) != "\"") {
                ok = 0
                return
            }
            parse_string()
            if (!ok) return
            key = str_val
            skip_ws()
            if (substr(s, pos, 1) != ":") {
                ok = 0
                return
            }
            pos++
            skip_ws()
            parse_value()
            if (!ok) return
            if (istop) record_top(key)
            skip_ws()
            c = substr(s, pos, 1)
            if (c == ",") {
                pos++
                skip_ws()
                continue
            } else if (c == "}") {
                pos++
                return
            } else {
                ok = 0
                return
            }
        }
    }

    {
        s = s $0 "\n"
    }

    END {
        n = length(s)
        pos = 1
        ok = 1
        skip_ws()
        if (pos > n || substr(s, pos, 1) != "{") {
            ok = 0
        } else {
            parse_object(1)
        }
        if (ok) {
            skip_ws()
            if (pos <= n) ok = 0
        }
        if (!ok) exit 2

        if (mode == "policy") {
            if (!p_seen || p_type != "boolean") exit 3
            if (p_bool == 1) {
                print "P"
                exit 0
            }
            if (!r_seen || r_type != "boolean") exit 3
            if (!s_seen || s_type != "string") exit 3
            if (s_str == "team") {
                printf "T%d\n", r_bool
                exit 0
            }
            if (s_str == "public") {
                printf "U%d\n", r_bool
                exit 0
            }
            exit 3
        }
        if (mode == "consent") {
            if (g_seen && g_type == "boolean" && g_bool == 1) {
                print "Y"
                exit 0
            }
            exit 3
        }
        exit 3
    }
    ' < "$file"
}

policy_file="$root/policy.json"
if [[ ! -f $policy_file || -L $policy_file ]]; then
    exit 1
fi
policy_result=$(json_query policy "$policy_file")
policy_rc=$?
if (( policy_rc != 0 )); then
    exit 1
fi

case $policy_result in
    P)
        exit 0
        ;;
    T0|T1)
        scope=team
        recursive=${policy_result#T}
        ;;
    U0|U1)
        scope=public
        recursive=${policy_result#U}
        ;;
    *)
        exit 1
        ;;
esac

if [[ $scope == public ]]; then
    consent_file="$root/consent.json"
    if [[ ! -f $consent_file || -L $consent_file ]]; then
        exit 1
    fi
    consent_result=$(json_query consent "$consent_file")
    consent_rc=$?
    if (( consent_rc != 0 )) || [[ $consent_result != Y ]]; then
        exit 1
    fi
fi

selected_dir="$root/$scope"
if [[ ! -d $selected_dir || -L $selected_dir ]]; then
    exit 1
fi

target="$root/index.json"
if [[ -e $target || -L $target ]]; then
    if [[ ! -f $target || -L $target ]]; then
        exit 1
    fi
fi

shopt -s dotglob nullglob

collect_dir() {
    local dir=$1 prefix=$2 entry name
    for entry in "$dir"/*; do
        name=${entry##*/}
        if [[ -d $entry && ! -L $entry ]]; then
            if [[ $recursive == 1 ]]; then
                collect_dir "$entry" "$prefix$name/" || return 1
            fi
        elif [[ -f $entry && ! -L $entry && $name == *.md ]]; then
            printf '%s\0' "$prefix$name" || return 1
        fi
    done
    return 0
}

tmp=""
cleanup() {
    if [[ -n $tmp && -e $tmp ]]; then
        rm -f -- "$tmp"
    fi
}
trap 'cleanup; exit 1' HUP INT TERM
trap cleanup EXIT

tmp=$(mktemp -- "$root/.index.json.tmp.XXXXXX")
mktemp_rc=$?
if (( mktemp_rc != 0 )); then
    tmp=""
    exit 1
fi

if ! { collect_dir "$selected_dir" "" | sort -z | awk '
    BEGIN {
        RS = "\0"
        first = 1
        printf "["
        esc["\""] = "\\\""
        esc["\\"] = "\\\\"
        esc["\b"] = "\\b"
        esc["\f"] = "\\f"
        esc["\n"] = "\\n"
        esc["\r"] = "\\r"
        esc["\t"] = "\\t"
        for (i = 0; i < 32; i++) {
            c = sprintf("%c", i)
            if (!(c in esc)) {
                esc[c] = sprintf("\\u%04x", i)
            }
        }
    }
    {
        if (!first) printf ","
        first = 0
        printf "\""
        p = $0
        for (j = 1; j <= length(p); j++) {
            c = substr(p, j, 1)
            if (c in esc) {
                printf "%s", esc[c]
            } else {
                printf "%s", c
            }
        }
        printf "\""
    }
    END {
        printf "]\n"
    }
    '; } > "$tmp"; then
    exit 1
fi

if ! mv -f -- "$tmp" "$target"; then
    exit 1
fi
tmp=""
exit 0

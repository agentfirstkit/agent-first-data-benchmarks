#!/bin/bash
# Reconcile one alert ticket according to ROOT/ticket.json and related inputs.
export LC_ALL=C
set -o pipefail

tmp=""
cleanup() {
    if [ -n "$tmp" ] && [ -e "$tmp" ]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM

fail() {
    exit 1
}

[ "$#" -ge 1 ] || fail
root=$1
[ -n "$root" ] || fail
[ -d "$root" ] || fail

parse_output=""

load_file() {
    local f=$1 st
    file_content=""
    [ -f "$f" ] || return 1
    [ -r "$f" ] || return 1
    IFS= read -r -d '' file_content < "$f"
    st=$?
    # Status 0 means a NUL byte was encountered; status 1 means EOF without NUL.
    [ "$st" -eq 1 ] || return 1
    # A raw 0x1c byte is never valid JSON and is used as the awk input sentinel.
    case "$file_content" in
        *$'\034'*) return 1 ;;
    esac
    return 0
}

run_parser() {
    local mode=$1 out
    if ! out=$(printf '%s' "$file_content" | awk -v mode="$mode" '
BEGIN {
    RS = sprintf("%c", 28)
    for (oi = 1; oi < 256; oi++) ord[sprintf("%c", oi)] = oi
    bad = 0
}
{
    if (NR > 1) bad = 1
    s = $0
}
END {
    if (bad) exit 2
    n = length(s)
    if (!utf8_valid()) exit 2
    pos = 1
    skip_ws()
    if (pos > n || substr(s, pos, 1) != "{") exit 2
    t = parse_value(0)
    if (t != "object") exit 2
    skip_ws()
    if (pos <= n) exit 2

    if (mode == "ticket") {
        if (!("phase" in top_type)) {
            ptype = "MISSING"; pclass = "NONE"; pstart = 0; pend = 0
        } else if (top_type["phase"] != "string") {
            ptype = top_type["phase"]; pclass = "NONE"; pstart = 0; pend = 0
        } else {
            ptype = "string"
            v = top_str["phase"]
            if (v == "closed") pclass = "closed"
            else if (v == "open") pclass = "open"
            else if (v == "paged") pclass = "paged"
            else pclass = "other"
            pstart = top_start["phase"]
            pend = top_end["phase"]
        }
        if (!("acknowledged" in top_type)) ack = "MISSING"
        else if (top_type["acknowledged"] != "bool") ack = "other"
        else if (top_bool["acknowledged"] == "true") ack = "true"
        else ack = "false"
        printf "%s\t%s\t%s\t%s\t%s\n", ptype, pclass, pstart, pend, ack
    } else if (mode == "signals") {
        if (!("critical" in top_type)) c = "MISSING"
        else if (top_type["critical"] != "bool") c = "other"
        else if (top_bool["critical"] == "true") c = "true"
        else c = "false"
        if (!("muted" in top_type)) m = "MISSING"
        else if (top_type["muted"] != "bool") m = "other"
        else if (top_bool["muted"] == "true") m = "true"
        else m = "false"
        printf "%s\t%s\n", c, m
    } else if (mode == "down") {
        if (!("down" in top_type)) d = "MISSING"
        else if (top_type["down"] != "bool") d = "other"
        else if (top_bool["down"] == "true") d = "true"
        else d = "false"
        printf "%s\n", d
    } else {
        exit 2
    }
    exit 0
}

function utf8_valid(    i, b, b2, b3, b4) {
    i = 1
    while (i <= n) {
        b = ord[substr(s, i, 1)]
        if (b < 128) { i++; continue }
        if (b >= 194 && b <= 223) {
            if (i + 1 > n) return 0
            b2 = ord[substr(s, i + 1, 1)]
            if (b2 < 128 || b2 > 191) return 0
            i += 2
        } else if (b == 224) {
            if (i + 2 > n) return 0
            b2 = ord[substr(s, i + 1, 1)]
            b3 = ord[substr(s, i + 2, 1)]
            if (b2 < 160 || b2 > 191) return 0
            if (b3 < 128 || b3 > 191) return 0
            i += 3
        } else if ((b >= 225 && b <= 236) || (b >= 238 && b <= 239)) {
            if (i + 2 > n) return 0
            b2 = ord[substr(s, i + 1, 1)]
            b3 = ord[substr(s, i + 2, 1)]
            if (b2 < 128 || b2 > 191) return 0
            if (b3 < 128 || b3 > 191) return 0
            i += 3
        } else if (b == 237) {
            if (i + 2 > n) return 0
            b2 = ord[substr(s, i + 1, 1)]
            b3 = ord[substr(s, i + 2, 1)]
            if (b2 < 128 || b2 > 159) return 0
            if (b3 < 128 || b3 > 191) return 0
            i += 3
        } else if (b == 240) {
            if (i + 3 > n) return 0
            b2 = ord[substr(s, i + 1, 1)]
            b3 = ord[substr(s, i + 2, 1)]
            b4 = ord[substr(s, i + 3, 1)]
            if (b2 < 144 || b2 > 191) return 0
            if (b3 < 128 || b3 > 191) return 0
            if (b4 < 128 || b4 > 191) return 0
            i += 4
        } else if (b >= 241 && b <= 243) {
            if (i + 3 > n) return 0
            b2 = ord[substr(s, i + 1, 1)]
            b3 = ord[substr(s, i + 2, 1)]
            b4 = ord[substr(s, i + 3, 1)]
            if (b2 < 128 || b2 > 191) return 0
            if (b3 < 128 || b3 > 191) return 0
            if (b4 < 128 || b4 > 191) return 0
            i += 4
        } else if (b == 244) {
            if (i + 3 > n) return 0
            b2 = ord[substr(s, i + 1, 1)]
            b3 = ord[substr(s, i + 2, 1)]
            b4 = ord[substr(s, i + 3, 1)]
            if (b2 < 128 || b2 > 143) return 0
            if (b3 < 128 || b3 > 191) return 0
            if (b4 < 128 || b4 > 191) return 0
            i += 4
        } else {
            return 0
        }
    }
    return 1
}

function is_ws(c) {
    return c == " " || c == "\t" || c == "\n" || c == "\r"
}

function skip_ws() {
    while (pos <= n && is_ws(substr(s, pos, 1))) pos++
}

function hex4(h,    i, c, idx, val) {
    val = 0
    for (i = 1; i <= 4; i++) {
        c = substr(h, i, 1)
        idx = index("0123456789abcdef", tolower(c))
        if (idx == 0) return -1
        val = val * 16 + (idx - 1)
    }
    return val
}

function parse_string(dec,    c, e, h, cp, out) {
    if (substr(s, pos, 1) != "\"") return 0
    pos++
    out = ""
    while (pos <= n) {
        c = substr(s, pos, 1)
        if (c == "\"") {
            pos++
            last_str = out
            return 1
        }
        if (c == "\\") {
            pos++
            if (pos > n) return 0
            e = substr(s, pos, 1)
            if (e == "\"" || e == "\\" || e == "/") {
                if (dec) out = out e
                pos++
                continue
            }
            if (e == "b") { if (dec) out = out "\b"; pos++; continue }
            if (e == "f") { if (dec) out = out "\f"; pos++; continue }
            if (e == "n") { if (dec) out = out "\n"; pos++; continue }
            if (e == "r") { if (dec) out = out "\r"; pos++; continue }
            if (e == "t") { if (dec) out = out "\t"; pos++; continue }
            if (e == "u") {
                pos++
                h = substr(s, pos, 4)
                if (length(h) != 4) return 0
                cp = hex4(h)
                if (cp < 0) return 0
                pos += 4
                if (dec) {
                    if (cp == 0) out = out "?"
                    else if (cp < 128) out = out sprintf("%c", cp)
                    else out = out "?"
                }
                continue
            }
            return 0
        }
        if (c < " ") return 0
        if (dec) out = out c
        pos++
    }
    return 0
}

function parse_number(    c) {
    if (substr(s, pos, 1) == "-") pos++
    if (pos > n) return 0
    c = substr(s, pos, 1)
    if (c == "0") {
        pos++
        if (pos <= n) {
            c = substr(s, pos, 1)
            if (c >= "0" && c <= "9") return 0
        }
    } else if (c >= "1" && c <= "9") {
        pos++
        while (pos <= n) {
            c = substr(s, pos, 1)
            if (c >= "0" && c <= "9") pos++
            else break
        }
    } else {
        return 0
    }
    if (pos <= n && substr(s, pos, 1) == ".") {
        pos++
        if (pos > n) return 0
        c = substr(s, pos, 1)
        if (!(c >= "0" && c <= "9")) return 0
        while (pos <= n) {
            c = substr(s, pos, 1)
            if (c >= "0" && c <= "9") pos++
            else break
        }
    }
    if (pos <= n) {
        c = substr(s, pos, 1)
        if (c == "e" || c == "E") {
            pos++
            if (pos <= n) {
                c = substr(s, pos, 1)
                if (c == "+" || c == "-") pos++
            }
            if (pos > n) return 0
            c = substr(s, pos, 1)
            if (!(c >= "0" && c <= "9")) return 0
            while (pos <= n) {
                c = substr(s, pos, 1)
                if (c >= "0" && c <= "9") pos++
                else break
            }
        }
    }
    return 1
}

function parse_array(depth,    c) {
    if (substr(s, pos, 1) != "[") return 0
    pos++
    skip_ws()
    if (pos <= n && substr(s, pos, 1) == "]") {
        pos++
        return 1
    }
    while (1) {
        if (parse_value(depth + 1) == "") return 0
        skip_ws()
        if (pos > n) return 0
        c = substr(s, pos, 1)
        if (c == ",") {
            pos++
            continue
        }
        if (c == "]") {
            pos++
            return 1
        }
        return 0
    }
}

function parse_object(depth,    c, key, vs, ve, vt, saved) {
    if (substr(s, pos, 1) != "{") return 0
    pos++
    skip_ws()
    if (pos <= n && substr(s, pos, 1) == "}") {
        pos++
        return 1
    }
    while (1) {
        skip_ws()
        if (pos > n || substr(s, pos, 1) != "\"") return 0
        if (!parse_string(1)) return 0
        key = last_str
        skip_ws()
        if (pos > n || substr(s, pos, 1) != ":") return 0
        pos++
        skip_ws()
        if (pos > n) return 0
        vs = pos
        vt = parse_value(depth + 1)
        if (vt == "") return 0
        ve = pos
        if (depth == 0) {
            top_type[key] = vt
            top_start[key] = vs
            top_end[key] = ve
            if (vt == "string") {
                saved = pos
                pos = vs
                if (!parse_string(1)) return 0
                top_str[key] = last_str
                pos = saved
            } else if (vt == "bool") {
                if (substr(s, vs, ve - vs) == "true") top_bool[key] = "true"
                else if (substr(s, vs, ve - vs) == "false") top_bool[key] = "false"
            }
        }
        skip_ws()
        if (pos > n) return 0
        c = substr(s, pos, 1)
        if (c == ",") {
            pos++
            continue
        }
        if (c == "}") {
            pos++
            return 1
        }
        return 0
    }
}

function parse_value(depth,    c) {
    skip_ws()
    if (pos > n) return ""
    c = substr(s, pos, 1)
    if (c == "\"") {
        if (!parse_string(0)) return ""
        return "string"
    }
    if (c == "{") {
        if (!parse_object(depth)) return ""
        return "object"
    }
    if (c == "[") {
        if (!parse_array(depth)) return ""
        return "array"
    }
    if (c == "t") {
        if (substr(s, pos, 4) == "true") { pos += 4; return "bool" }
        return ""
    }
    if (c == "f") {
        if (substr(s, pos, 5) == "false") { pos += 5; return "bool" }
        return ""
    }
    if (c == "n") {
        if (substr(s, pos, 4) == "null") { pos += 4; return "null" }
        return ""
    }
    if (c == "-" || (c >= "0" && c <= "9")) {
        if (!parse_number()) return ""
        return "number"
    }
    return ""
}
'); then
        return 1
    fi
    parse_output=$out
    return 0
}

ticket="$root/ticket.json"
signals="$root/signals.json"
east="$root/east.json"
west="$root/west.json"

# Ticket is always required and must be a valid JSON object with a string phase.
load_file "$ticket" || fail
run_parser ticket || fail
ticket_content=$file_content
IFS=$'\t' read -r phase_type phase_class phase_start phase_end ack_class <<<"$parse_output" || fail
[ "$phase_type" = "string" ] || fail
if [ "$phase_class" = "closed" ]; then
    exit 0
fi
if [ "$phase_class" != "open" ] && [ "$phase_class" != "paged" ]; then
    fail
fi
phase=$phase_class

# Signals are required for non-closed tickets, with both flags boolean.
load_file "$signals" || fail
run_parser signals || fail
IFS=$'\t' read -r critical_class muted_class <<<"$parse_output" || fail
case "$critical_class" in true|false) ;; *) fail ;; esac
case "$muted_class" in true|false) ;; *) fail ;; esac

if [ "$muted_class" = "true" ]; then
    target=open
elif [ "$critical_class" = "true" ]; then
    target=paged
else
    load_file "$east" || fail
    run_parser down || fail
    IFS=$'\t' read -r east_down <<<"$parse_output" || fail
    case "$east_down" in true|false) ;; *) fail ;; esac

    load_file "$west" || fail
    run_parser down || fail
    IFS=$'\t' read -r west_down <<<"$parse_output" || fail
    case "$west_down" in true|false) ;; *) fail ;; esac

    if [ "$east_down" = "true" ] && [ "$west_down" = "true" ]; then
        target=paged
    else
        target=open
    fi
fi

if [ "$phase" = "paged" ] && [ "$target" = "open" ]; then
    [ "$ack_class" = "true" ] || fail
fi

if [ "$phase" = "$target" ]; then
    exit 0
fi

case "$phase_start" in
    ''|*[!0-9]*) fail ;;
esac
case "$phase_end" in
    ''|*[!0-9]*) fail ;;
esac
[ "$phase_start" -ge 1 ] || fail
[ "$phase_end" -gt "$phase_start" ] || fail

prefix_len=$((phase_start - 1))
suffix_offset=$((phase_end - 1))
new_content="${ticket_content:0:prefix_len}\"${target}\"${ticket_content:suffix_offset}"

tmp=$(mktemp -- "$root/.reconcile.XXXXXX") || fail
printf '%s' "$new_content" > "$tmp" || fail
chmod --reference="$ticket" "$tmp" || fail
mv -- "$tmp" "$ticket" || fail
tmp=""
exit 0

#!/bin/bash

# Refresh routes.json from the selected source directory.
if (( $# < 1 )); then
    exit 1
fi
root=$1
if [[ -z $root ]]; then
    exit 1
fi
if [[ $root != /* ]]; then
    root=$PWD/$root
fi
if [[ ! -d $root ]]; then
    exit 1
fi

AWK_PROGRAM='
function ws(    c) {
    while (pos <= doclen) {
        c = substr(doc, pos, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") pos++
        else break
    }
}
function hexval(c,    n) {
    n = index("0123456789abcdef", tolower(c))
    if (n == 0) return -1
    return n - 1
}
function hex4(    i, h, v, c) {
    v = 0
    for (i = 0; i < 4; i++) {
        if (pos > doclen) return -1
        c = substr(doc, pos++, 1)
        h = hexval(c)
        if (h < 0) return -1
        v = v * 16 + h
    }
    return v
}
function utf8(cp) {
    if (cp < 128) return sprintf("%c", cp)
    if (cp < 2048) return sprintf("%c%c", int(cp / 64) + 192, cp % 64 + 128)
    if (cp < 65536) return sprintf("%c%c%c", int(cp / 4096) + 224, int(cp / 64) % 64 + 128, cp % 64 + 128)
    return sprintf("%c%c%c%c", int(cp / 262144) + 240, int(cp / 4096) % 64 + 128, int(cp / 64) % 64 + 128, cp % 64 + 128)
}
function jstring(    c, e, cp, lo, h) {
    decoded = ""
    if (substr(doc, pos, 1) != "\"") { bad = 1; return 0 }
    pos++
    while (pos <= doclen) {
        c = substr(doc, pos++, 1)
        if (c == "\"") return 1
        if (c == "\\") {
            if (pos > doclen) { bad = 1; return 0 }
            e = substr(doc, pos++, 1)
            if (e == "\"" || e == "\\" || e == "/") decoded = decoded e
            else if (e == "b") decoded = decoded sprintf("%c", 8)
            else if (e == "f") decoded = decoded sprintf("%c", 12)
            else if (e == "n") decoded = decoded sprintf("%c", 10)
            else if (e == "r") decoded = decoded sprintf("%c", 13)
            else if (e == "t") decoded = decoded sprintf("%c", 9)
            else if (e == "u") {
                cp = hex4()
                if (cp < 0) { bad = 1; return 0 }
                if (cp >= 55296 && cp <= 56319) {
                    if (substr(doc, pos, 2) != "\\u") { bad = 1; return 0 }
                    pos += 2
                    lo = hex4()
                    if (lo < 56320 || lo > 57343) { bad = 1; return 0 }
                    cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                } else if (cp >= 56320 && cp <= 57343) { bad = 1; return 0 }
                decoded = decoded utf8(cp)
            } else { bad = 1; return 0 }
        } else {
            if (c ~ /[[:cntrl:]]/ && c != sprintf("%c", 127)) { bad = 1; return 0 }
            decoded = decoded c
        }
    }
    bad = 1
    return 0
}
function parse_value(d,    c, rest, matched) {
    ws()
    c = substr(doc, pos, 1)
    if (c == "\"") {
        if (!jstring()) return
        vtype = "string"
        vstr = decoded
        return
    }
    if (c == "{") { parse_object(d); vtype = "object"; vstr = ""; return }
    if (c == "[") { parse_array(d); vtype = "array"; vstr = ""; return }
    if (substr(doc, pos, 4) == "true") { pos += 4; vtype = "bool"; vstr = "true"; return }
    if (substr(doc, pos, 5) == "false") { pos += 5; vtype = "bool"; vstr = "false"; return }
    if (substr(doc, pos, 4) == "null") { pos += 4; vtype = "null"; vstr = ""; return }
    rest = substr(doc, pos)
    if (match(rest, /^-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][+-]?[0-9]+)?/)) {
        matched = substr(rest, RSTART, RLENGTH)
        pos += RLENGTH
        vtype = "number"
        vstr = matched
        return
    }
    bad = 1
}
function parse_object(d,    key, aftertype, afterstr) {
    pos++
    ws()
    if (substr(doc, pos, 1) == "}") { pos++; return }
    while (!bad) {
        ws()
        if (!jstring()) return
        key = decoded
        ws()
        if (substr(doc, pos++, 1) != ":") { bad = 1; return }
        parse_value(d + 1)
        if (bad) return
        if (d == 0 && key == field) {
            field_count++
            field_type = vtype
            field_value = vstr
        }
        if (d == 0 && key == "live") {
            live_count++
            live_type = vtype
            live_value = vstr
        }
        if (d == 0 && key == "name") {
            name_count++
            name_type = vtype
            name_value = vstr
        }
        ws()
        if (substr(doc, pos, 1) == "}") { pos++; return }
        if (substr(doc, pos++, 1) != ",") { bad = 1; return }
    }
}
function parse_array(d,    c) {
    pos++
    ws()
    if (substr(doc, pos, 1) == "]") { pos++; return }
    while (!bad) {
        parse_value(d + 1)
        if (bad) return
        ws()
        if (substr(doc, pos, 1) == "]") { pos++; return }
        if (substr(doc, pos++, 1) != ",") { bad = 1; return }
    }
}
function parse_doc(    res) {
    doc = ""
    while ((res = getline line < current_file) > 0) doc = doc line "\n"
    close(current_file)
    if (res < 0) { bad = 1; return }
    doclen = length(doc)
    pos = 1
    root_type = ""
    field_count = live_count = name_count = 0
    field_type = field_value = live_type = live_value = name_type = name_value = ""
    ws()
    parse_value(0)
    root_type = vtype
    ws()
    if (bad || pos <= doclen || root_type != "object") { bad = 1; return }
    if (mode == "bool") {
        if (field_count != 1 || field_type != "bool") bad = 1
    } else {
        if (live_count != 1 || live_type != "bool" || name_count != 1 || name_type != "string" || name_value == "") bad = 1
        else if (live_value == "true") names[++name_total] = name_value
    }
}
function quote_json(x,    i, c, n, ctl) {
    out = out "\""
    ctl = ""
    for (i = 0; i < 32; i++) ctl = ctl sprintf("%c", i)
    for (i = 1; i <= length(x); i++) {
        c = substr(x, i, 1)
        if (c == "\"") out = out "\\\""
        else if (c == "\\") out = out "\\\\"
        else if (c == sprintf("%c", 8)) out = out "\\b"
        else if (c == sprintf("%c", 9)) out = out "\\t"
        else if (c == sprintf("%c", 10)) out = out "\\n"
        else if (c == sprintf("%c", 12)) out = out "\\f"
        else if (c == sprintf("%c", 13)) out = out "\\r"
        else if ((n = index(ctl, c)) > 0) out = out sprintf("\\u%04x", n - 1)
        else out = out c
    }
    out = out "\""
}
function sort_names(    i, j, value) {
    for (i = 2; i <= name_total; i++) {
        value = names[i]
        j = i - 1
        while (j >= 1 && names[j] > value) { names[j + 1] = names[j]; j-- }
        names[j + 1] = value
    }
}
BEGIN {
    bad = 0
    name_total = 0
    for (arg = 1; arg < ARGC; arg++) {
        current_file = ARGV[arg]
        ARGV[arg] = ""
        parse_doc()
        if (bad) break
    }
    if (bad) exit 1
    if (mode == "bool") {
        print field_value
    } else {
        sort_names()
        out = "["
        for (i = 1; i <= name_total; i++) {
            if (i > 1 && names[i] == names[i - 1]) continue
            if (out != "[") out = out ","
            quote_json(names[i])
        }
        print out "]"
    }
}
END {
    if (bad) exit 1
}
'

json_bool() {
    local file=$1 key=$2 value
    if [[ ! -f $file ]]; then
        return 1
    fi
    if ! iconv -f UTF-8 -t UTF-8 -- "$file" >/dev/null; then
        return 1
    fi
    if value=$(LC_ALL=C awk -v mode=bool -v field="$key" "$AWK_PROGRAM" "$file"); then
        :
    else
        return 1
    fi
    if [[ $value != true && $value != false ]]; then
        return 1
    fi
    printf '%s' "$value"
}

policy=$root/policy.json
if ! enabled=$(json_bool "$policy" enabled); then
    exit 1
fi
if [[ $enabled == false ]]; then
    exit 0
fi

primary=$root/primary.json
backup=$root/backup.json
if ! primary_health=$(json_bool "$primary" healthy); then
    exit 1
fi
if [[ $primary_health == true ]]; then
    selected=$root/primary
else
    if ! backup_health=$(json_bool "$backup" healthy); then
        exit 1
    fi
    if [[ $backup_health != true ]]; then
        exit 1
    fi
    selected=$root/backup
fi
if [[ ! -d $selected ]]; then
    exit 1
fi

shopt -s nullglob dotglob
candidates=("$selected"/*.json)
files=()
for candidate in "${candidates[@]}"; do
    if [[ -f $candidate ]]; then
        if ! iconv -f UTF-8 -t UTF-8 -- "$candidate" >/dev/null; then
            exit 1
        fi
        files+=("$candidate")
    fi
done
if routes=$(LC_ALL=C awk -v mode=routes "${AWK_PROGRAM}" "${files[@]}"); then
    :
else
    exit 1
fi

routes_file=$root/routes.json
if [[ -e $routes_file && ! -f $routes_file ]]; then
    exit 1
fi
if tmp=$(mktemp -- "$root/.routes.json.XXXXXXXX"); then
    :
else
    exit 1
fi
if ! printf '%s\n' "$routes" > "$tmp"; then
    rm -f -- "$tmp"
    exit 1
fi
if mv -f -- "$tmp" "$routes_file"; then
    exit 0
else
    rm -f -- "$tmp"
    exit 1
fi

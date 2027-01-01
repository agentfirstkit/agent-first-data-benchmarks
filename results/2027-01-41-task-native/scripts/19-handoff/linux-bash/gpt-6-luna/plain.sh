#!/bin/bash
set -o pipefail

if (( $# < 1 )); then
    exit 1
fi

root=$1
if [[ -z $root ]]; then
    exit 1
fi
if [[ ${root:0:1} != / ]]; then
    root=./$root
fi

parse_json() {
    local mode=$1 file=$2 output
    [[ -f $file ]] || return 1
    iconv -f UTF-8 -t UTF-8 "$file" | LC_ALL=C awk '{ }' || return 1
    output=$(LC_ALL=C awk -v mode="$mode" '
function fail() { exit 1 }
function ws() {
    while (pos <= size) {
        ch = substr(text, pos, 1)
        if (ch == " " || ch == "\t" || ch == "\r" || ch == "\n") pos++
        else break
    }
}
function hexval(c,    x) {
    x = index("0123456789abcdef", tolower(c))
    if (x == 0) fail()
    return x - 1
}
function parse_string(    c, e, h, i, cp, low) {
    if (substr(text, pos, 1) != "\"") fail()
    pos++
    sval = ""
    while (pos <= size) {
        c = substr(text, pos, 1)
        pos++
        if (c == "\"") return
        if (c == "\\") {
            if (pos > size) fail()
            e = substr(text, pos, 1)
            pos++
            if (e == "\"" || e == "\\" || e == "/") sval = sval e
            else if (e == "b") sval = sval sprintf("%c", 8)
            else if (e == "f") sval = sval sprintf("%c", 12)
            else if (e == "n") sval = sval "\n"
            else if (e == "r") sval = sval "\r"
            else if (e == "t") sval = sval "\t"
            else if (e == "u") {
                h = substr(text, pos, 4)
                if (length(h) != 4 || h ~ /[^0-9A-Fa-f]/) fail()
                cp = 0
                for (i = 1; i <= 4; i++) cp = cp * 16 + hexval(substr(h, i, 1))
                pos += 4
                if (cp >= 55296 && cp <= 56319) {
                    if (substr(text, pos, 2) != "\\u") fail()
                    pos += 2
                    h = substr(text, pos, 4)
                    if (length(h) != 4 || h ~ /[^0-9A-Fa-f]/) fail()
                    low = 0
                    for (i = 1; i <= 4; i++) low = low * 16 + hexval(substr(h, i, 1))
                    if (low < 56320 || low > 57343) fail()
                    pos += 4
                    sval = sval "?"
                } else if (cp >= 56320 && cp <= 57343) fail()
                else if (cp <= 127) sval = sval sprintf("%c", cp)
                else sval = sval "?"
            } else fail()
        } else {
            if (c ~ /[[:cntrl:]]/ && c != sprintf("%c", 127)) fail()
            sval = sval c
        }
    }
    fail()
}
function parse_number(    c, start, digits) {
    start = pos
    if (substr(text, pos, 1) == "-") pos++
    c = substr(text, pos, 1)
    if (c == "0") {
        pos++
        c = substr(text, pos, 1)
        if (c ~ /[0-9]/) fail()
    } else {
        if (c !~ /[1-9]/) fail()
        while (substr(text, pos, 1) ~ /[0-9]/ && pos <= size) pos++
    }
    if (substr(text, pos, 1) == ".") {
        pos++
        if (substr(text, pos, 1) !~ /[0-9]/) fail()
        while (substr(text, pos, 1) ~ /[0-9]/ && pos <= size) pos++
    }
    c = substr(text, pos, 1)
    if (c == "e" || c == "E") {
        pos++
        c = substr(text, pos, 1)
        if (c == "+" || c == "-") pos++
        if (substr(text, pos, 1) !~ /[0-9]/) fail()
        while (substr(text, pos, 1) ~ /[0-9]/ && pos <= size) pos++
    }
    vtype = "number"
    vvalue = substr(text, start, pos - start)
}
function parse_array(    c) {
    pos++
    ws()
    if (substr(text, pos, 1) == "]") { pos++; vtype = "array"; vvalue = ""; return }
    while (1) {
        parse_value()
        ws()
        c = substr(text, pos, 1)
        if (c == "]") { pos++; vtype = "array"; vvalue = ""; return }
        if (c != ",") fail()
        pos++
        ws()
    }
}
function parse_object(top,    key, c, savedtype, savedvalue) {
    pos++
    ws()
    if (substr(text, pos, 1) == "}") { pos++; vtype = "object"; vvalue = ""; return }
    while (1) {
        if (substr(text, pos, 1) != "\"") fail()
        parse_string()
        key = sval
        ws()
        if (substr(text, pos, 1) != ":") fail()
        pos++
        parse_value()
        savedtype = vtype
        savedvalue = vvalue
        if (top && (key == "send" || key == "lane" || key == "approved" || key == "ready")) {
            seen[key] = 1
            fieldtype[key] = savedtype
            fieldvalue[key] = savedvalue
        }
        ws()
        c = substr(text, pos, 1)
        if (c == "}") { pos++; vtype = "object"; vvalue = ""; return }
        if (c != ",") fail()
        pos++
        ws()
    }
}
function parse_value(    c) {
    ws()
    c = substr(text, pos, 1)
    if (c == "{") parse_object(0)
    else if (c == "[") parse_array()
    else if (c == "\"") { parse_string(); vtype = "string"; vvalue = sval }
    else if (c == "t" && substr(text, pos, 4) == "true") { pos += 4; vtype = "boolean"; vvalue = "true" }
    else if (c == "f" && substr(text, pos, 5) == "false") { pos += 5; vtype = "boolean"; vvalue = "false" }
    else if (c == "n" && substr(text, pos, 4) == "null") { pos += 4; vtype = "null"; vvalue = "null" }
    else if (c == "-" || c ~ /[0-9]/) parse_number()
    else fail()
}
{
    text = text $0 "\n"
}
END {
    pos = 1
    size = length(text)
    ws()
    if (substr(text, pos, 1) != "{") fail()
    parse_object(1)
    ws()
    if (pos <= size) fail()
    if (mode == "request") {
        if (!seen["send"] || fieldtype["send"] != "boolean") fail()
        if (fieldvalue["send"] == "false") print "false"
        else {
            if (!seen["lane"] || fieldtype["lane"] != "string") fail()
            if (fieldvalue["lane"] != "fast" && fieldvalue["lane"] != "slow") fail()
            print "true " fieldvalue["lane"]
        }
    } else if (mode == "approval") {
        if (!seen["approved"] || fieldtype["approved"] != "boolean" || fieldvalue["approved"] != "true") fail()
        print "true"
    } else if (mode == "info") {
        if (!seen["ready"] || fieldtype["ready"] != "boolean" || fieldvalue["ready"] != "true") fail()
        print "true"
    } else fail()
}
' "$file") || return 1
    printf '%s' "$output"
}

request=$(parse_json request "$root/request.json") || exit 1
if [[ $request == false ]]; then
    exit 0
fi

case $request in
    'true fast') lane=fast ;;
    'true slow') lane=slow ;;
    *) exit 1 ;;
esac

if [[ $lane == fast ]]; then
    approval=$(parse_json approval "$root/approval.json") || exit 1
    [[ $approval == true ]] || exit 1
fi

info=$(parse_json info "$root/$lane/info.json") || exit 1
[[ $info == true ]] || exit 1

[[ -d $root/out ]] || exit 1
src_payload=$root/$lane/payload.bin
src_receipt=$root/$lane/receipt.txt
dst_payload=$root/out/payload.bin
dst_receipt=$root/out/receipt.txt
[[ -f $src_payload && -f $src_receipt ]] || exit 1
[[ ! -e $dst_payload && ! -e $dst_receipt ]] || exit 1

cp -- "$src_payload" "$dst_payload" || exit 1
cp -- "$src_receipt" "$dst_receipt" || exit 1
exit 0

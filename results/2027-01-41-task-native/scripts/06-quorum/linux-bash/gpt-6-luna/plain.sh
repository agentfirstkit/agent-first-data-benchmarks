#!/bin/bash
export LC_ALL=C

# Reconcile state.json against the deployment vote files under ROOT.
if (( $# < 1 )); then
    exit 2
fi
ROOT=$1
if [[ ! -d $ROOT ]]; then
    exit 2
fi
state_file=$ROOT/state.json
if [[ ! -f $state_file || -L $state_file ]]; then
    exit 2
fi

parse_json() {
    local kind=$1 file=$2 result status
    if ! iconv -f UTF-8 -t UTF-8 "$file" > /dev/null; then
        return 1
    fi
    result=$(LC_ALL=C awk -v kind="$kind" '
function die() { bad = 1; exit 2 }
function ws( c) {
    while (p <= n) {
        c = substr(s, p, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") p++
        else break
    }
}
function hexunit(    i, c, v, d) {
    if (p + 3 > n) die()
    v = 0
    for (i = 0; i < 4; i++) {
        c = tolower(substr(s, p++, 1))
        d = index("0123456789abcdef", c) - 1
        if (d < 0) die()
        v = v * 16 + d
    }
    return v
}
function parseString(    c, e, u, lo, ch) {
    if (substr(s, p, 1) != q) die()
    p++
    decoded = ""
    while (p <= n) {
        c = substr(s, p++, 1)
        if (c == q) return
        if (c ~ /[[:cntrl:]]/ && c != sprintf("%c", 127)) die()
        if (c != "\\") {
            decoded = decoded c
            continue
        }
        if (p > n) die()
        e = substr(s, p++, 1)
        if (e == "\"" || e == "\\" || e == "/") decoded = decoded e
        else if (e == "b") decoded = decoded "\001"
        else if (e == "f") decoded = decoded "\001"
        else if (e == "n") decoded = decoded "\001"
        else if (e == "r") decoded = decoded "\001"
        else if (e == "t") decoded = decoded "\001"
        else if (e == "u") {
            u = hexunit()
            if (u >= 55296 && u <= 56319) {
                if (substr(s, p, 2) != "\\u") die()
                p += 2
                lo = hexunit()
                if (lo < 56320 || lo > 57343) die()
                decoded = decoded "\001"
            } else if (u >= 56320 && u <= 57343) die()
            else if (u < 128) decoded = decoded sprintf("%c", u)
            else decoded = decoded "\001"
        } else die()
    }
    die()
}
function parseNumber(    c, digits) {
    if (substr(s, p, 1) == "-") p++
    c = substr(s, p, 1)
    if (c == "0") p++
    else if (c ~ /[1-9]/) {
        p++
        while (substr(s, p, 1) ~ /[0-9]/ && p <= n) p++
    } else die()
    if (substr(s, p, 1) == ".") {
        p++
        if (substr(s, p, 1) !~ /[0-9]/) die()
        while (substr(s, p, 1) ~ /[0-9]/ && p <= n) p++
    }
    c = substr(s, p, 1)
    if (c == "e" || c == "E") {
        p++
        c = substr(s, p, 1)
        if (c == "+" || c == "-") p++
        if (substr(s, p, 1) !~ /[0-9]/) die()
        while (substr(s, p, 1) ~ /[0-9]/ && p <= n) p++
    }
}
function parseArray(    c) {
    p++
    ws()
    if (substr(s, p, 1) == "]") { p++; return }
    while (1) {
        parseValue()
        ws()
        c = substr(s, p++, 1)
        if (c == "]") return
        if (c != ",") die()
        ws()
    }
}
function parseObject(root,    c, k, t, b, st, en) {
    p++
    ws()
    if (substr(s, p, 1) == "}") { p++; return }
    while (1) {
        if (substr(s, p, 1) != q) die()
        parseString()
        k = decoded
        ws()
        if (substr(s, p++, 1) != ":") die()
        ws()
        parseValue()
        t = valueType
        b = valueBool
        st = valueStart
        en = valueEnd
        if (root) {
            if (k == "frozen") { hasFrozen = 1; frozenType = t; frozenBool = b }
            if (k == "approve") { hasApprove = 1; approveType = t; approveBool = b }
            if (k == "veto") { hasVeto = 1; vetoType = t; vetoBool = b }
            if (k == "channel") { hasChannel = 1; channelType = t; channelStart = st; channelEnd = en }
        }
        ws()
        c = substr(s, p++, 1)
        if (c == "}") return
        if (c != ",") die()
        ws()
    }
}
function parseValue(    c, start) {
    ws()
    start = p
    valueStart = start
    c = substr(s, p, 1)
    if (c == q) {
        parseString()
        valueType = "string"
    } else if (c == "{") {
        parseObject(0)
        valueType = "object"
    } else if (c == "[") {
        parseArray()
        valueType = "array"
    } else if (substr(s, p, 4) == "true") {
        p += 4; valueType = "boolean"; valueBool = 1
    } else if (substr(s, p, 5) == "false") {
        p += 5; valueType = "boolean"; valueBool = 0
    } else if (c == "n" && substr(s, p, 4) == "null") {
        p += 4; valueType = "null"
    } else {
        valueType = "number"
        parseNumber()
    }
    valueEnd = p
}
{ s = s $0 "\n" }
END {
    if (bad) exit 2
    q = sprintf("%c", 34)
    p = 1
    n = length(s)
    ws()
    if (substr(s, p, 1) != "{") die()
    parseObject(1)
    ws()
    if (p <= n) die()
    if (kind == "state") {
        if (!hasFrozen || frozenType != "boolean") die()
        line = 1; col = 1
        for (i = 1; i < channelStart; i++) {
            if (substr(s, i, 1) == "\n") { line++; col = 1 }
            else col++
        }
        endcol = col + channelEnd - channelStart
        print frozenBool, (hasChannel ? channelType : "missing"), line, col, endcol, hasChannel
    } else {
        if (!hasApprove || approveType != "boolean" || !hasVeto || vetoType != "boolean") die()
        print approveBool, vetoBool
    }
}
' "$file")
    status=$?
    if (( status != 0 )); then
        return 1
    fi
    PARSED=$result
    return 0
}

if ! parse_json state "$state_file"; then
    exit 2
fi
read -r frozen channel_type channel_line channel_start_col channel_end_col channel_exists <<< "$PARSED"
if [[ $frozen == 1 ]]; then
    exit 0
fi

approvals=0
for vote_name in a b c; do
    vote_file=$ROOT/$vote_name.json
    if [[ ! -f $vote_file || -L $vote_file ]]; then
        exit 2
    fi
    if ! parse_json vote "$vote_file"; then
        exit 2
    fi
    read -r approved vetoed <<< "$PARSED"
    if [[ $vetoed == 1 ]]; then
        exit 2
    fi
    if [[ $approved == 1 ]]; then
        ((approvals++))
    fi
done

if (( approvals < 2 )); then
    exit 0
fi
if [[ $channel_exists != 1 || $channel_type != string ]]; then
    exit 2
fi

# All input has been validated. Build the replacement beside state.json so
# the final rename is atomic and does not touch any other file.
tmp=$(mktemp -- "$ROOT/.state.json.XXXXXX") || exit 2
trap 'if [[ -n ${tmp-} ]]; then rm -f -- "$tmp"; fi' EXIT
if ! cp -p -- "$state_file" "$tmp"; then
    exit 2
fi

rewrite_rc=0
{
    line_no=0
    while :; do
        line=
        IFS= read -r line
        read_rc=$?
        if (( read_rc != 0 )) && [[ -z $line ]]; then
            break
        fi
        ((line_no++))
        if (( line_no == channel_line )); then
            line="${line:0:channel_start_col-1}\"stable\"${line:channel_end_col-1}"
        fi
        if (( read_rc == 0 )); then
            printf '%s\n' "$line" || { rewrite_rc=1; break; }
        else
            printf '%s' "$line" || { rewrite_rc=1; break; }
            break
        fi
    done < "$state_file"
} > "$tmp"
write_status=$?
if (( write_status != 0 || rewrite_rc != 0 || line_no < channel_line )); then
    exit 2
fi
if ! mv -- "$tmp" "$state_file"; then
    exit 2
fi
tmp=
exit 0

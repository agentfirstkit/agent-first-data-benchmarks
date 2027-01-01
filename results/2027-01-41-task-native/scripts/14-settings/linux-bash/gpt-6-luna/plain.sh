#!/bin/bash
# Update settings.json's existing /sync/enabled boolean without reserializing JSON.
export LC_ALL=C

fail() { printf '%s\n' "solution.sh: $1" >&2; exit 1; }

[[ $# -ge 1 ]] || fail 'usage: solution.sh ROOT'
root=$1
[[ -d $root ]] || fail 'ROOT is not a directory'
file=$root/settings.json
[[ -f $file ]] || fail 'settings.json is not a regular file'

# Bash variables cannot represent NUL. Reject it before reading the exact bytes.
byte_list=$(od -An -v -tu1 < "$file")
od_status=$?
(( od_status == 0 )) || fail 'could not read settings.json'
for byte in $byte_list; do
    [[ $byte != 0 ]] || fail 'NUL byte in JSON'
done

# read -d '' consumes through EOF when no NUL is present, retaining all newlines.
data=
IFS= read -r -d '' data < "$file"
read_status=$?
(( read_status == 1 )) || fail 'could not read settings.json'
S=$data
N=${#S}
P=0
ERR=0
FOUND=0
TARGET_START=0
TARGET_END=0
TARGET_TRUE=0

skip_ws() {
    local ch
    while (( P < N )); do
        ch=${S:P:1}
        case $ch in
            ' '|$'\t'|$'\n'|$'\r') ((P+=1)) ;;
            *) break ;;
        esac
    done
}

# Parse four hexadecimal digits at P; return the decoded value in HEX_VALUE.
parse_hex4() {
    local i ch
    local hex=
    (( P + 4 <= N )) || return 1
    for ((i=0; i<4; i++)); do
        ch=${S:P:1}
        case $ch in
            [0-9]|[a-f]|[A-F]) hex+=$ch ;;
            *) return 1 ;;
        esac
        ((P+=1))
    done
    HEX_VALUE=$((16#$hex))
    return 0
}

# Validate a JSON string. For object keys, also return its decoded ASCII name
# when every decoded character is ASCII (otherwise KEY_ASCII=0).
parse_string() {
    local iskey=${1:-0} ch code need b1 b2 b3 cp low oct
    KEY_VALUE=
    KEY_ASCII=1
    (( P < N )) || return 1
    [[ ${S:P:1} == '"' ]] || return 1
    ((P+=1))
    while (( P < N )); do
        ch=${S:P:1}
        ((P+=1))
        if [[ $ch == '"' ]]; then
            return 0
        fi
        printf -v code '%d' "'$ch"
        if (( code < 32 )); then return 1; fi
        if [[ $ch == '\' ]]; then
            (( P < N )) || return 1
            ch=${S:P:1}
            ((P+=1))
            case $ch in
                '"'|'\'|'/') [[ $iskey == 1 ]] && KEY_VALUE+=$ch ;;
                b) [[ $iskey == 1 ]] && KEY_VALUE+=$'\b' ;;
                f) [[ $iskey == 1 ]] && KEY_VALUE+=$'\f' ;;
                n) [[ $iskey == 1 ]] && KEY_VALUE+=$'\n' ;;
                r) [[ $iskey == 1 ]] && KEY_VALUE+=$'\r' ;;
                t) [[ $iskey == 1 ]] && KEY_VALUE+=$'\t' ;;
                u)
                    if ! parse_hex4; then return 1; fi
                    cp=$HEX_VALUE
                    if (( cp >= 0xD800 && cp <= 0xDBFF )); then
                        (( P + 6 <= N )) || return 1
                        [[ ${S:P:2} == '\u' ]] || return 1
                        ((P+=2))
                        if ! parse_hex4; then return 1; fi
                        low=$HEX_VALUE
                        (( low >= 0xDC00 && low <= 0xDFFF )) || return 1
                        cp=$((0x10000 + ((cp-0xD800)<<10) + low-0xDC00))
                        if [[ $iskey == 1 ]]; then KEY_ASCII=0; fi
                    elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
                        return 1
                    elif [[ $iskey == 1 ]]; then
                        if (( cp == 0 )); then
                            KEY_ASCII=0
                        elif (( cp < 128 )); then
                            printf -v oct '%03o' "$cp"
                            printf -v ch '%b' "\\$oct"
                            KEY_VALUE+=$ch
                        else
                            KEY_ASCII=0
                        fi
                    fi
                    ;;
                *) return 1 ;;
            esac
            continue
        fi
        if (( code < 128 )); then
            [[ $iskey == 1 ]] && KEY_VALUE+=$ch
            continue
        fi

        # Validate UTF-8 (reject overlong encodings, surrogates and > U+10FFFF).
        if (( code >= 0xC2 && code <= 0xDF )); then
            need=1
        elif (( code == 0xE0 )); then
            need=2
            (( P < N )) || return 1
            printf -v b1 '%d' "'${S:P:1}"
            (( b1 >= 0xA0 && b1 <= 0xBF )) || return 1
            ((P+=1))
        elif (( (code >= 0xE1 && code <= 0xEC) || (code >= 0xEE && code <= 0xEF) )); then
            need=2
        elif (( code == 0xED )); then
            need=2
            (( P < N )) || return 1
            printf -v b1 '%d' "'${S:P:1}"
            (( b1 >= 0x80 && b1 <= 0x9F )) || return 1
            ((P+=1))
        elif (( code == 0xF0 )); then
            need=3
            (( P < N )) || return 1
            printf -v b1 '%d' "'${S:P:1}"
            (( b1 >= 0x90 && b1 <= 0xBF )) || return 1
            ((P+=1))
        elif (( code >= 0xF1 && code <= 0xF3 )); then
            need=3
        elif (( code == 0xF4 )); then
            need=3
            (( P < N )) || return 1
            printf -v b1 '%d' "'${S:P:1}"
            (( b1 >= 0x80 && b1 <= 0x8F )) || return 1
            ((P+=1))
        else
            return 1
        fi
        # The first continuation was range-checked above for special leaders.
        if [[ $ch == $'\xE0' || $ch == $'\xED' || $ch == $'\xF0' || $ch == $'\xF4' ]]; then
            ((need-=1))
        fi
        for ((i=0; i<need; i++)); do
            (( P < N )) || return 1
            printf -v b1 '%d' "'${S:P:1}"
            (( b1 >= 0x80 && b1 <= 0xBF )) || return 1
            ((P+=1))
        done
        [[ $iskey == 1 ]] && KEY_ASCII=0
    done
    return 1
}

parse_number() {
    local ch
    [[ ${S:P:1} == '-' ]] && ((P+=1))
    (( P < N )) || return 1
    ch=${S:P:1}
    if [[ $ch == 0 ]]; then
        ((P+=1))
        if (( P < N )); then
            ch=${S:P:1}
            [[ $ch == [0-9] ]] && return 1
        fi
    elif [[ $ch == [1-9] ]]; then
        ((P+=1))
        while (( P < N )); do
            ch=${S:P:1}
            [[ $ch == [0-9] ]] || break
            ((P+=1))
        done
    else
        return 1
    fi
    if (( P < N )) && [[ ${S:P:1} == '.' ]]; then
        ((P+=1))
        (( P < N )) || return 1
        [[ ${S:P:1} == [0-9] ]] || return 1
        while (( P < N )) && [[ ${S:P:1} == [0-9] ]]; do ((P+=1)); done
    fi
    if (( P < N )) && [[ ${S:P:1} == [eE] ]]; then
        ((P+=1))
        if (( P < N )) && [[ ${S:P:1} == [+-] ]]; then ((P+=1)); fi
        (( P < N )) || return 1
        [[ ${S:P:1} == [0-9] ]] || return 1
        while (( P < N )) && [[ ${S:P:1} == [0-9] ]]; do ((P+=1)); done
    fi
    return 0
}

parse_object() {
    local ctx=$1 key keyascii child ch
    ((P+=1))
    skip_ws
    if [[ ${S:P:1} == '}' ]]; then ((P+=1)); return 0; fi
    while (( P < N )); do
        parse_string 1 || return 1
        key=$KEY_VALUE
        keyascii=$KEY_ASCII
        skip_ws
        [[ ${S:P:1} == ':' ]] || return 1
        ((P+=1))
        skip_ws
        child=other
        if [[ $ctx == root && $keyascii == 1 && $key == sync ]]; then
            child=sync
        elif [[ $ctx == sync && $keyascii == 1 && $key == enabled ]]; then
            child=target
        fi
        parse_value "$child" || return 1
        skip_ws
        ch=${S:P:1}
        if [[ $ch == '}' ]]; then ((P+=1)); return 0; fi
        [[ $ch == ',' ]] || return 1
        ((P+=1))
        skip_ws
        # A comma must be followed by another member, not the closing brace.
        [[ ${S:P:1} != '}' ]] || return 1
    done
    return 1
}

parse_array() {
    local ch
    ((P+=1))
    skip_ws
    if [[ ${S:P:1} == ']' ]]; then ((P+=1)); return 0; fi
    while (( P < N )); do
        parse_value other || return 1
        skip_ws
        ch=${S:P:1}
        if [[ $ch == ']' ]]; then ((P+=1)); return 0; fi
        [[ $ch == ',' ]] || return 1
        ((P+=1))
        skip_ws
        [[ ${S:P:1} != ']' ]] || return 1
    done
    return 1
}

parse_literal() {
    local word=$1 i
    (( P + ${#word} <= N )) || return 1
    [[ ${S:P:${#word}} == "$word" ]] || return 1
    ((P+=${#word}))
    return 0
}

parse_value() {
    local ctx=$1 ch start
    skip_ws
    (( P < N )) || return 1
    ch=${S:P:1}
    if [[ $ctx == target ]]; then
        start=$P
        if [[ $ch == t ]]; then
            parse_literal true || return 1
            FOUND=1; TARGET_START=$start; TARGET_END=$P; TARGET_TRUE=1
            return 0
        elif [[ $ch == f ]]; then
            parse_literal false || return 1
            FOUND=1; TARGET_START=$start; TARGET_END=$P; TARGET_TRUE=0
            return 0
        else
            return 1
        fi
    fi
    case $ch in
        '{') parse_object "$ctx" ;;
        '[') parse_array ;;
        '"') parse_string 0 ;;
        t) parse_literal true ;;
        f) parse_literal false ;;
        n) parse_literal null ;;
        '-'|[0-9]) parse_number ;;
        *) return 1 ;;
    esac
}

skip_ws
parse_value root || fail 'invalid JSON or /sync/enabled is missing or not boolean'
skip_ws
(( P == N )) || fail 'invalid JSON trailing data'
(( FOUND == 1 )) || fail '/sync/enabled is missing'
(( TARGET_TRUE == 1 )) && exit 0

# Validation is complete. Stage the byte-preserving edit beside the source,
# then atomically replace it. The EXIT trap removes the staging file on failure.
tmp=
cleanup() {
    if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT

tmp=$(mktemp "$root/.settings.json.XXXXXXXX") || fail 'could not create staging file'
cp -p -- "$file" "$tmp" || fail 'could not stage settings.json'
chmod u+w -- "$tmp" || fail 'could not prepare staging file'
{
    printf '%s' "${S:0:TARGET_START}" || fail 'could not write staging file'
    printf 'true' || fail 'could not write staging file'
    printf '%s' "${S:TARGET_END}" || fail 'could not write staging file'
} > "$tmp" || fail 'could not write staging file'
chmod --reference="$file" -- "$tmp" || fail 'could not restore settings.json permissions'
mv -f -- "$tmp" "$file" || fail 'could not replace settings.json'
tmp=
exit 0

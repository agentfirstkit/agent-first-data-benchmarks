#!/bin/bash

fail() { printf '%s\n' 'invalid input' >&2; exit 1; }

[[ $# -eq 2 ]] || fail
ROOT=$1
VERSION=$2
[[ $VERSION =~ ^[0-9]+(\.[0-9]+)+$ ]] || fail
[[ -d $ROOT && ! -L $ROOT ]] || fail
cd -- "$ROOT" || fail
[[ -f package.json && ! -L package.json ]] || fail

export LC_ALL=C

# iconv validates the byte stream as UTF-8 before Bash parses it.
iconv -f UTF-8 -t UTF-8 < package.json > /dev/null || fail
# Bash variables cannot contain NUL; reject one before reading the file.
od -An -v -t x1 package.json | grep -E '(^|[[:space:]])00([[:space:]]|$)' > /dev/null
pipe_status=("${PIPESTATUS[@]}")
[[ ${pipe_status[0]} -eq 0 && ${pipe_status[1]} -eq 1 ]] || fail

IFS= read -r -d '' DATA < package.json
read_status=$?
[[ $read_status -eq 1 ]] || fail

POS=0
LEN=${#DATA}
STR_ASCII=1
STR_OUT=
STR_START=0
STR_END=0
VAL_TYPE=
VAL_TRUE=0
VAL_START=0
VAL_END=0
TOP_PRIVATE_COUNT=0
TOP_PRIVATE_OK=0
TOP_VERSION_COUNT=0
TOP_VERSION_START=0
TOP_VERSION_END=0

skip_ws() {
    while (( POS < LEN )); do
        case ${DATA:POS:1} in
            ' '|$'\t'|$'\r'|$'\n') ((POS++)) ;;
            *) break ;;
        esac
    done
}

parse_string() {
    local c esc ord hex cp low oct ch
    STR_START=$POS
    [[ ${DATA:POS:1} == '"' ]] || return 1
    ((POS++))
    STR_ASCII=1
    STR_OUT=
    while (( POS < LEN )); do
        c=${DATA:POS:1}
        ((POS++))
        if [[ $c == '"' ]]; then
            STR_END=$POS
            return 0
        fi
        if [[ $c == $'\\' ]]; then
            (( POS < LEN )) || return 1
            esc=${DATA:POS:1}
            ((POS++))
            case $esc in
                '"'|$'\\'|'/') [[ $STR_ASCII -eq 1 ]] && STR_OUT+=$esc ;;
                b|f|n|r|t) STR_ASCII=0 ;;
                u)
                    (( POS + 4 <= LEN )) || return 1
                    hex=${DATA:POS:4}
                    [[ $hex =~ ^[0-9a-fA-F]{4}$ ]] || return 1
                    POS=$((POS + 4))
                    cp=$((16#$hex))
                    if (( cp >= 0xD800 && cp <= 0xDBFF )); then
                        [[ ${DATA:POS:2} == $'\\u' ]] || return 1
                        POS=$((POS + 2))
                        (( POS + 4 <= LEN )) || return 1
                        hex=${DATA:POS:4}
                        [[ $hex =~ ^[0-9a-fA-F]{4}$ ]] || return 1
                        low=$((16#$hex))
                        (( low >= 0xDC00 && low <= 0xDFFF )) || return 1
                        POS=$((POS + 4))
                        STR_ASCII=0
                    elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
                        return 1
                    elif (( cp >= 1 && cp <= 0x7F )); then
                        if [[ $STR_ASCII -eq 1 ]]; then
                            printf -v oct '%03o' "$cp"
                            printf -v ch '%b' "\\$oct"
                            STR_OUT+=$ch
                        fi
                    else
                        STR_ASCII=0
                    fi
                    ;;
                *) return 1 ;;
            esac
            continue
        fi
        printf -v ord '%d' "'$c"
        (( ord >= 0x20 )) || return 1
        if (( ord < 0x80 )); then
            [[ $STR_ASCII -eq 1 ]] && STR_OUT+=$c
        else
            STR_ASCII=0
        fi
    done
    return 1
}

parse_number() {
    local rest token
    rest=${DATA:POS}
    [[ $rest =~ ^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)? ]] || return 1
    token=${BASH_REMATCH[0]}
    (( ${#token} > 0 )) || return 1
    POS=$((POS + ${#token}))
}

parse_array() {
    ((POS++))
    skip_ws
    if [[ ${DATA:POS:1} == ']' ]]; then
        ((POS++))
        return 0
    fi
    while :; do
        parse_value || return 1
        skip_ws
        case ${DATA:POS:1} in
            ',') ((POS++)); skip_ws ;;
            ']') ((POS++)); return 0 ;;
            *) return 1 ;;
        esac
    done
}

parse_object() {
    local top=$1 key ascii
    ((POS++))
    skip_ws
    if [[ ${DATA:POS:1} == '}' ]]; then
        ((POS++))
        return 0
    fi
    while :; do
        parse_string || return 1
        key=$STR_OUT
        ascii=$STR_ASCII
        skip_ws
        [[ ${DATA:POS:1} == ':' ]] || return 1
        ((POS++))
        skip_ws
        if [[ $top -eq 1 && $ascii -eq 1 && $key == private ]]; then
            ((TOP_PRIVATE_COUNT++))
            (( TOP_PRIVATE_COUNT == 1 )) || return 1
            parse_value || return 1
            [[ $VAL_TYPE == bool && $VAL_TRUE -eq 1 ]] || return 1
            TOP_PRIVATE_OK=1
        elif [[ $top -eq 1 && $ascii -eq 1 && $key == version ]]; then
            ((TOP_VERSION_COUNT++))
            (( TOP_VERSION_COUNT == 1 )) || return 1
            parse_value || return 1
            [[ $VAL_TYPE == string ]] || return 1
            TOP_VERSION_START=$VAL_START
            TOP_VERSION_END=$VAL_END
        else
            parse_value || return 1
        fi
        skip_ws
        case ${DATA:POS:1} in
            ',') ((POS++)); skip_ws ;;
            '}') ((POS++)); return 0 ;;
            *) return 1 ;;
        esac
    done
}

parse_value() {
    local c token
    skip_ws
    VAL_START=$POS
    c=${DATA:POS:1}
    case $c in
        '"')
            parse_string || return 1
            VAL_TYPE=string
            VAL_TRUE=0
            VAL_START=$STR_START
            VAL_END=$STR_END
            ;;
        '{')
            parse_object 0 || return 1
            VAL_TYPE=object
            VAL_TRUE=0
            VAL_END=$POS
            ;;
        '[')
            parse_array || return 1
            VAL_TYPE=array
            VAL_TRUE=0
            VAL_END=$POS
            ;;
        t)
            [[ ${DATA:POS:4} == true ]] || return 1
            POS=$((POS + 4))
            VAL_TYPE=bool; VAL_TRUE=1; VAL_END=$POS
            ;;
        f)
            [[ ${DATA:POS:5} == false ]] || return 1
            POS=$((POS + 5))
            VAL_TYPE=bool; VAL_TRUE=0; VAL_END=$POS
            ;;
        n)
            [[ ${DATA:POS:4} == null ]] || return 1
            POS=$((POS + 4))
            VAL_TYPE=null; VAL_TRUE=0; VAL_END=$POS
            ;;
        '-'|[0-9])
            parse_number || return 1
            VAL_TYPE=number; VAL_TRUE=0; VAL_END=$POS
            ;;
        *) return 1 ;;
    esac
}

skip_ws
[[ ${DATA:POS:1} == '{' ]] || fail
parse_object 1 || fail
skip_ws
(( POS == LEN )) || fail
[[ $TOP_PRIVATE_COUNT -eq 1 && $TOP_PRIVATE_OK -eq 1 && $TOP_VERSION_COUNT -eq 1 ]] || fail

NEW_DATA=${DATA:0:TOP_VERSION_START}'"'${VERSION}'"'${DATA:TOP_VERSION_END}
TMP=
cleanup() {
    if [[ -n $TMP && -e $TMP ]]; then rm -f -- "$TMP"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
TMP=$(mktemp -- ./.package.json.XXXXXX) || fail
printf '%s' "$NEW_DATA" > "$TMP" || fail
chmod --reference=package.json -- "$TMP" || fail
mv -- "$TMP" package.json || fail
TMP=
exit 0

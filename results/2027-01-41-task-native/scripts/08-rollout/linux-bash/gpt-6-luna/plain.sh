#!/bin/bash

# Upgrade app.json and worker.json only after all required input has been
# validated. JSON is parsed in Bash so edits can be made at the original byte
# offsets without reserializing unrelated content.

export LC_ALL=C

invalid() { exit 1; }

if (( $# < 1 )); then
    invalid
fi
ROOT=$1
[[ -n $ROOT ]] || invalid
case $ROOT in
    /*) ;;
    *) ROOT=./$ROOT ;;
esac
if [[ ! -d "$ROOT" || -L "$ROOT" ]]; then
    invalid
fi
RELEASE_PATH=$ROOT/release.json
APP_PATH=$ROOT/app.json
WORKER_PATH=$ROOT/worker.json

load_file() {
    local path=$1 dump byte status
    dump=$(od -An -v -tu1 -- "$path") || return 1
    for byte in $dump; do
        [[ $byte != 0 ]] || return 1
    done
    local utf8
    utf8=$(iconv -f UTF-8 -t UTF-8 < "$path") || return 1
    CONTENT=
    IFS= read -r -d '' CONTENT < "$path"
    status=$?
    # read returns 1 at EOF when the NUL delimiter is absent (as required).
    [[ $status == 1 ]]
}

# Parser state: S is the input, P its byte offset. parse_value returns VTYPE,
# VSTR, VSTART and VEND. parse_string returns STR and advances P.
skip_ws() {
    local c
    while (( P < N )); do
        c=${S:P:1}
        case $c in
            ' '|$'\t'|$'\r'|$'\n') ((P+=1)) ;;
            *) return 0 ;;
        esac
    done
    return 0
}

parse_string() {
    local out='' c esc hex n low slash=$'\\'
    [[ ${S:P:1} == '"' ]] || return 1
    ((P+=1))
    while (( P < N )); do
        c=${S:P:1}
        ((P+=1))
        if [[ $c == '"' ]]; then
            STR=$out
            return 0
        fi
        if [[ $c == "$slash" ]]; then
            (( P < N )) || return 1
            esc=${S:P:1}
            ((P+=1))
            case $esc in
                '"') out+="\"" ;;
                "$slash") out+="$slash" ;;
                '/') out+='/' ;;
                b) out+=$'\b' ;;
                f) out+=$'\f' ;;
                n) out+=$'\n' ;;
                r) out+=$'\r' ;;
                t) out+=$'\t' ;;
                u)
                    (( P + 4 <= N )) || return 1
                    hex=${S:P:4}
                    [[ $hex =~ ^[0-9A-Fa-f]{4}$ ]] || return 1
                    ((P+=4))
                    n=$((16#$hex))
                    if (( n >= 0xD800 && n <= 0xDBFF )); then
                        [[ ${S:P:2} == "${slash}u" ]] || return 1
                        ((P+=2))
                        (( P + 4 <= N )) || return 1
                        hex=${S:P:4}
                        [[ $hex =~ ^[0-9A-Fa-f]{4}$ ]] || return 1
                        ((P+=4))
                        low=$((16#$hex))
                        (( low >= 0xDC00 && low <= 0xDFFF )) || return 1
                        out+='~'
                    elif (( n >= 0xDC00 && n <= 0xDFFF )); then
                        return 1
                    elif (( n < 32 || n == 127 )); then
                        out+='~'
                    elif (( n < 128 )); then
                        printf -v c '%b' "\\$(printf '%03o' "$n")"
                        out+=$c
                    else
                        out+='~'
                    fi
                    ;;
                *) return 1 ;;
            esac
        else
            [[ $c == [[:cntrl:]] ]] && return 1
            if [[ $c == [[:print:]] ]]; then
                out+=$c
            else
                # Non-ASCII bytes cannot make a name equal one of our ASCII
                # property names. Preserve parser correctness without decoding.
                out+='~'
            fi
        fi
    done
    return 1
}

parse_digits() {
    local required=$1 c count=0
    while (( P < N )); do
        c=${S:P:1}
        [[ $c == [0-9] ]] || break
        ((P+=1, count+=1))
    done
    (( required == 0 || count > 0 ))
}

parse_array() {
    local c
    ((P+=1))
    skip_ws
    if [[ ${S:P:1} == ']' ]]; then
        ((P+=1))
        return 0
    fi
    while :; do
        parse_value '' || return 1
        skip_ws
        c=${S:P:1}
        if [[ $c == ']' ]]; then
            ((P+=1))
            return 0
        fi
        [[ $c == ',' ]] || return 1
        ((P+=1))
        skip_ws
    done
}

parse_object() {
    local capture=$1 c key
    ((P+=1))
    skip_ws
    if [[ ${S:P:1} == '}' ]]; then
        ((P+=1))
        return 0
    fi
    while :; do
        parse_string || return 1
        key=$STR
        skip_ws
        [[ ${S:P:1} == ':' ]] || return 1
        ((P+=1))
        skip_ws
        parse_value '' || return 1
        case $capture:$key in
            app:mode)
                APP_MODE_SEEN=1 APP_MODE_TYPE=$VTYPE APP_MODE_VALUE=$VSTR
                APP_MODE_START=$VSTART APP_MODE_END=$VEND
                ;;
            app:ready)
                APP_READY_SEEN=1 APP_READY_TYPE=$VTYPE APP_READY_VALUE=$VSTR
                ;;
            worker:mode)
                WORKER_MODE_SEEN=1 WORKER_MODE_TYPE=$VTYPE WORKER_MODE_VALUE=$VSTR
                WORKER_MODE_START=$VSTART WORKER_MODE_END=$VEND
                ;;
            worker:ready)
                WORKER_READY_SEEN=1 WORKER_READY_TYPE=$VTYPE WORKER_READY_VALUE=$VSTR
                ;;
            release:authorized)
                AUTH_SEEN=1 AUTH_TYPE=$VTYPE AUTH_VALUE=$VSTR
                ;;
        esac
        skip_ws
        c=${S:P:1}
        if [[ $c == '}' ]]; then
            ((P+=1))
            return 0
        fi
        [[ $c == ',' ]] || return 1
        ((P+=1))
        skip_ws
    done
}

parse_value() {
    local capture=$1 c start
    skip_ws
    start=$P
    VSTART=$start VEND=$start VSTR=''
    (( P < N )) || return 1
    c=${S:P:1}
    case $c in
        '{')
            parse_object "$capture" || return 1
            VTYPE=object
            ;;
        '[')
            parse_array || return 1
            VTYPE=array
            ;;
        '"')
            parse_string || return 1
            VTYPE=string VSTR=$STR
            ;;
        t)
            [[ ${S:P:4} == true ]] || return 1
            ((P+=4))
            VTYPE=bool VSTR=true
            ;;
        f)
            [[ ${S:P:5} == false ]] || return 1
            ((P+=5))
            VTYPE=bool VSTR=false
            ;;
        n)
            [[ ${S:P:4} == null ]] || return 1
            ((P+=4))
            VTYPE=null VSTR=null
            ;;
        '-'|[0-9])
            if [[ $c == '-' ]]; then
                ((P+=1))
                (( P < N )) || return 1
                c=${S:P:1}
            fi
            if [[ $c == 0 ]]; then
                ((P+=1))
                if (( P < N )); then
                    c=${S:P:1}
                    [[ $c == [0-9] ]] && return 1
                fi
            elif [[ $c == [1-9] ]]; then
                parse_digits 1 || return 1
            else
                return 1
            fi
            if [[ ${S:P:1} == '.' ]]; then
                ((P+=1))
                parse_digits 1 || return 1
            fi
            c=${S:P:1}
            if [[ $c == e || $c == E ]]; then
                ((P+=1))
                c=${S:P:1}
                if [[ $c == '+' || $c == '-' ]]; then
                    ((P+=1))
                fi
                parse_digits 1 || return 1
            fi
            VTYPE=number
            ;;
        *) return 1 ;;
    esac
    VEND=$P
    return 0
}

parse_document() {
    local capture=$1
    P=0
    N=${#S}
    parse_value "$capture" || return 1
    [[ $VTYPE == object ]] || return 1
    skip_ws
    (( P == N ))
}

# The release document must be valid, and authorized must be a boolean.
[[ -f "$RELEASE_PATH" && ! -L "$RELEASE_PATH" ]] || invalid
load_file "$RELEASE_PATH" || invalid
S=$CONTENT
AUTH_SEEN=0 AUTH_TYPE= AUTH_VALUE=
parse_document release || invalid
[[ $AUTH_SEEN == 1 && $AUTH_TYPE == bool ]] || invalid
if [[ $AUTH_VALUE == false ]]; then
    exit 0
fi
[[ $AUTH_VALUE == true ]] || invalid

# Check both service files before doing any write.
[[ -f "$APP_PATH" && ! -L "$APP_PATH" ]] || invalid
load_file "$APP_PATH" || invalid
APP_DATA=$CONTENT
S=$APP_DATA
APP_MODE_SEEN=0 APP_MODE_TYPE= APP_MODE_VALUE= APP_MODE_START=0 APP_MODE_END=0
APP_READY_SEEN=0 APP_READY_TYPE= APP_READY_VALUE=
parse_document app || invalid

[[ -f "$WORKER_PATH" && ! -L "$WORKER_PATH" ]] || invalid
load_file "$WORKER_PATH" || invalid
WORKER_DATA=$CONTENT
S=$WORKER_DATA
WORKER_MODE_SEEN=0 WORKER_MODE_TYPE= WORKER_MODE_VALUE= WORKER_MODE_START=0 WORKER_MODE_END=0
WORKER_READY_SEEN=0 WORKER_READY_TYPE= WORKER_READY_VALUE=
parse_document worker || invalid

[[ $APP_MODE_SEEN == 1 && $APP_MODE_TYPE == string ]] || invalid
[[ $WORKER_MODE_SEEN == 1 && $WORKER_MODE_TYPE == string ]] || invalid
case $APP_MODE_VALUE in
    modern) APP_CHANGE=0 ;;
    legacy)
        [[ $APP_READY_SEEN == 1 && $APP_READY_TYPE == bool && $APP_READY_VALUE == true ]] || invalid
        APP_CHANGE=1
        ;;
    *) invalid ;;
esac
case $WORKER_MODE_VALUE in
    modern) WORKER_CHANGE=0 ;;
    legacy)
        [[ $WORKER_READY_SEEN == 1 && $WORKER_READY_TYPE == bool && $WORKER_READY_VALUE == true ]] || invalid
        WORKER_CHANGE=1
        ;;
    *) invalid ;;
esac

if (( APP_CHANGE )); then
    APP_NEW=${APP_DATA:0:APP_MODE_START}'"modern"'${APP_DATA:APP_MODE_END}
    if ! printf '%s' "$APP_NEW" > "$APP_PATH"; then
        invalid
    fi
fi
if (( WORKER_CHANGE )); then
    WORKER_NEW=${WORKER_DATA:0:WORKER_MODE_START}'"modern"'${WORKER_DATA:WORKER_MODE_END}
    if ! printf '%s' "$WORKER_NEW" > "$WORKER_PATH"; then
        invalid
    fi
fi
exit 0

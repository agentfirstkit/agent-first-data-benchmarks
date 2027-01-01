#!/bin/bash

export LC_ALL=C
set -o pipefail

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

# Byte at the global string S and index $1; stores its numeric value in BYTE.
get_byte() {
    local idx=$1 ch
    (( idx < LEN )) || return 1
    ch=${S:idx:1}
    printf -v BYTE '%d' "'$ch"
}

append_cp() {
    local h
    printf -v h '%06x' "$1"
    STRHEX+=$h
}

parse_string() {
    local c e b b2 b3 b4 cp hex low
    [[ ${S:POS:1} == '"' ]] || fail 'invalid JSON string'
    ((POS++))
    STRHEX=
    while (( POS < LEN )); do
        get_byte "$POS" || fail 'invalid JSON string'
        b=$BYTE
        c=${S:POS:1}
        if (( b == 34 )); then
            ((POS++))
            return 0
        elif (( b == 92 )); then
            ((POS++))
            (( POS < LEN )) || fail 'invalid JSON escape'
            e=${S:POS:1}
            case $e in
                '"') append_cp 34; ((POS++)) ;;
                '\') append_cp 92; ((POS++)) ;;
                '/') append_cp 47; ((POS++)) ;;
                b) append_cp 8; ((POS++)) ;;
                f) append_cp 12; ((POS++)) ;;
                n) append_cp 10; ((POS++)) ;;
                r) append_cp 13; ((POS++)) ;;
                t) append_cp 9; ((POS++)) ;;
                u)
                    ((POS++))
                    hex=${S:POS:4}
                    [[ ${#hex} == 4 && $hex =~ ^[[:xdigit:]]{4}$ ]] || fail 'invalid JSON Unicode escape'
                    cp=$((16#$hex))
                    ((POS+=4))
                    if (( cp >= 0xd800 && cp <= 0xdbff )); then
                        [[ ${S:POS:1} == '\' && ${S:POS+1:1} == u ]] || fail 'invalid JSON surrogate pair'
                        ((POS+=2))
                        hex=${S:POS:4}
                        [[ ${#hex} == 4 && $hex =~ ^[[:xdigit:]]{4}$ ]] || fail 'invalid JSON surrogate pair'
                        low=$((16#$hex))
                        (( low >= 0xdc00 && low <= 0xdfff )) || fail 'invalid JSON surrogate pair'
                        ((POS+=4))
                        cp=$((0x10000 + ((cp - 0xd800) << 10) + low - 0xdc00))
                    elif (( cp >= 0xdc00 && cp <= 0xdfff )); then
                        fail 'invalid JSON surrogate pair'
                    fi
                    append_cp "$cp"
                    ;;
                *) fail 'invalid JSON escape' ;;
            esac
        elif (( b < 32 )); then
            fail 'unescaped control character in JSON string'
        elif (( b < 128 )); then
            append_cp "$b"
            ((POS++))
        elif (( b >= 0xc2 && b <= 0xdf )); then
            get_byte "$((POS+1))" || fail 'invalid UTF-8'
            b2=$BYTE
            (( b2 >= 0x80 && b2 <= 0xbf )) || fail 'invalid UTF-8'
            cp=$(( ((b & 31) << 6) | (b2 & 63) ))
            append_cp "$cp"
            ((POS+=2))
        elif (( b >= 0xe0 && b <= 0xef )); then
            get_byte "$((POS+1))" || fail 'invalid UTF-8'
            b2=$BYTE
            get_byte "$((POS+2))" || fail 'invalid UTF-8'
            b3=$BYTE
            (( b2 >= 0x80 && b2 <= 0xbf && b3 >= 0x80 && b3 <= 0xbf )) || fail 'invalid UTF-8'
            (( b != 0xe0 || b2 >= 0xa0 )) || fail 'invalid UTF-8'
            (( b != 0xed || b2 <= 0x9f )) || fail 'invalid UTF-8'
            cp=$(( ((b & 15) << 12) | ((b2 & 63) << 6) | (b3 & 63) ))
            append_cp "$cp"
            ((POS+=3))
        elif (( b >= 0xf0 && b <= 0xf4 )); then
            get_byte "$((POS+1))" || fail 'invalid UTF-8'
            b2=$BYTE
            get_byte "$((POS+2))" || fail 'invalid UTF-8'
            b3=$BYTE
            get_byte "$((POS+3))" || fail 'invalid UTF-8'
            b4=$BYTE
            (( b2 >= 0x80 && b2 <= 0xbf && b3 >= 0x80 && b3 <= 0xbf && b4 >= 0x80 && b4 <= 0xbf )) || fail 'invalid UTF-8'
            (( b != 0xf0 || b2 >= 0x90 )) || fail 'invalid UTF-8'
            (( b != 0xf4 || b2 <= 0x8f )) || fail 'invalid UTF-8'
            cp=$(( ((b & 7) << 18) | ((b2 & 63) << 12) | ((b3 & 63) << 6) | (b4 & 63) ))
            append_cp "$cp"
            ((POS+=4))
        else
            fail 'invalid UTF-8'
        fi
    done
    fail 'unterminated JSON string'
}

skip_ws() {
    local c
    while (( POS < LEN )); do
        c=${S:POS:1}
        case $c in
            ' '|$'\t'|$'\r'|$'\n') ((POS++)) ;;
            *) break ;;
        esac
    done
}

parse_number() {
    local c
    if [[ ${S:POS:1} == '-' ]]; then ((POS++)); fi
    (( POS < LEN )) || fail 'invalid JSON number'
    c=${S:POS:1}
    if [[ $c == 0 ]]; then
        ((POS++))
    elif [[ $c == [1-9] ]]; then
        ((POS++))
        while (( POS < LEN )) && [[ ${S:POS:1} == [0-9] ]]; do ((POS++)); done
    else
        fail 'invalid JSON number'
    fi
    if [[ ${S:POS:1} == '.' ]]; then
        ((POS++))
        [[ ${S:POS:1} == [0-9] ]] || fail 'invalid JSON number'
        while (( POS < LEN )) && [[ ${S:POS:1} == [0-9] ]]; do ((POS++)); done
    fi
    c=${S:POS:1}
    if [[ $c == [eE] ]]; then
        ((POS++))
        c=${S:POS:1}
        if [[ $c == '+' || $c == '-' ]]; then ((POS++)); fi
        [[ ${S:POS:1} == [0-9] ]] || fail 'invalid JSON number'
        while (( POS < LEN )) && [[ ${S:POS:1} == [0-9] ]]; do ((POS++)); done
    fi
}

parse_value() {
    local c key
    skip_ws
    (( POS < LEN )) || fail 'missing JSON value'
    c=${S:POS:1}
    case $c in
        '"')
            parse_string
            VTYPE=string
            VSTR=$STRHEX
            VBOOL=
            ;;
        '{')
            ((POS++))
            skip_ws
            if [[ ${S:POS:1} == '}' ]]; then
                ((POS++))
            else
                while :; do
                    parse_string
                    key=$STRHEX
                    skip_ws
                    [[ ${S:POS:1} == ':' ]] || fail 'invalid JSON object'
                    ((POS++))
                    parse_value
                    skip_ws
                    if [[ ${S:POS:1} == ',' ]]; then
                        ((POS++))
                        skip_ws
                    elif [[ ${S:POS:1} == '}' ]]; then
                        ((POS++))
                        break
                    else
                        fail 'invalid JSON object'
                    fi
                done
            fi
            VTYPE=object; VSTR=; VBOOL=
            ;;
        '[')
            ((POS++))
            skip_ws
            if [[ ${S:POS:1} == ']' ]]; then
                ((POS++))
            else
                while :; do
                    parse_value
                    skip_ws
                    if [[ ${S:POS:1} == ',' ]]; then
                        ((POS++))
                        skip_ws
                    elif [[ ${S:POS:1} == ']' ]]; then
                        ((POS++))
                        break
                    else
                        fail 'invalid JSON array'
                    fi
                done
            fi
            VTYPE=array; VSTR=; VBOOL=
            ;;
        t)
            [[ ${S:POS:4} == true ]] || fail 'invalid JSON value'
            ((POS+=4)); VTYPE=boolean; VSTR=; VBOOL=true
            ;;
        f)
            [[ ${S:POS:5} == false ]] || fail 'invalid JSON value'
            ((POS+=5)); VTYPE=boolean; VSTR=; VBOOL=false
            ;;
        n)
            [[ ${S:POS:4} == null ]] || fail 'invalid JSON value'
            ((POS+=4)); VTYPE=null; VSTR=; VBOOL=
            ;;
        '-'|[0-9])
            parse_number
            VTYPE=number; VSTR=; VBOOL=
            ;;
        *) fail 'invalid JSON value' ;;
    esac
}

parse_report() {
    local key id_seen=0 ok_seen=0 id_valid=0 ok_valid=0 ok_true=0 id_hex=
    POS=0
    LEN=${#S}
    skip_ws
    [[ ${S:POS:1} == '{' ]] || fail 'report is not a JSON object'
    ((POS++))
    skip_ws
    if [[ ${S:POS:1} != '}' ]]; then
        while :; do
            parse_string
            key=$STRHEX
            skip_ws
            [[ ${S:POS:1} == ':' ]] || fail 'invalid report object'
            ((POS++))
            parse_value
            if [[ $key == 000069000064 ]]; then
                id_seen=1
                if [[ $VTYPE == string && -n $VSTR ]]; then
                    id_valid=1
                    id_hex=$VSTR
                else
                    id_valid=0
                fi
            elif [[ $key == 00006f00006b ]]; then
                ok_seen=1
                if [[ $VTYPE == boolean ]]; then
                    ok_valid=1
                    if [[ $VBOOL == true ]]; then ok_true=1; else ok_true=0; fi
                else
                    ok_valid=0
                    ok_true=0
                fi
            fi
            skip_ws
            if [[ ${S:POS:1} == ',' ]]; then
                ((POS++))
                skip_ws
            elif [[ ${S:POS:1} == '}' ]]; then
                ((POS++))
                break
            else
                fail 'invalid report object'
            fi
        done
    else
        ((POS++))
    fi
    skip_ws
    (( POS == LEN )) || fail 'trailing data after report'
    (( id_seen && id_valid && ok_seen && ok_valid )) || fail 'report lacks valid id or ok field'
    REPORT_ID=$id_hex
    REPORT_OK=$ok_true
}

json_quote_from_hex() {
    local hex=$1 i cp high low esc out=''
    for ((i=0; i<${#hex}; i+=6)); do
        cp=$((16#${hex:i:6}))
        if (( cp <= 0xffff )); then
            printf -v esc '\\u%04x' "$cp"
            out+=$esc
        else
            cp=$((cp - 0x10000))
            high=$((0xd800 + (cp >> 10)))
            low=$((0xdc00 + (cp & 1023)))
            printf -v esc '\\u%04x\\u%04x' "$high" "$low"
            out+=$esc
        fi
    done
    printf -v QUOTED '"%s"' "$out"
}

(($# >= 1)) || fail 'usage: solution.sh ROOT [ARGS...]'
root=$1
[[ -n $root && -d $root ]] || fail 'invalid ROOT directory'
if [[ $root == / ]]; then rootdir=/; else rootdir=${root%/}; [[ -n $rootdir ]] || rootdir=/; fi
input_dir="$rootdir/in"
[[ -d $input_dir && -r $input_dir && -x $input_dir ]] || fail 'missing or unreadable input directory'
target="$rootdir/result.json"
if [[ -e $target || -L $target ]]; then
    [[ -f $target && ! -L $target ]] || fail 'result.json is not a regular file'
fi

shopt -s dotglob nullglob
files=("$input_dir"/*.json)
records=
for file in "${files[@]}"; do
    [[ -f $file ]] || continue
    [[ -r $file ]] || fail 'unreadable report'
    bytes=$(od -An -v -tu1 -- "$file")
    status=$?
    (( status == 0 )) || fail 'cannot read report'
    for byte in $bytes; do
        (( byte != 0 )) || fail 'NUL byte in report'
    done
    input=$(<"$file")
    status=$?
    (( status == 0 )) || fail 'cannot read report'
    S=$input
    parse_report
    if (( REPORT_OK )); then
        json_quote_from_hex "$REPORT_ID"
        records+="$REPORT_ID"$'\t'"$QUOTED"$'\n'
    fi
done

if [[ -n $records ]]; then
    sorted=$(printf '%s' "$records" | sort -t $'\t' -k1,1)
    status=$?
    (( status == 0 )) || fail 'could not sort report ids'
else
    sorted=
fi
result='['
separator=
while IFS= read -r record; do
    value=${record#*$'\t'}
    result+="$separator$value"
    separator=,
done <<< "$sorted"
result+=']'

# Publish only after every report has been validated.
tmp=$(mktemp "$rootdir/.result.json.XXXXXX")
status=$?
(( status == 0 )) || fail 'cannot create result file'
if ! printf '%s\n' "$result" > "$tmp"; then
    rm -f -- "$tmp"
    fail 'cannot write result file'
fi
if ! mv -f -- "$tmp" "$target"; then
    rm -f -- "$tmp"
    fail 'cannot publish result file'
fi
exit 0

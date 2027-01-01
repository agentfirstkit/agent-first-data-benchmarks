#!/bin/bash
# Extract active row names from one protocol-v1 JSONL invocation.
set -u
set -o pipefail

fail() { printf '%s\n' 'invalid input or I/O failure' >&2; exit 1; }

if (( $# < 1 )); then fail; fi
root=$1
[[ -n $root ]] || fail
feed=$root/feed.jsonl
out=$root/names.json
[[ -d $root && ! -L $root ]] || fail
[[ -f $feed && ! -L $feed ]] || fail
if [[ -e $out || -L $out ]]; then
    [[ -f $out && ! -L $out ]] || fail
fi

# Read as hex so Bash cannot silently discard NUL bytes.
raw=$(od -An -v -t x1 -- "$feed") || fail
hex=${raw//[[:space:]]/}
[[ -n $hex ]] || fail
[[ $hex =~ ^([[:xdigit:]]{2})+$ ]] || fail

# Parser state. Input strings are held as byte hex; decoded strings use
# six-hex-digit Unicode scalar values, so no shell variable needs to hold NUL.
BAD=0
DEPTH=0
P=0
LINE=
STRHEX=
KINDHEX=
KIND_SEEN=0
HAS_DATA=0
HAS_RESULT=0
HAS_ERROR=0
HAS_LOG=0
HAS_PROGRESS=0
RESULTS=0
ACTIVE_FOUND=0
ACTIVE_VALUE=0
NAME_FOUND=0
NAME_HEX=
DATA_ROWS_FOUND=0

# Associative keys are nonempty fixed-width scalar encodings.
declare -A NAMES=()

byte() { # byte at P in LINE, in decimal; 256 means end
    if (( P + 2 > ${#LINE} )); then BYTE=256; return; fi
    BYTE=$((16#${LINE:P:2}))
}
peek_byte() { byte; }
expect_byte() {
    byte
    if (( BYTE != $1 )); then BAD=1; return 1; fi
    P=$((P + 2))
}
skip_ws() {
    while :; do
        byte
        case $BYTE in
            32|9|10|13) P=$((P + 2));;
            *) return;;
        esac
    done
}
append_cp() {
    printf -v CPHEX '%06X' "$1"
    STRHEX+=$CPHEX
}
read_hex4() {
    local n d ch
    (( P + 8 <= ${#LINE} )) || { BAD=1; return 1; }
    U=0
    for ((n=0; n<4; n++)); do
        d=$((16#${LINE:P:2}))
        (( d == 48 || d == 49 || d == 50 || d == 51 || d == 52 || d == 53 || d == 54 || d == 55 || d == 56 || d == 57 || d == 65 || d == 66 || d == 67 || d == 68 || d == 69 || d == 70 || d == 97 || d == 98 || d == 99 || d == 100 || d == 101 || d == 102 )) || { BAD=1; return 1; }
        if (( d >= 48 && d <= 57 )); then ch=$((d - 48));
        elif (( d >= 65 && d <= 70 )); then ch=$((d - 55));
        else ch=$((d - 87)); fi
        U=$((U * 16 + ch)); P=$((P + 2))
    done
}
parse_string() {
    STRHEX=
    expect_byte 34 || return 1
    while :; do
        byte
        if (( BYTE == 256 )); then BAD=1; return 1; fi
        if (( BYTE == 34 )); then P=$((P + 2)); return 0; fi
        if (( BYTE == 92 )); then
            P=$((P + 2)); byte
            case $BYTE in
                34|47|92) append_cp "$BYTE"; P=$((P + 2));;
                98) append_cp 8; P=$((P + 2));;
                102) append_cp 12; P=$((P + 2));;
                110) append_cp 10; P=$((P + 2));;
                114) append_cp 13; P=$((P + 2));;
                116) append_cp 9; P=$((P + 2));;
                117)
                    P=$((P + 2)); read_hex4 || return 1
                    if (( U >= 0xD800 && U <= 0xDBFF )); then
                        high=$U
                        if [[ ${LINE:P:4} != 5c75 ]]; then BAD=1; return 1; fi
                        P=$((P + 4)); read_hex4 || return 1
                        (( U >= 0xDC00 && U <= 0xDFFF )) || { BAD=1; return 1; }
                        U=$((0x10000 + ((high - 0xD800) << 10) + (U - 0xDC00)))
                    elif (( U >= 0xDC00 && U <= 0xDFFF )); then
                        BAD=1; return 1
                    fi
                    append_cp "$U"
                    ;;
                *) BAD=1; return 1;;
            esac
            continue
        fi
        if (( BYTE < 32 )); then BAD=1; return 1; fi
        if (( BYTE < 128 )); then
            append_cp "$BYTE"; P=$((P + 2)); continue
        fi
        # Decode and validate exactly one raw UTF-8 scalar.
        b1=$BYTE; P=$((P + 2)); byte; b2=$BYTE
        if (( b1 >= 0xC2 && b1 <= 0xDF )); then
            (( b2 >= 0x80 && b2 <= 0xBF )) || { BAD=1; return 1; }
            P=$((P + 2)); append_cp "$(( ((b1 & 31) << 6) | (b2 & 63) ))"
        elif (( b1 >= 0xE0 && b1 <= 0xEF )); then
            (( b2 >= 0x80 && b2 <= 0xBF )) || { BAD=1; return 1; }
            if (( b1 == 0xE0 && b2 < 0xA0 || b1 == 0xED && b2 > 0x9F )); then BAD=1; return 1; fi
            P=$((P + 2)); byte; b3=$BYTE
            (( b3 >= 0x80 && b3 <= 0xBF )) || { BAD=1; return 1; }
            P=$((P + 2)); append_cp "$(( ((b1 & 15) << 12) | ((b2 & 63) << 6) | (b3 & 63) ))"
        elif (( b1 >= 0xF0 && b1 <= 0xF4 )); then
            (( b2 >= 0x80 && b2 <= 0xBF )) || { BAD=1; return 1; }
            if (( b1 == 0xF0 && b2 < 0x90 || b1 == 0xF4 && b2 > 0x8F )); then BAD=1; return 1; fi
            P=$((P + 2)); byte; b3=$BYTE
            (( b3 >= 0x80 && b3 <= 0xBF )) || { BAD=1; return 1; }
            P=$((P + 2)); byte; b4=$BYTE
            (( b4 >= 0x80 && b4 <= 0xBF )) || { BAD=1; return 1; }
            P=$((P + 2)); append_cp "$(( ((b1 & 7) << 18) | ((b2 & 63) << 12) | ((b3 & 63) << 6) | (b4 & 63) ))"
        else
            BAD=1; return 1
        fi
    done
}

parse_object() {
    local ctx=$1 key child first=1
    (( DEPTH < 512 )) || { BAD=1; return 1; }
    DEPTH=$((DEPTH + 1))
    expect_byte 123 || { DEPTH=$((DEPTH - 1)); return 1; }
    skip_ws; byte
    if (( BYTE == 125 )); then P=$((P + 2)); DEPTH=$((DEPTH - 1));
        if [[ $ctx == data_payload ]]; then BAD=1; return 1; fi
        if [[ $ctx == row ]]; then BAD=1; return 1; fi
        return 0
    fi
    while :; do
        (( first )) || { expect_byte 44 || { DEPTH=$((DEPTH - 1)); return 1; }; skip_ws; }
        parse_string || { DEPTH=$((DEPTH - 1)); return 1; }
        key=$STRHEX
        skip_ws; expect_byte 58 || { DEPTH=$((DEPTH - 1)); return 1; }; skip_ws
        child=generic
        case $ctx in
            root)
                case $key in
                    00006B00006900006E000064) child=kind_value;;
                    000064000061000074000061) child=data_payload; HAS_DATA=1;;
                    00007200006500007300007500006C000074) child=generic; HAS_RESULT=1;;
                    00006500007200007200006F000072) child=generic; HAS_ERROR=1;;
                    00006C00006F000067) child=generic; HAS_LOG=1;;
                    00007000007200006F000067000072000065000073000073) child=generic; HAS_PROGRESS=1;;
                esac
                ;;
            data_payload)
                if [[ $key == 00007200006F000077000073 ]]; then child=rows_array; DATA_ROWS_FOUND=1; fi
                ;;
            row)
                case $key in
                    000061000063000074000069000076000065) child=row_active; ACTIVE_FOUND=1;;
                    00006E00006100006D000065) child=row_name; NAME_FOUND=1;;
                esac
                ;;
        esac
        parse_value "$child" || { DEPTH=$((DEPTH - 1)); return 1; }
        skip_ws; byte
        if (( BYTE == 125 )); then P=$((P + 2)); break; fi
        (( BYTE == 44 )) || { BAD=1; DEPTH=$((DEPTH - 1)); return 1; }
        first=0
        skip_ws
    done
    DEPTH=$((DEPTH - 1))
    if [[ $ctx == data_payload && $DATA_ROWS_FOUND != 1 ]]; then BAD=1; return 1; fi
    if [[ $ctx == row ]]; then
        if (( ! ACTIVE_FOUND || ! NAME_FOUND )); then BAD=1; return 1; fi
        if (( ACTIVE_VALUE )) && [[ -n $NAME_HEX ]]; then NAMES["$NAME_HEX"]=1; fi
    fi
    return 0
}

parse_array() {
    local ctx=$1 first=1
    (( DEPTH < 512 )) || { BAD=1; return 1; }
    DEPTH=$((DEPTH + 1))
    expect_byte 91 || { DEPTH=$((DEPTH - 1)); return 1; }
    skip_ws; byte
    if (( BYTE == 93 )); then P=$((P + 2)); DEPTH=$((DEPTH - 1)); return 0; fi
    while :; do
        (( first )) || { expect_byte 44 || { DEPTH=$((DEPTH - 1)); return 1; }; skip_ws; }
        if [[ $ctx == rows_array ]]; then
            ACTIVE_FOUND=0; ACTIVE_VALUE=0; NAME_FOUND=0; NAME_HEX=
            parse_value row || { DEPTH=$((DEPTH - 1)); return 1; }
        else
            parse_value generic || { DEPTH=$((DEPTH - 1)); return 1; }
        fi
        skip_ws; byte
        if (( BYTE == 93 )); then P=$((P + 2)); break; fi
        (( BYTE == 44 )) || { BAD=1; DEPTH=$((DEPTH - 1)); return 1; }
        first=0; skip_ws
    done
    DEPTH=$((DEPTH - 1))
    return 0
}
parse_number() {
    local b
    byte
    if (( BYTE == 45 )); then P=$((P + 2)); byte; fi
    if (( BYTE == 48 )); then
        P=$((P + 2)); byte
        if (( BYTE >= 48 && BYTE <= 57 )); then BAD=1; return 1; fi
    elif (( BYTE >= 49 && BYTE <= 57 )); then
        while :; do byte; (( BYTE >= 48 && BYTE <= 57 )) || break; P=$((P + 2)); done
    else BAD=1; return 1
    fi
    byte
    if (( BYTE == 46 )); then
        P=$((P + 2)); byte
        (( BYTE >= 48 && BYTE <= 57 )) || { BAD=1; return 1; }
        while :; do byte; (( BYTE >= 48 && BYTE <= 57 )) || break; P=$((P + 2)); done
    fi
    byte
    if (( BYTE == 69 || BYTE == 101 )); then
        P=$((P + 2)); byte
        if (( BYTE == 43 || BYTE == 45 )); then P=$((P + 2)); byte; fi
        (( BYTE >= 48 && BYTE <= 57 )) || { BAD=1; return 1; }
        while :; do byte; (( BYTE >= 48 && BYTE <= 57 )) || break; P=$((P + 2)); done
    fi
}
parse_literal() {
    local word=$1 j c
    for ((j=0; j<${#word}; j++)); do
        c=$(printf '%d' "'${word:j:1}")
        byte
        (( BYTE == c )) || { BAD=1; return 1; }
        P=$((P + 2))
    done
}
parse_value() {
    local ctx=$1
    skip_ws; byte
    case $ctx in
        root) (( BYTE == 123 )) || { BAD=1; return 1; }; parse_object root;;
        kind_value)
            (( BYTE == 34 )) || { BAD=1; return 1; }
            parse_string || return 1; KINDHEX=$STRHEX; KIND_SEEN=1;;
        data_payload)
            (( BYTE == 123 )) || { BAD=1; return 1; }
            DATA_ROWS_FOUND=0; parse_object data_payload;;
        rows_array)
            (( BYTE == 91 )) || { BAD=1; return 1; }; parse_array rows_array;;
        row)
            (( BYTE == 123 )) || { BAD=1; return 1; }
            ACTIVE_FOUND=0; ACTIVE_VALUE=0; NAME_FOUND=0; NAME_HEX=
            parse_object row;;
        row_active)
            if (( BYTE == 116 )); then parse_literal true || return 1; ACTIVE_VALUE=1
            elif (( BYTE == 102 )); then parse_literal false || return 1; ACTIVE_VALUE=0
            else BAD=1; return 1; fi;;
        row_name)
            (( BYTE == 34 )) || { BAD=1; return 1; }
            parse_string || return 1; NAME_HEX=$STRHEX
            [[ -n $NAME_HEX ]] || { BAD=1; return 1; };;
        generic)
            case $BYTE in
                123) parse_object generic;;
                91) parse_array generic;;
                34) parse_string;;
                116) parse_literal true;;
                102) parse_literal false;;
                110) parse_literal null;;
                45|48|49|50|51|52|53|54|55|56|57) parse_number;;
                *) BAD=1; return 1;;
            esac;;
        *) BAD=1; return 1;;
    esac
}

process_line() {
    LINE=$1
    # CR is stripped only when it is the CR of a CRLF line ending.
    if (( ${2:-0} )) && [[ ${LINE: -2:2} == 0d ]]; then LINE=${LINE:0:${#LINE}-2}; fi
    [[ -n $LINE ]] || return 1
    P=0; DEPTH=0; BAD=0; KINDHEX=; KIND_SEEN=0
    HAS_DATA=0; HAS_RESULT=0; HAS_ERROR=0; HAS_LOG=0; HAS_PROGRESS=0
    DATA_ROWS_FOUND=0
    parse_value root || return 1
    skip_ws
    (( P == ${#LINE} && KIND_SEEN )) || return 1
    case $KINDHEX in
        000064000061000074000061)
            (( HAS_DATA == 1 )) || return 1;;
        00007200006500007300007500006C000074)
            (( HAS_RESULT == 1 )) || return 1
            RESULTS=$((RESULTS + 1));;
        00006500007200007200006F000072) return 1;;
        00006C00006F000067) (( HAS_LOG == 1 )) || return 1;;
        00007000007200006F000067000072000065000073000073) (( HAS_PROGRESS == 1 )) || return 1;;
        *) return 1;;
    esac
    return 0
}

# Split on LF while preserving empty records and the unterminated final record.
start=0
saw_lf=0
for ((i=0; i<${#hex}; i+=2)); do
    if [[ ${hex:i:2} == 0a ]]; then
        saw_lf=1
        line=${hex:start:i-start}
        process_line "$line" 1 || fail
        (( RESULTS <= 1 )) || fail
        start=$((i + 2))
        # A result must be the final record; even logs/progress after it trail.
        if (( RESULTS == 1 && start < ${#hex} )); then fail; fi
    fi
done
if (( start < ${#hex} )); then
    line=${hex:start}
    process_line "$line" 0 || fail
elif (( ! saw_lf )); then
    fail
fi
(( RESULTS == 1 )) || fail

# Render scalar-encoded keys as valid JSON strings, escaping all scalars.
rendered=()
keys=''
if (( ${#NAMES[@]} )); then
    keys=$(printf '%s\n' "${!NAMES[@]}" | LC_ALL=C sort) || fail
    while IFS= read -r k; do
        [[ -n $k ]] || continue
        q='"'
        for ((j=0; j<${#k}; j+=6)); do
            cp=$((16#${k:j:6}))
            if (( cp <= 0xFFFF )); then
                printf -v esc '\\u%04X' "$cp"
                q+=$esc
            else
                x=$((cp - 0x10000)); hi=$((0xD800 + (x >> 10))); lo=$((0xDC00 + (x & 1023)))
                printf -v esc '\\u%04X\\u%04X' "$hi" "$lo"
                q+=$esc
            fi
        done
        q+='"'
        rendered+=("$q")
    done <<< "$keys"
fi

# Create the replacement only after all input has validated.
tmp=$(mktemp -- "$root/.names.json.tmp.XXXXXXXXXX") || fail
cleanup() { if [[ -n ${tmp:-} ]]; then rm -f -- "$tmp"; fi; }
trap cleanup EXIT HUP INT TERM
{
    printf '[' || fail
    for ((i=0; i<${#rendered[@]}; i++)); do
        (( i == 0 )) || printf ',' || fail
        printf '%s' "${rendered[i]}" || fail
    done
    printf ']\n' || fail
} > "$tmp" || fail
mv -f -- "$tmp" "$out" || fail
tmp=
trap - EXIT HUP INT TERM
exit 0

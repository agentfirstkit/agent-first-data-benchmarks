LC_ALL=C
export LC_ALL

# ---- JSON parser (byte-oriented, recursive descent) ----

JSON=""
JLEN=0
NPOS=0
VTYPE=""
STR_START=0
STR_END=0
STR_DECODED=""
NUM_START=0
NUM_END=0
NUM_RAW=""
NEED_DECODE=1

STATE_VALUE=""
STATE_START=0
STATE_END=0

LOAD_LEFT=""
LOAD_RIGHT=""
LOAD_LIMIT=""

skip_ws() {
    local c
    while (( NPOS < JLEN )); do
        c=${JSON:NPOS:1}
        case "$c" in
            ' '|$'\t'|$'\n'|$'\r') NPOS=$((NPOS + 1)) ;;
            *) break ;;
        esac
    done
    return 0
}

append_decoded_ascii() {
    local cp=$1
    local ch
    printf -v ch "\\$(printf '%03o' "$cp")"
    APP_CH=$ch
}

parse_string() {
    local start=$NPOS
    local i c hex hex2 cp cp2 ch bv bv2 j need min1 max1
    local out=""

    if (( start >= JLEN )); then
        return 1
    fi
    if [[ ${JSON:start:1} != '"' ]]; then
        return 1
    fi
    i=$((start + 1))

    while (( i < JLEN )); do
        c=${JSON:i:1}
        if [[ "$c" == '"' ]]; then
            NPOS=$((i + 1))
            STR_START=$start
            STR_END=$((i + 1))
            STR_DECODED=$out
            return 0
        fi
        if [[ "$c" == '\' ]]; then
            i=$((i + 1))
            if (( i >= JLEN )); then
                return 1
            fi
            c=${JSON:i:1}
            case "$c" in
                '"')
                    if (( NEED_DECODE )); then out+='"'; fi
                    ;;
                '\')
                    if (( NEED_DECODE )); then out+='\'; fi
                    ;;
                '/')
                    if (( NEED_DECODE )); then out+='/'; fi
                    ;;
                b)
                    if (( NEED_DECODE )); then out+=$'\b'; fi
                    ;;
                f)
                    if (( NEED_DECODE )); then out+=$'\f'; fi
                    ;;
                n)
                    if (( NEED_DECODE )); then out+=$'\n'; fi
                    ;;
                r)
                    if (( NEED_DECODE )); then out+=$'\r'; fi
                    ;;
                t)
                    if (( NEED_DECODE )); then out+=$'\t'; fi
                    ;;
                u)
                    if (( i + 4 >= JLEN )); then
                        return 1
                    fi
                    hex=${JSON:i+1:4}
                    if [[ ! "$hex" =~ ^[0-9A-Fa-f]{4}$ ]]; then
                        return 1
                    fi
                    cp=$((16#$hex))
                    i=$((i + 4))
                    if (( cp >= 0xD800 && cp <= 0xDBFF )); then
                        if (( i + 6 >= JLEN )); then
                            return 1
                        fi
                        if [[ ${JSON:i+1:2} != '\u' ]]; then
                            return 1
                        fi
                        hex2=${JSON:i+3:4}
                        if [[ ! "$hex2" =~ ^[0-9A-Fa-f]{4}$ ]]; then
                            return 1
                        fi
                        cp2=$((16#$hex2))
                        if (( cp2 < 0xDC00 || cp2 > 0xDFFF )); then
                            return 1
                        fi
                        cp=$((0x10000 + (cp - 0xD800) * 1024 + (cp2 - 0xDC00)))
                        i=$((i + 6))
                    elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
                        return 1
                    fi
                    if (( NEED_DECODE )); then
                        if (( cp == 0 )); then
                            out+='#'
                        elif (( cp <= 0x7F )); then
                            append_decoded_ascii "$cp"
                            out+=$APP_CH
                        else
                            out+='#'
                        fi
                    fi
                    ;;
                *) return 1 ;;
            esac
            i=$((i + 1))
        else
            if [[ "$c" == [$'\x01'-$'\x1f'] ]]; then
                return 1
            fi
            if [[ "$c" < $'\x80' ]]; then
                if (( NEED_DECODE )); then out+=$c; fi
                i=$((i + 1))
            else
                printf -v bv "%d" "'$c"
                need=0
                min1=0x80
                max1=0xBF
                if (( bv >= 0xC2 && bv <= 0xDF )); then
                    need=1
                elif (( bv == 0xE0 )); then
                    need=2
                    min1=0xA0
                elif (( bv >= 0xE1 && bv <= 0xEC )); then
                    need=2
                elif (( bv == 0xED )); then
                    need=2
                    max1=0x9F
                elif (( bv >= 0xEE && bv <= 0xEF )); then
                    need=2
                elif (( bv == 0xF0 )); then
                    need=3
                    min1=0x90
                elif (( bv >= 0xF1 && bv <= 0xF3 )); then
                    need=3
                elif (( bv == 0xF4 )); then
                    need=3
                    max1=0x8F
                else
                    return 1
                fi
                if (( i + need >= JLEN )); then
                    return 1
                fi
                j=$((i + 1))
                c=${JSON:j:1}
                printf -v bv2 "%d" "'$c"
                if (( bv2 < min1 || bv2 > max1 )); then
                    return 1
                fi
                if (( need >= 2 )); then
                    j=$((i + 2))
                    c=${JSON:j:1}
                    printf -v bv2 "%d" "'$c"
                    if (( bv2 < 0x80 || bv2 > 0xBF )); then
                        return 1
                    fi
                fi
                if (( need >= 3 )); then
                    j=$((i + 3))
                    c=${JSON:j:1}
                    printf -v bv2 "%d" "'$c"
                    if (( bv2 < 0x80 || bv2 > 0xBF )); then
                        return 1
                    fi
                fi
                if (( NEED_DECODE )); then out+=${JSON:i:need+1}; fi
                i=$((i + need + 1))
            fi
        fi
    done
    return 1
}

parse_number() {
    local i=$NPOS
    local c

    if (( i >= JLEN )); then
        return 1
    fi
    c=${JSON:i:1}
    if [[ "$c" == '-' ]]; then
        i=$((i + 1))
        if (( i >= JLEN )); then
            return 1
        fi
        c=${JSON:i:1}
    fi

    if [[ "$c" == '0' ]]; then
        i=$((i + 1))
    elif [[ "$c" == [1-9] ]]; then
        i=$((i + 1))
        while (( i < JLEN )); do
            c=${JSON:i:1}
            if [[ "$c" == [0-9] ]]; then
                i=$((i + 1))
            else
                break
            fi
        done
    else
        return 1
    fi

    if (( i < JLEN )); then
        c=${JSON:i:1}
        if [[ "$c" == [0-9] ]]; then
            return 1
        fi
    fi

    if (( i < JLEN )) && [[ ${JSON:i:1} == '.' ]]; then
        i=$((i + 1))
        if (( i >= JLEN )); then
            return 1
        fi
        c=${JSON:i:1}
        if [[ "$c" != [0-9] ]]; then
            return 1
        fi
        while (( i < JLEN )); do
            c=${JSON:i:1}
            if [[ "$c" == [0-9] ]]; then
                i=$((i + 1))
            else
                break
            fi
        done
    fi

    if (( i < JLEN )) && [[ ${JSON:i:1} == [eE] ]]; then
        i=$((i + 1))
        if (( i >= JLEN )); then
            return 1
        fi
        c=${JSON:i:1}
        if [[ "$c" == '+' || "$c" == '-' ]]; then
            i=$((i + 1))
            if (( i >= JLEN )); then
                return 1
            fi
            c=${JSON:i:1}
        fi
        if [[ "$c" != [0-9] ]]; then
            return 1
        fi
        while (( i < JLEN )); do
            c=${JSON:i:1}
            if [[ "$c" == [0-9] ]]; then
                i=$((i + 1))
            else
                break
            fi
        done
    fi

    NUM_START=$NPOS
    NUM_END=$i
    NUM_RAW=${JSON:NPOS:i-NPOS}
    NPOS=$i
    VTYPE=number
    return 0
}

parse_array() {
    local c

    NPOS=$((NPOS + 1))
    skip_ws
    if (( NPOS < JLEN )) && [[ ${JSON:NPOS:1} == ']' ]]; then
        NPOS=$((NPOS + 1))
        VTYPE=array
        return 0
    fi
    while :; do
        if ! parse_value; then
            return 1
        fi
        skip_ws
        if (( NPOS >= JLEN )); then
            return 1
        fi
        c=${JSON:NPOS:1}
        if [[ "$c" == ',' ]]; then
            NPOS=$((NPOS + 1))
            continue
        elif [[ "$c" == ']' ]]; then
            NPOS=$((NPOS + 1))
            VTYPE=array
            return 0
        else
            return 1
        fi
    done
}

parse_object() {
    local c

    NPOS=$((NPOS + 1))
    skip_ws
    if (( NPOS < JLEN )) && [[ ${JSON:NPOS:1} == '}' ]]; then
        NPOS=$((NPOS + 1))
        VTYPE=object
        return 0
    fi
    while :; do
        skip_ws
        if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != '"' ]]; then
            return 1
        fi
        if ! parse_string; then
            return 1
        fi
        skip_ws
        if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != ':' ]]; then
            return 1
        fi
        NPOS=$((NPOS + 1))
        if ! parse_value; then
            return 1
        fi
        skip_ws
        if (( NPOS >= JLEN )); then
            return 1
        fi
        c=${JSON:NPOS:1}
        if [[ "$c" == ',' ]]; then
            NPOS=$((NPOS + 1))
            continue
        elif [[ "$c" == '}' ]]; then
            NPOS=$((NPOS + 1))
            VTYPE=object
            return 0
        else
            return 1
        fi
    done
}

parse_value() {
    local c

    NEED_DECODE=0
    skip_ws
    if (( NPOS >= JLEN )); then
        return 1
    fi
    c=${JSON:NPOS:1}
    case "$c" in
        '"')
            if ! parse_string; then
                return 1
            fi
            VTYPE=string
            return 0
            ;;
        '{')
            parse_object
            return $?
            ;;
        '[')
            parse_array
            return $?
            ;;
        't')
            if [[ ${JSON:NPOS:4} != 'true' ]]; then
                return 1
            fi
            NPOS=$((NPOS + 4))
            VTYPE=boolean
            return 0
            ;;
        'f')
            if [[ ${JSON:NPOS:5} != 'false' ]]; then
                return 1
            fi
            NPOS=$((NPOS + 5))
            VTYPE=boolean
            return 0
            ;;
        'n')
            if [[ ${JSON:NPOS:4} != 'null' ]]; then
                return 1
            fi
            NPOS=$((NPOS + 4))
            VTYPE=null
            return 0
            ;;
        '-'|[0-9])
            parse_number
            return $?
            ;;
        *)
            return 1
            ;;
    esac
}

parse_queue() {
    local c key
    local have_state=0

    skip_ws
    if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != '{' ]]; then
        return 1
    fi
    NPOS=$((NPOS + 1))

    while :; do
        skip_ws
        if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != '"' ]]; then
            return 1
        fi
        NEED_DECODE=1
        if ! parse_string; then
            return 1
        fi
        key=$STR_DECODED
        skip_ws
        if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != ':' ]]; then
            return 1
        fi
        NPOS=$((NPOS + 1))

        if [[ "$key" == 'state' ]]; then
            if (( have_state != 0 )); then
                return 1
            fi
            skip_ws
            if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != '"' ]]; then
                return 1
            fi
            NEED_DECODE=1
            if ! parse_string; then
                return 1
            fi
            STATE_VALUE=$STR_DECODED
            STATE_START=$STR_START
            STATE_END=$STR_END
            have_state=1
        else
            if ! parse_value; then
                return 1
            fi
        fi

        skip_ws
        if (( NPOS >= JLEN )); then
            return 1
        fi
        c=${JSON:NPOS:1}
        if [[ "$c" == ',' ]]; then
            NPOS=$((NPOS + 1))
            continue
        elif [[ "$c" == '}' ]]; then
            NPOS=$((NPOS + 1))
            break
        else
            return 1
        fi
    done

    skip_ws
    if (( NPOS != JLEN )); then
        return 1
    fi
    if (( have_state != 1 )); then
        return 1
    fi
    return 0
}

parse_loads() {
    local c key raw
    local have_left=0 have_right=0 have_limit=0

    skip_ws
    if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != '{' ]]; then
        return 1
    fi
    NPOS=$((NPOS + 1))

    while :; do
        skip_ws
        if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != '"' ]]; then
            return 1
        fi
        NEED_DECODE=1
        if ! parse_string; then
            return 1
        fi
        key=$STR_DECODED
        skip_ws
        if (( NPOS >= JLEN )) || [[ ${JSON:NPOS:1} != ':' ]]; then
            return 1
        fi
        NPOS=$((NPOS + 1))

        case "$key" in
            left)
                if (( have_left != 0 )); then
                    return 1
                fi
                skip_ws
                if (( NPOS >= JLEN )); then
                    return 1
                fi
                c=${JSON:NPOS:1}
                if [[ "$c" != '-' && "$c" != [0-9] ]]; then
                    return 1
                fi
                if ! parse_number; then
                    return 1
                fi
                raw=$NUM_RAW
                if [[ ! "$raw" =~ ^(0|[1-9][0-9]{0,3})$ ]]; then
                    return 1
                fi
                LOAD_LEFT=$raw
                have_left=1
                ;;
            right)
                if (( have_right != 0 )); then
                    return 1
                fi
                skip_ws
                if (( NPOS >= JLEN )); then
                    return 1
                fi
                c=${JSON:NPOS:1}
                if [[ "$c" != '-' && "$c" != [0-9] ]]; then
                    return 1
                fi
                if ! parse_number; then
                    return 1
                fi
                raw=$NUM_RAW
                if [[ ! "$raw" =~ ^(0|[1-9][0-9]{0,3})$ ]]; then
                    return 1
                fi
                LOAD_RIGHT=$raw
                have_right=1
                ;;
            limit)
                if (( have_limit != 0 )); then
                    return 1
                fi
                skip_ws
                if (( NPOS >= JLEN )); then
                    return 1
                fi
                c=${JSON:NPOS:1}
                if [[ "$c" != '-' && "$c" != [0-9] ]]; then
                    return 1
                fi
                if ! parse_number; then
                    return 1
                fi
                raw=$NUM_RAW
                if [[ ! "$raw" =~ ^(0|[1-9][0-9]{0,3})$ ]]; then
                    return 1
                fi
                LOAD_LIMIT=$raw
                have_limit=1
                ;;
            *)
                if ! parse_value; then
                    return 1
                fi
                ;;
        esac

        skip_ws
        if (( NPOS >= JLEN )); then
            return 1
        fi
        c=${JSON:NPOS:1}
        if [[ "$c" == ',' ]]; then
            NPOS=$((NPOS + 1))
            continue
        elif [[ "$c" == '}' ]]; then
            NPOS=$((NPOS + 1))
            break
        else
            return 1
        fi
    done

    skip_ws
    if (( NPOS != JLEN )); then
        return 1
    fi
    if (( have_left != 1 || have_right != 1 || have_limit != 1 )); then
        return 1
    fi
    return 0
}

# ---- main ----

if (( $# < 1 )); then
    exit 1
fi

ROOT=$1
if [[ -z "$ROOT" ]]; then
    exit 1
fi
if [[ ! -d "$ROOT" ]]; then
    exit 1
fi

QUEUE_PATH="$ROOT/queue.json"
LOADS_PATH="$ROOT/loads.json"

if [[ ! -f "$QUEUE_PATH" || ! -r "$QUEUE_PATH" ]]; then
    exit 1
fi

QUEUE_CONTENT=""
IFS= read -r -d '' QUEUE_CONTENT < "$QUEUE_PATH"
read_status=$?
if (( read_status == 0 )); then
    exit 1
fi
if (( read_status != 1 )); then
    exit 1
fi

JSON=$QUEUE_CONTENT
JLEN=${#JSON}
NPOS=0
STATE_VALUE=""
STATE_START=0
STATE_END=0

if ! parse_queue; then
    exit 1
fi

old_state=$STATE_VALUE
case "$old_state" in
    closed)
        exit 0
        ;;
    open|full)
        ;;
    *)
        exit 1
        ;;
esac

if [[ ! -f "$LOADS_PATH" || ! -r "$LOADS_PATH" ]]; then
    exit 1
fi

LOADS_CONTENT=""
IFS= read -r -d '' LOADS_CONTENT < "$LOADS_PATH"
read_status=$?
if (( read_status == 0 )); then
    exit 1
fi
if (( read_status != 1 )); then
    exit 1
fi

JSON=$LOADS_CONTENT
JLEN=${#JSON}
NPOS=0
LOAD_LEFT=""
LOAD_RIGHT=""
LOAD_LIMIT=""

if ! parse_loads; then
    exit 1
fi

if (( 10#$LOAD_LEFT + 10#$LOAD_RIGHT >= 10#$LOAD_LIMIT )); then
    new_state=full
else
    new_state=open
fi

prefix=${QUEUE_CONTENT:0:STATE_START}
suffix=${QUEUE_CONTENT:STATE_END}
NEW_QUEUE="${prefix}\"${new_state}\"${suffix}"

if [[ "$NEW_QUEUE" == "$QUEUE_CONTENT" ]]; then
    exit 0
fi

tmp=""
cleanup() {
    if [[ -n "$tmp" ]]; then
        rm -f -- "$tmp" 2>/dev/null
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp -- "$ROOT/.queue.json.XXXXXX") || exit 1
if ! printf '%s' "$NEW_QUEUE" > "$tmp"; then
    exit 1
fi
chmod --reference="$QUEUE_PATH" "$tmp" 2>/dev/null || :
if ! mv -- "$tmp" "$QUEUE_PATH"; then
    exit 1
fi
tmp=""
exit 0

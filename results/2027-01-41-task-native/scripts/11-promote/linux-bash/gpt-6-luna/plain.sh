#!/bin/bash
# Validate and activate ROOT/ticket.json without external JSON dependencies.

set -u
LC_ALL=C
export LC_ALL

fail() { exit 1; }

if (( $# < 1 )); then fail; fi
ROOT=$1
if [[ $ROOT != /* ]]; then ROOT=./$ROOT; fi
[[ -d $ROOT && ! -L $ROOT ]] || fail
FILE=$ROOT/ticket.json
[[ -f $FILE && ! -L $FILE && -r $FILE ]] || fail

# Check UTF-8 before loading the bytes into a Bash variable.
if ! iconv -f UTF-8 -t UTF-8 "$FILE" >/dev/null 2>&1; then fail; fi
# read's NUL delimiter lets us reject byte NULs, which Bash variables cannot hold.
if IFS= read -r -d '' DATA < "$FILE"; then fail; fi

N=${#DATA}
P=0

skip_ws() {
    while (( P < N )); do
        case ${DATA:P:1} in
            ' '|$'\t'|$'\r'|$'\n') ((P+=1)) ;;
            *) break ;;
        esac
    done
}

# Parses a JSON string at P. Sets S_DEC/S_OTHER and advances P.
parse_string() {
    [[ ${DATA:P:1} == '"' ]] || return 1
    ((P+=1))
    S_DEC=
    S_OTHER=0
    while (( P < N )); do
        c=${DATA:P:1}
        if [[ $c == '"' ]]; then
            ((P+=1))
            return 0
        fi
        if [[ $c == \\ ]]; then
            ((P+=1))
            (( P < N )) || return 1
            c=${DATA:P:1}
            case $c in
                '"') S_DEC+='"'; ((P+=1)) ;;
                \\) S_DEC+='\'; ((P+=1)) ;;
                /) S_DEC+='/'; ((P+=1)) ;;
                b|f|n|r|t) S_OTHER=1; ((P+=1)) ;;
                u)
                    ((P+=1))
                    hex=${DATA:P:4}
                    [[ ${#hex} == 4 && $hex =~ ^[0-9A-Fa-f]{4}$ ]] || return 1
                    cp=$((16#$hex))
                    ((P+=4))
                    if (( cp >= 0xD800 && cp <= 0xDBFF )); then
                        [[ ${DATA:P:2} == '\u' ]] || return 1
                        lowhex=${DATA:P+2:4}
                        [[ ${#lowhex} == 4 && $lowhex =~ ^[0-9A-Fa-f]{4}$ ]] || return 1
                        low=$((16#$lowhex))
                        (( low >= 0xDC00 && low <= 0xDFFF )) || return 1
                        ((P+=6))
                        S_OTHER=1
                    elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
                        return 1
                    elif (( cp == 0 )); then
                        S_OTHER=1
                    elif (( cp < 0x80 )); then
                        printf -v hh '%02x' "$cp"
                        printf -v ch '%b' "\\x$hh"
                        S_DEC+=$ch
                    else
                        S_OTHER=1
                    fi
                    ;;
                *) return 1 ;;
            esac
        else
            printf -v ord '%d' "'$c"
            (( ord >= 32 )) || return 1
            if (( ord < 128 )); then
                S_DEC+=$c
            else
                S_OTHER=1
            fi
            ((P+=1))
        fi
    done
    return 1
}

parse_object() {
    [[ ${DATA:P:1} == '{' ]] || return 1
    ((P+=1))
    skip_ws
    if [[ ${DATA:P:1} == '}' ]]; then ((P+=1)); return 0; fi
    while :; do
        parse_string || return 1
        [[ ${S_OTHER} == 0 ]] || :
        skip_ws
        [[ ${DATA:P:1} == ':' ]] || return 1
        ((P+=1))
        parse_value || return 1
        skip_ws
        case ${DATA:P:1} in
            ',') ((P+=1)); skip_ws ;;
            '}') ((P+=1)); return 0 ;;
            *) return 1 ;;
        esac
    done
}

parse_array() {
    [[ ${DATA:P:1} == '[' ]] || return 1
    ((P+=1))
    skip_ws
    local count=0
    if [[ ${DATA:P:1} == ']' ]]; then A_COUNT=0; ((P+=1)); return 0; fi
    while :; do
        parse_value || return 1
        ((count+=1))
        skip_ws
        case ${DATA:P:1} in
            ',') ((P+=1)); skip_ws ;;
            ']') A_COUNT=$count; ((P+=1)); return 0 ;;
            *) return 1 ;;
        esac
    done
}

parse_value() {
    skip_ws
    VSTART=$P
    (( P < N )) || return 1
    case ${DATA:P:1} in
        '"')
            parse_string || return 1
            VT=string; VSTR=$S_DEC; VOTHER=$S_OTHER; VARRCOUNT=0
            ;;
        '{')
            parse_object || return 1
            VT=object; VSTR=; VOTHER=0; VARRCOUNT=0
            ;;
        '[')
            parse_array || return 1
            VT=array; VSTR=; VOTHER=0; VARRCOUNT=$A_COUNT
            ;;
        t)
            [[ ${DATA:P:4} == true ]] || return 1
            ((P+=4)); VT=true; VSTR=; VOTHER=0; VARRCOUNT=0
            ;;
        f)
            [[ ${DATA:P:5} == false ]] || return 1
            ((P+=5)); VT=false; VSTR=; VOTHER=0; VARRCOUNT=0
            ;;
        n)
            [[ ${DATA:P:4} == null ]] || return 1
            ((P+=4)); VT=null; VSTR=; VOTHER=0; VARRCOUNT=0
            ;;
        -|[0-9])
            rest=${DATA:P}
            [[ $rest =~ ^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)? ]] || return 1
            token=${BASH_REMATCH[0]}
            ((P+=${#token})); VT=number; VSTR=; VOTHER=0; VARRCOUNT=0
            ;;
        *) return 1 ;;
    esac
    VEND=$P
    return 0
}

# Root must be an object; retain each member's exact key/prefix/value bytes.
skip_ws
[[ ${DATA:P:1} == '{' ]] || fail
((P+=1))
skip_ws
M_START=(); M_PREFIX=(); M_END=(); M_VSTART=(); M_VEND=(); M_KEY=(); M_TYPE=(); M_STR=(); M_OTHER=(); M_ACOUNT=()
idx=0
if [[ ${DATA:P:1} != '}' ]]; then
    while :; do
        ks=$P
        parse_string || fail
        key=$S_DEC; keyother=$S_OTHER; ke=$P
        skip_ws
        [[ ${DATA:P:1} == ':' ]] || fail
        ((P+=1))
        skip_ws
        vs=$P
        parse_value || fail
        ve=$VEND; typ=$VT; str=$VSTR; other=$VOTHER; acount=$VARRCOUNT
        M_START[idx]=$ks
        M_PREFIX[idx]=${DATA:ks:vs-ks}
        M_END[idx]=$ve
        M_VSTART[idx]=$vs
        M_VEND[idx]=$ve
        if (( keyother )); then M_KEY[idx]=''; else M_KEY[idx]=$key; fi
        M_TYPE[idx]=$typ; M_STR[idx]=$str; M_OTHER[idx]=$other; M_ACOUNT[idx]=$acount
        ((idx+=1))
        skip_ws
        case ${DATA:P:1} in
            ',') ((P+=1)); skip_ws ;;
            '}') ((P+=1)); break ;;
            *) fail ;;
        esac
    done
else
    ((P+=1))
fi
skip_ws
(( P == N )) || fail

approved=-1; state=-1; history=-1; draft=-1
for ((i=0; i<idx; i++)); do
    case ${M_KEY[i]} in
        approved) (( approved == -1 )) || fail; approved=$i ;;
        state) (( state == -1 )) || fail; state=$i ;;
        history) (( history == -1 )) || fail; history=$i ;;
        draft) (( draft == -1 )) || fail; draft=$i ;;
    esac
done
(( approved >= 0 && state >= 0 && history >= 0 )) || fail
[[ ${M_TYPE[approved]} == true ]] || fail
[[ ${M_TYPE[state]} == string && ${M_OTHER[state]} == 0 && ${M_STR[state]} == ready ]] || fail
[[ ${M_TYPE[history]} == array ]] || fail

# Rebuild only the top-level object, replacing state and appending to history.
hidx=$history
hopen=${M_VSTART[hidx]}
hclose=$(( ${M_VEND[hidx]} - 1 ))
inner_start=$((hopen+1))
inner_len=$((hclose-inner_start))
trail=0
while (( trail < inner_len )); do
    pos=$((hclose-trail-1))
    case ${DATA:pos:1} in
        ' '|$'\t'|$'\r'|$'\n') ((trail+=1)) ;;
        *) break ;;
    esac
done
prefix_len=$((inner_len-trail))
hprefix=${DATA:inner_start:prefix_len}
hsuffix=${DATA:hclose-trail:trail}
hnew='['$hprefix
if (( ${M_ACOUNT[hidx]} > 0 )); then hnew+=,; fi
hnew+='"active"'$hsuffix']'

OUT='{'
first=1
for ((i=0; i<idx; i++)); do
    (( i == draft )) && continue
    if (( first )); then first=0; else OUT+=,; fi
    if (( i == state )); then
        OUT+=${M_PREFIX[i]}'"active"'
    elif (( i == history )); then
        OUT+=${M_PREFIX[i]}$hnew
    else
        st=${M_START[i]}; en=${M_END[i]}
        OUT+=${DATA:st:en-st}
    fi
done
OUT+='}'

TMP=
cleanup() {
    if [[ -n ${TMP:-} ]]; then
        if ! rm -f -- "$TMP"; then :; fi
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if ! TMP=$(mktemp "$ROOT/.ticket.json.XXXXXXXX"); then fail; fi
if ! printf '%s' "$OUT" > "$TMP"; then fail; fi
if ! chmod --reference="$FILE" "$TMP"; then fail; fi
if ! mv -f -- "$TMP" "$FILE"; then fail; fi
TMP=
exit 0

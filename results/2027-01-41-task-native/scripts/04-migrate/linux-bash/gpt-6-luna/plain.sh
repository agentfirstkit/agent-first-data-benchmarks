#!/bin/bash
set -o pipefail

if (( $# < 1 )); then printf '%s\n' 'usage: solution.sh ROOT [ARGS...]' >&2; exit 1; fi
root=$1
if [[ ! -d $root || -L $root ]] || ! cd -- "$root"; then printf '%s\n' 'invalid ROOT' >&2; exit 1; fi
if [[ ! -d docs || -L docs || ! -f config.json || -L config.json || ! -f 'docs/quick start.md' || -L 'docs/quick start.md' ]]; then
    printf '%s\n' 'missing or invalid input' >&2; exit 1
fi
if ! iconv -f UTF-8 -t UTF-8 < config.json > /dev/null || ! iconv -f UTF-8 -t UTF-8 < 'docs/quick start.md' > /dev/null; then
    printf '%s\n' 'invalid UTF-8' >&2; exit 1
fi

JHEX=$(od -An -v -tx1 -- config.json | tr -d ' \n')
status=$?
if (( status != 0 )); then printf '%s\n' 'cannot read config.json' >&2; exit 1; fi
JPOS=0; JLEN=${#JHEX}; JSTR=''; MODE_OK=0
MODE_KEY='6d6f6465'; MODE_VALUE='6c6f63616c'

ws() {
    while (( JPOS + 1 < JLEN )); do
        case ${JHEX:JPOS:2} in
            20|09|0a|0d) JPOS=$((JPOS + 2));;
            *) break;;
        esac
    done
}
read_u16() {
    local i=0 pair v
    U16=0
    while (( i < 8 )); do
        pair=${JHEX:JPOS+i:2}
        case $pair in
            3[0-9]) v=$((16#${pair:1:1}));;
            4[1-6]) v=$((16#${pair:1:1} + 9));;
            6[1-6]) v=$((16#${pair:1:1} + 9));;
            *) return 1;;
        esac
        U16=$((U16 * 16 + v)); i=$((i + 2))
    done
    JPOS=$((JPOS + 8))
}
append_cp() {
    local x
    if (( cp < 128 )); then printf -v x '%02x' "$cp"; out+=$x
    elif (( cp < 2048 )); then
        printf -v x '%02x%02x' "$((192 | cp >> 6))" "$((128 | cp & 63))"; out+=$x
    elif (( cp < 65536 )); then
        printf -v x '%02x%02x%02x' "$((224 | cp >> 12))" "$((128 | (cp >> 6) & 63))" "$((128 | cp & 63))"; out+=$x
    else
        printf -v x '%02x%02x%02x%02x' "$((240 | cp >> 18))" "$((128 | (cp >> 12) & 63))" "$((128 | (cp >> 6) & 63))" "$((128 | cp & 63))"; out+=$x
    fi
}
jstring() {
    local b n cp h h2 b2 b3 b4 out='' x
    [[ ${JHEX:JPOS:2} == 22 ]] || return 1
    JPOS=$((JPOS + 2))
    while (( JPOS < JLEN )); do
        b=${JHEX:JPOS:2}; n=$((16#$b))
        if (( n == 34 )); then JPOS=$((JPOS + 2)); JSTR=$out; return 0; fi
        if (( n == 92 )); then
            JPOS=$((JPOS + 2)); (( JPOS < JLEN )) || return 1
            b=${JHEX:JPOS:2}; JPOS=$((JPOS + 2))
            case $b in
                22) cp=34;; 5c) cp=92;; 2f) cp=47;; 62) cp=8;; 66) cp=12;;
                6e) cp=10;; 72) cp=13;; 74) cp=9;;
                75)
                    read_u16 || return 1; cp=$U16
                    if (( cp >= 0xD800 && cp <= 0xDBFF )); then
                        [[ ${JHEX:JPOS:4} == 5c75 ]] || return 1
                        JPOS=$((JPOS + 4)); read_u16 || return 1
                        n=$U16; (( n >= 0xDC00 && n <= 0xDFFF )) || return 1
                        cp=$((0x10000 + ((cp - 0xD800) << 10) + n - 0xDC00))
                    elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then return 1
                    fi
                    ;;
                *) return 1;;
            esac
            append_cp
        else
            (( n >= 32 )) || return 1
            if (( n < 128 )); then cp=$n; JPOS=$((JPOS + 2)); append_cp
            elif (( n >= 194 && n <= 223 )); then
                b2=${JHEX:JPOS+2:2}; cp=$(((n & 31) << 6 | (16#$b2 & 63))); out+=${JHEX:JPOS:4}; JPOS=$((JPOS + 4))
            elif (( n >= 224 && n <= 239 )); then
                b2=${JHEX:JPOS+2:2}; b3=${JHEX:JPOS+4:2}; cp=$(((n & 15) << 12 | (16#$b2 & 63) << 6 | (16#$b3 & 63))); out+=${JHEX:JPOS:6}; JPOS=$((JPOS + 6))
            elif (( n >= 240 && n <= 244 )); then
                b2=${JHEX:JPOS+2:2}; b3=${JHEX:JPOS+4:2}; b4=${JHEX:JPOS+6:2}; cp=$(((n & 7) << 18 | (16#$b2 & 63) << 12 | (16#$b3 & 63) << 6 | (16#$b4 & 63))); out+=${JHEX:JPOS:8}; JPOS=$((JPOS + 8))
            else return 1
            fi
        fi
    done
    return 1
}
digit() { [[ $1 =~ ^[0-9a-fA-F]{2}$ ]] && (( 16#$1 >= 48 && 16#$1 <= 57 )); }
number() {
    local b
    [[ ${JHEX:JPOS:2} == 2d ]] && JPOS=$((JPOS + 2))
    b=${JHEX:JPOS:2}; (( JPOS < JLEN )) || return 1
    if [[ $b == 30 ]]; then
        JPOS=$((JPOS + 2)); b=${JHEX:JPOS:2}; digit "$b" && return 1
        :
    elif [[ $b =~ ^[0-9a-fA-F]{2}$ ]] && (( 16#$b >= 49 && 16#$b <= 57 )); then
        while :; do b=${JHEX:JPOS:2}; digit "$b" || break; JPOS=$((JPOS + 2)); done
    else return 1
    fi
    if [[ ${JHEX:JPOS:2} == 2e ]]; then
        JPOS=$((JPOS + 2)); b=${JHEX:JPOS:2}; digit "$b" || return 1
        while :; do b=${JHEX:JPOS:2}; digit "$b" || break; JPOS=$((JPOS + 2)); done
    fi
    b=${JHEX:JPOS:2}
    if [[ $b == 65 || $b == 45 ]]; then
        JPOS=$((JPOS + 2)); b=${JHEX:JPOS:2}
        if [[ $b == 2b || $b == 2d ]]; then JPOS=$((JPOS + 2)); b=${JHEX:JPOS:2}; fi
        digit "$b" || return 1
        while :; do b=${JHEX:JPOS:2}; digit "$b" || break; JPOS=$((JPOS + 2)); done
    fi
}
value() {
    local b
    ws; (( JPOS < JLEN )) || return 1; b=${JHEX:JPOS:2}
    case $b in
        22) jstring || return 1;;
        7b) object 0 || return 1;;
        5b)
            JPOS=$((JPOS + 2)); ws
            if [[ ${JHEX:JPOS:2} == 5d ]]; then JPOS=$((JPOS + 2)); return 0; fi
            while :; do value || return 1; ws; b=${JHEX:JPOS:2};
                [[ $b == 5d ]] && { JPOS=$((JPOS + 2)); return 0; }
                [[ $b == 2c ]] || return 1; JPOS=$((JPOS + 2));
            done;;
        74) [[ ${JHEX:JPOS:8} == 74727565 ]] || return 1; JPOS=$((JPOS + 8));;
        66) [[ ${JHEX:JPOS:10} == 66616c7365 ]] || return 1; JPOS=$((JPOS + 10));;
        6e) [[ ${JHEX:JPOS:8} == 6e756c6c ]] || return 1; JPOS=$((JPOS + 8));;
        *) number || return 1;;
    esac
}
object() {
    local top=$1 b key slot
    local -A seen=()
    JPOS=$((JPOS + 2)); ws
    if [[ ${JHEX:JPOS:2} == 7d ]]; then JPOS=$((JPOS + 2)); return 0; fi
    while :; do
        jstring || return 1; key=$JSTR; slot="k$key"
        [[ ! ${seen[$slot]+x} ]] || return 1; seen[$slot]=1
        ws; [[ ${JHEX:JPOS:2} == 3a ]] || return 1; JPOS=$((JPOS + 2)); ws
        if (( top )) && [[ $key == "$MODE_KEY" ]] && [[ ${JHEX:JPOS:2} == 22 ]]; then
            jstring || return 1
            [[ $JSTR == "$MODE_VALUE" ]] && MODE_OK=1
        else value || return 1
        fi
        ws; b=${JHEX:JPOS:2}
        [[ $b == 7d ]] && { JPOS=$((JPOS + 2)); return 0; }
        [[ $b == 2c ]] || return 1; JPOS=$((JPOS + 2)); ws
        [[ ${JHEX:JPOS:2} == 22 ]] || return 1
    done
}
ws
if [[ ${JHEX:JPOS:2} == 7b ]]; then object 1; else value; fi
if (( $? != 0 )); then printf '%s\n' 'malformed JSON' >&2; exit 1; fi
ws
if (( JPOS != JLEN || ! MODE_OK )); then printf '%s\n' 'config.json must have top-level string mode "local"' >&2; exit 1; fi

DHEX=$(od -An -v -tx1 -- 'docs/quick start.md' | tr -d ' \n')
status=$?
if (( status != 0 )); then printf '%s\n' 'cannot read document' >&2; exit 1; fi
needle='2d2d636f6c6f723d6175746f'; replacement='2d2d636f6c6f723d616c77617973'
count=0; found=-1; i=0
while (( i + ${#needle} <= ${#DHEX} )); do
    if [[ ${DHEX:i:${#needle}} == "$needle" ]]; then count=$((count + 1)); found=$i; fi
    i=$((i + 2))
done
if (( count != 1 )); then printf '%s\n' 'expected exactly one unmigrated example' >&2; exit 1; fi
NEWHEX=${DHEX:0:found}${replacement}${DHEX:found+${#needle}}

tmp=''
cleanup() { if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi; }
trap cleanup EXIT
tmp=$(mktemp -- '.quickstart.XXXXXX') || { printf '%s\n' 'cannot create temporary file' >&2; exit 1; }
cp -p -- 'docs/quick start.md' "$tmp" || { printf '%s\n' 'cannot stage document' >&2; exit 1; }
{
    i=0
    while (( i < ${#NEWHEX} )); do
        printf '%b' "\\x${NEWHEX:i:2}" || exit 1
        i=$((i + 2))
    done
} > "$tmp" || { printf '%s\n' 'cannot write staged document' >&2; exit 1; }
mv -f -- "$tmp" 'docs/quick start.md' || { printf '%s\n' 'cannot replace document' >&2; exit 1; }
tmp=''
exit 0

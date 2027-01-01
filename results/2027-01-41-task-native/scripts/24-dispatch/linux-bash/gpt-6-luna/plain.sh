#!/bin/bash

LC_ALL=C
export LC_ALL
set -f

fail() {
    printf '%s\n' 'invalid input or operation failed' >&2
    exit 1
}

# JSON parser state: S is the input byte string, P the byte offset, LEN its size.
# Decoded strings are represented as concatenated six-digit Unicode scalar values.
S=
P=0
LEN=0
STR=
BOOL=

ascii_seq() {
    local text=$1 i c n h
    ENC=
    for ((i=0; i<${#text}; i++)); do
        c=${text:i:1}
        printf -v n '%d' "'$c"
        printf -v h '%06x' "$n"
        ENC+=$h
    done
}

ascii_seq 'members'; K_MEMBERS=$ENC
ascii_seq 'enabled'; K_ENABLED=$ENC
ascii_seq 'primary'; K_PRIMARY=$ENC
ascii_seq 'name'; K_NAME=$ENC
ascii_seq 'kind'; K_KIND=$ENC
ascii_seq 'log'; K_LOG=$ENC
ascii_seq 'progress'; K_PROGRESS=$ENC
ascii_seq 'result'; K_RESULT=$ENC
ascii_seq 'ready'; K_READY=$ENC
ascii_seq 'result'; V_RESULT=$ENC
ascii_seq 'log'; V_LOG=$ENC
ascii_seq 'progress'; V_PROGRESS=$ENC

skip_ws() {
    local c
    while ((P < LEN)); do
        c=${S:P:1}
        case $c in
            ' '|$'\t'|$'\r'|$'\n') ((P++)) ;;
            *) break ;;
        esac
    done
}

append_cp() {
    local h
    printf -v h '%06x' "$1"
    STR+=$h
}

hex4_value() {
    local text=$1 i c n value=0
    for ((i=0; i<4; i++)); do
        c=${text:i:1}
        case $c in
            [0-9a-fA-F]) ;;
            *) return 1 ;;
        esac
        n=$((16#$c))
        value=$((value * 16 + n))
    done
    HEX_VALUE=$value
}

parse_string() {
    local c n cp b1 b2 b3 b4 digits first
    [[ ${S:P:1} == '"' ]] || return 1
    ((P++))
    STR=
    while ((P < LEN)); do
        c=${S:P:1}
        printf -v n '%d' "'$c"
        ((P++))
        if ((n == 34)); then
            return 0
        elif ((n == 92)); then
            ((P < LEN)) || return 1
            c=${S:P:1}
            ((P++))
            case $c in
                '"') append_cp 34 ;;
                '\') append_cp 92 ;;
                '/') append_cp 47 ;;
                b) append_cp 8 ;;
                f) append_cp 12 ;;
                n) append_cp 10 ;;
                r) append_cp 13 ;;
                t) append_cp 9 ;;
                u)
                    ((P + 4 <= LEN)) || return 1
                    digits=${S:P:4}
                    hex4_value "$digits" || return 1
                    cp=$HEX_VALUE
                    ((P+=4))
                    if ((cp >= 0xd800 && cp <= 0xdbff)); then
                        [[ ${S:P:2} == '\u' ]] || return 1
                        ((P+=2))
                        ((P + 4 <= LEN)) || return 1
                        digits=${S:P:4}
                        hex4_value "$digits" || return 1
                        b1=$HEX_VALUE
                        ((P+=4))
                        ((b1 >= 0xdc00 && b1 <= 0xdfff)) || return 1
                        cp=$((0x10000 + ((cp - 0xd800) << 10) + b1 - 0xdc00))
                    elif ((cp >= 0xdc00 && cp <= 0xdfff)); then
                        return 1
                    fi
                    append_cp "$cp"
                    ;;
                *) return 1 ;;
            esac
        elif ((n < 32)); then
            return 1
        elif ((n < 128)); then
            append_cp "$n"
        else
            first=$n
            if ((first >= 194 && first <= 223)); then
                cp=$((first & 31)); b1=1
            elif ((first >= 224 && first <= 239)); then
                cp=$((first & 15)); b1=2
            elif ((first >= 240 && first <= 244)); then
                cp=$((first & 7)); b1=3
            else
                return 1
            fi
            for ((b2=0; b2<b1; b2++)); do
                ((P < LEN)) || return 1
                c=${S:P:1}
                printf -v n '%d' "'$c"
                ((P++))
                ((n >= 128 && n <= 191)) || return 1
                cp=$((cp * 64 + n - 128))
            done
            if ((b1 == 1)); then
                ((cp >= 0x80)) || return 1
            elif ((b1 == 2)); then
                ((cp >= 0x800 && !(cp >= 0xd800 && cp <= 0xdfff))) || return 1
            else
                ((cp >= 0x10000 && cp <= 0x10ffff)) || return 1
            fi
            append_cp "$cp"
        fi
    done
    return 1
}

parse_bool() {
    if [[ ${S:P:4} == true ]]; then
        ((P+=4)); BOOL=true; return 0
    elif [[ ${S:P:5} == false ]]; then
        ((P+=5)); BOOL=false; return 0
    fi
    return 1
}

parse_number() {
    local c
    [[ ${S:P:1} == '-' ]] && ((P++))
    ((P < LEN)) || return 1
    c=${S:P:1}
    if [[ $c == 0 ]]; then
        ((P++))
        if ((P < LEN)) && [[ ${S:P:1} == [0-9] ]]; then return 1; fi
    elif [[ $c == [1-9] ]]; then
        ((P++))
        while ((P < LEN)) && [[ ${S:P:1} == [0-9] ]]; do ((P++)); done
    else
        return 1
    fi
    if ((P < LEN)) && [[ ${S:P:1} == '.' ]]; then
        ((P++))
        ((P < LEN)) && [[ ${S:P:1} == [0-9] ]] || return 1
        while ((P < LEN)) && [[ ${S:P:1} == [0-9] ]]; do ((P++)); done
    fi
    if ((P < LEN)) && [[ ${S:P:1} == [eE] ]]; then
        ((P++))
        if ((P < LEN)) && [[ ${S:P:1} == [+-] ]]; then ((P++)); fi
        ((P < LEN)) && [[ ${S:P:1} == [0-9] ]] || return 1
        while ((P < LEN)) && [[ ${S:P:1} == [0-9] ]]; do ((P++)); done
    fi
}

skip_value() {
    local c key
    skip_ws
    ((P < LEN)) || return 1
    c=${S:P:1}
    case $c in
        '"') parse_string ;;
        '{')
            ((P++)); skip_ws
            if [[ ${S:P:1} == '}' ]]; then ((P++)); return 0; fi
            while :; do
                skip_ws
                parse_string || return 1
                skip_ws
                [[ ${S:P:1} == ':' ]] || return 1
                ((P++))
                skip_value || return 1
                skip_ws
                c=${S:P:1}
                if [[ $c == '}' ]]; then ((P++)); return 0
                elif [[ $c == ',' ]]; then ((P++))
                else return 1
                fi
            done
            ;;
        '[')
            ((P++)); skip_ws
            if [[ ${S:P:1} == ']' ]]; then ((P++)); return 0; fi
            while :; do
                skip_value || return 1
                skip_ws
                c=${S:P:1}
                if [[ $c == ']' ]]; then ((P++)); return 0
                elif [[ $c == ',' ]]; then ((P++))
                else return 1
                fi
            done
            ;;
        t)
            [[ ${S:P:4} == true ]] || return 1
            ((P+=4))
            ;;
        f)
            [[ ${S:P:5} == false ]] || return 1
            ((P+=5))
            ;;
        n)
            [[ ${S:P:4} == null ]] || return 1
            ((P+=4))
            ;;
        '-'|[0-9]) parse_number ;;
        *) return 1 ;;
    esac
}

parse_member() {
    local c key enabled_seen=0 enabled_val=false primary_seen=0 primary_valid=0 primary_val=false
    local name_seen=0 name_valid=0 member_name=
    [[ ${S:P:1} == '{' ]] || return 1
    ((P++)); skip_ws
    if [[ ${S:P:1} != '}' ]]; then
        while :; do
            skip_ws; parse_string || return 1; key=$STR
            skip_ws; [[ ${S:P:1} == ':' ]] || return 1; ((P++)); skip_ws
            if [[ $key == "$K_ENABLED" ]]; then
                ((enabled_seen == 0)) || return 1
                enabled_seen=1
                parse_bool || return 1
                enabled_val=$BOOL
            elif [[ $key == "$K_PRIMARY" ]]; then
                ((primary_seen == 0)) || return 1
                primary_seen=1
                if [[ ${S:P:4} == true || ${S:P:5} == false ]]; then
                    parse_bool || return 1; primary_valid=1; primary_val=$BOOL
                else
                    skip_value || return 1; primary_valid=0
                fi
            elif [[ $key == "$K_NAME" ]]; then
                ((name_seen == 0)) || return 1
                name_seen=1
                if [[ ${S:P:1} == '"' ]]; then
                    parse_string || return 1; name_valid=1; member_name=$STR
                else
                    skip_value || return 1; name_valid=0
                fi
            else
                skip_value || return 1
            fi
            skip_ws; c=${S:P:1}
            if [[ $c == '}' ]]; then break
            elif [[ $c == ',' ]]; then ((P++))
            else return 1
            fi
        done
    fi
    [[ ${S:P:1} == '}' ]] || return 1
    ((P++))
    ((enabled_seen == 1)) || return 1
    if [[ $enabled_val == true ]]; then
        ((primary_seen == 1 && primary_valid == 1 && name_seen == 1 && name_valid == 1)) || return 1
        [[ -n $member_name ]] || return 1
        if [[ $primary_val == true ]]; then
            NAMES+=("$member_name")
        fi
    fi
}

parse_members() {
    local c
    [[ ${S:P:1} == '[' ]] || return 1
    ((P++)); skip_ws
    if [[ ${S:P:1} == ']' ]]; then ((P++)); return 0; fi
    while :; do
        parse_member || return 1
        skip_ws; c=${S:P:1}
        if [[ $c == ']' ]]; then ((P++)); return 0
        elif [[ $c == ',' ]]; then ((P++))
        else return 1
        fi
    done
}

parse_group() {
    local c key members_seen=0
    [[ ${S:P:1} == '{' ]] || return 1
    ((P++)); skip_ws
    if [[ ${S:P:1} != '}' ]]; then
        while :; do
            skip_ws; parse_string || return 1; key=$STR
            skip_ws; [[ ${S:P:1} == ':' ]] || return 1; ((P++)); skip_ws
            if [[ $key == "$K_MEMBERS" ]]; then
                ((members_seen == 0)) || return 1
                members_seen=1
                parse_members || return 1
            else
                skip_value || return 1
            fi
            skip_ws; c=${S:P:1}
            if [[ $c == '}' ]]; then break
            elif [[ $c == ',' ]]; then ((P++))
            else return 1
            fi
        done
    fi
    [[ ${S:P:1} == '}' ]] || return 1
    ((P++))
    ((members_seen == 1))
}

parse_groups() {
    local c
    skip_ws
    [[ ${S:P:1} == '[' ]] || return 1
    ((P++)); skip_ws
    if [[ ${S:P:1} != ']' ]]; then
        while :; do
            parse_group || return 1
            skip_ws; c=${S:P:1}
            if [[ $c == ']' ]]; then break
            elif [[ $c == ',' ]]; then ((P++))
            else return 1
            fi
        done
    fi
    [[ ${S:P:1} == ']' ]] || return 1
    ((P++)); skip_ws
    ((P == LEN))
}

parse_result_payload() {
    local c key ready_seen=0 ready_valid=0 ready_val=false
    skip_ws
    [[ ${S:P:1} == '{' ]] || return 1
    ((P++)); skip_ws
    if [[ ${S:P:1} != '}' ]]; then
        while :; do
            skip_ws; parse_string || return 1; key=$STR
            skip_ws; [[ ${S:P:1} == ':' ]] || return 1; ((P++)); skip_ws
            if [[ $key == "$K_READY" ]]; then
                ((ready_seen == 0)) || return 1
                ready_seen=1
                if [[ ${S:P:4} == true || ${S:P:5} == false ]]; then
                    parse_bool || return 1; ready_valid=1; ready_val=$BOOL
                else
                    skip_value || return 1; ready_valid=0
                fi
            else
                skip_value || return 1
            fi
            skip_ws; c=${S:P:1}
            if [[ $c == '}' ]]; then break
            elif [[ $c == ',' ]]; then ((P++))
            else return 1
            fi
        done
    fi
    [[ ${S:P:1} == '}' ]] || return 1
    ((P++)); skip_ws
    ((P == LEN && ready_seen == 1 && ready_valid == 1)) || return 1
    [[ $ready_val == true ]]
}

parse_gate_line() {
    local c key kind_seen=0 kind_valid=0 kind_value= result_seen=0 result_raw=
    local log_seen=0 progress_seen=0 start finish saved_s saved_len
    skip_ws
    [[ ${S:P:1} == '{' ]] || return 1
    ((P++)); skip_ws
    if [[ ${S:P:1} != '}' ]]; then
        while :; do
            skip_ws; parse_string || return 1; key=$STR
            skip_ws; [[ ${S:P:1} == ':' ]] || return 1; ((P++)); skip_ws
            if [[ $key == "$K_KIND" ]]; then
                ((kind_seen == 0)) || return 1
                kind_seen=1
                if [[ ${S:P:1} == '"' ]]; then
                    parse_string || return 1; kind_valid=1; kind_value=$STR
                else
                    skip_value || return 1; kind_valid=0
                fi
            elif [[ $key == "$K_RESULT" ]]; then
                ((result_seen == 0)) || return 1
                result_seen=1; start=$P
                skip_value || return 1
                finish=$P
                result_raw=${S:start:finish-start}
            elif [[ $key == "$K_LOG" ]]; then
                ((log_seen == 0)) || return 1
                log_seen=1; skip_value || return 1
            elif [[ $key == "$K_PROGRESS" ]]; then
                ((progress_seen == 0)) || return 1
                progress_seen=1; skip_value || return 1
            else
                skip_value || return 1
            fi
            skip_ws; c=${S:P:1}
            if [[ $c == '}' ]]; then break
            elif [[ $c == ',' ]]; then ((P++))
            else return 1
            fi
        done
    fi
    [[ ${S:P:1} == '}' ]] || return 1
    ((P++)); skip_ws; ((P == LEN)) || return 1
    ((kind_seen == 1 && kind_valid == 1)) || return 1
    if [[ $kind_value == "$V_LOG" ]]; then
        ((log_seen == 1)) || return 1
        GATE_KIND=log
    elif [[ $kind_value == "$V_PROGRESS" ]]; then
        ((progress_seen == 1)) || return 1
        GATE_KIND=progress
    elif [[ $kind_value == "$V_RESULT" ]]; then
        ((result_seen == 1)) || return 1
        saved_s=$S; saved_len=$LEN
        S=$result_raw; LEN=${#S}; P=0
        parse_result_payload || return 1
        S=$saved_s; LEN=$saved_len
        GATE_KIND=result
    else
        return 1
    fi
}

if (( $# < 1 )); then fail; fi
root=$1
gate_path=$root/gate.jsonl
groups_path=$root/groups.json
route_path=$root/route.json
[[ -d $root && ! -L $root ]] || fail
[[ -f $gate_path && ! -L $gate_path ]] || fail
[[ -f $groups_path && ! -L $groups_path ]] || fail
if [[ -e $route_path || -L $route_path ]]; then
    [[ -f $route_path && ! -L $route_path ]] || fail
fi

# Reject NUL bytes before bringing file contents into Bash strings.
for check_path in "$gate_path" "$groups_path"; do
    if ! byte_dump=$(od -An -v -t x1 -- "$check_path"); then fail; fi
    for byte_hex in $byte_dump; do
        [[ $byte_hex != 00 ]] || fail
    done
done

NAMES=()
seen_result=0
line_count=0
while IFS= read -r line || [[ -n $line ]]; do
    ((line_count++))
    ((seen_result == 0)) || fail
    S=$line; P=0; LEN=${#S}
    parse_gate_line || fail
    if [[ $GATE_KIND == result ]]; then
        seen_result=1
    fi
done < "$gate_path"
((line_count > 0 && seen_result == 1)) || fail

if ! S=$(< "$groups_path"); then fail; fi
P=0; LEN=${#S}
NAMES=()
parse_groups || fail

# Sort using fixed-width scalar values (LC_ALL=C); then collapse exact duplicates.
(( ${#NAMES[@]} > 0 )) || fail
for ((i=0; i<${#NAMES[@]}; i++)); do
    for ((j=i+1; j<${#NAMES[@]}; j++)); do
        if [[ ${NAMES[j]} < ${NAMES[i]} ]]; then
            swap=${NAMES[i]}; NAMES[i]=${NAMES[j]}; NAMES[j]=$swap
        fi
    done
done
UNIQUE=()
for name_seq in "${NAMES[@]}"; do
    if (( ${#UNIQUE[@]} == 0 )) || [[ $name_seq != "${UNIQUE[${#UNIQUE[@]}-1]}" ]]; then
        UNIQUE+=("$name_seq")
    fi
done
(( ${#UNIQUE[@]} == 2 )) || fail

temp_path=
cleanup() {
    if [[ -n ${temp_path:-} ]]; then rm -f -- "$temp_path"; fi
}
trap cleanup EXIT
if ! temp_path=$(mktemp -- "$root/.route.json.XXXXXXXXXX"); then fail; fi

emit_name() {
    local seq=$1 i h cp hi lo
    printf '"' || return 1
    for ((i=0; i<${#seq}; i+=6)); do
        h=${seq:i:6}
        cp=$((16#$h))
        if ((cp <= 0xffff)); then
            printf '\\u%04x' "$cp" || return 1
        else
            cp=$((cp - 0x10000))
            hi=$((0xd800 + (cp >> 10)))
            lo=$((0xdc00 + (cp & 0x3ff)))
            printf '\\u%04x\\u%04x' "$hi" "$lo" || return 1
        fi
    done
    printf '"' || return 1
}

if ! {
    printf '[' || exit 1
    emit_name "${UNIQUE[0]}" || exit 1
    printf ',' || exit 1
    emit_name "${UNIQUE[1]}" || exit 1
    printf ']\n' || exit 1
} > "$temp_path"; then
    fail
fi

if ! mv -f -- "$temp_path" "$route_path"; then fail; fi
temp_path=
trap - EXIT
exit 0

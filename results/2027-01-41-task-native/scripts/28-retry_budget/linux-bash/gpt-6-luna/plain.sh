#!/bin/bash

# Update ROOT/worker.json, preserving every byte except the attempts value.

if (( $# < 1 )); then
    printf 'usage: %s ROOT [ARGS...]\n' "$0" >&2
    exit 1
fi

root=$1
case $root in
    /*) ;;
    *) root=./$root ;;
esac
file=$root/worker.json

if [[ ! -d $root || ! -f $file ]]; then
    printf 'missing root directory or worker.json\n' >&2
    exit 1
fi

# Bash read preserves spaces and CR bytes; append LF only when read found one.
json=
while :; do
    line=
    IFS= read -r line
    read_status=$?
    json+=$line
    if (( read_status == 0 )); then
        json+=$'\n'
    else
        break
    fi
done < "$file"

LC_ALL=C
export LC_ALL
length=${#json}
pos=1

skip_ws() {
    while (( pos <= length )); do
        ch=${json:pos-1:1}
        case $ch in
            ' '|$'\t'|$'\r'|$'\n') ((pos++)) ;;
            *) return 0 ;;
        esac
    done
}

parse_key() {
    [[ ${json:pos-1:1} == '"' ]] || return 1
    ((pos++))
    key=
    while (( pos <= length )); do
        ch=${json:pos-1:1}
        ((pos++))
        if [[ $ch == '"' ]]; then
            [[ $key =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]
            return $?
        fi
        if [[ $ch == $'\\' ]]; then
            ((pos <= length)) || return 1
            esc=${json:pos-1:1}
            ((pos++))
            [[ $esc == u ]] || return 1
            (( pos + 3 <= length )) || return 1
            hex=${json:pos-1:4}
            [[ $hex =~ ^[0-9A-Fa-f]{4}$ ]] || return 1
            code=$((16#$hex))
            ((pos += 4))
            if (( (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || (code >= 48 && code <= 57) || code == 95 )); then
                printf -v decoded '\\%03o' "$code"
                decoded=${decoded#\\}
                # The octal value above is decoded by printf's %b format.
                printf -v decoded '%b' "\\$decoded"
                key+=$decoded
            else
                return 1
            fi
        else
            [[ $ch =~ ^[A-Za-z0-9_]$ ]] || return 1
            key+=$ch
        fi
    done
    return 1
}

parse_value() {
    value_kind=
    value_start=$pos
    ch=${json:pos-1:1}
    if [[ $ch == '"' ]]; then
        ((pos++))
        while (( pos <= length )); do
            ch=${json:pos-1:1}
            ((pos++))
            if [[ $ch == '"' ]]; then
                value_kind=string
                return 0
            fi
            [[ $ch =~ ^[A-Za-z0-9]$ ]] || return 1
        done
        return 1
    fi
    if [[ $ch == t && ${json:pos-1:4} == true ]]; then
        ((pos += 4))
        value_kind=true
        return 0
    fi
    if [[ $ch == f && ${json:pos-1:5} == false ]]; then
        ((pos += 5))
        value_kind=false
        return 0
    fi
    if [[ $ch == n && ${json:pos-1:4} == null ]]; then
        ((pos += 4))
        value_kind=null
        return 0
    fi
    rest=${json:pos-1}
    if [[ $rest =~ ^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)? ]]; then
        number_token=${BASH_REMATCH[0]}
        ((pos += ${#number_token}))
        if [[ $number_token == *.* || $number_token == *e* || $number_token == *E* ]]; then
            value_kind=decimal
        else
            value_kind=integer
        fi
        return 0
    fi
    return 1
}

fail() {
    printf 'invalid worker.json\n' >&2
    exit 1
}

skip_ws
[[ ${json:pos-1:1} == '{' ]] || fail
((pos++))
skip_ws

declare -A seen=()
active_seen=0
active_value=
attempts_seen=0
attempts_kind=
attempts_token=
attempts_start=0
attempts_end=0

if [[ ${json:pos-1:1} != '}' ]]; then
    while :; do
        parse_key || fail
        [[ ${seen[$key]+present} ]] && fail
        seen[$key]=1
        skip_ws
        [[ ${json:pos-1:1} == ':' ]] || fail
        ((pos++))
        skip_ws
        parse_value || fail

        if [[ $key == active ]]; then
            active_seen=1
            if [[ $value_kind != true && $value_kind != false ]]; then
                fail
            fi
            active_value=$value_kind
        elif [[ $key == attempts ]]; then
            attempts_seen=1
            attempts_kind=$value_kind
            attempts_token=${json:value_start-1:pos-value_start}
            attempts_start=$value_start
            attempts_end=$pos
        fi

        skip_ws
        ch=${json:pos-1:1}
        if [[ $ch == ',' ]]; then
            ((pos++))
            skip_ws
            [[ ${json:pos-1:1} != '}' ]] || fail
            continue
        elif [[ $ch == '}' ]]; then
            break
        else
            fail
        fi
    done
fi

[[ ${json:pos-1:1} == '}' ]] || fail
((pos++))
skip_ws
(( pos == length + 1 )) || fail
(( active_seen == 1 )) || fail

if [[ $active_value == false ]]; then
    exit 0
fi

(( attempts_seen == 1 )) || fail
[[ $attempts_kind == integer ]] || fail
if [[ $attempts_token == 6 ]]; then
    exit 0
fi

updated=${json:0:attempts_start-1}6${json:attempts_end-1}
tmp=
cleanup() {
    if [[ -n $tmp ]]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT

tmp=$(mktemp -- "$root/.worker.json.XXXXXXXX") || exit 1
printf '%s' "$updated" > "$tmp" || exit 1
chmod --reference="$file" -- "$tmp" || exit 1
mv -f -- "$tmp" "$file" || exit 1
tmp=
exit 0

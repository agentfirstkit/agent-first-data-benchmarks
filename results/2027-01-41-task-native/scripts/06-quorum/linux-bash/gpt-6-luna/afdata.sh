#!/bin/bash

root=${1-}
if [[ -z $root || ! -d $root ]]; then
    exit 1
fi
case $root in
    /*) ;;
    *) root=./$root ;;
esac

state=$root/state.json
frozen=$(afdata read "$state" /frozen --raw --require-type boolean) || exit 1
if [[ $frozen == true ]]; then
    exit 0
fi
if [[ $frozen != false ]]; then
    exit 1
fi

approvals=0
vetoed=0
for name in a b c; do
    file=$root/$name.json
    approve=$(afdata read "$file" /approve --raw --require-type boolean) || exit 1
    veto=$(afdata read "$file" /veto --raw --require-type boolean) || exit 1

    case $approve in
        true) ((approvals += 1)) ;;
        false) ;;
        *) exit 1 ;;
    esac
    case $veto in
        true) vetoed=1 ;;
        false) ;;
        *) exit 1 ;;
    esac
done

if (( vetoed )); then
    exit 1
fi
if (( approvals < 2 )); then
    exit 0
fi

# Check the type and presence before staging any write.
afdata read "$state" /channel --require-type string >/dev/null || exit 1

export LC_ALL=C
doc=''
IFS= read -r -d '' doc < "$state" || :
n=${#doc}
i=0
strval=''
keyok=1
value_start=-1
value_end=-1

skip_ws() {
    while (( i < n )); do
        ch=${doc:i:1}
        case $ch in
            ' '|$'\t'|$'\r'|$'\n') ((i += 1)) ;;
            *) break ;;
        esac
    done
}

parse_string() {
    [[ ${doc:i:1} == '"' ]] || return 1
    ((i += 1))
    strval=''
    keyok=1
    while (( i < n )); do
        ch=${doc:i:1}
        ((i += 1))
        if [[ $ch == '"' ]]; then
            return 0
        fi
        if [[ $ch != $'\\' ]]; then
            strval+=$ch
            continue
        fi
        (( i < n )) || return 1
        esc=${doc:i:1}
        ((i += 1))
        case $esc in
            '"') strval+='"' ;;
            $'\\') strval+=$'\\' ;;
            '/') strval+='/' ;;
            b) strval+=$'\b' ;;
            f) strval+=$'\f' ;;
            n) strval+=$'\n' ;;
            r) strval+=$'\r' ;;
            t) strval+=$'\t' ;;
            u)
                (( i + 4 <= n )) || return 1
                hex=${doc:i:4}
                [[ $hex =~ ^[0-9a-fA-F]{4}$ ]] || return 1
                ((i += 4))
                code=$((16#$hex))
                if (( code > 0 && code < 128 )); then
                    printf -v decoded '%b' "\\$(printf '%03o' "$code")"
                    strval+=$decoded
                else
                    keyok=0
                fi
                ;;
            *) return 1 ;;
        esac
    done
    return 1
}

skip_value() {
    skip_ws
    (( i < n )) || return 1
    ch=${doc:i:1}
    if [[ $ch == '"' ]]; then
        parse_string
        return $?
    fi
    if [[ $ch == '{' || $ch == '[' ]]; then
        depth=0
        while (( i < n )); do
            ch=${doc:i:1}
            if [[ $ch == '"' ]]; then
                parse_string || return 1
                continue
            fi
            case $ch in
                '{'|'[') ((depth += 1)); ((i += 1)) ;;
                '}'|']') ((depth -= 1)); ((i += 1)); (( depth == 0 )) && return 0 ;;
                *) ((i += 1)) ;;
            esac
        done
        return 1
    fi
    while (( i < n )); do
        ch=${doc:i:1}
        case $ch in
            ' '|$'\t'|$'\r'|$'\n'|','|']'|'}') break ;;
            *) ((i += 1)) ;;
        esac
    done
    return 0
}

skip_ws
[[ ${doc:i:1} == '{' ]] || exit 1
((i += 1))
while :; do
    skip_ws
    [[ ${doc:i:1} == '}' ]] && break
    parse_string || exit 1
    field=$strval
    field_ok=$keyok
    skip_ws
    [[ ${doc:i:1} == ':' ]] || exit 1
    ((i += 1))
    skip_ws
    start=$i
    skip_value || exit 1
    end=$i
    if [[ $field_ok == 1 && $field == channel ]]; then
        value_start=$start
        value_end=$end
    fi
    skip_ws
    ch=${doc:i:1}
    if [[ $ch == ',' ]]; then
        ((i += 1))
    elif [[ $ch == '}' ]]; then
        break
    else
        exit 1
    fi
done
(( value_start >= 0 && value_end >= value_start )) || exit 1

# Preserve all source bytes outside the channel value token.
if [[ ${doc:value_start:$((value_end - value_start))} == '"stable"' ]]; then
    exit 0
fi
newdoc=${doc:0:value_start}'"stable"'${doc:value_end}

tmp=''
cleanup() {
    if [[ -n $tmp ]]; then
        rm -f -- "$tmp"
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

tmp=$(mktemp -- "$root/.state.json.XXXXXXXX") || exit 1
printf '%s' "$newdoc" > "$tmp" || exit 1
staged_channel=$(afdata read "$tmp" /channel --input-format json --raw --to text --require-type string) || exit 1
[[ $staged_channel == stable ]] || exit 1
chmod --reference="$state" -- "$tmp" || exit 1
mv -f -- "$tmp" "$state" || exit 1
tmp=''
exit 0

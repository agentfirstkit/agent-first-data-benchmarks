#!/bin/bash
# Update client.json according to context.json without rewriting unrelated bytes.

LC_ALL=C
export LC_ALL

if (( $# < 1 )) || [[ -z $1 ]]; then
    exit 1
fi
root=$1
context_file=$root/context.json
client_file=$root/client.json

# JSON parser state. The input is kept byte-for-byte in a Bash variable.
json=
i=0
strout=
strascii=1
string_start=0
string_end=0
profile_value=
profile_seen=0
network_seen=0
zone_seen=0
zone_value=
zone_start=0
zone_end=0

skip_ws() {
    local c
    while (( i < ${#json} )); do
        c=${json:i:1}
        case $c in
            ' '|$'\t'|$'\r'|$'\n') ((i++)) ;;
            *) break ;;
        esac
    done
}

# Parse one JSON string. Result is strout; strascii is true only when every
# decoded character is printable ASCII (the fields we recognize need this).
parse_string() {
    local c esc h cp oct n utf_need=0 utf_cp=0 utf_min=0 b
    [[ ${json:i:1} == '"' ]] || return 1
    string_start=$i
    ((i++))
    strout=
    strascii=1
    while (( i < ${#json} )); do
        c=${json:i:1}
        ((i++))
        if [[ $c == '"' ]]; then
            (( utf_need == 0 )) || return 1
            string_end=$i
            return 0
        fi
        if [[ $c == $'\\' ]]; then
            (( utf_need == 0 )) || return 1
            (( i < ${#json} )) || return 1
            esc=${json:i:1}
            ((i++))
            case $esc in
                '"'|$'\\'|'/') strout+=$esc ;;
                b|f|n|r|t)
                    strascii=0
                    strout+='?'
                    ;;
                u)
                    (( i + 4 <= ${#json} )) || return 1
                    h=${json:i:4}
                    [[ $h =~ ^[0-9A-Fa-f]{4}$ ]] || return 1
                    ((i+=4))
                    cp=$((16#$h))
                    if (( cp >= 0xd800 && cp <= 0xdbff )); then
                        [[ ${json:i:2} == $'\\u' ]] || return 1
                        ((i+=2))
                        (( i + 4 <= ${#json} )) || return 1
                        h=${json:i:4}
                        [[ $h =~ ^[0-9A-Fa-f]{4}$ ]] || return 1
                        ((i+=4))
                        n=$((16#$h))
                        (( n >= 0xdc00 && n <= 0xdfff )) || return 1
                        cp=$((0x10000 + ((cp - 0xd800) << 10) + (n - 0xdc00)))
                    elif (( cp >= 0xdc00 && cp <= 0xdfff )); then
                        return 1
                    fi
                    if (( cp >= 32 && cp <= 126 )); then
                        printf -v oct '%b' "\\$(printf '%03o' "$cp")"
                        strout+=$oct
                    else
                        strascii=0
                        strout+='?'
                    fi
                    ;;
                *) return 1 ;;
            esac
            continue
        fi
        # Raw control characters are forbidden. Validate UTF-8 while walking.
        printf -v b '%d' "'$c"
        if (( utf_need )); then
            (( b >= 128 && b <= 191 )) || return 1
            utf_cp=$(((utf_cp << 6) | (b & 63)))
            ((utf_need--))
            if (( utf_need == 0 )); then
                (( utf_cp >= utf_min && utf_cp <= 0x10ffff && !(utf_cp >= 0xd800 && utf_cp <= 0xdfff) )) || return 1
            fi
            strascii=0
            strout+='?'
        elif (( b < 32 )); then
            return 1
        elif (( b < 128 )); then
            strout+=$c
        elif (( b >= 194 && b <= 223 )); then
            utf_need=1; utf_cp=$((b & 31)); utf_min=128
            strascii=0; strout+='?'
        elif (( b >= 224 && b <= 239 )); then
            utf_need=2; utf_cp=$((b & 15)); utf_min=2048
            strascii=0; strout+='?'
        elif (( b >= 240 && b <= 244 )); then
            utf_need=3; utf_cp=$((b & 7)); utf_min=65536
            strascii=0; strout+='?'
        else
            return 1
        fi
    done
    return 1
}

parse_value() {
    local role=$1 c key key_ascii save_start save_end digit
    skip_ws
    (( i < ${#json} )) || return 1
    c=${json:i:1}

    if [[ $role == profile || $role == zone ]]; then
        [[ $c == '"' ]] || return 1
        parse_string || return 1
        if [[ $role == profile ]]; then
            profile_value=$strout
        else
            zone_value=$strout
            zone_start=$string_start
            zone_end=$string_end
        fi
        return 0
    fi

    if [[ $role == ctxroot || $role == clientroot || $role == network ]]; then
        [[ $c == '{' ]] || return 1
    fi

    case $c in
        '"') parse_string || return 1 ;;
        '{')
            ((i++))
            skip_ws
            if [[ ${json:i:1} == '}' ]]; then ((i++)); return 0; fi
            while :; do
                skip_ws
                parse_string || return 1
                key=$strout
                key_ascii=$strascii
                skip_ws
                [[ ${json:i:1} == ':' ]] || return 1
                ((i++))
                local child=other
                if (( key_ascii )); then
                    case $role:$key in
                        ctxroot:profile)
                            (( profile_seen == 0 )) || return 1
                            profile_seen=1; child=profile ;;
                        clientroot:network)
                            (( network_seen == 0 )) || return 1
                            network_seen=1; child=network ;;
                        network:zone)
                            (( zone_seen == 0 )) || return 1
                            zone_seen=1; child=zone ;;
                    esac
                fi
                parse_value "$child" || return 1
                skip_ws
                c=${json:i:1}
                if [[ $c == '}' ]]; then ((i++)); return 0; fi
                [[ $c == ',' ]] || return 1
                ((i++))
            done
            ;;
        '[')
            ((i++))
            skip_ws
            if [[ ${json:i:1} == ']' ]]; then ((i++)); return 0; fi
            while :; do
                parse_value other || return 1
                skip_ws
                c=${json:i:1}
                if [[ $c == ']' ]]; then ((i++)); return 0; fi
                [[ $c == ',' ]] || return 1
                ((i++))
            done
            ;;
        t)
            [[ ${json:i:4} == true ]] || return 1
            ((i+=4)) ;;
        f)
            [[ ${json:i:5} == false ]] || return 1
            ((i+=5)) ;;
        n)
            [[ ${json:i:4} == null ]] || return 1
            ((i+=4)) ;;
        '-'|[0-9])
            if [[ $c == '-' ]]; then
                ((i++))
                (( i < ${#json} )) || return 1
                c=${json:i:1}
            fi
            if [[ $c == '0' ]]; then
                ((i++))
                [[ ! ${json:i:1} == [0-9] ]] || return 1
            elif [[ $c == [1-9] ]]; then
                while [[ ${json:i:1} == [0-9] ]]; do ((i++)); done
            else
                return 1
            fi
            if [[ ${json:i:1} == '.' ]]; then
                ((i++))
                [[ ${json:i:1} == [0-9] ]] || return 1
                while [[ ${json:i:1} == [0-9] ]]; do ((i++)); done
            fi
            c=${json:i:1}
            if [[ $c == 'e' || $c == 'E' ]]; then
                ((i++))
                c=${json:i:1}
                if [[ $c == '+' || $c == '-' ]]; then ((i++)); c=${json:i:1}; fi
                [[ $c == [0-9] ]] || return 1
                while [[ ${json:i:1} == [0-9] ]]; do ((i++)); done
            fi
            ;;
        *) return 1 ;;
    esac

    # A special object role must not be consumed by a scalar/array above.
    [[ $role == other ]] || return 1
    return 0
}

load_json() {
    local file=$1 vals byte
    [[ -f $file && -r $file ]] || return 1
    vals=$(od -An -v -tu1 -- "$file") || return 1
    for byte in $vals; do
        (( byte != 0 )) || return 1
    done
    json=$(cat -- "$file" && printf '\001') || return 1
    json=${json%$'\001'}
    i=0
    return 0
}

parse_document() {
    local role=$1
    i=0
    parse_value "$role" || return 1
    skip_ws
    (( i == ${#json} )) || return 1
    return 0
}

[[ -d $root ]] || exit 1
load_json "$context_file" || exit 1
profile_seen=0
profile_value=
parse_document ctxroot || exit 1
(( profile_seen == 1 )) || exit 1

case $profile_value in
    hold) exit 0 ;;
    home) target=local ;;
    away) target=edge ;;
    *) exit 1 ;;
esac

load_json "$client_file" || exit 1
network_seen=0
zone_seen=0
zone_value=
zone_start=0
zone_end=0
parse_document clientroot || exit 1
(( network_seen == 1 && zone_seen == 1 )) || exit 1

# Zone value must be a JSON string and decoding to target means no edit needed.
if [[ $zone_value == "$target" ]]; then
    exit 0
fi

replacement="\"$target\""
updated=${json:0:zone_start}$replacement${json:zone_end}

tmp=
cleanup() {
    if [[ -n $tmp && -e $tmp ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Create a private temporary sibling using Bash noclobber, then atomically rename.
set -o noclobber
for ((n=0; n<1000; n++)); do
    candidate=$client_file.pi-tmp-$$-$n
    if ( set -o noclobber; : > "$candidate" ) 2>/dev/null; then
        tmp=$candidate
        break
    fi
done
set +o noclobber
[[ -n $tmp ]] || exit 1
printf '%s' "$updated" > "$tmp" || exit 1
chmod --reference="$client_file" -- "$tmp" || exit 1
mv -f -- "$tmp" "$client_file" || exit 1
tmp=
exit 0

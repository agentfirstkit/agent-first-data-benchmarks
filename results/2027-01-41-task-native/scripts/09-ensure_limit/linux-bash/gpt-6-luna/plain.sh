#!/bin/bash
# Update ROOT/engine.json without rewriting any bytes except limits.workers.

if (( $# < 1 )); then
    exit 1
fi

export LC_ALL=C
root=$1
case $root in
    /*) ;;
    *) root="./$root" ;;
esac
if [[ ! -d $root || -L $root ]]; then
    exit 1
fi
file="$root/engine.json"
if [[ ! -f $file || -L $file ]]; then
    exit 1
fi

# A NUL byte is not legal in JSON. read's NUL delimiter lets us detect it
# while otherwise retaining the file, including trailing newlines.
json=
if IFS= read -r -d '' json < "$file"; then
    exit 1
fi

pos=0
json_len=${#json}
target_seen=0
target_start=0
target_end=0

skip_ws() {
    local c
    while (( pos < json_len )); do
        c=${json:pos:1}
        case $c in
            ' ' | $'\t' | $'\n' | $'\r') pos=$((pos + 1)) ;;
            *) break ;;
        esac
    done
}

parse_hex4() {
    local h
    if (( pos + 4 > json_len )); then
        return 1
    fi
    h=${json:pos:4}
    if [[ ! $h =~ ^[0-9A-Fa-f]{4}$ ]]; then
        return 1
    fi
    hex_value=$((16#$h))
    pos=$((pos + 4))
    return 0
}

# Sets str_value and str_ascii. str_ascii is true only when the decoded
# string can equal one of the ASCII member names we are looking for.
parse_string() {
    local c byte esc cp low h i need second
    str_value=
    str_ascii=1
    if (( pos >= json_len )) || [[ ${json:pos:1} != '"' ]]; then
        return 1
    fi
    pos=$((pos + 1))
    while (( pos < json_len )); do
        c=${json:pos:1}
        if [[ $c == '"' ]]; then
            pos=$((pos + 1))
            return 0
        fi
        if [[ $c == $'\\' ]]; then
            pos=$((pos + 1))
            if (( pos >= json_len )); then
                return 1
            fi
            esc=${json:pos:1}
            pos=$((pos + 1))
            case $esc in
                '"' | $'\\' | '/') str_value+=$esc ;;
                b | f | n | r | t) str_ascii=0 ;;
                u)
                    if ! parse_hex4; then return 1; fi
                    cp=$hex_value
                    if (( cp >= 55296 && cp <= 56319 )); then
                        # Consume a valid low-surrogate escape when present;
                        # the JSON grammar also permits an unpaired escape.
                        if [[ ${json:pos:2} == $'\\u' ]] && (( pos + 6 <= json_len )); then
                            h=${json:pos+2:4}
                            if [[ $h =~ ^[0-9A-Fa-f]{4}$ ]]; then
                                low=$((16#$h))
                                if (( low >= 56320 && low <= 57343 )); then
                                    pos=$((pos + 6))
                                fi
                            fi
                        fi
                        str_ascii=0
                    elif (( cp >= 56320 && cp <= 57343 )); then
                        str_ascii=0
                    elif (( cp < 32 )); then
                        str_ascii=0
                    elif (( cp > 127 )); then
                        str_ascii=0
                    else
                        printf -v esc '%b' "\\x$(printf '%02x' "$cp")"
                        str_value+=$esc
                    fi
                    ;;
                *) return 1 ;;
            esac
            continue
        fi
        printf -v byte '%d' "'$c"
        if (( byte < 32 )); then
            return 1
        elif (( byte < 128 )); then
            str_value+=$c
            pos=$((pos + 1))
        else
            # Validate UTF-8, including overlong encodings, surrogates and
            # values above U+10FFFF.
            if (( byte >= 194 && byte <= 223 )); then
                need=1
            elif (( byte >= 224 && byte <= 239 )); then
                need=2
            elif (( byte >= 240 && byte <= 244 )); then
                need=3
            else
                return 1
            fi
            if (( pos + need >= json_len )); then return 1; fi
            second=0
            i=1
            while (( i <= need )); do
                c=${json:pos+i:1}
                printf -v h '%d' "'$c"
                if (( h < 128 || h > 191 )); then return 1; fi
                if (( i == 1 )); then
                    second=$h
                    if (( byte == 224 && h < 160 )); then return 1; fi
                    if (( byte == 237 && h > 159 )); then return 1; fi
                    if (( byte == 240 && h < 144 )); then return 1; fi
                    if (( byte == 244 && h > 143 )); then return 1; fi
                fi
                i=$((i + 1))
            done
            pos=$((pos + need + 1))
            str_ascii=0
        fi
    done
    return 1
}

parse_number() {
    local c
    number_integer=1
    if (( pos < json_len )) && [[ ${json:pos:1} == '-' ]]; then
        pos=$((pos + 1))
    fi
    if (( pos >= json_len )); then return 1; fi
    c=${json:pos:1}
    if [[ $c == '0' ]]; then
        pos=$((pos + 1))
    elif [[ $c == [1-9] ]]; then
        pos=$((pos + 1))
        while (( pos < json_len )) && [[ ${json:pos:1} == [0-9] ]]; do
            pos=$((pos + 1))
        done
    else
        return 1
    fi
    if (( pos < json_len )) && [[ ${json:pos:1} == '.' ]]; then
        number_integer=0
        pos=$((pos + 1))
        if (( pos >= json_len )) || [[ ${json:pos:1} != [0-9] ]]; then return 1; fi
        while (( pos < json_len )) && [[ ${json:pos:1} == [0-9] ]]; do
            pos=$((pos + 1))
        done
    fi
    if (( pos < json_len )) && [[ ${json:pos:1} == [eE] ]]; then
        number_integer=0
        pos=$((pos + 1))
        if (( pos < json_len )) && [[ ${json:pos:1} == [+-] ]]; then
            pos=$((pos + 1))
        fi
        if (( pos >= json_len )) || [[ ${json:pos:1} != [0-9] ]]; then return 1; fi
        while (( pos < json_len )) && [[ ${json:pos:1} == [0-9] ]]; do
            pos=$((pos + 1))
        done
    fi
    return 0
}

parse_value() {
    local context=$1 depth=$2 c next_context start
    if (( depth > 512 )); then return 1; fi
    skip_ws
    if (( pos >= json_len )); then return 1; fi
    c=${json:pos:1}

    if (( context == 1 )) && [[ $c != '{' ]]; then return 1; fi
    if (( context == 2 )); then
        start=$pos
        if ! parse_number || (( number_integer == 0 )); then return 1; fi
        target_seen=1
        target_start=$start
        target_end=$pos
        return 0
    fi

    case $c in
        '{') parse_object "$context" "$depth" ;;
        '[') parse_array "$depth" ;;
        '"') parse_string ;;
        t)
            if [[ ${json:pos:4} != true ]]; then return 1; fi
            pos=$((pos + 4))
            ;;
        f)
            if [[ ${json:pos:5} != false ]]; then return 1; fi
            pos=$((pos + 5))
            ;;
        n)
            if [[ ${json:pos:4} != null ]]; then return 1; fi
            pos=$((pos + 4))
            ;;
        '-' | [0-9]) parse_number ;;
        *) return 1 ;;
    esac
}

parse_object() {
    local context=$1 depth=$2 next_context
    pos=$((pos + 1))
    skip_ws
    if (( pos < json_len )) && [[ ${json:pos:1} == '}' ]]; then
        pos=$((pos + 1))
        return 0
    fi
    while :; do
        if ! parse_string; then return 1; fi
        next_context=3
        if (( context == 0 )) && (( str_ascii == 1 )) && [[ $str_value == limits ]]; then
            next_context=1
        elif (( context == 1 )) && (( str_ascii == 1 )) && [[ $str_value == workers ]]; then
            next_context=2
        fi
        skip_ws
        if (( pos >= json_len )) || [[ ${json:pos:1} != ':' ]]; then return 1; fi
        pos=$((pos + 1))
        if ! parse_value "$next_context" "$((depth + 1))"; then return 1; fi
        skip_ws
        if (( pos >= json_len )); then return 1; fi
        case ${json:pos:1} in
            '}') pos=$((pos + 1)); return 0 ;;
            ',') pos=$((pos + 1)); skip_ws ;;
            *) return 1 ;;
        esac
    done
}

parse_array() {
    local depth=$1
    pos=$((pos + 1))
    skip_ws
    if (( pos < json_len )) && [[ ${json:pos:1} == ']' ]]; then
        pos=$((pos + 1))
        return 0
    fi
    while :; do
        if ! parse_value 3 "$((depth + 1))"; then return 1; fi
        skip_ws
        if (( pos >= json_len )); then return 1; fi
        case ${json:pos:1} in
            ']') pos=$((pos + 1)); return 0 ;;
            ',') pos=$((pos + 1)); skip_ws ;;
            *) return 1 ;;
        esac
    done
}

if ! parse_value 0 0; then
    exit 1
fi
skip_ws
if (( pos != json_len || target_seen != 1 )); then
    exit 1
fi

if [[ ${json:target_start:target_end-target_start} == 12 ]]; then
    exit 0
fi

# Create a same-directory temporary file only after all validation succeeds.
tmp=
trap 'if [[ -n ${tmp-} ]]; then rm -f -- "$tmp"; fi' EXIT
while :; do
    tmp="$file.pi-tmp-${BASHPID}-${RANDOM}"
    if ( set -o noclobber; : > "$tmp" ) 2>/dev/null; then
        break
    fi
    tmp=
done
if ! printf '%s' "${json:0:target_start}" > "$tmp"; then exit 1; fi
if ! printf '%s' 12 >> "$tmp"; then exit 1; fi
if ! printf '%s' "${json:target_end}" >> "$tmp"; then exit 1; fi
if ! chmod --reference="$file" -- "$tmp"; then exit 1; fi
if ! mv -f -- "$tmp" "$file"; then exit 1; fi
tmp=
trap - EXIT
exit 0

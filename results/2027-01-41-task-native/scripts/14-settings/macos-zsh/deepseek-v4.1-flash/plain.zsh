#!/bin/zsh -f

# Update /sync/enabled in ROOT/settings.json to the JSON boolean true.
# Validates the complete JSON document before writing and replaces only the
# original false token when a change is required.

LC_ALL=C
setopt extendedglob
hexchars='0123456789abcdef'
h4=0
keyhex=''
safe_run_pattern=$'[^\x01-\x1f"\\\\\x80-\xff]##'

die() {
    print -ru2 -- "solution.zsh: $1"
    exit 2
}

append_hex_byte() {
    local b=$1
    local hi=$(( b / 16 ))
    local lo=$(( b % 16 ))
    keyhex+="${hexchars[$((hi + 1))]}${hexchars[$((lo + 1))]}"
}

append_codepoint() {
    local cp=$1 b
    if (( cp <= 0x7F )); then
        append_hex_byte "$cp"
    elif (( cp <= 0x7FF )); then
        b=$(( 0xC0 | (cp >> 6) )); append_hex_byte "$b"
        b=$(( 0x80 | (cp & 0x3F) )); append_hex_byte "$b"
    elif (( cp <= 0xFFFF )); then
        b=$(( 0xE0 | (cp >> 12) )); append_hex_byte "$b"
        b=$(( 0x80 | ((cp >> 6) & 0x3F) )); append_hex_byte "$b"
        b=$(( 0x80 | (cp & 0x3F) )); append_hex_byte "$b"
    else
        b=$(( 0xF0 | (cp >> 18) )); append_hex_byte "$b"
        b=$(( 0x80 | ((cp >> 12) & 0x3F) )); append_hex_byte "$b"
        b=$(( 0x80 | ((cp >> 6) & 0x3F) )); append_hex_byte "$b"
        b=$(( 0x80 | (cp & 0x3F) )); append_hex_byte "$b"
    fi
}

parse_hex4() {
    local j c cc v
    h4=0
    if (( pos + 3 > jlen )); then
        return 1
    fi
    for j in 0 1 2 3; do
        c=${json[$((pos + j))]}
        cc=$(( #c ))
        if (( cc >= 48 && cc <= 57 )); then
            v=$((cc - 48))
        elif (( cc >= 65 && cc <= 70 )); then
            v=$((cc - 55))
        elif (( cc >= 97 && cc <= 102 )); then
            v=$((cc - 87))
        else
            return 1
        fi
        h4=$(( (h4 << 4) | v ))
    done
    pos=$((pos + 4))
    return 0
}

skip_ws() {
    local c code
    while (( pos <= jlen )); do
        c=${json[$pos]}
        code=$(( #c ))
        if (( code == 32 || code == 9 || code == 10 || code == 13 )); then
            pos=$((pos + 1))
        else
            break
        fi
    done
    return 0
}

parse_string() {
    local collect=$1
    local c code e ec cp lo
    local rest run_len rj rb
    if (( pos > jlen )); then
        return 1
    fi
    if [[ ${json[$pos]} != '"' ]]; then
        return 1
    fi
    pos=$((pos + 1))
    if (( collect )); then
        keyhex=''
    fi
    while (( pos <= jlen )); do
        c=${json[$pos]}
        code=$(( #c ))
        if (( code == 34 )); then
            pos=$((pos + 1))
            return 0
        elif (( code < 32 )); then
            return 1
        elif (( code == 92 )); then
            pos=$((pos + 1))
            (( pos <= jlen )) || return 1
            e=${json[$pos]}
            ec=$(( #e ))
            case $ec in
                34)  if (( collect )); then append_hex_byte 34; fi; pos=$((pos + 1)) ;;
                92)  if (( collect )); then append_hex_byte 92; fi; pos=$((pos + 1)) ;;
                47)  if (( collect )); then append_hex_byte 47; fi; pos=$((pos + 1)) ;;
                98)  if (( collect )); then append_hex_byte 8; fi; pos=$((pos + 1)) ;;
                102) if (( collect )); then append_hex_byte 12; fi; pos=$((pos + 1)) ;;
                110) if (( collect )); then append_hex_byte 10; fi; pos=$((pos + 1)) ;;
                114) if (( collect )); then append_hex_byte 13; fi; pos=$((pos + 1)) ;;
                116) if (( collect )); then append_hex_byte 9; fi; pos=$((pos + 1)) ;;
                117)
                    pos=$((pos + 1))
                    parse_hex4 || return 1
                    cp=$h4
                    if (( cp >= 0xD800 && cp <= 0xDBFF )); then
                        (( pos + 1 <= jlen )) || return 1
                        c=${json[$pos]}
                        if (( #c != 92 )); then return 1; fi
                        c=${json[$((pos + 1))]}
                        if (( #c != 117 )); then return 1; fi
                        pos=$((pos + 2))
                        parse_hex4 || return 1
                        lo=$h4
                        if (( lo < 0xDC00 || lo > 0xDFFF )); then
                            return 1
                        fi
                        cp=$(( 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00) ))
                    elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
                        return 1
                    fi
                    if (( collect )); then
                        append_codepoint "$cp"
                    fi
                    ;;
                *)
                    return 1
                    ;;
            esac
        else
            if (( code >= 32 && code < 128 )); then
                rest=${json:$((pos - 1))}
                if [[ $rest == (#b)(${~safe_run_pattern})* ]]; then
                    run_len=${#match[1]}
                    if (( collect )); then
                        for (( rj = 0; rj < run_len; rj++ )); do
                            rb=${rest[$((rj + 1))]}
                            append_hex_byte "$(( #rb ))"
                        done
                    fi
                    pos=$((pos + run_len))
                else
                    if (( collect )); then
                        append_hex_byte "$code"
                    fi
                    pos=$((pos + 1))
                fi
            elif (( code < 128 )); then
                return 1
            elif (( code >= 0xC2 && code <= 0xDF )); then
                (( pos + 1 <= jlen )) || return 1
                c=${json[$((pos + 1))]}
                ec=$(( #c ))
                if (( ec < 0x80 || ec > 0xBF )); then return 1; fi
                if (( collect )); then
                    append_hex_byte "$code"
                    append_hex_byte "$ec"
                fi
                pos=$((pos + 2))
            elif (( code >= 0xE0 && code <= 0xEF )); then
                (( pos + 2 <= jlen )) || return 1
                c=${json[$((pos + 1))]}
                ec=$(( #c ))
                local c3=${json[$((pos + 2))]}
                local ec3=$(( #c3 ))
                if (( ec3 < 0x80 || ec3 > 0xBF )); then return 1; fi
                if (( code == 0xE0 )); then
                    if (( ec < 0xA0 || ec > 0xBF )); then return 1; fi
                elif (( code == 0xED )); then
                    if (( ec < 0x80 || ec > 0x9F )); then return 1; fi
                else
                    if (( ec < 0x80 || ec > 0xBF )); then return 1; fi
                fi
                if (( collect )); then
                    append_hex_byte "$code"
                    append_hex_byte "$ec"
                    append_hex_byte "$ec3"
                fi
                pos=$((pos + 3))
            elif (( code >= 0xF0 && code <= 0xF4 )); then
                (( pos + 3 <= jlen )) || return 1
                c=${json[$((pos + 1))]}
                ec=$(( #c ))
                local c3=${json[$((pos + 2))]}
                local ec3=$(( #c3 ))
                local c4=${json[$((pos + 3))]}
                local ec4=$(( #c4 ))
                if (( ec3 < 0x80 || ec3 > 0xBF || ec4 < 0x80 || ec4 > 0xBF )); then return 1; fi
                if (( code == 0xF0 )); then
                    if (( ec < 0x90 || ec > 0xBF )); then return 1; fi
                elif (( code == 0xF4 )); then
                    if (( ec < 0x80 || ec > 0x8F )); then return 1; fi
                else
                    if (( ec < 0x80 || ec > 0xBF )); then return 1; fi
                fi
                if (( collect )); then
                    append_hex_byte "$code"
                    append_hex_byte "$ec"
                    append_hex_byte "$ec3"
                    append_hex_byte "$ec4"
                fi
                pos=$((pos + 4))
            else
                return 1
            fi
        fi
    done
    return 1
}

parse_literal() {
    local lit=$1 len=${#1}
    if (( pos + len - 1 > jlen )); then
        return 1
    fi
    if [[ ${json:$((pos - 1)):$len} != "$lit" ]]; then
        return 1
    fi
    pos=$((pos + len))
    return 0
}

parse_number() {
    local c code
    (( pos <= jlen )) || return 1
    c=${json[$pos]}
    if [[ $c == '-' ]]; then
        pos=$((pos + 1))
        (( pos <= jlen )) || return 1
        c=${json[$pos]}
    fi
    code=$(( #c ))
    if (( code < 48 || code > 57 )); then
        return 1
    fi
    if [[ $c == '0' ]]; then
        pos=$((pos + 1))
    else
        pos=$((pos + 1))
        while (( pos <= jlen )); do
            c=${json[$pos]}
            code=$(( #c ))
            if (( code >= 48 && code <= 57 )); then
                pos=$((pos + 1))
            else
                break
            fi
        done
    fi
    if (( pos <= jlen )) && [[ ${json[$pos]} == '.' ]]; then
        pos=$((pos + 1))
        (( pos <= jlen )) || return 1
        c=${json[$pos]}
        code=$(( #c ))
        if (( code < 48 || code > 57 )); then
            return 1
        fi
        pos=$((pos + 1))
        while (( pos <= jlen )); do
            c=${json[$pos]}
            code=$(( #c ))
            if (( code >= 48 && code <= 57 )); then
                pos=$((pos + 1))
            else
                break
            fi
        done
    fi
    if (( pos <= jlen )) && { [[ ${json[$pos]} == 'e' ]] || [[ ${json[$pos]} == 'E' ]]; }; then
        pos=$((pos + 1))
        (( pos <= jlen )) || return 1
        c=${json[$pos]}
        if [[ $c == '+' || $c == '-' ]]; then
            pos=$((pos + 1))
            (( pos <= jlen )) || return 1
            c=${json[$pos]}
        fi
        code=$(( #c ))
        if (( code < 48 || code > 57 )); then
            return 1
        fi
        pos=$((pos + 1))
        while (( pos <= jlen )); do
            c=${json[$pos]}
            code=$(( #c ))
            if (( code >= 48 && code <= 57 )); then
                pos=$((pos + 1))
            else
                break
            fi
        done
    fi
    return 0
}

parse_array() {
    local c
    if (( pos > jlen )) || [[ ${json[$pos]} != '[' ]]; then
        return 1
    fi
    pos=$((pos + 1))
    skip_ws
    (( pos <= jlen )) || return 1
    if [[ ${json[$pos]} == ']' ]]; then
        pos=$((pos + 1))
        return 0
    fi
    while true; do
        parse_value normal || return 1
        skip_ws
        (( pos <= jlen )) || return 1
        c=${json[$pos]}
        if [[ $c == ',' ]]; then
            pos=$((pos + 1))
        elif [[ $c == ']' ]]; then
            pos=$((pos + 1))
            return 0
        else
            return 1
        fi
    done
}

parse_object() {
    local role=$1
    local c khex seen='|'
    if (( pos > jlen )) || [[ ${json[$pos]} != '{' ]]; then
        return 1
    fi
    pos=$((pos + 1))
    skip_ws
    (( pos <= jlen )) || return 1
    if [[ ${json[$pos]} == '}' ]]; then
        pos=$((pos + 1))
        if [[ $role == root ]]; then
            (( sync_found )) || return 1
        elif [[ $role == sync ]]; then
            (( enabled_found )) || return 1
        fi
        return 0
    fi
    while true; do
        skip_ws
        (( pos <= jlen )) || return 1
        if [[ ${json[$pos]} != '"' ]]; then
            return 1
        fi
        parse_string 1 || return 1
        khex=$keyhex
        if [[ $seen == *"|$khex|"* ]]; then
            return 1
        fi
        seen+="|$khex|"
        skip_ws
        (( pos <= jlen )) || return 1
        if [[ ${json[$pos]} != ':' ]]; then
            return 1
        fi
        pos=$((pos + 1))
        if [[ $role == root && $khex == 73796e63 ]]; then
            sync_found=1
            parse_value sync || return 1
        elif [[ $role == sync && $khex == 656e61626c6564 ]]; then
            enabled_found=1
            parse_value enabled || return 1
        else
            parse_value normal || return 1
        fi
        skip_ws
        (( pos <= jlen )) || return 1
        c=${json[$pos]}
        if [[ $c == ',' ]]; then
            pos=$((pos + 1))
        elif [[ $c == '}' ]]; then
            pos=$((pos + 1))
            break
        else
            return 1
        fi
    done
    if [[ $role == root ]]; then
        (( sync_found )) || return 1
    elif [[ $role == sync ]]; then
        (( enabled_found )) || return 1
    fi
    return 0
}

parse_value() {
    local role=$1
    local c start
    skip_ws
    (( pos <= jlen )) || return 1
    c=${json[$pos]}
    if [[ $role == root || $role == sync ]]; then
        if [[ $c != '{' ]]; then
            return 1
        fi
        parse_object "$role"
        return $?
    fi
    if [[ $role == enabled ]]; then
        if [[ $c == 't' ]]; then
            parse_literal true || return 1
            return 0
        elif [[ $c == 'f' ]]; then
            start=$pos
            parse_literal false || return 1
            has_false=1
            false_start=$start
            return 0
        else
            return 1
        fi
    fi
    case $c in
        '{') parse_object normal ;;
        '[') parse_array ;;
        '"') parse_string 0 ;;
        't') parse_literal true ;;
        'f') parse_literal false ;;
        'n') parse_literal null ;;
        '-') parse_number ;;
        [0-9]) parse_number ;;
        *) return 1 ;;
    esac
}

if (( $# != 1 )); then
    die "usage: solution.zsh ROOT"
fi
root=$1
if [[ -z $root ]] || [[ -L $root ]] || [[ ! -d $root ]]; then
    die "ROOT is not a directory"
fi
file="$root/settings.json"
if [[ -L $file ]] || [[ ! -f $file ]]; then
    die "settings.json is not a regular file"
fi
if [[ ! -r $file ]]; then
    die "settings.json is not readable"
fi

json=''
IFS= read -r -d '' json < "$file"
read_rc=$?
if (( read_rc != 1 )); then
    # rc 0 means a NUL byte was encountered; anything else is a read error.
    die "malformed settings.json"
fi

jlen=${#json}
pos=1
sync_found=0
enabled_found=0
has_false=0
false_start=0

if ! parse_value root; then
    die "malformed or invalid settings.json"
fi
skip_ws
if (( pos != jlen + 1 )); then
    die "trailing data in settings.json"
fi
if (( enabled_found == 0 )); then
    die "missing /sync/enabled"
fi

if (( has_false == 0 )); then
    exit 0
fi

prefix=${json:0:$((false_start - 1))}
suffix_offset=$((false_start - 1 + 5))
suffix_len=$((jlen - suffix_offset))
suffix=${json:$suffix_offset:$suffix_len}
new_content="${prefix}true${suffix}"
if ! print -rn -- "$new_content" > "$file"; then
    die "failed to write settings.json"
fi
exit 0

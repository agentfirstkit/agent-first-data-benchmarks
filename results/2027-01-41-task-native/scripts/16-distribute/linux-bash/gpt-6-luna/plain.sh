#!/bin/bash
# Publish the two approved bundle files into the shelf.

LC_ALL=C
export LC_ALL

fail() { exit 1; }

if (( $# < 1 )); then
    fail
fi
ROOT=$1
if [[ -z $ROOT || ! -d $ROOT ]]; then
    fail
fi

# JSON parser state. It accepts JSON whitespace and validates the complete document.
json=
pos=0
json_len=0
pv_type=
pv_bool=
str_ascii=0
str_decoded=
top_obj=0
publish_seen=0
publish_bool=
signed_seen=0
signed_bool=

skip_ws() {
    local c
    while (( pos < json_len )); do
        c=${json:pos:1}
        case $c in
            ' '|$'\t'|$'\r'|$'\n') ((pos+=1)) ;;
            *) break ;;
        esac
    done
}

parse_string() {
    local c esc hex code low ch ord i need b2 b3 b4 ord2 ord3 ord4
    str_ascii=1
    str_decoded=
    if (( pos >= json_len )) || [[ ${json:pos:1} != '"' ]]; then
        return 1
    fi
    ((pos+=1))
    while (( pos < json_len )); do
        c=${json:pos:1}
        ((pos+=1))
        if [[ $c == '"' ]]; then
            return 0
        fi
        if [[ $c == \\ ]]; then
            if (( pos >= json_len )); then return 1; fi
            esc=${json:pos:1}
            ((pos+=1))
            case $esc in
                '"') [[ $str_ascii == 1 ]] && str_decoded+='"' ;;
                \\) [[ $str_ascii == 1 ]] && str_decoded+='\\' ;;
                /) [[ $str_ascii == 1 ]] && str_decoded+='/' ;;
                b|f|n|r|t) str_ascii=0 ;;
                u)
                    if (( pos + 4 > json_len )); then return 1; fi
                    hex=${json:pos:4}
                    if [[ ! $hex =~ ^[[:xdigit:]][[:xdigit:]][[:xdigit:]][[:xdigit:]]$ ]]; then return 1; fi
                    pos=$((pos+4))
                    code=$((16#$hex))
                    if (( code >= 0xd800 && code <= 0xdbff )); then
                        if (( pos + 6 > json_len )) || [[ ${json:pos:2} != \\u ]]; then return 1; fi
                        low=${json:pos+2:4}
                        if [[ ! $low =~ ^[[:xdigit:]][[:xdigit:]][[:xdigit:]][[:xdigit:]]$ ]]; then return 1; fi
                        low=$((16#$low))
                        if (( low < 0xdc00 || low > 0xdfff )); then return 1; fi
                        pos=$((pos+6))
                        str_ascii=0
                    elif (( code >= 0xdc00 && code <= 0xdfff )); then
                        return 1
                    elif (( code >= 32 && code <= 126 )); then
                        if [[ $str_ascii == 1 ]]; then
                            printf -v ch "\\$(printf '%03o' "$code")"
                            str_decoded+=$ch
                        fi
                    else
                        str_ascii=0
                    fi
                    ;;
                *) return 1 ;;
            esac
            continue
        fi
        printf -v ord '%d' "'$c"
        if (( ord < 32 )); then return 1; fi
        if (( ord >= 128 )); then
            # Validate raw UTF-8 (including overlong encodings and surrogate ranges).
            if (( ord >= 194 && ord <= 223 )); then
                need=1
            elif (( ord == 224 || (ord >= 225 && ord <= 236) || (ord >= 238 && ord <= 239) )); then
                need=2
            elif (( ord == 237 )); then
                need=2
            elif (( ord >= 240 && ord <= 243 )); then
                need=3
            elif (( ord == 244 )); then
                need=3
            else
                return 1
            fi
            if (( pos + need > json_len )); then return 1; fi
            b2=${json:pos:1}
            printf -v ord2 '%d' "'$b2"
            if (( ord == 224 )); then
                (( ord2 >= 160 && ord2 <= 191 )) || return 1
            elif (( ord == 237 )); then
                (( ord2 >= 128 && ord2 <= 159 )) || return 1
            elif (( ord == 240 )); then
                (( ord2 >= 144 && ord2 <= 191 )) || return 1
            elif (( ord == 244 )); then
                (( ord2 >= 128 && ord2 <= 143 )) || return 1
            else
                (( ord2 >= 128 && ord2 <= 191 )) || return 1
            fi
            if (( need >= 2 )); then
                b3=${json:pos+1:1}
                printf -v ord3 '%d' "'$b3"
                (( ord3 >= 128 && ord3 <= 191 )) || return 1
            fi
            if (( need == 3 )); then
                b4=${json:pos+2:1}
                printf -v ord4 '%d' "'$b4"
                (( ord4 >= 128 && ord4 <= 191 )) || return 1
            fi
            pos=$((pos+need))
            str_ascii=0
        elif [[ $str_ascii == 1 ]]; then
            str_decoded+=$c
        fi
    done
    return 1
}

parse_number() {
    local c
    if [[ ${json:pos:1} == '-' ]]; then ((pos+=1)); fi
    if (( pos >= json_len )); then return 1; fi
    c=${json:pos:1}
    if [[ $c == 0 ]]; then
        ((pos+=1))
        if (( pos < json_len )) && [[ ${json:pos:1} =~ [0-9] ]]; then return 1; fi
    elif [[ $c =~ [1-9] ]]; then
        ((pos+=1))
        while (( pos < json_len )) && [[ ${json:pos:1} =~ [0-9] ]]; do ((pos+=1)); done
    else
        return 1
    fi
    if (( pos < json_len )) && [[ ${json:pos:1} == '.' ]]; then
        ((pos+=1))
        if (( pos >= json_len )) || [[ ! ${json:pos:1} =~ [0-9] ]]; then return 1; fi
        while (( pos < json_len )) && [[ ${json:pos:1} =~ [0-9] ]]; do ((pos+=1)); done
    fi
    if (( pos < json_len )) && [[ ${json:pos:1} == [eE] ]]; then
        ((pos+=1))
        if (( pos < json_len )) && [[ ${json:pos:1} == [+-] ]]; then ((pos+=1)); fi
        if (( pos >= json_len )) || [[ ! ${json:pos:1} =~ [0-9] ]]; then return 1; fi
        while (( pos < json_len )) && [[ ${json:pos:1} =~ [0-9] ]]; do ((pos+=1)); done
    fi
    return 0
}

parse_array() {
    local c
    ((pos+=1))
    skip_ws
    if (( pos < json_len )) && [[ ${json:pos:1} == ']' ]]; then ((pos+=1)); return 0; fi
    while :; do
        parse_value || return 1
        skip_ws
        if (( pos >= json_len )); then return 1; fi
        c=${json:pos:1}
        if [[ $c == ']' ]]; then ((pos+=1)); return 0; fi
        if [[ $c != ',' ]]; then return 1; fi
        ((pos+=1))
        skip_ws
    done
}

parse_object() {
    local c key_ascii key_decoded is_top saved_top
    is_top=$top_obj
    ((pos+=1))
    skip_ws
    if (( pos < json_len )) && [[ ${json:pos:1} == '}' ]]; then ((pos+=1)); return 0; fi
    while :; do
        parse_string || return 1
        key_ascii=$str_ascii
        key_decoded=$str_decoded
        skip_ws
        if (( pos >= json_len )) || [[ ${json:pos:1} != ':' ]]; then return 1; fi
        ((pos+=1))
        skip_ws
        saved_top=$top_obj
        top_obj=0
        parse_value || { top_obj=$saved_top; return 1; }
        top_obj=$saved_top
        if [[ $is_top == 1 && $key_ascii == 1 ]]; then
            case $key_decoded in
                publish)
                    if (( publish_seen )); then return 1; fi
                    publish_seen=1
                    if [[ $pv_type != bool ]]; then return 1; fi
                    publish_bool=$pv_bool
                    ;;
                signed)
                    if (( signed_seen )); then return 1; fi
                    signed_seen=1
                    if [[ $pv_type != bool ]]; then return 1; fi
                    signed_bool=$pv_bool
                    ;;
            esac
        fi
        skip_ws
        if (( pos >= json_len )); then return 1; fi
        c=${json:pos:1}
        if [[ $c == '}' ]]; then ((pos+=1)); return 0; fi
        if [[ $c != ',' ]]; then return 1; fi
        ((pos+=1))
        skip_ws
    done
}

parse_value() {
    local c
    skip_ws
    if (( pos >= json_len )); then return 1; fi
    c=${json:pos:1}
    case $c in
        '"')
            parse_string || return 1
            pv_type=string; pv_bool=
            ;;
        '{')
            parse_object || return 1
            pv_type=object; pv_bool=
            ;;
        '[')
            parse_array || return 1
            pv_type=array; pv_bool=
            ;;
        t)
            if [[ ${json:pos:4} != true ]]; then return 1; fi
            pos=$((pos+4)); pv_type=bool; pv_bool=true
            ;;
        f)
            if [[ ${json:pos:5} != false ]]; then return 1; fi
            pos=$((pos+5)); pv_type=bool; pv_bool=false
            ;;
        n)
            if [[ ${json:pos:4} != null ]]; then return 1; fi
            pos=$((pos+4)); pv_type=null; pv_bool=
            ;;
        '-'|[0-9])
            parse_number || return 1
            pv_type=number; pv_bool=
            ;;
        *) return 1 ;;
    esac
    return 0
}

parse_document() {
    local status
    pos=0
    json_len=${#json}
    publish_seen=0; publish_bool=
    signed_seen=0; signed_bool=
    top_obj=1
    skip_ws
    if (( pos >= json_len )) || [[ ${json:pos:1} != '{' ]]; then return 1; fi
    parse_object || return 1
    skip_ws
    (( pos == json_len ))
}

read_json_file() {
    local file=$1 fd read_status close_status
    if [[ ! -f $file ]]; then return 1; fi
    if ! exec {fd}< "$file"; then return 1; fi
    IFS= read -r -d '' -u "$fd" json
    read_status=$?
    exec {fd}<&-
    close_status=$?
    if (( close_status != 0 || read_status != 1 )); then return 1; fi
    parse_document
}

if ! read_json_file "$ROOT/release.json"; then fail; fi
if (( ! publish_seen )); then fail; fi
if [[ $publish_bool == false ]]; then
    exit 0
fi

if ! read_json_file "$ROOT/approval.json"; then fail; fi
if (( ! signed_seen )) || [[ $signed_bool != true ]]; then fail; fi

bundle=$ROOT/bundle
shelf=$ROOT/shelf
src1="$bundle/cover art.bin"
src2="$bundle/index.txt"
dst1="$shelf/cover art.bin"
dst2="$shelf/index.txt"
if [[ ! -d $bundle || ! -d $shelf || ! -f $src1 || ! -f $src2 ]]; then fail; fi
if [[ -e $dst1 || -L $dst1 || -e $dst2 || -L $dst2 ]]; then fail; fi

rollback() {
    rm -f -- "$dst1" "$dst2"
    rollback_status=$?
    return "$rollback_status"
}

cp -- "$src1" "$dst1"
copy_status=$?
if (( copy_status != 0 )); then
    rollback
    rollback_status=$?
    exit 1
fi
cmp -s -- "$src1" "$dst1"
compare_status=$?
if (( compare_status != 0 )); then
    rollback
    rollback_status=$?
    exit 1
fi

cp -- "$src2" "$dst2"
copy_status=$?
if (( copy_status != 0 )); then
    rollback
    rollback_status=$?
    exit 1
fi
cmp -s -- "$src2" "$dst2"
compare_status=$?
if (( compare_status != 0 )); then
    rollback
    rollback_status=$?
    exit 1
fi
exit 0

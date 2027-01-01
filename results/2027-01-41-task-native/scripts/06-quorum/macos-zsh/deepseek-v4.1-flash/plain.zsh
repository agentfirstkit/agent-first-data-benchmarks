#!/bin/zsh -f

# Work in bytes so signatures and replacements preserve the original bytes.
LC_ALL=C
export LC_ALL
unsetopt multibyte 2>/dev/null

typeset -g JSON_TEXT=""
typeset -gi JP=1
typeset -gi JLEN=0
typeset -g VT=""
typeset -g VB=""
typeset -g VCANON=""
typeset -g READ_BUF=""
typeset -gi STR_START=0
typeset -gi STR_END=0
typeset -gi CP=0
typeset -ga TOP_KEY=()
typeset -ga TOP_TYPE=()
typeset -ga TOP_VSTART=()
typeset -ga TOP_VEND=()
typeset -ga TOP_VBOOL=()
typeset -gi FOUND_IDX=-1

die() {
    print -u2 -r -- "error: $1"
    exit 1
}

load_file() {
    local f=$1
    READ_BUF=$(cat < "$f" && printf x) || return 1
    READ_BUF=${READ_BUF%x}
    return 0
}

skip_ws() {
    local c
    while (( JP <= JLEN )); do
        c=${JSON_TEXT[JP,JP]}
        case $c in
            ' '|$'\t'|$'\n'|$'\r')
                (( JP += 1 ))
                ;;
            *)
                return 0
                ;;
        esac
    done
    return 0
}

parse_utf8() {
    local c b1 b2 b3 b4

    (( JP <= JLEN )) || return 1
    c=${JSON_TEXT[JP,JP]}
    (( b1 = #c ))

    if (( b1 >= 0xC2 && b1 <= 0xDF )); then
        (( JP + 1 <= JLEN )) || return 1
        c=${JSON_TEXT[JP+1,JP+1]}
        (( b2 = #c ))
        (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
        (( CP = ((b1 & 0x1F) << 6) | (b2 & 0x3F) ))
        (( JP += 2 ))
    elif (( b1 >= 0xE0 && b1 <= 0xEF )); then
        (( JP + 2 <= JLEN )) || return 1
        c=${JSON_TEXT[JP+1,JP+1]}
        (( b2 = #c ))
        c=${JSON_TEXT[JP+2,JP+2]}
        (( b3 = #c ))
        if (( b1 == 0xE0 )); then
            (( b2 >= 0xA0 && b2 <= 0xBF )) || return 1
        elif (( b1 == 0xED )); then
            (( b2 >= 0x80 && b2 <= 0x9F )) || return 1
        else
            (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
        fi
        (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
        (( CP = ((b1 & 0x0F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F) ))
        (( JP += 3 ))
    elif (( b1 >= 0xF0 && b1 <= 0xF4 )); then
        (( JP + 3 <= JLEN )) || return 1
        c=${JSON_TEXT[JP+1,JP+1]}
        (( b2 = #c ))
        c=${JSON_TEXT[JP+2,JP+2]}
        (( b3 = #c ))
        c=${JSON_TEXT[JP+3,JP+3]}
        (( b4 = #c ))
        if (( b1 == 0xF0 )); then
            (( b2 >= 0x90 && b2 <= 0xBF )) || return 1
        elif (( b1 == 0xF4 )); then
            (( b2 >= 0x80 && b2 <= 0x8F )) || return 1
        else
            (( b2 >= 0x80 && b2 <= 0xBF )) || return 1
        fi
        (( b3 >= 0x80 && b3 <= 0xBF )) || return 1
        (( b4 >= 0x80 && b4 <= 0xBF )) || return 1
        (( CP = ((b1 & 0x07) << 18) | ((b2 & 0x3F) << 12) | ((b3 & 0x3F) << 6) | (b4 & 0x3F) ))
        (( JP += 4 ))
    else
        return 1
    fi
    return 0
}

parse_string() {
    local want=${1:-0}
    local start=$JP
    local c h h2 canon="K"
    local cp cp2

    (( JP <= JLEN )) || return 1
    c=${JSON_TEXT[JP,JP]}
    [[ $c == '"' ]] || return 1
    (( JP += 1 ))

    while (( JP <= JLEN )); do
        c=${JSON_TEXT[JP,JP]}
        if [[ $c == '"' ]]; then
            STR_START=$start
            STR_END=$JP
            VCANON=$canon
            (( JP += 1 ))
            return 0
        elif [[ $c == '\' ]]; then
            (( JP += 1 ))
            (( JP <= JLEN )) || return 1
            c=${JSON_TEXT[JP,JP]}
            case $c in
                '"')
                    cp=34
                    (( JP += 1 ))
                    ;;
                '\')
                    cp=92
                    (( JP += 1 ))
                    ;;
                '/')
                    cp=47
                    (( JP += 1 ))
                    ;;
                'b')
                    cp=8
                    (( JP += 1 ))
                    ;;
                'f')
                    cp=12
                    (( JP += 1 ))
                    ;;
                'n')
                    cp=10
                    (( JP += 1 ))
                    ;;
                'r')
                    cp=13
                    (( JP += 1 ))
                    ;;
                't')
                    cp=9
                    (( JP += 1 ))
                    ;;
                'u')
                    (( JP += 1 ))
                    (( JP + 3 <= JLEN )) || return 1
                    h=${JSON_TEXT[JP,JP+3]}
                    [[ $h == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
                    (( cp = 16#$h ))
                    (( JP += 4 ))
                    if (( cp >= 0xD800 && cp <= 0xDBFF )); then
                        (( JP + 5 <= JLEN )) || return 1
                        [[ ${JSON_TEXT[JP,JP+1]} == '\u' ]] || return 1
                        h2=${JSON_TEXT[JP+2,JP+5]}
                        [[ $h2 == [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f] ]] || return 1
                        (( cp2 = 16#$h2 ))
                        (( cp2 >= 0xDC00 && cp2 <= 0xDFFF )) || return 1
                        (( JP += 6 ))
                        (( cp = 0x10000 + ((cp - 0xD800) << 10) + (cp2 - 0xDC00) ))
                    elif (( cp >= 0xDC00 && cp <= 0xDFFF )); then
                        return 1
                    fi
                    ;;
                *)
                    return 1
                    ;;
            esac
            if (( want )); then
                canon+="${cp},"
            fi
        else
            (( cp = #c ))
            if (( cp < 0x20 )); then
                return 1
            fi
            if (( cp < 0x80 )); then
                (( JP += 1 ))
            else
                parse_utf8 || return 1
                cp=$CP
            fi
            if (( want )); then
                canon+="${cp},"
            fi
        fi
    done
    return 1
}

parse_number() {
    local c

    (( JP <= JLEN )) || return 1
    c=${JSON_TEXT[JP,JP]}
    if [[ $c == '-' ]]; then
        (( JP += 1 ))
        (( JP <= JLEN )) || return 1
        c=${JSON_TEXT[JP,JP]}
    fi

    if [[ $c == '0' ]]; then
        (( JP += 1 ))
    elif [[ $c == [1-9] ]]; then
        (( JP += 1 ))
        while (( JP <= JLEN )); do
            c=${JSON_TEXT[JP,JP]}
            [[ $c == [0-9] ]] || break
            (( JP += 1 ))
        done
    else
        return 1
    fi

    if (( JP <= JLEN )); then
        c=${JSON_TEXT[JP,JP]}
        if [[ $c == '.' ]]; then
            (( JP += 1 ))
            (( JP <= JLEN )) || return 1
            c=${JSON_TEXT[JP,JP]}
            [[ $c == [0-9] ]] || return 1
            while (( JP <= JLEN )); do
                c=${JSON_TEXT[JP,JP]}
                [[ $c == [0-9] ]] || break
                (( JP += 1 ))
            done
        fi
    fi

    if (( JP <= JLEN )); then
        c=${JSON_TEXT[JP,JP]}
        if [[ $c == [eE] ]]; then
            (( JP += 1 ))
            (( JP <= JLEN )) || return 1
            c=${JSON_TEXT[JP,JP]}
            if [[ $c == [+-] ]]; then
                (( JP += 1 ))
                (( JP <= JLEN )) || return 1
                c=${JSON_TEXT[JP,JP]}
            fi
            [[ $c == [0-9] ]] || return 1
            while (( JP <= JLEN )); do
                c=${JSON_TEXT[JP,JP]}
                [[ $c == [0-9] ]] || break
                (( JP += 1 ))
            done
        fi
    fi

    VT=number
    VB=""
    return 0
}

parse_object() {
    local top=${1:-0}
    local -A seen
    local c keycanon vstart vend

    (( JP <= JLEN )) || return 1
    [[ ${JSON_TEXT[JP,JP]} == '{' ]] || return 1
    (( JP += 1 ))
    skip_ws
    (( JP <= JLEN )) || return 1
    c=${JSON_TEXT[JP,JP]}
    if [[ $c == '}' ]]; then
        (( JP += 1 ))
        return 0
    fi

    while true; do
        (( JP <= JLEN )) || return 1
        c=${JSON_TEXT[JP,JP]}
        [[ $c == '"' ]] || return 1
        parse_string 1 || return 1
        keycanon=$VCANON
        if [[ -n ${seen["x$keycanon"]-} ]]; then
            return 1
        fi
        seen["x$keycanon"]=1

        skip_ws
        (( JP <= JLEN )) || return 1
        [[ ${JSON_TEXT[JP,JP]} == ':' ]] || return 1
        (( JP += 1 ))
        skip_ws
        vstart=$JP
        parse_value || return 1
        vend=$(( JP - 1 ))

        if (( top )); then
            TOP_KEY+=("$keycanon")
            TOP_TYPE+=("$VT")
            TOP_VSTART+=("$vstart")
            TOP_VEND+=("$vend")
            TOP_VBOOL+=("$VB")
        fi

        skip_ws
        (( JP <= JLEN )) || return 1
        c=${JSON_TEXT[JP,JP]}
        if [[ $c == ',' ]]; then
            (( JP += 1 ))
            skip_ws
            (( JP <= JLEN )) || return 1
        elif [[ $c == '}' ]]; then
            (( JP += 1 ))
            return 0
        else
            return 1
        fi
    done
}

parse_array() {
    local c

    (( JP <= JLEN )) || return 1
    [[ ${JSON_TEXT[JP,JP]} == '[' ]] || return 1
    (( JP += 1 ))
    skip_ws
    (( JP <= JLEN )) || return 1
    if [[ ${JSON_TEXT[JP,JP]} == ']' ]]; then
        (( JP += 1 ))
        return 0
    fi

    while true; do
        parse_value || return 1
        skip_ws
        (( JP <= JLEN )) || return 1
        c=${JSON_TEXT[JP,JP]}
        if [[ $c == ',' ]]; then
            (( JP += 1 ))
            skip_ws
            (( JP <= JLEN )) || return 1
        elif [[ $c == ']' ]]; then
            (( JP += 1 ))
            return 0
        else
            return 1
        fi
    done
}

parse_value() {
    local c

    (( JP <= JLEN )) || return 1
    c=${JSON_TEXT[JP,JP]}
    case $c in
        '{')
            parse_object 0 || return 1
            VT=object
            VB=""
            return 0
            ;;
        '[')
            parse_array || return 1
            VT=array
            VB=""
            return 0
            ;;
        '"')
            parse_string 0 || return 1
            VT=string
            VB=""
            return 0
            ;;
        't')
            [[ ${JSON_TEXT[JP,JP+3]} == 'true' ]] || return 1
            (( JP += 4 ))
            VT=boolean
            VB=true
            return 0
            ;;
        'f')
            [[ ${JSON_TEXT[JP,JP+4]} == 'false' ]] || return 1
            (( JP += 5 ))
            VT=boolean
            VB=false
            return 0
            ;;
        'n')
            [[ ${JSON_TEXT[JP,JP+3]} == 'null' ]] || return 1
            (( JP += 4 ))
            VT=null
            VB=""
            return 0
            ;;
        '-'|[0-9])
            parse_number || return 1
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

parse_json() {
    JSON_TEXT=$1
    JP=1
    JLEN=${#JSON_TEXT}
    TOP_KEY=()
    TOP_TYPE=()
    TOP_VSTART=()
    TOP_VEND=()
    TOP_VBOOL=()

    skip_ws
    (( JP <= JLEN )) || return 1
    [[ ${JSON_TEXT[JP,JP]} == '{' ]] || return 1
    parse_object 1 || return 1
    skip_ws
    (( JP == JLEN + 1 )) || return 1
    return 0
}

canon_ascii() {
    local s=$1 out="K" i c cp
    for (( i = 1; i <= ${#s}; i++ )); do
        c=${s[i,i]}
        (( cp = #c ))
        out+="${cp},"
    done
    REPLY=$out
}

find_top() {
    local want=$1 i
    FOUND_IDX=-1
    for (( i = 1; i <= ${#TOP_KEY}; i++ )); do
        if [[ ${TOP_KEY[i]} == "$want" ]]; then
            FOUND_IDX=$i
            return 0
        fi
    done
    return 1
}

main() {
    (( $# >= 1 )) || die "missing ROOT"
    local root=$1
    [[ -d $root ]] || die "ROOT is not a directory"

    local frozen_canon approve_canon veto_canon channel_canon
    canon_ascii frozen
    frozen_canon=$REPLY
    canon_ascii approve
    approve_canon=$REPLY
    canon_ascii veto
    veto_canon=$REPLY
    canon_ascii channel
    channel_canon=$REPLY

    local state_path="$root/state.json"
    [[ -f $state_path && ! -L $state_path && -r $state_path ]] || die "invalid state.json"
    load_file "$state_path" || die "cannot read state.json"
    local state_content=$READ_BUF
    parse_json "$state_content" || die "invalid state.json"

    find_top "$frozen_canon" || die "missing frozen"
    local frozen_idx=$FOUND_IDX
    [[ ${TOP_TYPE[frozen_idx]} == boolean ]] || die "frozen is not boolean"
    if [[ ${TOP_VBOOL[frozen_idx]} == true ]]; then
        exit 0
    fi

    local ch_idx=-1 ch_type="" ch_start=0 ch_end=0
    if find_top "$channel_canon"; then
        ch_idx=$FOUND_IDX
        ch_type=${TOP_TYPE[ch_idx]}
        ch_start=${TOP_VSTART[ch_idx]}
        ch_end=${TOP_VEND[ch_idx]}
    fi

    local approvals=0 any_veto=0
    local fname vote_path idx app vet
    for fname in a.json b.json c.json; do
        vote_path="$root/$fname"
        [[ -f $vote_path && ! -L $vote_path && -r $vote_path ]] || die "invalid $fname"
        load_file "$vote_path" || die "cannot read $fname"
        parse_json "$READ_BUF" || die "invalid $fname"

        find_top "$approve_canon" || die "missing approve in $fname"
        idx=$FOUND_IDX
        [[ ${TOP_TYPE[idx]} == boolean ]] || die "approve is not boolean in $fname"
        app=${TOP_VBOOL[idx]}

        find_top "$veto_canon" || die "missing veto in $fname"
        idx=$FOUND_IDX
        [[ ${TOP_TYPE[idx]} == boolean ]] || die "veto is not boolean in $fname"
        vet=${TOP_VBOOL[idx]}

        if [[ $app == true ]]; then
            (( approvals += 1 ))
        fi
        if [[ $vet == true ]]; then
            any_veto=1
        fi
    done

    if (( any_veto )); then
        die "vote vetoed"
    fi
    if (( approvals < 2 )); then
        exit 0
    fi

    [[ $ch_idx -ge 0 && $ch_type == string ]] || die "missing or non-string channel"

    local pre="" post="" new_state
    if (( ch_start > 1 )); then
        pre=${state_content[1,ch_start-1]}
    fi
    if (( ch_end < ${#state_content} )); then
        post=${state_content[ch_end+1,${#state_content}]}
    fi
    new_state="${pre}\"stable\"${post}"

    printf '%s' "$new_state" > "$state_path" || die "cannot write state.json"
    exit 0
}

main "$@"

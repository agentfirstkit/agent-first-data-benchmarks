#!/bin/bash

# Produce ROOT/ready.json from ROOT/jobs.csv.
export LC_ALL=C

if (( $# < 1 )) || [[ -z $1 ]]; then
    printf '%s\n' 'usage: solution.sh ROOT [ARGS...]' >&2
    exit 1
fi
root=$1
while [[ ${#root} -gt 1 && $root == */ ]]; do root=${root%/}; done
if [[ ! -d $root || -L $root ]]; then
    printf '%s\n' 'ROOT must be a directory without a link' >&2
    exit 1
fi
input=$root/jobs.csv
output=$root/ready.json
if [[ ! -f $input || -L $input ]]; then
    printf '%s\n' 'jobs.csv must be a regular file without a link' >&2
    exit 1
fi
if [[ -e $output || -L $output ]]; then
    if [[ ! -f $output || -L $output ]]; then
        printf '%s\n' 'ready.json must be a regular file if it exists' >&2
        exit 1
    fi
fi
if ! iconv -f UTF-8 -t UTF-8 -- "$input" >/dev/null; then
    printf '%s\n' 'jobs.csv is not valid UTF-8' >&2
    exit 1
fi

header_seen=0
header_count=0
id_index=-1
state_index=-1
title_index=-1
fields=()
ready_ids=()
ready_titles=()
field=''
state=0                 # 0=start, 1=unquoted, 2=quoted, 3=after closing quote
pending_cr=0
quoted_cr=0
row_pending=0
parse_ok=1

process_row() {
    local i j name
    if (( ! header_seen )); then
        header_count=${#fields[@]}
        if (( header_count == 0 )); then return 1; fi
        for ((i=0; i<header_count; i++)); do
            name=${fields[i]}
            if [[ -z $name ]]; then return 1; fi
            for ((j=0; j<i; j++)); do
                if [[ ${fields[j]} == "$name" ]]; then return 1; fi
            done
            case $name in
                id) id_index=$i ;;
                state) state_index=$i ;;
                title) title_index=$i ;;
            esac
        done
        if (( id_index < 0 || state_index < 0 || title_index < 0 )); then return 1; fi
        header_seen=1
        return 0
    fi
    if (( ${#fields[@]} != header_count )); then return 1; fi
    if [[ ${fields[state_index]} == ready ]]; then
        ready_ids+=("${fields[id_index]}")
        ready_titles+=("${fields[title_index]}")
    fi
    return 0
}

finish_row() {
    fields+=("$field")
    field=''
    state=0
    if ! process_row; then parse_ok=0; fi
    fields=()
}

# iconv above validates the complete byte stream. od gives a byte-safe stream
# so Bash never has to interpret input according to shell quoting rules.
exec {byte_fd}< <(od -An -v -tu1 -- "$input")
od_pid=$!
while IFS= read -r byte_line <&$byte_fd; do
    for byte in $byte_line; do
        if (( ! parse_ok )); then continue; fi
        if (( byte == 0 )); then parse_ok=0; continue; fi
        printf -v oct '%03o' "$byte"
        printf -v ch "\\$oct"
        row_pending=1

        if (( quoted_cr )); then
            if (( byte != 10 )); then parse_ok=0; continue; fi
            field+=$'\r\n'
            quoted_cr=0
            continue
        fi
        if (( state == 2 )); then
            if (( byte == 34 )); then
                state=3
            elif (( byte == 13 )); then
                quoted_cr=1
            else
                field+=$ch
            fi
            continue
        fi
        if (( pending_cr )); then
            if (( byte != 10 )); then parse_ok=0; continue; fi
            pending_cr=0
            finish_row
            row_pending=0
            continue
        fi
        if (( byte == 13 )); then
            pending_cr=1
            continue
        fi
        if (( byte == 10 )); then
            finish_row
            row_pending=0
            continue
        fi

        case $state in
            0)
                if (( byte == 44 )); then
                    fields+=("$field"); field=''
                elif (( byte == 34 )); then
                    state=2
                else
                    state=1; field+=$ch
                fi
                ;;
            1)
                if (( byte == 44 )); then
                    fields+=("$field"); field=''; state=0
                elif (( byte == 34 )); then
                    parse_ok=0
                else
                    field+=$ch
                fi
                ;;
            3)
                if (( byte == 34 )); then
                    field+='"'; state=2
                elif (( byte == 44 )); then
                    fields+=("$field"); field=''; state=0
                else
                    parse_ok=0
                fi
                ;;
        esac
    done
done
exec {byte_fd}<&-
if ! wait "$od_pid"; then
    parse_ok=0
fi
if (( parse_ok )); then
    if (( pending_cr || quoted_cr || state == 2 )); then
        parse_ok=0
    elif (( row_pending )); then
        finish_row
    fi
fi
if (( ! parse_ok || ! header_seen )); then
    printf '%s\n' 'invalid CSV input' >&2
    exit 1
fi

json_escape() {
    local s=$1 i c n
    json_result=''
    for ((i=0; i<${#s}; i++)); do
        c=${s:i:1}
        case $c in
            '"') json_result+='\"' ;;
            '\') json_result+='\\' ;;
            $'\b') json_result+='\b' ;;
            $'\f') json_result+='\f' ;;
            $'\n') json_result+='\n' ;;
            $'\r') json_result+='\r' ;;
            $'\t') json_result+='\t' ;;
            *)
                printf -v n '%d' "'$c"
                if (( n < 32 )); then
                    printf -v c '\\u%04x' "$n"
                fi
                json_result+=$c
                ;;
        esac
    done
}

tmp=''
cleanup() {
    if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
tmp=$(mktemp -- "$root/.ready.json.XXXXXX") || {
    printf '%s\n' 'could not create report temporary file' >&2
    exit 1
}

if ! printf '[' >"$tmp"; then
    printf '%s\n' 'could not write report' >&2
    exit 1
fi
for ((i=0; i<${#ready_ids[@]}; i++)); do
    json_escape "${ready_ids[i]}"
    escaped_id=$json_result
    json_escape "${ready_titles[i]}"
    escaped_title=$json_result
    if (( i > 0 )); then
        if ! printf ',' >>"$tmp"; then exit 1; fi
    fi
    if ! printf '{"id":"%s","title":"%s"}' "$escaped_id" "$escaped_title" >>"$tmp"; then
        printf '%s\n' 'could not write report' >&2
        exit 1
    fi
done
if ! printf ']\n' >>"$tmp"; then
    printf '%s\n' 'could not write report' >&2
    exit 1
fi
if ! mv -f -- "$tmp" "$output"; then
    printf '%s\n' 'could not replace report' >&2
    exit 1
fi
tmp=''
exit 0

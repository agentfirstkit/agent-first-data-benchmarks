#!/bin/bash
# Update the state column in ROOT/jobs.tsv while preserving all other bytes.

set -o pipefail

fail() { exit 1; }

[[ $# -eq 2 ]] || fail
root=$1
id=$2
cd -- "$root" || fail
[[ -f jobs.tsv && ! -L jobs.tsv ]] || fail

# Reject bytes Bash cannot faithfully retain, then validate UTF-8 before parsing.
if od -An -v -tu1 jobs.tsv | grep -Eq '(^|[[:space:]])0([[:space:]]|$)'; then
    fail
else
    rc=$?
    [[ $rc -eq 1 ]] || fail
fi
iconv -f UTF-8 -t UTF-8 jobs.tsv >/dev/null || fail
printf '%s' "$id" | iconv -f UTF-8 -t UTF-8 >/dev/null || fail

# Use afdata's TSV parser and exact-string selector as an independent check that
# exactly one table record has the requested id. Our byte-preserving parser below
# additionally enforces the exact header and width rules required by this format.
af_rows=$(afdata query jobs.tsv --input-format tsv --max-input-bytes 9007199254740991 --where /id --equals-text="$id" --require-count 1 --raw) || fail
[[ -n $af_rows && ${af_rows:0:1} == '[' ]] || fail

# CSV/TSV parser state. A field's raw spelling and decoded value are retained
# separately so the selected field alone can be replaced.
declare -a row_raw row_value
field_raw=
field_value=
csv_state=0
row_number=0
header_ready=0
matches=0
id_index=-1
state_index=-1
header_width=0
matched_state=
matched_quoted=0

append_field() {
    row_raw+=("$field_raw")
    row_value+=("$field_value")
    field_raw=
    field_value=
    csv_state=0
}

finish_record() {
    local ending=$1 i j name found
    append_field
    ((row_number += 1))

    if (( ! header_ready )); then
        header_width=${#row_value[@]}
        (( header_width > 0 )) || return 1
        for ((i=0; i<header_width; i++)); do
            name=${row_value[i]}
            [[ -n $name ]] || return 1
            for ((j=0; j<i; j++)); do
                [[ ${row_value[j]} != "$name" ]] || return 1
            done
            if [[ $name == id ]]; then id_index=$i; fi
            if [[ $name == state ]]; then state_index=$i; fi
        done
        (( id_index >= 0 && state_index >= 0 )) || return 1
        header_ready=1
        if [[ $emit == 1 ]]; then
            for ((i=0; i<header_width; i++)); do
                if (( i != 0 )); then printf '\t' || return 1; fi
                printf '%s' "${row_raw[i]}" || return 1
            done
            printf '%s' "$ending" || return 1
        fi
    else
        (( ${#row_value[@]} == header_width )) || return 1
        if [[ ${row_value[id_index]} == "$id" ]]; then
            if [[ $emit == 0 ]]; then
                ((matches += 1))
                matched_state=${row_value[state_index]}
                matched_quoted=0
                [[ ${row_raw[state_index]:0:1} == '"' ]] && matched_quoted=1
            fi
        fi
        if [[ $emit == 1 ]]; then
            for ((i=0; i<header_width; i++)); do
                if (( i != 0 )); then printf '\t' || return 1; fi
                if (( i == state_index )) && [[ ${row_value[id_index]} == "$id" ]]; then
                    if [[ ${row_raw[i]:0:1} == '"' ]]; then
                        printf '"done"' || return 1
                    else
                        printf 'done' || return 1
                    fi
                else
                    printf '%s' "${row_raw[i]}" || return 1
                fi
            done
            printf '%s' "$ending" || return 1
        fi
    fi
    row_raw=()
    row_value=()
    return 0
}

parse_file() {
    local emit=$1 line rc got_lf crlf i ch ending
    field_raw=
    field_value=
    csv_state=0
    row_raw=()
    row_value=()
    row_number=0
    header_ready=0
    while :; do
        line=
        IFS= read -r line
        rc=$?
        if (( rc != 0 )) && [[ -z $line ]]; then
            break
        fi
        if (( rc == 0 )); then got_lf=1; else got_lf=0; fi
        crlf=0
        if (( got_lf )) && [[ $line == *$'\r' ]]; then
            line=${line%$'\r'}
            crlf=1
        fi
        for ((i=0; i<${#line}; i++)); do
            ch=${line:i:1}
            case $csv_state in
                0)
                    if [[ $ch == '"' ]]; then
                        field_raw+=$ch
                        csv_state=2
                    elif [[ $ch == $'\t' ]]; then
                        append_field
                    else
                        field_raw+=$ch
                        field_value+=$ch
                        csv_state=1
                    fi
                    ;;
                1)
                    if [[ $ch == '"' ]]; then return 1
                    elif [[ $ch == $'\t' ]]; then append_field
                    else
                        field_raw+=$ch
                        field_value+=$ch
                    fi
                    ;;
                2)
                    field_raw+=$ch
                    if [[ $ch == '"' ]]; then csv_state=3
                    else field_value+=$ch
                    fi
                    ;;
                3)
                    if [[ $ch == '"' ]]; then
                        field_raw+=$ch
                        field_value+='"'
                        csv_state=2
                    elif [[ $ch == $'\t' ]]; then append_field
                    else return 1
                    fi
                    ;;
                *) return 1 ;;
            esac
        done
        if (( csv_state == 2 )); then
            (( got_lf )) || return 1
            if (( crlf )); then
                field_raw+=$'\r\n'
                field_value+=$'\r\n'
            else
                field_raw+=$'\n'
                field_value+=$'\n'
            fi
            continue
        fi
        if (( got_lf )); then
            if (( crlf )); then ending=$'\r\n'; else ending=$'\n'; fi
        else
            ending=
        fi
        finish_record "$ending" || return 1
    done < jobs.tsv
    (( csv_state != 2 )) || return 1
    return 0
}

emit=0
parse_file "$emit" || fail
(( header_ready && matches == 1 )) || fail
[[ $matched_state == done ]] && exit 0

# Stage beside the input for an atomic replacement. No staging file is created
# until all validation and matching have succeeded.
tmp=$(mktemp -- ./.jobs.tsv.tmp.XXXXXXXX) || fail
cleanup() {
    if [[ -n ${tmp-} && -e $tmp ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' HUP INT TERM
chmod --reference=jobs.tsv -- "$tmp" || fail
emit=1
parse_file "$emit" > "$tmp" || fail
mv -f -- "$tmp" jobs.tsv || fail
tmp=
trap - EXIT HUP INT TERM
exit 0

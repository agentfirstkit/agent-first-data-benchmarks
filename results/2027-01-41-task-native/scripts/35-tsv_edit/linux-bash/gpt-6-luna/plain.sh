#!/bin/bash

# Update exactly one CSV/TSV record while preserving all unrelated bytes.

if (( $# != 2 )); then
    printf 'usage: %s ROOT ID\n' "$0" >&2
    exit 2
fi
root=$1
id=$2
set -o pipefail
if ! cd -- "$root"; then
    printf 'invalid root directory\n' >&2
    exit 1
fi
if [[ ! -f jobs.tsv ]]; then
    printf 'jobs.tsv is not a regular file\n' >&2
    exit 1
fi

# Validate UTF-8 before interpreting any bytes.
iconv -f UTF-8 -t UTF-8 -- jobs.tsv >/dev/null 2>&1
status=$?
if (( status != 0 )); then
    printf 'jobs.tsv is not valid UTF-8\n' >&2
    exit 1
fi

# od gives a representation that can safely carry every byte, including NUL.
dump=$(od -An -v -tu1 -- jobs.tsv)
status=$?
if (( status != 0 )); then
    printf 'could not read jobs.tsv\n' >&2
    exit 1
fi
set -f
IFS=$' \t\n'
bytes=()
for token in $dump; do
    bytes+=( "$((10#$token))" )
done
n=${#bytes[@]}

# Keep the ID as bytes too; a NUL cannot occur in a shell argument.
id_dump=$(printf '%s' "$id" | od -An -v -tu1)
status=$?
if (( status != 0 )); then
    printf 'could not read ID argument\n' >&2
    exit 1
fi
id_bytes=()
for token in $id_dump; do
    id_bytes+=( "$((10#$token))" )
done
id_len=${#id_bytes[@]}

# Parse one RFC-style double-quoted TSV record. Globals: p, fstart, fend,
# fquoted, nf. Field offsets are byte offsets; fend excludes the delimiter.
parse_record() {
    fstart=()
    fend=()
    fquoted=()
    nf=0
    while :; do
        local start=$p quoted=0 closed=0 b
        start=$p
        if (( p < n )) && (( bytes[p] == 34 )); then
            quoted=1
            ((p++))
            while (( p < n )); do
                b=${bytes[p]}
                if (( b == 34 )); then
                    if (( p + 1 < n )) && (( bytes[p+1] == 34 )); then
                        ((p+=2))
                    else
                        ((p++))
                        closed=1
                        break
                    fi
                else
                    ((p++))
                fi
            done
            if (( closed == 0 )); then
                return 1
            fi
            if (( p < n )); then
                b=${bytes[p]}
                if (( b != 9 && b != 10 && b != 13 )); then
                    return 1
                fi
                if (( b == 13 )) && { (( p + 1 >= n )) || (( bytes[p+1] != 10 )); }; then
                    return 1
                fi
            fi
        else
            while (( p < n )); do
                b=${bytes[p]}
                if (( b == 9 || b == 10 )); then
                    break
                fi
                if (( b == 13 )); then
                    if (( p + 1 >= n )) || (( bytes[p+1] != 10 )); then
                        return 1
                    fi
                    break
                fi
                if (( b == 34 )); then
                    return 1
                fi
                ((p++))
            done
        fi
        fstart[nf]=$start
        fend[nf]=$p
        fquoted[nf]=$quoted
        ((nf++))

        if (( p >= n )); then
            return 0
        fi
        b=${bytes[p]}
        if (( b == 9 )); then
            ((p++))
            continue
        fi
        if (( b == 10 )); then
            ((p++))
            return 0
        fi
        if (( b == 13 )); then
            if (( p + 1 >= n )) || (( bytes[p+1] != 10 )); then
                return 1
            fi
            ((p+=2))
            return 0
        fi
        return 1
    done
}

# Decode a field to lowercase hex, sufficient to compare arbitrary UTF-8
# header names without losing NUL bytes in Bash variables.
field_to_hex() {
    local i=$1 end=$2 quoted=$3 b h
    decoded_hex=''
    if (( quoted )); then
        ((i++))
        ((end--))
    fi
    while (( i < end )); do
        b=${bytes[i]}
        if (( quoted && b == 34 )); then
            ((i++))
        fi
        printf -v h '%02x' "$b" || return 1
        decoded_hex+=$h
        ((i++))
    done
    return 0
}

field_matches_id() {
    local i=$1 end=$2 quoted=$3 k=0 b
    if (( quoted )); then
        ((i++))
        ((end--))
    fi
    while (( i < end )); do
        b=${bytes[i]}
        if (( quoted && b == 34 )); then
            ((i++))
        fi
        if (( k >= id_len )) || (( b != id_bytes[k] )); then
            return 1
        fi
        ((k++))
        ((i++))
    done
    (( k == id_len ))
}

field_is_done() {
    local i=$1 end=$2 quoted=$3 k=0 b
    local expected=(100 111 110 101)
    if (( quoted )); then
        ((i++))
        ((end--))
    fi
    while (( i < end )); do
        b=${bytes[i]}
        if (( quoted && b == 34 )); then
            ((i++))
        fi
        if (( k >= 4 )) || (( b != expected[k] )); then
            return 1
        fi
        ((k++))
        ((i++))
    done
    (( k == 4 ))
}

if (( n == 0 )); then
    printf 'jobs.tsv is empty\n' >&2
    exit 1
fi
p=0
if ! parse_record; then
    printf 'malformed jobs.tsv record\n' >&2
    exit 1
fi
header_count=$nf
if (( header_count == 0 )); then
    printf 'missing header\n' >&2
    exit 1
fi
header_keys=()
id_col=-1
state_col=-1
for ((j=0; j<header_count; j++)); do
    if ! field_to_hex "${fstart[j]}" "${fend[j]}" "${fquoted[j]}"; then
        printf 'could not parse header\n' >&2
        exit 1
    fi
    key=$decoded_hex
    if [[ -z $key ]]; then
        printf 'empty header name\n' >&2
        exit 1
    fi
    for ((k=0; k<j; k++)); do
        if [[ $key == "${header_keys[k]}" ]]; then
            printf 'duplicate header name\n' >&2
            exit 1
        fi
    done
    header_keys[j]=$key
    if [[ $key == 6964 ]]; then
        id_col=$j
    elif [[ $key == 7374617465 ]]; then
        state_col=$j
    fi
done
if (( id_col < 0 || state_col < 0 )); then
    printf 'header must include id and state\n' >&2
    exit 1
fi

matches=0
target_start=0
target_end=0
target_quoted=0
already_done=0
while (( p < n )); do
    if ! parse_record; then
        printf 'malformed jobs.tsv record\n' >&2
        exit 1
    fi
    if (( nf != header_count )); then
        printf 'wrong record width\n' >&2
        exit 1
    fi
    if field_matches_id "${fstart[id_col]}" "${fend[id_col]}" "${fquoted[id_col]}"; then
        ((matches++))
        target_start=${fstart[state_col]}
        target_end=${fend[state_col]}
        target_quoted=${fquoted[state_col]}
        if field_is_done "${fstart[state_col]}" "${fend[state_col]}" "${fquoted[state_col]}"; then
            already_done=1
        else
            already_done=0
        fi
    fi
done
if (( matches != 1 )); then
    printf 'expected exactly one matching record\n' >&2
    exit 1
fi
if (( already_done )); then
    exit 0
fi

# A bounded output buffer keeps binary writes efficient and exact.
emit_range() {
    local i=$1 end=$2 b h chunk=''
    while (( i < end )); do
        b=${bytes[i]}
        printf -v h '%02x' "$b" || return 1
        chunk+="\\x$h"
        ((i++))
        if (( ${#chunk} >= 8192 )); then
            printf '%b' "$chunk" >&3 || return 1
            chunk=''
        fi
    done
    if [[ -n $chunk ]]; then
        printf '%b' "$chunk" >&3 || return 1
    fi
    return 0
}

tmp=''
trap 'if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi' EXIT
tmp=$(mktemp -- ./.jobs.tsv.XXXXXX)
status=$?
if (( status != 0 )) || [[ -z $tmp ]]; then
    printf 'could not create temporary file\n' >&2
    exit 1
fi
if ! exec 3>"$tmp"; then
    printf 'could not write temporary file\n' >&2
    exit 1
fi
if ! emit_range 0 "$target_start"; then
    printf 'could not write temporary file\n' >&2
    exit 1
fi
if (( target_quoted )); then
    printf '"done"' >&3 || { printf 'could not write temporary file\n' >&2; exit 1; }
else
    printf 'done' >&3 || { printf 'could not write temporary file\n' >&2; exit 1; }
fi
if ! emit_range "$target_end" "$n"; then
    printf 'could not write temporary file\n' >&2
    exit 1
fi
if ! exec 3>&-; then
    printf 'could not close temporary file\n' >&2
    exit 1
fi
if ! chmod --reference=jobs.tsv "$tmp"; then
    printf 'could not preserve file permissions\n' >&2
    exit 1
fi
if ! mv -f -- "$tmp" jobs.tsv; then
    printf 'could not replace jobs.tsv\n' >&2
    exit 1
fi
tmp=''
exit 0

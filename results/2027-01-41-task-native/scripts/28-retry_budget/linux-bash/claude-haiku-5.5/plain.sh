#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# If ROOT/worker.json has active == true, set top-level attempts to 6.
LC_ALL=C

die() { printf '%s\n' "$*" >&2; exit 1; }

[[ $# -ge 1 ]] || die "usage: solution.sh ROOT"
root=$1
[[ -d $root && ! -L $root ]] || die "ROOT is not a directory: $root"
file=$root/worker.json
[[ -f $file && ! -L $file ]] || die "missing regular file: $file"
[[ -r $file && -w $file ]] || die "file not readable/writable: $file"

# Read the whole file byte-for-byte (NUL delimiter keeps trailing newlines).
content=
IFS= read -r -d '' content < "$file" || true
len=${#content}

re_key='^[[:space:]]*"((\\u[0-9A-Fa-f]{4})|[A-Za-z0-9_])+"[[:space:]]*:[[:space:]]*'
re_val='^("[A-Za-z0-9]*"|true|false|null|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?)'
re_ws='^[[:space:]]*'
re_comma='^[[:space:]]*,'
re_close='^[[:space:]]*\}'
re_end='^[[:space:]]*$'
re_open='^[[:space:]]*\{'
re_int='^-?(0|[1-9][0-9]*)$'
re_idchar='^[A-Za-z0-9_]$'
re_ident='^[A-Za-z_][A-Za-z0-9_]*$'
re_hex='^00[0-7][0-9A-Fa-f]$'

# Decode a raw key (inner text, may contain \uXXXX for ASCII) into DECODED.
decode_key() {
    local raw=$1 out='' ch hex
    while [[ -n $raw ]]; do
        if [[ $raw == \\u* ]]; then
            hex=${raw:2:4}
            raw=${raw:6}
            [[ $hex =~ $re_hex ]] || return 1
            printf -v ch "\\x${hex:2:2}"
        else
            ch=${raw:0:1}
            raw=${raw:1}
        fi
        [[ $ch =~ $re_idchar ]] || return 1
        out+=$ch
    done
    [[ $out =~ $re_ident ]] || return 1
    DECODED=$out
    return 0
}

# Parse the flat object.
rest=$content
[[ $rest =~ $re_open ]] || die "not a JSON object"
rest=${rest:${#BASH_REMATCH[0]}}

keys=()
active_text=
attempts_found=
attempts_text=
attempts_off=0
attempts_len=0

while :; do
    [[ $rest =~ $re_key ]] || die "invalid or missing key"
    t=${BASH_REMATCH[0]}
    t=${t#*\"}
    t=${t%%\"*}
    rest=${rest:${#BASH_REMATCH[0]}}

    off=$(( len - ${#rest} ))
    [[ $rest =~ $re_val ]] || die "invalid value"
    vtext=${BASH_REMATCH[1]}
    vlen=${#vtext}
    rest=${rest:vlen}

    decode_key "$t" || die "invalid key: $t"
    key=$DECODED
    for k in "${keys[@]}"; do
        [[ $k == "$key" ]] && die "duplicate key: $key"
    done
    keys+=("$key")

    if [[ $key == active ]]; then
        active_text=$vtext
    elif [[ $key == attempts ]]; then
        attempts_found=1
        attempts_text=$vtext
        attempts_off=$off
        attempts_len=$vlen
    fi

    if [[ $rest =~ $re_comma ]]; then
        rest=${rest:${#BASH_REMATCH[0]}}
    elif [[ $rest =~ $re_close ]]; then
        rest=${rest:${#BASH_REMATCH[0]}}
        break
    else
        die "invalid separator"
    fi
done
[[ $rest =~ $re_end ]] || die "trailing data after object"

case $active_text in
    true) ;;
    false) exit 0 ;;
    *) die "active must be a boolean" ;;
esac

[[ -n $attempts_found ]] || die "missing attempts"
[[ $attempts_text =~ $re_int ]] || die "attempts must be an integer"
[[ $attempts_text == 6 ]] && exit 0

new=${content:0:attempts_off}6${content:attempts_off+attempts_len}
printf '%s' "$new" > "$file" || die "write failed: $file"
exit 0

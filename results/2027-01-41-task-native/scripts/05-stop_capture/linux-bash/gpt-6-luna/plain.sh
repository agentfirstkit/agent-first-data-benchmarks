#!/bin/bash
# Change audio.capture from the YAML boolean true to false, validating the
# supported block-mapping subset before replacing the file.
set -u
set -o pipefail

fail() {
    printf '%s\n' "solution.sh: $*" >&2
    exit 1
}

[[ $# -ge 1 ]] || fail 'ROOT is required'
root=$1
[[ -d $root && ! -L $root ]] || fail 'ROOT must be a directory and not a symbolic link'
file=$root/recording.yaml
[[ -f $file && ! -L $file && -r $file ]] || fail 'recording.yaml must be a readable regular file'

# YAML text must be valid UTF-8 and cannot contain NUL bytes.
iconv -f UTF-8 -t UTF-8 -- "$file" >/dev/null 2>&1 || fail 'recording.yaml is not valid UTF-8'
if LC_ALL=C tr -d '\000' < "$file" | cmp -s -- "$file" -; then
    :
else
    fail 'recording.yaml contains a NUL byte'
fi

# The accepted YAML subset uses spaces (not tabs) for indentation and simple
# ASCII keys. Scalar syntax is checked below; output is not regenerated.
LC_ALL=C
shopt -s extglob

declare -A seen=()
declare -a scope_indent=(0) scope_path=('') pending=(0) pending_key=('')
top=0
next_scope=0
line_no=0
target_line=0
target_start=0

# Validate a single-line scalar in $scalar_raw. Sets scalar_kind and
# scalar_plain. The original line is never changed during validation.
validate_scalar() {
    local s=$1 n i c next close suffix prev
    scalar_kind=plain
    scalar_plain=

    # Trailing spaces are insignificant to scalar parsing but remain in output.
    while [[ $s == *' ' ]]; do s=${s% }; done
    if [[ -z $s || $s == \#* ]]; then
        scalar_kind=empty
        return 0
    fi

    c=${s:0:1}
    if [[ $c == '"' ]]; then
        scalar_kind=quoted
        n=${#s}; close=-1; i=1
        while (( i < n )); do
            c=${s:i:1}
            if [[ $c == $'\\' ]]; then
                ((i+=1))
                (( i < n )) || return 1
                c=${s:i:1}
                case $c in
                    '0'|'a'|'b'|'t'|$'\t'|'n'|'v'|'f'|'r'|'e'|' '|\"|/|\\|N|_|L|P) ;;
                    u|U)
                        if [[ $c == u ]]; then
                            (( i + 4 < n )) || return 1
                            for ((j=i+1; j<=i+4; j++)); do
                                [[ ${s:j:1} == [0-9A-Fa-f] ]] || return 1
                            done
                            ((i+=4))
                        else
                            (( i + 8 < n )) || return 1
                            for ((j=i+1; j<=i+8; j++)); do
                                [[ ${s:j:1} == [0-9A-Fa-f] ]] || return 1
                            done
                            ((i+=8))
                        fi
                        ;;
                    *) return 1 ;;
                esac
            elif [[ $c == '"' ]]; then
                close=$i
                break
            fi
            ((i+=1))
        done
        (( close >= 0 )) || return 1
        suffix=${s:close+1}
        [[ $suffix != *$'\t'* ]] || return 1
        if [[ -n $suffix ]]; then
            [[ $suffix == ' '* ]] || return 1
            while [[ $suffix == ' '* ]]; do suffix=${suffix# }; done
            [[ -z $suffix || $suffix == \#* ]] || return 1
        fi
        return 0
    elif [[ $c == "'" ]]; then
        scalar_kind=quoted
        n=${#s}; close=-1; i=1
        while (( i < n )); do
            if [[ ${s:i:1} == "'" ]]; then
                if (( i + 1 < n )) && [[ ${s:i+1:1} == "'" ]]; then
                    ((i+=2)); continue
                fi
                close=$i
                break
            fi
            ((i+=1))
        done
        (( close >= 0 )) || return 1
        suffix=${s:close+1}
        [[ $suffix != *$'\t'* ]] || return 1
        if [[ -n $suffix ]]; then
            [[ $suffix == ' '* ]] || return 1
            while [[ $suffix == ' '* ]]; do suffix=${suffix# }; done
            [[ -z $suffix || $suffix == \#* ]] || return 1
        fi
        return 0
    fi

    # Flow collections, tags, anchors, aliases, block scalars and YAML
    # indicators cannot begin a scalar in this supported block subset.
    case $c in
        '['|']'|'{'|'}'|'&'|'*'|'!'|'|'|'>'|"%"|'@'|'`'|','|"'"|'"') return 1 ;;
        '-'|'?'|':')
            if (( ${#s} == 1 )) || [[ ${s:1:1} == ' ' ]]; then return 1; fi
            ;;
    esac
    [[ $s != *$'\t'* ]] || return 1
    n=${#s}; i=0; prev=''
    while (( i < n )); do
        c=${s:i:1}
        if [[ $c == '#' && ( $i == 0 || $prev == ' ' ) ]]; then
            scalar_plain=${s:0:i}
            while [[ $scalar_plain == *' ' ]]; do scalar_plain=${scalar_plain% }; done
            [[ -n $scalar_plain ]] || return 1
            return 0
        fi
        if [[ $c == ':' ]] && { (( i + 1 == n )) || [[ ${s:i+1:1} == ' ' ]]; }; then
            return 1
        fi
        prev=$c
        ((i+=1))
    done
    scalar_plain=$s
    return 0
}

# Parse and validate the complete source. read's status tells us whether this
# line had an LF; a CR is removed only as part of CRLF.
while :; do
    line=
    IFS= read -r line
    read_status=$?
    if (( read_status != 0 )) && [[ -z $line ]]; then
        break
    fi
    ((line_no+=1))
    logical=$line
    if (( read_status == 0 )) && [[ $logical == *$'\r' ]]; then
        logical=${logical%$'\r'}
    fi
    [[ $logical != *[[:cntrl:]]* ]] || fail "invalid control character on line $line_no"
    if (( line_no == 1 )) && [[ $logical == $'\xef\xbb\xbf'* ]]; then
        logical=${logical:3}
    fi

    # Blank and comment-only lines do not affect the mapping stack.
    rest=$logical
    indent=0
    while [[ $rest == ' '* ]]; do
        ((indent+=1))
        rest=${rest# }
    done
    if [[ -z $rest || $rest == \#* ]]; then
        (( read_status != 0 )) && break
        continue
    fi

    (( ${#rest} > 0 )) || fail "malformed YAML on line $line_no"
    if (( line_no == 1 )) && [[ $logical == $'\xef\xbb\xbf'* ]]; then
        :
    fi

    if (( indent > scope_indent[top] )); then
        (( pending[top] == 1 )) || fail "unexpected indentation on line $line_no"
        ((indent > 0)) || fail "invalid indentation on line $line_no"
        parent_path=${scope_path[top]}
        child_key=${pending_key[top]}
        pending[top]=0
        next_scope=$((next_scope + 1))
        top=$next_scope
        scope_indent[top]=$indent
        if [[ -n $parent_path ]]; then
            scope_path[top]=$parent_path.$child_key
        else
            scope_path[top]=$child_key
        fi
        pending[top]=0
        pending_key[top]=''
    elif (( indent < scope_indent[top] )); then
        while (( top > 0 && indent < scope_indent[top] )); do
            unset 'scope_indent[top]' 'scope_path[top]' 'pending[top]' 'pending_key[top]'
            ((top-=1))
        done
        (( indent == scope_indent[top] )) || fail "inconsistent indentation on line $line_no"
        pending[top]=0
    else
        pending[top]=0
    fi
    (( indent == scope_indent[top] )) || fail "unexpected indentation on line $line_no"

    # Entry syntax: a simple key, colon, optional spaces, and scalar or empty.
    if [[ ! $rest =~ ^([A-Za-z_][A-Za-z0-9_-]*):([ ]*)(.*)$ ]]; then
        fail "malformed mapping entry on line $line_no"
    fi
    key=${BASH_REMATCH[1]}
    spaces=${BASH_REMATCH[2]}
    scalar_raw=${BASH_REMATCH[3]}
    scope_id=$top
    seen_key=$scope_id:$key
    [[ ! ${seen[$seen_key]+present} ]] || fail "duplicate key '$key' on line $line_no"
    seen[$seen_key]=1

    validate_scalar "$scalar_raw" || fail "malformed scalar on line $line_no"
    if [[ $scalar_kind == empty ]]; then
        pending[top]=1
        pending_key[top]=$key
    fi

    if [[ ${scope_path[top]} == audio && $key == capture ]]; then
        (( target_line == 0 )) || fail 'duplicate audio.capture field'
        [[ $scalar_kind == plain && $scalar_plain == true ]] || fail 'audio.capture must be the boolean true'
        target_line=$line_no
        target_start=$((indent + ${#key} + 1 + ${#spaces}))
    fi

    if (( read_status != 0 )); then
        break
    fi
done < "$file"

(( target_line > 0 )) || fail 'audio.capture field is missing'

# A temporary sibling allows the original to remain untouched until all
# validation has succeeded. It is removed on every failure path.
tmp=$(mktemp -- "$root/.recording.yaml.XXXXXXXX") || fail 'cannot create temporary file'
cleanup() {
    if [[ -n ${tmp-} && -e $tmp ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

write_modified() {
    local n=0 line status logical
    while :; do
        line=
        IFS= read -r line
        status=$?
        if (( status != 0 )) && [[ -z $line ]]; then break; fi
        ((n+=1))
        logical=$line
        if (( status == 0 )) && [[ $logical == *$'\r' ]]; then
            logical=${logical%$'\r'}
        fi
        if (( n == target_line )); then
            printf '%sfalse%s' "${logical:0:target_start}" "${logical:target_start+4}" || return 1
        else
            printf '%s' "$logical" || return 1
        fi
        if (( status == 0 )); then
            if [[ $line == *$'\r' ]]; then printf '\r\n' || return 1; else printf '\n' || return 1; fi
        fi
        (( status != 0 )) && break
    done < "$file"
}

if ! write_modified > "$tmp"; then
    fail 'cannot write temporary file'
fi
chmod --reference="$file" -- "$tmp" || fail 'cannot preserve file mode'
mv -f -- "$tmp" "$file" || fail 'cannot replace recording.yaml'
tmp=
exit 0

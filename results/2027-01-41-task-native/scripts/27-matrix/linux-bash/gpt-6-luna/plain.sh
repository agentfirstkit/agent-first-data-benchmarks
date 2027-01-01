#!/bin/bash
# Change build.yaml's retry scalar only after validating the complete file.
set -u
set -o pipefail

fail() { exit 1; }

[[ $# -ge 1 ]] || fail
root=$1
[[ -n $root && -d $root ]] || fail
file=$root/build.yaml
[[ -f $file && -r $file ]] || fail

# Bash cannot represent NUL bytes; YAML cannot contain them either.
iconv -f UTF-8 -t UTF-8 -- "$file" >/dev/null || fail
od -An -v -tu1 -- "$file" | awk '{ for (i = 1; i <= NF; i++) if ($i == 0) exit 1 }' || fail

export LC_ALL=C

declare -a lines=() line_newline=()
declare -a frame_indent=() frame_path=()
declare -A seen=()
pending=0
pending_indent=0
pending_path=
target_count=0
target_line=-1
target_start=-1
line_no=0

# Validate one scalar in this restricted block-mapping YAML subset. The
# original bytes are retained; only the lexical form is inspected here.
scalar_check() {
    local v=$1 n i ch prev end tail esc digits
    SCALAR_KIND=plain
    SCALAR_PLAIN=
    while [[ $v == ' '* ]]; do v=${v# }; done
    n=${#v}

    if (( n > 0 )) && [[ ${v:0:1} == "'" ]]; then
        SCALAR_KIND=quoted
        i=1
        while (( i < n )); do
            ch=${v:i:1}
            if [[ $ch == "'" ]]; then
                if (( i + 1 < n )) && [[ ${v:i+1:1} == "'" ]]; then
                    ((i+=2))
                    continue
                fi
                tail=${v:i+1}
                [[ -z $tail || ${tail:0:1} == ' ' ]] || return 1
                while [[ $tail == ' '* ]]; do tail=${tail# }; done
                [[ -z $tail || $tail == \#* ]] || return 1
                return 0
            fi
            ((i+=1))
        done
        return 1
    fi

    if (( n > 0 )) && [[ ${v:0:1} == '"' ]]; then
        SCALAR_KIND=quoted
        i=1
        while (( i < n )); do
            ch=${v:i:1}
            if [[ $ch == '"' ]]; then
                tail=${v:i+1}
                [[ -z $tail || ${tail:0:1} == ' ' ]] || return 1
                while [[ $tail == ' '* ]]; do tail=${tail# }; done
                [[ -z $tail || $tail == \#* ]] || return 1
                return 0
            fi
            if [[ $ch == \\ ]]; then
                ((i+=1))
                (( i < n )) || return 1
                esc=${v:i:1}
                case $esc in
                    0|a|b|t|n|v|f|r|e|' '| '"' |/|'\'|N|_|L|P) ((i+=1));;
                    x|u|U)
                        case $esc in x) digits=2;; u) digits=4;; U) digits=8;; esac
                        ((i+=1))
                        (( i + digits <= n )) || return 1
                        tail=${v:i:digits}
                        [[ $tail =~ ^[0-9A-Fa-f]+$ ]] || return 1
                        ((i+=digits))
                        ;;
                    *) return 1;;
                esac
                continue
            fi
            ((i+=1))
        done
        return 1
    fi

    # Plain scalars end at a YAML comment marker; trailing spaces are not
    # part of the scalar.
    end=$n
    for ((i=0; i<n; i++)); do
        ch=${v:i:1}
        if [[ $ch == '#' ]] && { (( i == 0 )) || [[ ${v:i-1:1} == ' ' ]]; }; then
            end=$i
            break
        fi
    done
    v=${v:0:end}
    while [[ $v == *' ' ]]; do v=${v% }; done
    [[ -n $v ]] || { SCALAR_PLAIN=; return 0; }
    ch=${v:0:1}
    case $ch in '&'|'*'|'!'|'|'|'>'|'{'|'}'|'['|']'|','|"'"|'"'|'%'|'@') return 1;; esac
    [[ $ch != $'\\x60' ]] || return 1
    if [[ $ch == '-' || $ch == '?' ]]; then
        if (( ${#v} == 1 )) || [[ ${v:1:1} == ' ' ]]; then return 1; fi
    fi
    # A colon followed by whitespace (or end of scalar) would introduce
    # another mapping entry, not be a plain scalar.
    for ((i=0; i<${#v}; i++)); do
        if [[ ${v:i:1} == ':' ]] && { (( i + 1 == ${#v} )) || [[ ${v:i+1:1} == ' ' ]]; }; then
            return 1
        fi
    done
    SCALAR_PLAIN=$v
    return 0
}

while :; do
    line=
    if IFS= read -r line; then
        has_lf=1
    else
        has_lf=0
        [[ -n $line ]] || break
    fi
    lines+=("$line")
    line_newline+=("$has_lf")
    ((line_no+=1))

    parse=$line
    if (( has_lf )) && [[ $parse == *$'\r' ]]; then
        parse=${parse%$'\r'}
    fi
    # Tabs and any remaining CR are not valid in this input subset.
    [[ $parse != *$'\t'* && $parse != *$'\r'* ]] || fail
    [[ $parse =~ ^([ ]*)(.*)$ ]] || fail
    indent_text=${BASH_REMATCH[1]}
    body=${BASH_REMATCH[2]}
    indent=${#indent_text}
    [[ -n $body && $body != \#* ]] || { (( has_lf )) || break; continue; }

    [[ $body =~ ^([A-Za-z0-9_-]+):(.*)$ ]] || fail
    key=${BASH_REMATCH[1]}
    rest=${BASH_REMATCH[2]}
    if [[ -n $rest && ${rest:0:1} != ' ' ]]; then fail; fi
    value=$rest
    while [[ $value == ' '* ]]; do value=${value# }; done

    entered_child=0
    if (( pending )); then
        if (( indent > pending_indent )); then
            frame_indent+=("$indent")
            frame_path+=("$pending_path")
            parent=$pending_path
            entered_child=1
        fi
        pending=0
    fi
    if (( ! entered_child )); then
        while (( ${#frame_indent[@]} > 0 && indent < frame_indent[${#frame_indent[@]}-1] )); do
            unset 'frame_indent[${#frame_indent[@]}-1]'
            unset 'frame_path[${#frame_path[@]}-1]'
        done
        if (( ${#frame_indent[@]} == 0 )); then
            frame_indent+=("$indent")
            frame_path+=("")
        elif (( indent != frame_indent[${#frame_indent[@]}-1] )); then
            fail
        fi
        parent=${frame_path[${#frame_path[@]}-1]}
    fi

    identity=$parent$'\034'$key
    [[ ! ${seen[$identity]+present} ]] || fail
    seen[$identity]=1
    path=$key
    [[ -z $parent ]] || path=$parent.$key

    scalar_check "$value" || fail
    if [[ $path == jobs.test.strategy.matrix.retry ]]; then
        ((target_count+=1))
        [[ $SCALAR_KIND == plain && $SCALAR_PLAIN == 2 ]] || fail
        target_line=$((line_no-1))
        # The scalar is exactly one ASCII byte; retain all surrounding spaces,
        # comments, and the original line ending.
        leading=${#rest}
        trimmed=$rest
        while [[ $trimmed == ' '* ]]; do trimmed=${trimmed# }; done
        leading=$((leading - ${#trimmed}))
        target_start=$((indent + ${#key} + 1 + leading))
    fi

    if [[ $SCALAR_KIND == plain && -z $SCALAR_PLAIN ]]; then
        pending=1
        pending_indent=$indent
        pending_path=$path
    fi

    (( has_lf )) || break
done < "$file"

(( target_count == 1 && target_line >= 0 && target_start >= 0 )) || fail

# All validation is complete. Build the byte-preserving replacement inside ROOT.
tmp=$(mktemp -- "$root/.build.yaml.XXXXXXXX") || fail
cleanup() {
    if [[ -n ${tmp:-} ]]; then rm -f -- "$tmp"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

for ((i=0; i<${#lines[@]}; i++)); do
    out=${lines[i]}
    if (( i == target_line )); then
        out=${out:0:target_start}3${out:target_start+1}
    fi
    printf '%s' "$out" >> "$tmp" || fail
    if (( line_newline[i] )); then printf '\n' >> "$tmp" || fail; fi
done
chmod --reference="$file" -- "$tmp" || fail
mv -f -- "$tmp" "$file" || fail
tmp=
exit 0

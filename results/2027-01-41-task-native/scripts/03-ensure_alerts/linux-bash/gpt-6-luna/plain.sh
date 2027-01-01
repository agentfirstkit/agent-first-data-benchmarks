# Enable delivery.alerts.enabled in monitor.toml without rewriting any other bytes.

if (( $# < 1 )); then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 1
fi
root=$1
if [[ ! -d $root ]]; then
    printf '%s\n' 'invalid ROOT' >&2
    exit 1
fi
if ! cd -- "$root"; then
    printf '%s\n' 'cannot enter ROOT' >&2
    exit 1
fi
file=monitor.toml
if [[ ! -f $file ]]; then
    printf '%s\n' 'monitor.toml is missing or not a regular file' >&2
    exit 1
fi
hex_bytes=$(od -An -v -t x1 -- "$file") || { printf '%s\n' 'cannot inspect monitor.toml' >&2; exit 1; }
[[ ! $hex_bytes =~ (^|[[:space:]])00([[:space:]]|$) ]] || { printf '%s\n' 'malformed TOML' >&2; exit 1; }

# Parse a dotted TOML key path. Input in $1; output canonical components in PARSED.
parse_path() {
    local s=$1 part rest
    PARSED=()
    while :; do
        s="${s#"${s%%[!$' \t']*}"}"
        if [[ -z $s ]]; then return 1; fi
        if [[ ${s:0:1} == '"' ]]; then
            rest=${s:1}
            if [[ $rest != *'"'* ]]; then return 1; fi
            part=${rest%%\"*}
            s=${rest#*\"}
            [[ $part =~ ^[A-Za-z0-9_-]+$ ]] || return 1
        elif [[ ${s:0:1} == "'" ]]; then
            rest=${s:1}
            if [[ $rest != *"'"* ]]; then return 1; fi
            part=${rest%%\'*}
            s=${rest#*\'}
            [[ $part =~ ^[A-Za-z0-9_-]+$ ]] || return 1
        else
            part=${s%%[.$' \t']*}
            [[ $part =~ ^[A-Za-z0-9_-]+$ ]] || return 1
            s=${s#"$part"}
        fi
        PARSED+=("$part")
        s="${s#"${s%%[!$' \t']*}"}"
        if [[ -z $s ]]; then return 0; fi
        [[ ${s:0:1} == . ]] || return 1
        s=${s:1}
    done
}

# Remove a TOML comment outside a single-line quoted string. Multiline values are
# intentionally treated as one logical value only for basic array/table syntax.
strip_comment() {
    local s=$1 i=0 c q= esc
    while (( i < ${#s} )); do
        c=${s:i:1}
        if [[ -n $q ]]; then
            if [[ $q == '"' && $esc == 1 ]]; then esc=; ((i+=1)); continue; fi
            if [[ $q == '"' && $c == \\ ]]; then esc=1; ((i+=1)); continue; fi
            if [[ $c == "$q" ]]; then q=; fi
        else
            if [[ $c == '"' || $c == "'" ]]; then q=$c
            elif [[ $c == '#' ]]; then CLEAN=${s:0:i}; return 0
            fi
        fi
        ((i+=1))
    done
    [[ -z $q ]] || return 1
    CLEAN=$s
}

trim() {
    TRIM=$1
    TRIM=${TRIM#"${TRIM%%[!$' \t']*}"}
    TRIM=${TRIM%"${TRIM##*[!$' \t']}"}
}

# Basic validation for scalar TOML values, strings, arrays, and inline tables.
valid_value() {
    local v=$1 n c q= esc= depth=0 i=0 digits
    trim "$v"; v=$TRIM
    [[ -n $v ]] || return 1
    # Ordinary single-line basic/literal strings.
    if [[ ${v:0:1} == '"' || ${v:0:1} == "'" ]]; then
        q=${v:0:1}
        [[ ${v: -1} == "$q" && ${#v} -ge 2 ]] || return 1
        for ((i=1; i<${#v}-1; i++)); do
            c=${v:i:1}
            if [[ $q == '"' && $esc == 1 ]]; then
                case $c in b|t|n|f|r|'"'|\\) ;; u)
                    digits=${v:i+1:4}; [[ $digits =~ ^[0-9A-Fa-f]{4}$ ]] || return 1; ((i+=4)) ;;
                    U) digits=${v:i+1:8}; [[ $digits =~ ^[0-9A-Fa-f]{8}$ ]] || return 1; ((i+=8)) ;;
                    *) return 1 ;;
                esac
                esc=
            elif [[ $q == '"' && $c == \\ ]]; then esc=1
            elif [[ $c == "$q" ]]; then return 1
            elif [[ $c == $'\n' || $c == $'\r' ]]; then return 1
            fi
        done
        [[ -z $esc ]] || return 1
        return 0
    fi
    case $v in true|false|inf|+inf|-inf|nan|+nan|-nan) return 0 ;; esac
    [[ $v =~ ^[+-]?(0|[1-9][0-9_]*)(\.[0-9_]+)?([eE][+-]?[0-9_]+)?$ ]] && return 0
    [[ $v =~ ^0[xX][0-9A-Fa-f_]+$ || $v =~ ^0[oO][0-7_]+$ || $v =~ ^0[bB][01_]+$ ]] && return 0
    # TOML date/time forms are tokens beginning with a digit.
    [[ $v =~ ^[0-9][0-9TtZz:+.\ _-]*$ ]] && return 0
    # Arrays and inline tables. Split only at top-level commas, then validate
    # every member recursively; arrays may have a trailing comma, inline tables may not.
    if [[ ${v:0:1} == '[' && ${v: -1} == ']' ]] || [[ ${v:0:1} == '{' && ${v: -1} == '}' ]]; then
        local is_array=0 inner piece stack= ch top item_count=0 saw_comma=0 j=0 left right
        [[ ${v:0:1} == '[' ]] && is_array=1
        inner=${v:1:${#v}-2}
        piece=
        for ((j=0; j<${#inner}; j++)); do
            ch=${inner:j:1}
            if [[ -n $q ]]; then
                if [[ $q == '"' && $esc == 1 ]]; then esc=; piece+=$ch; continue; fi
                if [[ $q == '"' && $ch == \\ ]]; then esc=1; piece+=$ch; continue; fi
                [[ $ch == "$q" ]] && q=
                piece+=$ch
                continue
            fi
            if [[ $ch == '"' || $ch == "'" ]]; then q=$ch; piece+=$ch
            elif [[ $ch == '[' || $ch == '{' ]]; then stack+=$ch; piece+=$ch
            elif [[ $ch == ']' || $ch == '}' ]]; then
                [[ -n $stack ]] || return 1
                top=${stack: -1}
                [[ ($ch == ']' && $top == '[') || ($ch == '}' && $top == '{') ]] || return 1
                stack=${stack%?}; piece+=$ch
            elif [[ $ch == ',' && -z $stack ]]; then
                trim "$piece"; item=$TRIM
                [[ -n $item ]] || return 1
                if (( is_array )); then
                    valid_value "$item" || return 1
                else
                    [[ $item == *=* ]] || return 1
                    left=${item%%=*}; right=${item#*=}
                    parse_path "$left" || return 1
                    valid_value "$right" || return 1
                fi
                ((item_count+=1)); saw_comma=1; piece=
            else piece+=$ch
            fi
        done
        [[ -z $q && -z $stack ]] || return 1
        trim "$piece"; item=$TRIM
        if [[ -n $item ]]; then
            if (( is_array )); then
                valid_value "$item" || return 1
            else
                [[ $item == *=* ]] || return 1
                left=${item%%=*}; right=${item#*=}
                parse_path "$left" || return 1
                valid_value "$right" || return 1
            fi
            ((item_count+=1))
        elif (( !is_array && saw_comma )); then return 1
        elif (( is_array && !saw_comma && item_count == 0 )); then return 0
        fi
        return 0
    fi
    return 1
}

lines=() newline=() parsed_lines=()
while :; do
    line=
    IFS= read -r line
    read_status=$?
    if (( read_status != 0 )) && [[ -z $line ]]; then break; fi
    lines+=("$line")
    if (( read_status == 0 )); then newline+=(1); else newline+=(0); fi
    parsed=$line
    if (( read_status == 0 )) && [[ $parsed == *$'\r' ]]; then parsed=${parsed%$'\r'}; fi
    [[ $parsed != *$'\r'* ]] || { printf '%s\n' 'malformed TOML' >&2; exit 1; }
    parsed_lines+=("$parsed")
    (( read_status == 0 )) || break
done < "$file"

section=()
declare -A seen_assign=() seen_table=()
target_count=0
target_line=-1
change=0
for ((li=0; li<${#parsed_lines[@]}; li++)); do
    raw=${parsed_lines[li]}
    if ! strip_comment "$raw"; then printf '%s\n' 'malformed TOML' >&2; exit 1; fi
    stmt=$CLEAN
    trim "$stmt"; stmt=$TRIM
    [[ -n $stmt ]] || continue
    if [[ $stmt == \[* ]]; then
        array_header=0
        if [[ $stmt == \[\[* ]]; then
            [[ $stmt == *\]\] ]] || { printf '%s\n' 'malformed TOML array table' >&2; exit 1; }
            hdr=${stmt:2:${#stmt}-4}
            array_header=1
        else
            [[ $stmt == *\] && ${stmt:1:${#stmt}-2} != *']'* ]] || { printf '%s\n' 'malformed TOML table' >&2; exit 1; }
            hdr=${stmt:1:${#stmt}-2}
        fi
        if ! parse_path "$hdr"; then printf '%s\n' 'malformed TOML table' >&2; exit 1; fi
        if (( array_header )); then
            # Each array-table element is a distinct key scope.
            seen_assign=()
            seen_table=()
            section=("${PARSED[@]}")
            continue
        fi
        table_path=$(IFS=.; printf '%s' "${PARSED[*]}")
        [[ ! -v 'seen_table[$table_path]' ]] || { printf '%s\n' 'duplicate TOML table' >&2; exit 1; }
        [[ ! -v 'seen_assign[$table_path]' ]] || { printf '%s\n' 'TOML table conflicts with a value' >&2; exit 1; }
        for existing in "${!seen_assign[@]}"; do
            [[ $existing == "$table_path".* ]] && { printf '%s\n' 'TOML table conflicts with a value' >&2; exit 1; }
        done
        seen_table[$table_path]=1
        section=("${PARSED[@]}")
        continue
    fi
    [[ $stmt == *=* ]] || { printf '%s\n' 'malformed TOML assignment' >&2; exit 1; }
    lhs=${stmt%%=*}
    rhs=${stmt#*=}
    if ! parse_path "$lhs"; then printf '%s\n' 'malformed TOML key' >&2; exit 1; fi
    keypath=("${section[@]}" "${PARSED[@]}")
    full_key=$(IFS=.; printf '%s' "${keypath[*]}")
    [[ ! -v 'seen_assign[$full_key]' ]] || { printf '%s\n' 'duplicate TOML key' >&2; exit 1; }
    [[ ! -v 'seen_table[$full_key]' ]] || { printf '%s\n' 'TOML value conflicts with a table' >&2; exit 1; }
    for existing in "${!seen_assign[@]}"; do
        [[ $existing == "$full_key".* ]] && { printf '%s\n' 'TOML value conflicts with a dotted key' >&2; exit 1; }
    done
    prefix=$full_key
    while [[ $prefix == *.* ]]; do
        prefix=${prefix%.*}
        [[ ! -v 'seen_assign[$prefix]' ]] || { printf '%s\n' 'TOML dotted key conflicts with a value' >&2; exit 1; }
    done
    trim "$rhs"; value=$TRIM
    if [[ $value == \[* && $value != *\] ]]; then
        while (( li + 1 < ${#parsed_lines[@]} )); do
            ((li+=1))
            if ! strip_comment "${parsed_lines[li]}"; then printf '%s\n' 'malformed TOML value' >&2; exit 1; fi
            value+=" $CLEAN"
            trim "$value"; value=$TRIM
            [[ $value == *\] ]] && break
        done
    fi
    if ! valid_value "$value"; then printf '%s\n' 'malformed TOML value' >&2; exit 1; fi
    seen_assign[$full_key]=1
    if (( ${#keypath[@]} == 3 )) && [[ ${keypath[0]} == delivery && ${keypath[1]} == alerts && ${keypath[2]} == enabled ]]; then
        ((target_count+=1))
        (( target_count == 1 )) || { printf '%s\n' 'duplicate target field' >&2; exit 1; }
        target_line=$li
        if [[ $value == true ]]; then change=0
        elif [[ $value == false ]]; then change=1
        else printf '%s\n' 'target field is not a boolean' >&2; exit 1
        fi
    fi
done
if (( target_count != 1 )); then printf '%s\n' 'target field is missing' >&2; exit 1; fi
if (( change == 0 )); then exit 0; fi

# Replace only the value token on the target physical line. The earlier validation
# guarantees it is the bare boolean false, with any comment already excluded.
orig=${lines[target_line]}
logical=${parsed_lines[target_line]}
if ! strip_comment "$logical"; then exit 1; fi
stmt=$CLEAN
before=${stmt%%=*}
after=${stmt#*=}
trim "$after"; trimmed=$TRIM
[[ $trimmed == false ]] || { printf '%s\n' 'internal validation error' >&2; exit 1; }
# Preserve whitespace around the token and trailing comment byte-for-byte.
lead=${after%%[!$' \t']*}
rest=${after#"$lead"}
tailpart=${rest#false}
# Recover bytes after the assignment from the original line, including comment.
left=${orig%%=*}
right=${orig#*=}
rlead=${right%%[!$' \t']*}
rrest=${right#"$rlead"}
if [[ $rrest == false* ]]; then
    replacement=${left}=${rlead}true${rrest#false}
else
    printf '%s\n' 'internal replacement error' >&2
    exit 1
fi
lines[target_line]=$replacement

tmp=$(mktemp ./.monitor.toml.XXXXXXXX) || { printf '%s\n' 'cannot create temporary file' >&2; exit 1; }
cleanup() { rm -f -- "$tmp"; }
trap cleanup EXIT HUP INT TERM
# Preserve the original file's mode and timestamps as far as cp supports it.
if ! cp -p -- "$file" "$tmp"; then printf '%s\n' 'cannot stage file' >&2; exit 1; fi
remove_user_write=0
if [[ ! -w $tmp ]]; then
    if ! chmod u+w -- "$tmp"; then printf '%s\n' 'cannot prepare staged file' >&2; exit 1; fi
    remove_user_write=1
fi
if ! : > "$tmp"; then printf '%s\n' 'cannot write staged file' >&2; exit 1; fi
for ((li=0; li<${#lines[@]}; li++)); do
    if (( newline[li] )); then
        if ! printf '%s\n' "${lines[li]}" >> "$tmp"; then printf '%s\n' 'cannot write staged file' >&2; exit 1; fi
    else
        if ! printf '%s' "${lines[li]}" >> "$tmp"; then printf '%s\n' 'cannot write staged file' >&2; exit 1; fi
    fi
done
if (( remove_user_write )); then
    if ! chmod u-w -- "$tmp"; then printf '%s\n' 'cannot restore staged file mode' >&2; exit 1; fi
fi
if ! mv -f -- "$tmp" "$file"; then printf '%s\n' 'cannot replace monitor.toml' >&2; exit 1; fi
tmp=
trap - EXIT HUP INT TERM
exit 0

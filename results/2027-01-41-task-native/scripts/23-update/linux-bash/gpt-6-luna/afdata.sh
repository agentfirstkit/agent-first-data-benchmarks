# Replace the root-level JSON string property "version" in app.json and
# lib.json while leaving all bytes outside those value tokens untouched.

fail() {
    printf '%s\n' "solution.sh: $*" >&2
    exit 1
}

if (( $# != 2 )); then
    fail 'usage: solution.sh ROOT VERSION'
fi

root=$1
version=$2
if [[ -z $root || ! -d $root ]]; then
    fail 'ROOT must name an existing directory'
fi
if [[ ! $version =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
    fail 'VERSION must be a dotted numeric version'
fi

# Prefix relative paths so a ROOT beginning with a dash is never interpreted
# as an option by an external command.
case $root in
    /*) ;;
    *) root=./$root ;;
esac

app=$root/app.json
lib=$root/lib.json
for file in "$app" "$lib"; do
    if [[ ! -f $file || -L $file || ! -r $file ]]; then
        fail "required regular readable file is missing or invalid: $file"
    fi
done

# afdata performs the authoritative JSON parse, decoded-key lookup, and type
# check before the byte-preserving lexical splice below.
if ! afdata read "$app" /version --require-type string --raw >/dev/null; then
    fail "invalid JSON or missing/non-string top-level version in: $app"
fi
if ! afdata read "$lib" /version --require-type string --raw >/dev/null; then
    fail "invalid JSON or missing/non-string top-level version in: $lib"
fi

# Bash's byte-indexed string operations are used only after afdata has
# validated each complete JSON document. JSON cannot contain literal NUL bytes.
LC_ALL=C
export LC_ALL

# The scanner state is global: data, n, and i. It locates only root-object
# member names, decoding JSON key escapes for comparison with "version".
skip_ws() {
    local c
    while (( i < n )); do
        c=${data:i:1}
        case $c in
            ' '|$'\t'|$'\r'|$'\n') i=$((i + 1)) ;;
            *) return 0 ;;
        esac
    done
}

scan_string() {
    local c
    if [[ ${data:i:1} != '"' ]]; then
        return 1
    fi
    i=$((i + 1))
    while (( i < n )); do
        c=${data:i:1}
        if [[ $c == $'\\' ]]; then
            i=$((i + 2))
        elif [[ $c == '"' ]]; then
            i=$((i + 1))
            return 0
        else
            i=$((i + 1))
        fi
    done
    return 1
}

skip_value() {
    local c depth
    c=${data:i:1}
    if [[ $c == '"' ]]; then
        scan_string
        return $?
    fi
    if [[ $c == '{' || $c == '[' ]]; then
        depth=0
        while (( i < n )); do
            c=${data:i:1}
            case $c in
                '"')
                    if ! scan_string; then return 1; fi
                    ;;
                '{'|'[')
                    depth=$((depth + 1))
                    i=$((i + 1))
                    ;;
                '}'|']')
                    depth=$((depth - 1))
                    i=$((i + 1))
                    if (( depth == 0 )); then return 0; fi
                    ;;
                *) i=$((i + 1)) ;;
            esac
        done
        return 1
    fi
    while (( i < n )); do
        c=${data:i:1}
        case $c in
            ' '|$'\t'|$'\r'|$'\n'|','|'}'|']') return 0 ;;
            *) i=$((i + 1)) ;;
        esac
    done
    return 0
}

scan_document() {
    local c key key_end j e h cp ch oct value_start
    data=
    # read -d '' reads through EOF, retaining LF/CRLF and an unterminated last
    # line. A validated JSON file has no literal NUL delimiter.
    if IFS= read -r -d '' data < "$1"; then
        return 1
    else
        read_status=$?
        if (( read_status != 1 )); then return 1; fi
    fi

    n=${#data}
    i=0
    skip_ws
    if [[ ${data:i:1} != '{' ]]; then return 1; fi
    i=$((i + 1))
    skip_ws
    found=0
    token_start=-1
    token_end=-1

    if [[ ${data:i:1} == '}' ]]; then return 1; fi
    while (( i < n )); do
        if [[ ${data:i:1} != '"' ]]; then return 1; fi
        key_start=$i
        if ! scan_string; then return 1; fi
        key_end=$i

        # Decode the key sufficiently for exact comparison with ASCII
        # "version". Non-ASCII code points and NUL cannot equal that name.
        key=
        j=$((key_start + 1))
        while (( j < key_end - 1 )); do
            c=${data:j:1}
            if [[ $c != $'\\' ]]; then
                key+=$c
                j=$((j + 1))
                continue
            fi
            e=${data:$((j + 1)):1}
            if [[ $e == '"' || $e == $'\\' || $e == '/' ]]; then
                key+=$e
                j=$((j + 2))
            else
                case $e in
                    b) key+=$'\b'; j=$((j + 2)) ;;
                    f) key+=$'\f'; j=$((j + 2)) ;;
                    n) key+=$'\n'; j=$((j + 2)) ;;
                    r) key+=$'\r'; j=$((j + 2)) ;;
                    t) key+=$'\t'; j=$((j + 2)) ;;
                    u)
                        h=${data:$((j + 2)):4}
                        cp=$((16#$h))
                        if (( cp == 0 || cp > 127 )); then
                            key+=$'\001'
                        else
                            printf -v oct '%03o' "$cp"
                            printf -v ch '%b' "\\$oct"
                            key+=$ch
                        fi
                        j=$((j + 6))
                        ;;
                    *) return 1 ;;
                esac
            fi
        done

        i=$key_end
        skip_ws
        if [[ ${data:i:1} != ':' ]]; then return 1; fi
        i=$((i + 1))
        skip_ws
        value_start=$i

        if [[ $key == version ]]; then
            if [[ ${data:i:1} != '"' ]]; then return 1; fi
            if ! scan_string; then return 1; fi
            found=$((found + 1))
            token_start=$value_start
            token_end=$i
        else
            if ! skip_value; then return 1; fi
        fi

        skip_ws
        c=${data:i:1}
        if [[ $c == ',' ]]; then
            i=$((i + 1))
            skip_ws
            continue
        elif [[ $c == '}' ]]; then
            i=$((i + 1))
            break
        else
            return 1
        fi
    done

    if (( found != 1 )); then return 1; fi
    return 0
}

if ! scan_document "$app"; then
    fail "could not locate exactly one root-level version string in: $app"
fi
app_before=${data:0:token_start}
app_after=${data:token_end}

if ! scan_document "$lib"; then
    fail "could not locate exactly one root-level version string in: $lib"
fi
lib_before=${data:0:token_start}
lib_after=${data:token_end}

# Stage both complete outputs before publishing either file.
tmp_app=
tmp_lib=
cleanup() {
    if [[ -n $tmp_app ]]; then
        if ! rm -f -- "$tmp_app"; then
            printf '%s\n' "solution.sh: could not remove temporary file: $tmp_app" >&2
        fi
    fi
    if [[ -n $tmp_lib ]]; then
        if ! rm -f -- "$tmp_lib"; then
            printf '%s\n' "solution.sh: could not remove temporary file: $tmp_lib" >&2
        fi
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if ! tmp_app=$(mktemp -- "$root/.app.json.XXXXXX"); then
    fail "could not stage: $app"
fi
if ! tmp_lib=$(mktemp -- "$root/.lib.json.XXXXXX"); then
    fail "could not stage: $lib"
fi
if ! cp -p -- "$app" "$tmp_app"; then
    fail "could not prepare staged file: $app"
fi
if ! cp -p -- "$lib" "$tmp_lib"; then
    fail "could not prepare staged file: $lib"
fi
if ! chmod u+w -- "$tmp_app"; then
    fail "could not write staged file: $app"
fi
if ! chmod u+w -- "$tmp_lib"; then
    fail "could not write staged file: $lib"
fi
if ! printf '%s"%s"%s' "$app_before" "$version" "$app_after" > "$tmp_app"; then
    fail "could not write staged file: $app"
fi
if ! printf '%s"%s"%s' "$lib_before" "$version" "$lib_after" > "$tmp_lib"; then
    fail "could not write staged file: $lib"
fi
if ! chmod --reference="$app" -- "$tmp_app"; then
    fail "could not restore staged file mode: $app"
fi
if ! chmod --reference="$lib" -- "$tmp_lib"; then
    fail "could not restore staged file mode: $lib"
fi

if ! mv -f -- "$tmp_app" "$app"; then
    fail "could not publish: $app"
fi
tmp_app=
if ! mv -f -- "$tmp_lib" "$lib"; then
    fail "could not publish: $lib"
fi
tmp_lib=
exit 0

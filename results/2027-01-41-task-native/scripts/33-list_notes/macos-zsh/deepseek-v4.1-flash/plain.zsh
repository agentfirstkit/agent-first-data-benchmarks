#!/bin/zsh -f

_cleanup_tmp=

cleanup_tmp() {
    if [[ -n ${_cleanup_tmp:-} ]]; then
        rm -f -- "${_cleanup_tmp}" 2>/dev/null
    fi
}

trap cleanup_tmp EXIT

fail() {
    print -u2 -r -- "solution.zsh: $1"
    return 1
}

json_quote() {
    local s="$1"
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\t'/\\t}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    s=${s//$'\b'/\\b}
    s=${s//$'\f'/\\f}
    REPLY="\"${s}\""
}

main() {
    emulate -L zsh
    setopt globdots nullglob

    export LC_ALL=C

    if (( $# != 1 )); then
        fail "expected exactly one argument: ROOT"
        return 2
    fi

    local root="$1"
    if [[ -z ${root} || ! -d ${root} || ! -x ${root} ]]; then
        fail "ROOT is not a directory"
        return 1
    fi

    local notes="${root}/notes"
    local index="${root}/index.json"

    if [[ ! -d ${notes} || -L ${notes} || ! -r ${notes} || ! -x ${notes} ]]; then
        fail "notes/ is absent or not a readable directory"
        return 1
    fi

    if [[ -e ${index} || -L ${index} ]]; then
        if [[ ! -f ${index} || -L ${index} ]]; then
            fail "existing index.json is not a regular file"
            return 1
        fi
    fi

    if [[ ! -w ${root} || ! -x ${root} ]]; then
        fail "ROOT is not writable"
        return 1
    fi

    local -a files
    files=( "${notes}"/*.md(N.) )

    local json='['
    local sep=''
    local entry base
    for entry in "${files[@]}"; do
        base="${entry:t}"
        json_quote "${base}"
        json+="${sep}${REPLY}"
        sep=','
    done
    json+=']'

    local candidate i
    local made=''
    for i in {1..100}; do
        candidate="${root}/.index.json.tmp.${$}.${RANDOM}.${i}"
        if [[ ! -e ${candidate} && ! -L ${candidate} ]]; then
            if ( setopt noclobber; : > "${candidate}" ) 2>/dev/null; then
                made=1
                _cleanup_tmp="${candidate}"
                break
            fi
        fi
    done
    if [[ -z ${made} ]]; then
        fail "could not create a temporary file in ROOT"
        return 1
    fi

    if ! print -r -n -- "${json}" >| "${_cleanup_tmp}"; then
        cleanup_tmp
        _cleanup_tmp=
        fail "could not write the new index"
        return 1
    fi

    if ! mv -f -- "${_cleanup_tmp}" "${index}"; then
        cleanup_tmp
        _cleanup_tmp=
        fail "could not replace index.json"
        return 1
    fi
    _cleanup_tmp=

    return 0
}

main "$@"
exit $?

#!/bin/zsh -f

emulate -L zsh
setopt CASE_GLOB NO_GLOB_SUBST

fail() {
    print -ru2 -- "solution: $1"
    return 1
}

main() {
    if (( $# != 1 )); then
        fail "expected exactly one argument: ROOT"
        return 1
    fi

    local root="$1"
    if [[ -z "$root" ]]; then
        fail "ROOT must not be empty"
        return 1
    fi

    if [[ "$root" != /* ]]; then
        root="./$root"
    fi

    if [[ ! -d "$root" || -L "$root" ]]; then
        fail "ROOT is not a directory"
        return 1
    fi

    local build="$root/build"
    local stage="$root/stage"

    if [[ ! -d "$build" || -L "$build" ]]; then
        fail "missing or invalid build directory"
        return 1
    fi
    if [[ ! -d "$stage" || -L "$stage" ]]; then
        fail "missing or invalid stage directory"
        return 1
    fi
    if [[ ! -r "$build" || ! -x "$build" ]]; then
        fail "build directory is not readable and searchable"
        return 1
    fi
    if [[ ! -w "$stage" || ! -x "$stage" ]]; then
        fail "stage directory is not writable and searchable"
        return 1
    fi

    local -a matches
    matches=("$build"/**/*.zip(DN.))

    if (( ${#matches} != 2 )); then
        fail "expected exactly two .zip files under build"
        return 1
    fi

    local src1="${matches[1]}"
    local src2="${matches[2]}"
    local b1="${src1:t}"
    local b2="${src2:t}"

    local src
    for src in "$src1" "$src2"; do
        if [[ ! -f "$src" || -L "$src" || ! -r "$src" ]]; then
            fail "input is not a readable regular file"
            return 1
        fi
    done

    if [[ "$b1" != *.zip || "$b2" != *.zip ]]; then
        fail "input does not end in literal .zip"
        return 1
    fi
    if [[ "$b1" == "$b2" || "${(L)b1}" == "${(L)b2}" ]]; then
        fail "duplicate destination basename"
        return 1
    fi

    local dest1="$stage/$b1"
    local dest2="$stage/$b2"
    if [[ -e "$dest1" || -L "$dest1" || -e "$dest2" || -L "$dest2" ]]; then
        fail "destination already exists"
        return 1
    fi

    if ! command cp "$src1" "$dest1"; then
        command rm -f "$dest1" 2>/dev/null || true
        return 1
    fi

    if ! command cp "$src2" "$dest2"; then
        command rm -f "$dest2" 2>/dev/null || true
        command rm -f "$dest1" 2>/dev/null || true
        return 1
    fi

    return 0
}

main "$@"

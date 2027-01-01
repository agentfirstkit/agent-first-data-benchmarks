#!/bin/bash

fail() {
    printf '%s\n' "solution.sh: $1" >&2
    exit 1
}

if (( $# != 1 )); then
    fail 'expected exactly one ROOT argument'
fi

export LC_ALL=C
root=$1
[[ -n $root ]] || fail 'ROOT must not be empty'
while [[ $root != / && $root == */ ]]; do
    root=${root%/}
done

[[ -d $root && ! -L $root ]] || fail 'ROOT must be an existing directory, not a symbolic link'
list=$root/list.txt
src=$root/src
out=$root/out
[[ -f $list && ! -L $list ]] || fail 'list.txt must be a regular file, not a symbolic link'
[[ -d $src && ! -L $src ]] || fail 'src must be a directory, not a symbolic link'
[[ -d $out && ! -L $out ]] || fail 'out must be a directory, not a symbolic link'

iconv -f UTF-8 -t UTF-8 -- "$list" >/dev/null || fail 'list.txt is not valid UTF-8'
hex=$(od -An -v -t x1 -- "$list") || fail 'could not read list.txt'
case " $hex " in
    *' 00 '*) fail 'list.txt contains a NUL byte' ;;
esac

names=()
while :; do
    line=
    IFS= read -r line
    read_status=$?
    if (( read_status != 0 )) && [[ -z $line ]]; then
        break
    fi
    if (( read_status == 0 )); then
        line=${line%$'\r'}
    fi

    [[ -n $line ]] || continue
    case $line in
        .|..|*/*|*\\*) fail 'list.txt contains an invalid leaf filename' ;;
    esac

    for prior in "${names[@]}"; do
        [[ $line != "$prior" ]] || fail 'list.txt contains a repeated filename'
    done

    input=$src/$line
    target=$out/$line
    [[ -f $input && ! -L $input ]] || fail 'a listed input is missing or is not a regular file'
    [[ ! -e $target && ! -L $target ]] || fail 'a listed output target already exists'
    names+=("$line")
done < "$list"

# An empty list is valid and needs no staging directory.
(( ${#names[@]} != 0 )) || exit 0

stage=
cleanup() {
    if [[ -n ${stage:-} ]]; then
        rm -rf -- "$stage" >/dev/null 2>&1
        stage=
    fi
}
trap cleanup EXIT
while :; do
    stage_with_marker=$(mktemp -d -- "$out/.solution-copy.XXXXXXXXXX" && printf x) || fail 'could not create a staging directory'
    stage=${stage_with_marker%$'\nx'}
    stage_base=${stage##*/}
    collision=0
    for name in "${names[@]}"; do
        if [[ $name == "$stage_base" ]]; then
            collision=1
            break
        fi
    done
    if (( collision == 0 )); then
        break
    fi
    rm -rf -- "$stage" || fail 'could not remove a colliding staging directory'
    stage=
done

for name in "${names[@]}"; do
    cp -- "$src/$name" "$stage/$name" || fail 'could not stage a listed input file'
done

for name in "${names[@]}"; do
    mv -- "$stage/$name" "$out/$name" || fail 'could not install a staged output file'
done

rm -rf -- "$stage" || fail 'could not remove the staging directory'
stage=
trap - EXIT
exit 0

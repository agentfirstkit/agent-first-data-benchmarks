#!/bin/bash

# Stage exactly two regular .zip files found below ROOT/build.

if (( $# != 1 )); then
    printf 'Usage: %s ROOT\n' "$0" >&2
    exit 1
fi

root=$1
build=$root/build
stage=$root/stage

# Keep matching case-sensitive and make recursive globs include hidden entries.
shopt -u nocasematch nocaseglob
shopt -s globstar dotglob nullglob

if [[ ! -d $root || -L $root || ! -d $build || -L $build || ! -d $stage || -L $stage ]]; then
    printf 'ROOT, build, and stage must be existing directories without links\n' >&2
    exit 1
fi

sources=()
basenames=()
for path in "$build"/**; do
    # Do not follow or count links; only actual regular files qualify.
    if [[ -f $path && ! -L $path ]]; then
        name=${path##*/}
        if [[ ${name: -4} == .zip ]]; then
            sources+=("$path")
            basenames+=("$name")
        fi
    fi
done

if (( ${#sources[@]} != 2 )); then
    printf 'Expected exactly two regular .zip files under build/; found %d\n' "${#sources[@]}" >&2
    exit 1
fi

if [[ ${basenames[0]} == "${basenames[1]}" ]]; then
    printf 'The two .zip files have duplicate basenames\n' >&2
    exit 1
fi

destinations=("$stage/${basenames[0]}" "$stage/${basenames[1]}")
for destination in "${destinations[@]}"; do
    if [[ -e $destination || -L $destination ]]; then
        printf 'Destination already exists: %s\n' "$destination" >&2
        exit 1
    fi
done

tmpdir=
moved0=0
moved1=0
cleanup() {
    status=$?
    trap - EXIT HUP INT TERM
    if (( status != 0 )); then
        if (( moved0 )); then
            rm -f -- "${destinations[0]}" || status=1
        fi
        if (( moved1 )); then
            rm -f -- "${destinations[1]}" || status=1
        fi
    fi
    if [[ -n $tmpdir ]]; then
        rm -rf -- "$tmpdir" || status=1
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if ! tmpdir=$(mktemp -d -- "$stage/.stage.XXXXXXXXXX"); then
    printf 'Could not create staging directory\n' >&2
    exit 1
fi

if ! cp -- "${sources[0]}" "$tmpdir/${basenames[0]}"; then
    printf 'Could not copy first archive\n' >&2
    exit 1
fi
if ! cp -- "${sources[1]}" "$tmpdir/${basenames[1]}"; then
    printf 'Could not copy second archive\n' >&2
    exit 1
fi

if ! mv -- "$tmpdir/${basenames[0]}" "${destinations[0]}"; then
    printf 'Could not install first archive\n' >&2
    exit 1
fi
moved0=1
if ! mv -- "$tmpdir/${basenames[1]}" "${destinations[1]}"; then
    printf 'Could not install second archive\n' >&2
    exit 1
fi
moved1=1

exit 0

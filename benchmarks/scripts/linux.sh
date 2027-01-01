#!/bin/sh
# Reviewed scripts travel inside the archive. Never execute them here.
set -eu
manifest=
mode=references
if [ "${1:-}" = --assess ]; then
    [ "$#" -ge 2 ] || exit 2
    shift
    mode=assess
    # Keep input paths relative to the caller, even after switching directories.
    for file in "$@"; do
        shift
        set -- "$@" "$(realpath "$file")"
    done
elif [ "${1:-}" = --export-binary ]; then
    [ "$#" -eq 1 ] || exit 2
    mode=export-binary
    shift
elif [ "${1:-}" = --prompts ]; then
    [ "$#" -eq 1 ] || exit 2
    mode=prompts
    shift
elif [ "${1:-}" = --reviewed ]; then
    [ "$#" -eq 2 ] || exit 2
    mode=reviewed
    manifest=$(realpath "$2")
    shift 2
fi
cd "$(dirname "$0")/../.."
# shellcheck source-path=SCRIPTDIR source=../../scripts/container-runtime.sh
. scripts/container-runtime.sh
if [ "$mode" = assess ]; then
    af_container_resolve ""
else
    af_container_resolve "${1:-}"
fi
archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
if [ "$mode" = assess ]; then
    python3 -I benchmarks/scripts/source_bundle.py "$archive" --assess "$@"
else
    python3 -I benchmarks/scripts/source_bundle.py "$archive" ${manifest:+"$manifest"}
fi
# The guest receives the mode as its own positional argument.
# shellcheck disable=SC2016
"$CONTAINER_BIN" run --rm --network none --cpus 4 --memory 5g -i \
    "${AFDATA_RUST_IMAGE:-rust:1.100.1-trixie}" /bin/sh -ec '
    mkdir /work && cd /work
    tar xf -
    exec bash src/benchmarks/scripts/linux_guest.sh "$1"' sh "$mode" < "$archive"

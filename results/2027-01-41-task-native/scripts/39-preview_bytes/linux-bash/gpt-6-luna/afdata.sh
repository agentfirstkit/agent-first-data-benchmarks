#!/bin/bash

# Create ROOT/preview.bin from the first 17 bytes of ROOT/input.bin.
# All validation is completed before staging any files.

if (( $# != 1 )); then
    printf 'usage: %s ROOT\n' "$0" >&2
    exit 2
fi

root=$1
if [[ -z $root ]]; then
    printf 'ROOT must name a directory\n' >&2
    exit 2
fi
case $root in
    /*) ;;
    *) root=./$root ;;
esac

if [[ ! -d $root ]]; then
    printf 'ROOT is not a directory\n' >&2
    exit 1
fi
input=$root/input.bin
output=$root/preview.bin
if [[ ! -f $input || -L $input ]]; then
    printf 'input.bin is not a regular file\n' >&2
    exit 1
fi
if [[ ! -r $input ]]; then
    printf 'input.bin is not readable\n' >&2
    exit 1
fi
if [[ -e $output || -L $output ]]; then
    printf 'preview.bin already exists\n' >&2
    exit 1
fi

work=$(mktemp -d -- "$root/.preview.bin.XXXXXXXXXX") || exit 1
cleanup() {
    rm -f -- "$work/input.bin" "$work/preview.bin" || :
    rmdir -- "$work" 2>/dev/null || :
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# afdata can copy a whole file, but does not provide a byte-prefix operation.
# Use its binary-safe copy as the staged source for the 17-byte extraction.
copy_event=$(afdata file copy "$input" "$work/input.bin" --output json) || exit 1
if [[ -z $copy_event || ! -f $work/input.bin ]]; then
    exit 1
fi
head -c 17 -- "$work/input.bin" > "$work/preview.bin" || exit $?

# The destination was preflighted and concurrent writers are excluded.
mv -- "$work/preview.bin" "$output" || exit $?
exit 0

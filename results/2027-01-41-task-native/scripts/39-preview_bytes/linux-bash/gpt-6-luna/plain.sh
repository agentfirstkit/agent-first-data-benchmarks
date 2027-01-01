#!/bin/bash

if (($# != 1)); then
    exit 2
fi

root=$1
if [[ -z $root || ! -d $root ]]; then
    exit 2
fi

input=$root/input.bin
destination=$root/preview.bin

if [[ ! -f $input || ! -r $input ]]; then
    exit 1
fi
if [[ -e $destination || -L $destination ]]; then
    exit 1
fi

template=$root/.preview.bin.XXXXXXXXXX
tmp=$(mktemp -- "$template"; status=$?; printf '\001'; exit "$status")
status=$?
tmp=${tmp%$'\001'}
tmp=${tmp%$'\n'}
if ((status != 0)); then
    exit 1
fi

if head -c 17 -- "$input" > "$tmp"; then
    :
else
    rm -f -- "$tmp"
    exit 1
fi

if mv -- "$tmp" "$destination"; then
    exit 0
else
    rm -f -- "$tmp"
    exit 1
fi

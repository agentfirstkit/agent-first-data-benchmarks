#!/bin/bash

if (( $# < 1 )); then
    exit 2
fi

root=$1
if [[ -z $root || ! -d $root || -L $root ]]; then
    exit 1
fi

if [[ $root == /* ]]; then
    file=$root/recording.yaml
else
    file=./$root/recording.yaml
fi

if [[ ! -f $file || -L $file ]]; then
    exit 1
fi

value=$(afdata read "$file" /audio/capture --raw --require-type boolean) || exit 1
if [[ $value != true ]]; then
    exit 1
fi

afdata set "$file" /audio/capture --require-type boolean --json false --expect /audio/capture --equals-json true || exit 1

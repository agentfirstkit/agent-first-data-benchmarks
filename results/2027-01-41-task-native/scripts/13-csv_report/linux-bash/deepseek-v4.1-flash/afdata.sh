#!/bin/bash
set -u

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
input="$root/jobs.csv"
output="$root/ready.json"

if [ ! -d "$root" ] || [ ! -f "$input" ]; then
    exit 1
fi

afdata query "$input" \
    --input-format csv \
    --require-column id \
    --require-column state \
    --require-column title \
    --where /state --equals-text ready \
    --field id --at /id \
    --field title --at /title \
    --output-file "$output" \
    --replace \
    --under "$root"
status=$?
exit "$status"

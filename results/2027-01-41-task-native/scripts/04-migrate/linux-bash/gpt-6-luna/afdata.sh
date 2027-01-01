#!/usr/bin/env bash

# Migrate the single documented command example, but only in local mode.
if (( $# != 1 )); then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 2
fi
root=$1
if [[ -z $root || ! -d $root || -L $root ]]; then
    printf '%s\n' 'invalid ROOT' >&2
    exit 1
fi
if ! cd -- "$root"; then
    printf '%s\n' 'cannot enter ROOT' >&2
    exit 1
fi

if [[ ! -f config.json || -L config.json || ! -d docs || -L docs || ! -f 'docs/quick start.md' || -L 'docs/quick start.md' ]]; then
    printf '%s\n' 'required inputs are missing or have invalid types' >&2
    exit 1
fi

local_mode=$(afdata bool equals config.json /mode --equals-json '"local"' --raw) || {
    printf '%s\n' 'config.json is invalid or mode cannot be checked' >&2
    exit 1
}
if [[ $local_mode != true ]]; then
    printf '%s\n' 'mode is not local' >&2
    exit 1
fi

# text find validates the entire UTF-8 document and enforces the singleton match.
afdata text find 'docs/quick start.md' --text='--color=auto' --count 1 >/dev/null || {
    printf '%s\n' 'example is invalid UTF-8 or does not contain exactly one unmigrated command' >&2
    exit 1
}

# All preconditions have passed. The operation stages and atomically publishes the replacement.
afdata text replace 'docs/quick start.md' --old='--color=auto' --new='--color=always' --count 1 >/dev/null || {
    printf '%s\n' 'could not migrate example' >&2
    exit 1
}

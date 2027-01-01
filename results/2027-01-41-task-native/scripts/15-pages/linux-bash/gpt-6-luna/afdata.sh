#!/bin/bash

# Produce names.json from a completed protocol-v1 feed invocation.

if (( $# < 1 )); then
    printf '%s\n' 'usage: solution.sh ROOT [ARGS...]' >&2
    exit 2
fi

root=$1
if [[ ! -d $root || -L $root ]]; then
    printf '%s\n' 'ROOT must be a directory without a symbolic link' >&2
    exit 1
fi
if ! cd -- "$root"; then
    exit 1
fi

if [[ ! -f feed.jsonl || -L feed.jsonl ]]; then
    printf '%s\n' 'feed.jsonl must be a regular file without a symbolic link' >&2
    exit 1
fi
if [[ -L names.json ]]; then
    printf '%s\n' 'names.json must not be a symbolic link' >&2
    exit 1
fi
if [[ -e names.json && ! -f names.json ]]; then
    printf '%s\n' 'names.json must be a regular file if it exists' >&2
    exit 1
fi

# Validate the complete event stream before interpreting any payload.
if ! afdata validate feed.jsonl --contract event-stream --input-format jsonl >/dev/null; then
    exit 1
fi

# Every data payload must contain an array at /rows.
if ! afdata query --from-events feed.jsonl --uncounted-events \
    --require /rows --type array >/dev/null; then
    exit 1
fi

# Validate every row (including inactive rows) before filtering or publishing.
query_args=(query --from-events feed.jsonl --uncounted-events
    --items /rows
    --require /active --type boolean
    --require /name --type nonempty-string
    --where /active --equals-json true
    --select /name --sort --unique)
if ! afdata "${query_args[@]}" >/dev/null; then
    exit 1
fi

# Stage beside the destination so the final rename is atomic on this filesystem.
stage=$(mktemp ./.names.json.XXXXXXXXXX) || exit 1
cleanup() {
    if [[ -n ${stage-} ]]; then
        rm -f -- "$stage" || :
    fi
}
trap cleanup EXIT

if ! afdata "${query_args[@]}" --to json --output-file "$stage" --replace >/dev/null; then
    exit 1
fi
if ! mv -f -- "$stage" names.json; then
    exit 1
fi
stage=
exit 0

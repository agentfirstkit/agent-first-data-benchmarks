#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads ROOT/in/*.json (non-recursive, regular files, dotfiles included).
# Every report must be an object with a nonempty string "id" and boolean "ok".
# Publishes ROOT/result.json: a JSON array of ids whose ok is true, sorted by
# Unicode scalar value (ordinal), duplicates kept. Any invalid input fails
# before anything is published, leaving existing files unchanged.

if [ "$#" -lt 1 ]; then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 2
fi

root=$1

if [ -z "$root" ]; then
    printf '%s\n' 'error: ROOT is empty' >&2
    exit 1
fi

if [ ! -d "$root" ] || [ -L "$root" ]; then
    printf '%s\n' 'error: ROOT is not a directory' >&2
    exit 1
fi

in_dir=$root/in
out_file=$root/result.json

if [ ! -d "$in_dir" ] || [ -L "$in_dir" ]; then
    printf '%s\n' 'error: missing input directory ROOT/in' >&2
    exit 1
fi

if [ -L "$out_file" ] || { [ -e "$out_file" ] && [ ! -f "$out_file" ]; }; then
    printf '%s\n' 'error: ROOT/result.json is not a regular file' >&2
    exit 1
fi

# One afdata pass: checks every report (including ok=false ones) in order,
# filters ok=true, projects ids, sorts ordinally, keeps duplicates, and
# publishes atomically only if every step succeeded.
afdata query --directory "$in_dir" --suffix .json \
    --require /id --type nonempty-string \
    --require /ok --type boolean \
    --where /ok --equals-json true \
    --select /id --sort \
    --to json --output-file "$out_file" --replace >/dev/null
rc=$?
if [ "$rc" -ne 0 ]; then
    printf '%s\n' 'error: invalid input; result.json not changed' >&2
    exit 1
fi

# Published files are created with restrictive mode; apply the umask-based mode.
umask_val=$(umask)
mode=$(( 0666 & ~0$umask_val ))
printf -v mode_str '%03o' "$mode"
chmod "$mode_str" "$out_file" || {
    printf '%s\n' 'error: could not set result.json mode' >&2
    exit 1
}

exit 0

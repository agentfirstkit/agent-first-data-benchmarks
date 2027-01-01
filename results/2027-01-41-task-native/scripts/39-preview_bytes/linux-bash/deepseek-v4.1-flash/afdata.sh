set -u

if [ "$#" -ne 1 ]; then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 2
fi

root=$1
root_check=$root
while [ -n "$root_check" ] && [ "$root_check" != "/" ] && [ "${root_check%/}" != "$root_check" ]; do
    root_check=${root_check%/}
done

if [ -z "$root" ] || [ ! -d "$root" ] || [ -L "$root_check" ]; then
    printf '%s\n' 'ROOT must be an existing directory' >&2
    exit 1
fi

root=$(cd -- "$root" >/dev/null 2>&1 && pwd -P) || {
    printf '%s\n' 'could not resolve ROOT' >&2
    exit 1
}

input="$root/input.bin"
output="$root/preview.bin"

if [ ! -f "$input" ] || [ -L "$input" ] || [ ! -r "$input" ]; then
    printf '%s\n' 'input.bin must be a readable regular file' >&2
    exit 1
fi

if [ -e "$output" ] || [ -L "$output" ]; then
    printf '%s\n' 'preview.bin already exists' >&2
    exit 1
fi

tmp=""
cleanup() {
    if [ -n "${tmp:-}" ]; then
        if afdata file remove --under="$root" -- "$tmp" >/dev/null 2>&1; then
            :
        else
            rm -f -- "$tmp" >/dev/null 2>&1 || :
        fi
        tmp=""
    fi
}
trap cleanup EXIT

tmp=$(mktemp -- "$root/.preview.bin.XXXXXX") || {
    printf '%s\n' 'could not create temporary file' >&2
    exit 1
}

if ! head -c 17 -- "$input" > "$tmp"; then
    printf '%s\n' 'could not read input.bin' >&2
    exit 1
fi

if ! afdata file rename --under="$root" -- "$tmp" "$output" >/dev/null; then
    printf '%s\n' 'could not install preview.bin' >&2
    exit 1
fi

tmp=""
exit 0

if [ "$#" -ne 1 ]; then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 1
fi

root=$1

if [ -z "$root" ] || [ ! -d "$root" ]; then
    printf '%s\n' 'ROOT must be an existing directory' >&2
    exit 1
fi

drawings=$root/drawings
if [ ! -d "$drawings" ]; then
    printf '%s\n' 'drawings must be an existing directory' >&2
    exit 1
fi

catalog=$root/catalog.json
if { [ -e "$catalog" ] || [ -L "$catalog" ]; } && [ ! -f "$catalog" ]; then
    printf '%s\n' 'catalog.json must be a regular file' >&2
    exit 1
fi

afdata file list "$drawings" --recursive --suffix .svg --relative \
    --output-file "$catalog" --replace --under "$root" >/dev/null
status=$?
if [ "$status" -ne 0 ]; then
    exit "$status"
fi

exit 0

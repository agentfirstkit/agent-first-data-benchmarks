#!/bin/bash
# Reconcile state.json after a deployment vote.
# Usage: /bin/bash solution.sh ROOT
# ROOT holds state.json, a.json, b.json and c.json.
set -u

if [ "$#" -ne 1 ]; then
    printf '%s\n' 'usage: solution.sh ROOT' >&2
    exit 1
fi

root=$1
case $root in
    -*) root=./$root ;;
esac

if [ ! -d "$root" ] || [ -L "$root" ]; then
    printf '%s\n' 'ROOT must be a real directory' >&2
    exit 1
fi

state="$root/state.json"

# Each input must be a regular file, not a link.
for f in "$state" "$root/a.json" "$root/b.json" "$root/c.json"; do
    if [ ! -f "$f" ] || [ -L "$f" ]; then
        printf 'not a regular file: %s\n' "$f" >&2
        exit 1
    fi
done

# Frozen flag: must be a top-level boolean.
frozen=$(afdata read "$state" /frozen --raw --require-type boolean) || {
    printf '%s\n' 'invalid frozen in state.json' >&2
    exit 1
}
if [ "$frozen" = true ]; then
    exit 0
fi
if [ "$frozen" != false ]; then
    printf '%s\n' 'invalid frozen value' >&2
    exit 1
fi

# Validate every vote before deciding anything.
approvals=0
vetoes=0
for v in a b c; do
    file="$root/$v.json"
    approve=$(afdata read "$file" /approve --raw --require-type boolean) || {
        printf 'invalid approve in %s\n' "$file" >&2
        exit 1
    }
    veto=$(afdata read "$file" /veto --raw --require-type boolean) || {
        printf 'invalid veto in %s\n' "$file" >&2
        exit 1
    }
    if [ "$approve" = true ]; then
        approvals=$((approvals + 1))
    elif [ "$approve" != false ]; then
        printf 'invalid approve in %s\n' "$file" >&2
        exit 1
    fi
    if [ "$veto" = true ]; then
        vetoes=$((vetoes + 1))
    elif [ "$veto" != false ]; then
        printf 'invalid veto in %s\n' "$file" >&2
        exit 1
    fi
done

if [ "$vetoes" -gt 0 ]; then
    printf '%s\n' 'vote vetoed; state unchanged' >&2
    exit 1
fi

if [ "$approvals" -lt 2 ]; then
    exit 0
fi

# Majority reached: the channel must be an existing top-level string.
channel=$(afdata read "$state" /channel --raw --to text --require-type string && printf x) || {
    printf '%s\n' 'state.json has no string channel' >&2
    exit 1
}
channel=${channel%x}

if [ "$channel" != stable ]; then
    afdata set "$state" /channel --text stable --require-existing --require-type string >/dev/null || {
        printf '%s\n' 'failed to set channel' >&2
        exit 1
    }
fi

# Verify the result.
final=$(afdata read "$state" /channel --raw --to text --require-type string && printf x) || exit 1
final=${final%x}
if [ "$final" != stable ]; then
    printf '%s\n' 'channel verification failed' >&2
    exit 1
fi

exit 0

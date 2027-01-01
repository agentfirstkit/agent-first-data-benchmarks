#!/bin/zsh -f

# Migrate the single --color=auto example in docs/quick start.md when
# config.json selects mode "local". All validation happens before the write.

if [[ $# -ne 1 ]]; then
    exit 1
fi

root=$1
if [[ -z $root ]]; then
    exit 1
fi

# Check ROOT itself and the two relative path components without following
# links inside ROOT. A trailing slash on ROOT is ignored for the link check.
root_target=${root%/}
if [[ -z $root_target ]]; then
    root_target=$root
fi
if [[ -L $root_target || ! -d $root ]]; then
    exit 1
fi

config="$root/config.json"
docs="$root/docs"
guide="$docs/quick start.md"

if [[ -L $config || ! -f $config ]]; then
    exit 1
fi
if [[ -L $docs || ! -d $docs ]]; then
    exit 1
fi
if [[ -L $guide || ! -f $guide ]]; then
    exit 1
fi

# Validate JSON (including duplicate-key rejection and UTF-8) and require the
# decoded top-level key "mode" to hold the exact string "local".
mode_ok=$(afdata bool equals "$config" /mode --equals-text local --raw) || exit 1
if [[ $mode_ok != true ]]; then
    exit 1
fi

# Validate UTF-8 and require exactly one literal occurrence before changing
# anything.
afdata text find "$guide" --text=--color=auto --count 1 >/dev/null || exit 1

# Re-check and replace exactly that occurrence, preserving all other bytes.
afdata text replace "$guide" --old=--color=auto --new=--color=always --count 1 >/dev/null || exit 1

exit 0

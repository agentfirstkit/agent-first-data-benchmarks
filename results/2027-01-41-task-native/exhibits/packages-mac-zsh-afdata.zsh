#!/bin/zsh -f
set -u

if (( $# != 1 )); then
    print -u2 'usage: solution.zsh ROOT'
    exit 2
fi

ROOT=$1

if [[ -z "$ROOT" || ! -d "$ROOT/src" || -L "$ROOT/src" ]]; then
    print -u2 'missing or invalid src directory'
    exit 1
fi

# Validate the complete input set before touching the output.
afdata query \
    --directory "$ROOT/src" \
    --name pyproject.toml \
    --recursive \
    --select /project/name \
    --nonempty \
    --require-type string \
    --sort \
    --max-input-bytes 1099511627776 \
    --raw > /dev/null || exit 1

# Publish atomically, replacing only names.json on success.
afdata query \
    --directory "$ROOT/src" \
    --name pyproject.toml \
    --recursive \
    --select /project/name \
    --nonempty \
    --require-type string \
    --sort \
    --max-input-bytes 1099511627776 \
    --output-file "$ROOT/names.json" \
    --replace > /dev/null || exit 1

exit 0

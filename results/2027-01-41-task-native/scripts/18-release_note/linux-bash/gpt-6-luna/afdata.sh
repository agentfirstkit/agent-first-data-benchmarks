#!/bin/bash

# Update only the top-level version string in ROOT/package.json.
if [[ $# -ne 2 ]]; then
    exit 1
fi

ROOT=$1
VERSION=$2

if [[ ! $VERSION =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
    exit 1
fi
if [[ ! -d $ROOT || -L $ROOT ]]; then
    exit 1
fi
FILE=$ROOT/package.json
if [[ ! -f $FILE || -L $FILE ]]; then
    exit 1
fi

# afdata parses the complete document and resolves JSON Pointer keys by their
# decoded JSON names. Do all checks before allowing its byte-preserving update.
if ! root_type=$(afdata type "$FILE" --raw); then
    exit 1
fi
if [[ $root_type != object ]]; then
    exit 1
fi

if ! private_value=$(afdata bool equals "$FILE" /private --equals-json true --raw); then
    exit 1
fi
if [[ $private_value != true ]]; then
    exit 1
fi

if ! version_type=$(afdata type "$FILE" /version --raw); then
    exit 1
fi
if [[ $version_type != string ]]; then
    exit 1
fi

# Recheck the gating precondition and require the existing string at write time.
if ! result=$(afdata set "$FILE" /version --text "$VERSION" \
    --require-existing --require-type string \
    --expect /private --equals-json true); then
    exit 1
fi

exit 0

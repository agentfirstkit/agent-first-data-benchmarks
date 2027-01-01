#!/bin/bash
# Usage: /bin/bash solution.sh ROOT VERSION
# Sets top-level "version" of ROOT/package.json to VERSION, preserving all other bytes.
# Preconditions: ROOT is a directory; ROOT/package.json is a regular non-link file,
# valid JSON object; top-level "private" is boolean true; "version" is a string.
set -u

if [ "$#" -ne 2 ]; then
  printf '%s\n' 'usage: solution.sh ROOT VERSION' >&2
  exit 2
fi

root=$1
version=$2

if ! [[ $version =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
  printf '%s\n' 'invalid VERSION: expected dotted numeric version' >&2
  exit 1
fi

if [ ! -d "$root" ] || [ -L "$root" ]; then
  printf '%s\n' 'ROOT must be a directory (not a link)' >&2
  exit 1
fi

pkg="$root/package.json"
if [ -L "$pkg" ] || [ ! -f "$pkg" ]; then
  printf '%s\n' 'package.json must be a regular file (not a link)' >&2
  exit 1
fi

# 1. Valid JSON object at top level.
afdata read "$pkg" --input-format json --require-type object --raw >/dev/null
if [ $? -ne 0 ]; then
  printf '%s\n' 'package.json is invalid JSON or its root is not an object' >&2
  exit 1
fi

# 2. top-level private is boolean true.
ok=$(afdata bool equals "$pkg" /private --input-format json --equals-json true --raw)
if [ $? -ne 0 ]; then
  printf '%s\n' 'cannot check /private' >&2
  exit 1
fi
if [ "$ok" != true ]; then
  printf '%s\n' 'precondition failed: /private is not boolean true' >&2
  exit 1
fi

# 3. top-level version is a string.
afdata read "$pkg" /version --input-format json --require-type string --raw >/dev/null
if [ $? -ne 0 ]; then
  printf '%s\n' 'precondition failed: /version is missing or not a string' >&2
  exit 1
fi

# 4. Replace only the scalar, re-checking the preconditions at write time.
afdata set "$pkg" /version --input-format json --require-existing --require-type string \
  --expect /private --equals-json true --text="$version" >/dev/null
if [ $? -ne 0 ]; then
  printf '%s\n' 'update failed; package.json left unchanged' >&2
  exit 1
fi

exit 0

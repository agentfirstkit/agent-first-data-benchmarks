#!/bin/zsh -f
emulate -L zsh
setopt extendedglob

fail() {
  print -u2 -- "solution.zsh: $*"
  exit 1
}

if (( $# != 2 )); then
  fail "usage: solution.zsh ROOT VERSION"
fi

root=$1
version=$2

# VERSION must be a dotted numeric version (at least two numeric parts).
if [[ -z $version || $version != [0-9]##(.[0-9]##)## ]]; then
  fail "invalid VERSION"
fi

# ROOT must be an existing directory, not a symlink.
if [[ -z $root ]]; then
  fail "empty ROOT"
fi
root_trim=$root
while [[ $root_trim == */ && $root_trim != / ]]; do
  root_trim=${root_trim%/}
done
if [[ ! -d $root_trim || -L $root_trim ]]; then
  fail "ROOT is not a regular directory"
fi

if [[ $root_trim == / ]]; then
  pkg=/package.json
elif [[ $root_trim == /* ]]; then
  pkg=$root_trim/package.json
else
  pkg=./$root_trim/package.json
fi

if [[ ! -f $pkg || -L $pkg ]]; then
  fail "package.json is not a regular file"
fi

# Validate the JSON document and require a top-level object.
root_type=$(afdata type "$pkg" --raw) || fail "invalid JSON in package.json"
if [[ $root_type != object ]]; then
  fail "package.json root must be an object"
fi

# Require top-level private to be the boolean true.
if ! afdata assert equals "$pkg" /private --equals-json true >/dev/null; then
  fail "private must be boolean true"
fi

# Require top-level version to be a string.
version_type=$(afdata type "$pkg" /version --raw) || fail "missing top-level version"
if [[ $version_type != string ]]; then
  fail "version must be a string"
fi

# Byte-preserving scalar replacement of only the top-level version value.
if ! afdata set "$pkg" /version --text "$version" --require-source-type string >/dev/null; then
  fail "failed to update version"
fi

exit 0

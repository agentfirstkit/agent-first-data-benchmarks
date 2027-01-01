#!/bin/zsh -f
# One-time local edit: set top-level "version" of ROOT/package.json to VERSION.
# Usage: /bin/zsh -f solution.zsh ROOT VERSION
# Validation happens before any write. afdata set replaces only the scalar bytes.

die() {
  print -u2 -- "solution.zsh: error: $*"
  exit 1
}

if (( $# != 2 )); then
  die "usage: solution.zsh ROOT VERSION"
fi

root=$1
version=$2

if [[ ! $version =~ '^[0-9]+(\.[0-9]+)*$' ]]; then
  die "VERSION must be a dotted numeric version"
fi

if [[ -L $root || ! -d $root ]]; then
  die "ROOT must be a real directory"
fi

pkg="$root/package.json"
case $pkg in
  -*) pkg="./$pkg" ;;
esac

if [[ -L $pkg || ! -f $pkg ]]; then
  die "package.json must be a regular file inside ROOT"
fi

# Valid JSON object at the top level.
doc_type=$(afdata type "$pkg" --input-format json --raw) || die "missing or invalid JSON"
if [[ $doc_type != object ]]; then
  die "top-level JSON value must be an object"
fi

# Top-level private must be boolean true.
private_type=$(afdata type "$pkg" /private --input-format json --raw) || die "missing private"
if [[ $private_type != boolean ]]; then
  die "private must be a boolean"
fi
private_ok=$(afdata bool equals "$pkg" /private --equals-json true --input-format json --raw) || die "cannot read private"
if [[ $private_ok != true ]]; then
  die "private must be true"
fi

# Top-level version must be a string.
version_type=$(afdata type "$pkg" /version --input-format json --raw) || die "missing version"
if [[ $version_type != string ]]; then
  die "version must be a string"
fi

# Scalar replacement preserves all other bytes, key spelling and line endings.
afdata set "$pkg" /version --text="$version" --require-type string --input-format json --output json >/dev/null \
  || die "failed to write version"

# Post-check.
new_version=$(afdata read "$pkg" /version --input-format json --raw --to text) || die "re-read failed"
if [[ $new_version != $version ]]; then
  die "version was not updated"
fi
new_private=$(afdata bool equals "$pkg" /private --equals-json true --input-format json --raw) || die "re-read failed"
if [[ $new_private != true ]]; then
  die "private changed unexpectedly"
fi

exit 0

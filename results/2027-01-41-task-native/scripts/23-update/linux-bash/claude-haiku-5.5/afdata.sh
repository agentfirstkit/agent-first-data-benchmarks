#!/bin/bash
# Usage: /bin/bash solution.sh ROOT VERSION
# Sets the top-level string "version" in ROOT/app.json and ROOT/lib.json.
# All checks and staged edits happen before any original file is replaced.

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

if [ "$#" -ne 2 ]; then
  die "usage: $0 ROOT VERSION"
fi

root=$1
version=$2
version_re='^[0-9]+(\.[0-9]+)*$'

[[ $version =~ $version_re ]] || die "error: VERSION must be a dotted numeric version: $version"

if [ -L "$root" ] || [ ! -d "$root" ]; then
  die "error: ROOT must be a real directory: $root"
fi

names=(app.json lib.json)
for name in "${names[@]}"; do
  f=$root/$name
  if [ -L "$f" ] || [ ! -f "$f" ]; then
    die "error: missing or non-regular file: $f"
  fi
done

tmp=$(mktemp -d "$root/.setversion.XXXXXX") || die "error: cannot create staging directory in ROOT"
trap 'rm -rf -- "$tmp"' EXIT

# Stage: validate type, edit a copy with afdata, and verify the staged value.
for name in "${names[@]}"; do
  f=$root/$name
  s=$tmp/staged-$name

  kind=$(afdata type "$f" /version --raw) || die "error: $name is malformed or lacks top-level version"
  [ "$kind" = string ] || die "error: top-level version in $name is not a string"

  cp -- "$f" "$s" || die "error: cannot stage $name"

  afdata set "$s" /version --text "$version" --require-existing --require-type string \
    --output-to stdout >/dev/null || die "error: cannot update $name"

  got=$(afdata read "$s" /version --raw --to text) || die "error: cannot verify staged $name"
  [ "$got" = "$version" ] || die "error: staged value mismatch in $name"
done

# Publish: back up originals so a failed copy can be rolled back.
published=()
for name in "${names[@]}"; do
  f=$root/$name
  b=$tmp/backup-$name
  cp -- "$f" "$b" || die "error: cannot back up $name"
done

for name in "${names[@]}"; do
  f=$root/$name
  if ! cp -- "$tmp/staged-$name" "$f"; then
    for done_name in "${published[@]}"; do
      cp -- "$tmp/backup-$done_name" "$root/$done_name"
    done
    cp -- "$tmp/backup-$name" "$f" 2>/dev/null
    die "error: failed to write $name"
  fi
  published+=("$name")
done

exit 0

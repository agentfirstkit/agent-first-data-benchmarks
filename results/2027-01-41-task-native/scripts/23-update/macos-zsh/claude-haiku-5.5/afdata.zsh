#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT VERSION
# Sets the top-level string "version" of ROOT/app.json and ROOT/lib.json to
# VERSION (dotted numeric, e.g. 1.2.3). All other bytes are preserved.
# Inputs are fully validated before any file changes; on failure after a
# write began, the earlier write is rolled back from a backup.

emulate -L zsh
setopt NO_UNSET NO_GLOB_SUBST

fail() {
  print -u2 -- "error: $*"
  exit 1
}

if (( $# != 2 )); then
  fail "usage: solution.zsh ROOT VERSION"
fi

root=$1
version=$2

version_re='^[0-9]+(\.[0-9]+)+$'
if [[ ! $version =~ $version_re ]]; then
  fail "VERSION must be dotted numeric (e.g. 1.2.3)"
fi

if [[ -z $root || -L $root || ! -d $root ]]; then
  fail "ROOT must be a directory and not a link"
fi

cd -- "$root" || fail "cannot enter ROOT"

typeset -a names
names=(app.json lib.json)

for f in $names; do
  if [[ -L ./$f || ! -f ./$f ]]; then
    fail "$f must be a regular file and not a link"
  fi
  if [[ ! -r ./$f || ! -w ./$f ]]; then
    fail "$f must be readable and writable"
  fi
done

# Validate everything before changing anything.
for f in $names; do
  kind=$(afdata type "./$f" --input-format json --raw 2>/dev/null) \
    || fail "$f is not valid JSON (or has duplicate keys)"
  [[ $kind == object ]] || fail "$f root must be an object"

  vtype=$(afdata type "./$f" /version --input-format json --raw 2>/dev/null) \
    || fail "$f has no top-level version field"
  [[ $vtype == string ]] || fail "$f version field must be a string"
done

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/setver.XXXXXX") || fail "cannot create temporary directory"
trap 'rm -rf -- "$tmpdir"' EXIT
trap 'exit 1' HUP INT TERM

for f in $names; do
  cp -p -- "./$f" "$tmpdir/$f" || fail "cannot back up $f"
done

rollback() {
  cp -p -- "$tmpdir/app.json" ./app.json 2>/dev/null
  cp -p -- "$tmpdir/lib.json" ./lib.json 2>/dev/null
}

write_version() {
  local f=$1 got
  afdata set "./$f" /version --text "$version" --input-format json \
    --require-existing --require-type string >/dev/null 2>&1 || return 1
  got=$(afdata read "./$f" /version --input-format json --raw --to text 2>/dev/null) || return 1
  [[ $got == "$version" ]] || return 1
  return 0
}

write_version app.json || { rollback; fail "failed to update app.json"; }
write_version lib.json || { rollback; fail "failed to update lib.json"; }

exit 0

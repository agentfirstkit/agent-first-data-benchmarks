#!/bin/zsh

emulate -L zsh

if (( $# != 2 )); then
  print -u2 -- 'usage: solution.zsh ROOT VERSION'
  exit 2
fi

root_arg=$1
version=$2
if [[ ! -d $root_arg ]]; then
  print -u2 -- 'invalid ROOT'
  exit 1
fi
if [[ ! $version =~ '^[0-9]+(\.[0-9]+)+$' ]]; then
  print -u2 -- 'invalid VERSION'
  exit 1
fi

if [[ $root_arg == /* ]]; then
  root=$root_arg
else
  root=./$root_arg
fi
app=$root/app.json
lib=$root/lib.json
if [[ ! -f $app || -L $app || ! -f $lib || -L $lib ]]; then
  print -u2 -- 'app.json and lib.json must be regular files'
  exit 1
fi

# Validate both complete JSON documents and the existing top-level string fields
# before creating staged copies or changing either input.
if ! afdata read "$app" /version --raw --require-type string >/dev/null; then
  print -u2 -- 'invalid app.json or missing/non-string top-level version'
  exit 1
fi
if ! afdata read "$lib" /version --raw --require-type string >/dev/null; then
  print -u2 -- 'invalid lib.json or missing/non-string top-level version'
  exit 1
fi

stage=''
cleanup() {
  if [[ -n $stage && -d $stage ]]; then
    rm -rf "$stage"
  fi
}
trap cleanup EXIT

if ! stage=$(mktemp -d "$root/.version-update.XXXXXXXX"); then
  print -u2 -- 'could not create staging directory'
  exit 1
fi

if ! cp -p "$app" "$stage/app.json"; then
  print -u2 -- 'could not stage app.json'
  exit 1
fi
if ! cp -p "$lib" "$stage/lib.json"; then
  print -u2 -- 'could not stage lib.json'
  exit 1
fi
if ! cp -p "$app" "$stage/original-app.json"; then
  print -u2 -- 'could not back up app.json'
  exit 1
fi
if ! cp -p "$lib" "$stage/original-lib.json"; then
  print -u2 -- 'could not back up lib.json'
  exit 1
fi

if ! afdata set "$stage/app.json" /version --text "$version" --require-existing --require-type string >/dev/null; then
  print -u2 -- 'could not update staged app.json'
  exit 1
fi
if ! afdata set "$stage/lib.json" /version --text "$version" --require-existing --require-type string >/dev/null; then
  print -u2 -- 'could not update staged lib.json'
  exit 1
fi

if ! staged_app=$(afdata read "$stage/app.json" /version --raw --require-type string); then
  print -u2 -- 'staged app.json validation failed'
  exit 1
fi
if [[ $staged_app != '"'${version}'"' ]]; then
  print -u2 -- 'staged app.json has an unexpected version'
  exit 1
fi
if ! staged_lib=$(afdata read "$stage/lib.json" /version --raw --require-type string); then
  print -u2 -- 'staged lib.json validation failed'
  exit 1
fi
if [[ $staged_lib != '"'${version}'"' ]]; then
  print -u2 -- 'staged lib.json has an unexpected version'
  exit 1
fi

if ! mv -f "$stage/app.json" "$app"; then
  print -u2 -- 'could not publish app.json'
  exit 1
fi
if ! mv -f "$stage/lib.json" "$lib"; then
  if ! cp -p "$stage/original-app.json" "$app"; then
    print -u2 -- 'publish failed and app.json rollback failed'
    exit 1
  fi
  print -u2 -- 'could not publish lib.json'
  exit 1
fi

exit 0

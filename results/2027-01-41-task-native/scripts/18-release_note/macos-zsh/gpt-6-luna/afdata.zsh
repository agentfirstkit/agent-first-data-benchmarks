#!/bin/zsh

# Change only the top-level package.json version string.

if (( $# != 2 )); then
  print -u2 -- "usage: solution.zsh ROOT VERSION"
  exit 2
fi

root_arg=$1
version=$2

if [[ ! $version =~ '^[0-9]+(\.[0-9]+)+$' ]]; then
  print -u2 -- "invalid version: expected dotted numeric components"
  exit 2
fi

if [[ ! -d $root_arg ]]; then
  print -u2 -- "ROOT is not a directory"
  exit 1
fi

root_abs=$(cd -- "$root_arg" && pwd -P)
if (( $? != 0 )) || [[ -z $root_abs ]]; then
  print -u2 -- "cannot resolve ROOT"
  exit 1
fi

package_file="$root_abs/package.json"
if [[ ! -f $package_file || -L $package_file ]]; then
  print -u2 -- "ROOT/package.json is not a regular file"
  exit 1
fi

# Complete all input and schema checks before creating staging files.
if afdata assert equals "$package_file" /private --equals-json true \
    --max-input-bytes 1073741824 >/dev/null; then
  :
else
  print -u2 -- "package.json is invalid or top-level private is not true"
  exit 1
fi

if afdata read "$package_file" /version --raw --require-type string \
    --max-input-bytes 1073741824 >/dev/null; then
  :
else
  print -u2 -- "package.json is invalid or top-level version is not a string"
  exit 1
fi

work_dir=
cleanup() {
  if [[ -n $work_dir && -d $work_dir ]]; then
    if afdata file remove "$work_dir" --under "$root_abs" >/dev/null 2>&1; then
      :
    else
      print -u2 -- "cannot remove staging directory: $work_dir"
    fi
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

work_dir=$(mktemp -d "$root_abs/.package-version.XXXXXXXX")
if (( $? != 0 )) || [[ -z $work_dir || ! -d $work_dir ]]; then
  print -u2 -- "cannot create staging directory"
  exit 1
fi

staged_file="$work_dir/package.json"
if afdata file copy "$package_file" "$staged_file" --verify-content --under "$root_abs" >/dev/null; then
  :
else
  print -u2 -- "cannot stage package.json"
  exit 1
fi

# afdata parses the complete JSON document, validates the private precondition
# and version type, then replaces only the existing top-level scalar bytes.
if afdata set "$staged_file" /version --text "$version" \
    --require-existing --require-type string \
    --expect /private --equals-json true \
    --max-input-bytes 1073741824 >/dev/null; then
  :
else
  print -u2 -- "package.json is invalid or does not meet the required preconditions"
  exit 1
fi

if afdata file rename "$staged_file" "$package_file" --replace --under "$root_abs" >/dev/null; then
  :
else
  print -u2 -- "cannot install updated package.json"
  exit 1
fi

exit 0

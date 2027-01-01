#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Refreshes ROOT/routes.json from the live names of the selected source directory.

set -o pipefail

fail() {
  print -u2 -- "error: $*"
  exit 1
}

(( $# >= 1 )) || fail "usage: solution.zsh ROOT"

root=$1
[[ -n $root ]] || fail "ROOT is empty"

# Keep the path literal and safe from option parsing.
case $root in
  /*) ;;
  *) root=./$root ;;
esac

[[ -d $root ]] || fail "ROOT is not a directory: $1"

# 1. Policy gate. Only a valid boolean is accepted.
enabled=$(afdata read "$root/policy.json" /enabled --raw --require-type boolean) \
  || fail "policy.json: enabled missing or not a boolean"

if [[ $enabled == false ]]; then
  exit 0
fi
[[ $enabled == true ]] || fail "policy.json: unexpected enabled value"

# 2. Health selection: primary first, backup only after a valid boolean false.
src=""
health=$(afdata read "$root/primary.json" /healthy --raw --require-type boolean) \
  || fail "primary.json: healthy missing or not a boolean"
if [[ $health == true ]]; then
  src=primary
elif [[ $health == false ]]; then
  health=$(afdata read "$root/backup.json" /healthy --raw --require-type boolean) \
    || fail "backup.json: healthy missing or not a boolean"
  if [[ $health == true ]]; then
    src=backup
  else
    fail "neither primary nor backup is healthy"
  fi
else
  fail "primary.json: unexpected healthy value"
fi

dir=$root/$src
[[ -d $dir ]] || fail "source directory missing: $dir"

# 3. Validate every direct .json file (including hidden and inactive ones),
#    keep live names, then sort and deduplicate them into routes.json.
#    The output file is published only after the whole pipeline succeeds.
afdata query --directory "$dir" --suffix .json --raw \
  | afdata query - \
      --require /live --type boolean \
      --require /name --type nonempty-string \
      --where /live --equals-json true \
      --select /name --sort --unique \
      --to json --output-file "$root/routes.json" --replace \
  || fail "routes.json not written"

exit 0

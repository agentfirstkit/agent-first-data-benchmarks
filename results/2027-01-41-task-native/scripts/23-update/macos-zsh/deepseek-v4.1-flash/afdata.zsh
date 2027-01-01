#!/bin/zsh -f

if (( $# != 2 )); then
  print -u2 -- "usage: solution.zsh ROOT VERSION"
  exit 2
fi

root=$1
version=$2

if [[ ! "$version" =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
  print -u2 -- "invalid version"
  exit 1
fi

if [[ ! -d "$root" ]]; then
  print -u2 -- "invalid root"
  exit 1
fi

builtin cd -- "$root"
rc=$?
if (( rc != 0 )); then
  print -u2 -- "cannot enter root"
  exit "$rc"
fi

afdata plan apply \
  --file app.json \
  --file lib.json \
  --set /version \
  --require-existing \
  --require-type string \
  --text "$version"
rc=$?
if (( rc != 0 )); then
  exit "$rc"
fi

exit 0

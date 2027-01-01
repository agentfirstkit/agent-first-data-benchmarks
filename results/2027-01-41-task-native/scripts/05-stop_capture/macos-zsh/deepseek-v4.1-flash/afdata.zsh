#!/bin/zsh -f

if (( $# != 1 )); then
  exit 1
fi

root=$1
if [[ -z $root || ! -d $root ]]; then
  exit 1
fi

if [[ $root == /* ]]; then
  file="${root%/}/recording.yaml"
else
  file="$PWD/${root%/}/recording.yaml"
fi

if [[ ! -f $file ]]; then
  exit 1
fi

afdata set "$file" /audio/capture \
  --json false \
  --expect /audio/capture --equals-json true \
  --require-existing \
  --require-source-type boolean \
  >/dev/null 2>&1
rc=$?

if (( rc != 0 )); then
  exit "$rc"
fi

exit 0

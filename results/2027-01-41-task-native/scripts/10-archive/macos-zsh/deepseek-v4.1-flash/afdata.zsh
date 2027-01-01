#!/bin/zsh

if [ "$#" -lt 1 ]; then
  exit 1
fi

root=$1
policy="$root/policy.json"

paused=$(afdata read "$policy" /paused --require-type boolean --raw --to text) || exit 1
if [ "$paused" = "true" ]; then
  exit 0
fi
if [ "$paused" != "false" ]; then
  exit 1
fi

recursive=$(afdata read "$policy" /recursive --require-type boolean --raw --to text) || exit 1
if [ "$recursive" = "true" ]; then
  recursive_flag=--recursive
elif [ "$recursive" = "false" ]; then
  recursive_flag=
else
  exit 1
fi

if afdata assert equals "$policy" /scope --equals-text team >/dev/null 2>&1; then
  scope=team
elif afdata assert equals "$policy" /scope --equals-text public >/dev/null 2>&1; then
  scope=public
else
  exit 1
fi

if [ "$scope" = "public" ]; then
  afdata assert equals "$root/consent.json" /granted --equals-json true >/dev/null 2>&1 || exit 1
fi

selected="$root/$scope"

if [ -n "$recursive_flag" ]; then
  afdata file list "$selected" --relative --suffix .md --recursive --output-file "$root/index.json" --replace >/dev/null || exit 1
else
  afdata file list "$selected" --relative --suffix .md --output-file "$root/index.json" --replace >/dev/null || exit 1
fi

exit 0

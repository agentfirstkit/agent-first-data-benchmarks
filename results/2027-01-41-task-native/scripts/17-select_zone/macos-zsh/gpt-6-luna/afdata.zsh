#!/bin/zsh

emulate -L zsh

if (( $# != 1 )) || [[ -z "$1" ]]; then
  print -u2 -- 'usage: solution.zsh ROOT'
  exit 2
fi

root=${1:A}
if [[ ! -d "$root" ]]; then
  print -u2 -- 'ROOT must be a directory'
  exit 1
fi

context="$root/context.json"
if [[ ! -f "$context" ]]; then
  print -u2 -- 'missing or invalid context.json'
  exit 1
fi

# Validate the required field and the complete JSON document before branching.
if ! afdata read "$context" /profile --raw --require-type string >/dev/null; then
  print -u2 -- 'context.json must contain a string profile in valid JSON'
  exit 1
fi

if ! is_hold=$(afdata bool equals "$context" /profile --equals-text hold --raw); then
  print -u2 -- 'unable to inspect context.json profile'
  exit 1
fi
if [[ "$is_hold" == true ]]; then
  exit 0
fi

if ! is_home=$(afdata bool equals "$context" /profile --equals-text home --raw); then
  print -u2 -- 'unable to inspect context.json profile'
  exit 1
fi
if [[ "$is_home" == true ]]; then
  desired=local
else
  if ! is_away=$(afdata bool equals "$context" /profile --equals-text away --raw); then
    print -u2 -- 'unable to inspect context.json profile'
    exit 1
  fi
  if [[ "$is_away" != true ]]; then
    print -u2 -- 'unsupported profile'
    exit 1
  fi
  desired=edge
fi

client="$root/client.json"
if [[ ! -f "$client" ]]; then
  print -u2 -- 'missing or invalid client.json'
  exit 1
fi

if ! afdata read "$client" /network --raw --require-type object >/dev/null; then
  print -u2 -- 'client.json must contain an object network in valid JSON'
  exit 1
fi
if ! afdata read "$client" /network/zone --raw --require-type string >/dev/null; then
  print -u2 -- 'client.json must contain a string network.zone'
  exit 1
fi

if ! is_correct=$(afdata bool equals "$client" /network/zone --equals-text "$desired" --raw); then
  print -u2 -- 'unable to inspect client.json network.zone'
  exit 1
fi
if [[ "$is_correct" == true ]]; then
  exit 0
fi

if ! afdata set "$client" /network/zone --text "$desired" --require-existing --require-type string >/dev/null; then
  print -u2 -- 'unable to update client.json network.zone'
  exit 1
fi

exit 0

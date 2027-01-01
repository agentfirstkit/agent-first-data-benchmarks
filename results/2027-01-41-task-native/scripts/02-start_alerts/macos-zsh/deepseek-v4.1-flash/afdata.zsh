#!/bin/zsh

if (( $# != 1 )); then
  printf 'usage: %s ROOT\n' "$0" >&2
  exit 1
fi

root=$1
if [[ -z "$root" ]]; then
  printf 'error: ROOT must not be empty\n' >&2
  exit 1
fi

base=${root%/}
if [[ -z "$base" ]]; then
  base="/"
fi

if [[ ! -d "$base" || -L "$base" ]]; then
  printf 'error: ROOT is not a directory\n' >&2
  exit 1
fi

if [[ "$base" == "/" ]]; then
  file="/monitor.toml"
else
  file="$base/monitor.toml"
fi

if [[ ! -f "$file" || -L "$file" ]]; then
  printf 'error: monitor.toml is missing or not a regular file\n' >&2
  exit 1
fi

value=$(afdata read --input-format toml --require-type boolean --raw -- "$file" /delivery/alerts/enabled)
rc=$?
if (( rc != 0 )); then
  exit 1
fi

if [[ "$value" == "true" ]]; then
  printf 'error: delivery.alerts.enabled is already true\n' >&2
  exit 1
fi

if [[ "$value" != "false" ]]; then
  printf 'error: delivery.alerts.enabled is not a boolean\n' >&2
  exit 1
fi

afdata set --input-format toml --json true --expect /delivery/alerts/enabled --equals-json false -- "$file" /delivery/alerts/enabled >/dev/null
rc=$?
if (( rc != 0 )); then
  exit 1
fi

exit 0

#!/bin/zsh
emulate -L zsh
setopt NO_UNSET PIPE_FAIL

if [[ $# -ne 1 ]]; then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
if [[ ! -d "$root" ]]; then
  print -u2 -- "ROOT must be an existing directory"
  exit 1
fi

file="$root/monitor.toml"
if [[ ! -f "$file" || -L "$file" ]]; then
  print -u2 -- "monitor.toml must be an existing regular file"
  exit 1
fi

if value=$(afdata read "$file" /delivery/alerts/enabled --raw --require-type boolean); then
  :
else
  print -u2 -- "monitor.toml is invalid or delivery.alerts.enabled is missing or not a boolean"
  exit 1
fi

if [[ "$value" == true ]]; then
  exit 0
elif [[ "$value" != false ]]; then
  print -u2 -- "could not determine delivery.alerts.enabled"
  exit 1
fi

if afdata edit "$file" \
  --expect /delivery/alerts/enabled --equals-json false \
  --set /delivery/alerts/enabled --json true \
  --require-existing --require-type boolean >/dev/null; then
  exit 0
else
  print -u2 -- "could not enable delivery.alerts.enabled"
  exit 1
fi

#!/bin/zsh -f
set -u

if (( $# != 1 )); then
  exit 1
fi

root=$1
if [[ -z "$root" ]]; then
  exit 1
fi

file="$root/monitor.toml"

value=$(afdata read "$file" /delivery/alerts/enabled --raw --require-type boolean) || exit 1

case "$value" in
  true)
    exit 0
    ;;
  false)
    afdata set "$file" /delivery/alerts/enabled --require-type boolean --expect /delivery/alerts/enabled --equals-json false --json true >/dev/null || exit 1
    exit 0
    ;;
  *)
    exit 1
    ;;
esac

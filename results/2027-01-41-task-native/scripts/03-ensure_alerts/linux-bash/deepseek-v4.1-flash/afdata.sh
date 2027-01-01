#!/bin/bash
set -euo pipefail

if [ "$#" -lt 1 ]; then
  exit 1
fi

root=$1
if [ ! -d "$root" ]; then
  exit 1
fi

file="$root/monitor.toml"
if [ ! -f "$file" ]; then
  exit 1
fi

afdata set "$file" /delivery/alerts/enabled \
  --require-type boolean \
  --json true \
  --when /delivery/alerts/enabled \
  --equals-json false >/dev/null

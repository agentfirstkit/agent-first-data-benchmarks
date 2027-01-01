set -euo pipefail

if [ "$#" -lt 1 ]; then
  printf '%s\n' 'usage: solution.sh ROOT' >&2
  exit 1
fi

root=$1
if [ -z "$root" ]; then
  exit 1
fi

config="$root/config.json"
docs="$root/docs"
guide="$root/docs/quick start.md"

if [ -L "$root" ] || [ ! -d "$root" ]; then
  exit 1
fi
if [ -L "$docs" ] || [ ! -d "$docs" ]; then
  exit 1
fi
if [ -L "$config" ] || [ ! -f "$config" ]; then
  exit 1
fi
if [ -L "$guide" ] || [ ! -f "$guide" ]; then
  exit 1
fi

if ! afdata assert equals "$config" /mode --input-format json --equals-text local >/dev/null; then
  exit 1
fi

if ! afdata text find "$guide" --text=--color=auto --count 1 >/dev/null; then
  exit 1
fi

if ! afdata text replace "$guide" --old=--color=auto --new=--color=always --count 1 >/dev/null; then
  exit 1
fi

exit 0

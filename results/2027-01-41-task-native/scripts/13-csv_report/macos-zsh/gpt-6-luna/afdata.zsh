#!/bin/zsh
emulate -L zsh
setopt NO_UNSET

fail() {
  print -u2 -r -- "$1"
  exit 1
}

if (( $# != 1 )); then
  fail 'Usage: solution.zsh ROOT'
fi

root_arg=$1
[[ -d "$root_arg" ]] || fail 'ROOT must be an existing directory'
root=${root_arg:A}
input="$root/jobs.csv"
output="$root/ready.json"

[[ -f "$input" && ! -L "$input" ]] || fail 'jobs.csv must be a regular file'
if [[ -e "$output" || -L "$output" ]]; then
  [[ -f "$output" && ! -L "$output" ]] || fail 'ready.json must be a regular file when it exists'
fi

# afdata parses and validates the complete CSV before atomically publishing.
if afdata query "$input" \
  --input-format csv \
  --require-column id \
  --require-column state \
  --require-column title \
  --where /state --equals-text ready \
  --field id --at /id \
  --field title --at /title \
  --to json \
  --output-file "$output" --replace; then
  exit 0
else
  af_status=$?
  exit "$af_status"
fi

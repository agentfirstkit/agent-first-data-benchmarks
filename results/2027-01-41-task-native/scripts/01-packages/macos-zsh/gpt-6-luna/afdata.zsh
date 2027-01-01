#!/bin/zsh
emulate -L zsh
setopt pipefail globdots

if (( $# < 1 )); then
  print -u2 -- 'usage: solution.zsh ROOT [ARGS...]'
  exit 2
fi

root=${1:A}
src="$root/src"
if [[ ! -d "$root" || ! -d "$src" ]]; then
  print -u2 -- 'ROOT and ROOT/src must be directories'
  exit 1
fi

files=( "$src"/**/pyproject.toml(N) )
array_args=()
for file in "${files[@]}"; do
  if [[ -f "$file" ]]; then
    array_args+=( --from-document "$file" --at /project/name )
  fi
done

# Parse every TOML document and build a typed JSON array before publishing.
raw=$(afdata array "${array_args[@]}" --max-input-bytes 9007199254740991 --raw)
rc=$?
if (( rc != 0 )); then
  exit "$rc"
fi

# Validate every selected value, retain duplicates, and sort by Unicode scalar value.
sorted=$(printf '%s' "$raw" | afdata query - --input-format json --max-input-bytes 9007199254740991 --select '' \
  --require-type string --nonempty --sort --to json --raw)
rc=$?
if (( rc != 0 )); then
  exit "$rc"
fi

# afdata publishes atomically; all input validation has already succeeded.
printf '%s' "$sorted" | afdata query - --input-format json --max-input-bytes 9007199254740991 --select '' \
  --require-type string --nonempty --sort --to json \
  --output-file "$root/names.json" --replace --under "$root"
rc=$?
if (( rc != 0 )); then
  exit "$rc"
fi
exit 0

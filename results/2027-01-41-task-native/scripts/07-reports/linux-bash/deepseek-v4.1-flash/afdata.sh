#!/bin/bash
set -euo pipefail

if [ "$#" -lt 1 ] || [ -z "$1" ]; then
  exit 2
fi
root=$1

files=()
exec 3< <(afdata file list --raw --to nul --suffix=.json -- "$root/in")
list_pid=$!
while IFS= read -r -d '' file <&3; do
  files[${#files[@]}]=$file
done
exec 3<&-
wait "$list_pid" || {
  rc=$?
  exit "$rc"
}

reports=''
for file in ${files[@]+"${files[@]}"}; do
  report=$(afdata read --input-format json --require-type object --reveal-secret --raw -- "$file") || {
    rc=$?
    exit "$rc"
  }
  reports+="$report"$'\n'
done

printf '%s' "$reports" | afdata query - \
  --input-format jsonl \
  --require /id --type nonempty-string \
  --require /ok --type boolean \
  --where /ok --equals-json true \
  --select /id \
  --sort \
  --raw >/dev/null || {
  rc=$?
  exit "$rc"
}

printf '%s' "$reports" | afdata query - \
  --input-format jsonl \
  --require /id --type nonempty-string \
  --require /ok --type boolean \
  --where /ok --equals-json true \
  --select /id \
  --sort \
  --output-file="$root/result.json" \
  --replace >/dev/null || {
  rc=$?
  exit "$rc"
}

exit 0

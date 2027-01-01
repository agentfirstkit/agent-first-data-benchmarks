#!/bin/bash
set -uo pipefail

if [ "$#" -lt 1 ]; then
  exit 1
fi
root="$1"
if [ -z "$root" ]; then
  exit 1
fi

case "$root" in
  -*)
    root="./$root"
    ;;
esac

enabled=$(afdata read "$root/policy.json" /enabled --require-type boolean --raw) || exit 1
case "$enabled" in
  false)
    exit 0
    ;;
  true)
    ;;
  *)
    exit 1
    ;;
esac

healthy=$(afdata read "$root/primary.json" /healthy --require-type boolean --raw) || exit 1
case "$healthy" in
  true)
    scan_dir="$root/primary"
    ;;
  false)
    healthy=$(afdata read "$root/backup.json" /healthy --require-type boolean --raw) || exit 1
    case "$healthy" in
      true)
        scan_dir="$root/backup"
        ;;
      *)
        exit 1
        ;;
    esac
    ;;
  *)
    exit 1
    ;;
esac

afdata file list "$scan_dir" --suffix .json --relative --to json --raw >/dev/null || exit 1

names=()
while IFS= read -r -d '' rel; do
  file="$scan_dir/$rel"
  live=$(afdata read "$file" /live --input-format json --require-type boolean --raw) || exit 1
  name_json=$(afdata read "$file" /name --input-format json --require-type string --raw) || exit 1
  if [ "$name_json" = '""' ]; then
    exit 1
  fi
  case "$live" in
    true)
      names+=("$name_json")
      ;;
    false)
      ;;
    *)
      exit 1
      ;;
  esac
done < <(afdata file list "$scan_dir" --suffix .json --relative --to nul --raw)

names_jsonl=''
for name_json in "${names[@]+"${names[@]}"}"; do
  names_jsonl+="$name_json"$'\n'
done

printf '%s' "$names_jsonl" |
  afdata query - --input-format jsonl --select '' --sort --unique \
    --output-file "$root/routes.json" --replace >/dev/null || exit 1

exit 0

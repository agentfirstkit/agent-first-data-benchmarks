#!/bin/zsh

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

if (( $# != 1 )); then
  fail "usage: solution.zsh ROOT"
fi

root_arg=$1
if [[ -z "$root_arg" ]]; then
  fail "ROOT is empty"
fi

root=$(builtin cd -q -- "$root_arg" 2>/dev/null && builtin pwd -P) || fail "ROOT is missing or not a directory"

list=$(afdata file list "$root/in" --suffix .json --relative --to nul --raw 2>/dev/null) || fail "missing or unreadable input directory"
files=("${(@0)list}")
ok_files=()

for rel in "${files[@]}"; do
  [[ -z "$rel" ]] && continue
  report_path="$root/in/$rel"

  kind=$(afdata type "$report_path" --raw 2>/dev/null) || fail "malformed report: $rel"
  [[ "$kind" == object ]] || fail "report is not an object: $rel"

  id_json=$(afdata read "$report_path" /id --require-type string --raw 2>/dev/null) || fail "missing or invalid id: $rel"
  [[ "$id_json" == '""' ]] && fail "empty id: $rel"

  ok_json=$(afdata read "$report_path" /ok --require-type boolean --raw 2>/dev/null) || fail "missing or invalid ok: $rel"
  case "$ok_json" in
    true) ok_files+=("$report_path") ;;
    false) ;;
    *) fail "invalid ok: $rel" ;;
  esac
done

array_args=()
for report_path in "${ok_files[@]}"; do
  array_args+=(--from-document "$report_path" --at /id)
done

ids_json=$(afdata array --raw "${array_args[@]}" 2>/dev/null) || fail "failed to collect ids"

afdata query - --sort --output-file "$root/result.json" --replace --under "$root" <<< "$ids_json" >/dev/null || fail "failed to publish result.json"

exit 0

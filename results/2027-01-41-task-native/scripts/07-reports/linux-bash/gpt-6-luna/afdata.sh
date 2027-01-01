#!/bin/bash

# Build ROOT/result.json from validated reports in ROOT/in.
if (( $# < 1 )); then
    exit 1
fi
root=$1
if [[ $root != /* ]]; then
    root=./$root
fi
if [[ ! -d $root || ! -d $root/in ]]; then
    exit 1
fi
out=$root/result.json
if [[ -L $out ]]; then
    exit 1
fi
if [[ -e $out && ! -f $out ]]; then
    exit 1
fi

shopt -s nullglob dotglob
files=("$root"/in/*.json)

# Validate every matching regular report before creating or replacing anything.
for file in "${files[@]}"; do
    [[ -f $file ]] || continue
    [[ -r $file ]] || exit 1
    afdata read "$file" --require-type object --raw >/dev/null || exit 1
    afdata read "$file" /id --require-type string --raw >/dev/null || exit 1
    afdata assert equals "$file" /id --not-equals-text '' >/dev/null || exit 1
    afdata read "$file" /ok --require-type boolean --raw >/dev/null || exit 1
done

ids=
stage=
cleanup() {
    local status=$?
    trap - EXIT
    if [[ -n $ids ]]; then
        rm -f -- "$ids" || status=1
    fi
    if [[ -n $stage ]]; then
        rm -f -- "$stage" || status=1
    fi
    exit "$status"
}
trap cleanup EXIT

ids=$(mktemp -- "$root/.result-ids.XXXXXX") || exit 1
stage=$(mktemp -- "$root/.result-stage.XXXXXX") || exit 1

# Export selected identifiers as JSON Lines; false reports were validated above.
for file in "${files[@]}"; do
    [[ -f $file ]] || continue
    ok=$(afdata bool equals "$file" /ok --equals-json true --raw) || exit 1
    if [[ $ok == true ]]; then
        afdata read "$file" /id --require-type string --raw >> "$ids" || exit 1
    fi
done

afdata query "$ids" --input-format jsonl --sort --raw > "$stage" || exit 1
mv -f -- "$stage" "$out" || exit 1
stage=

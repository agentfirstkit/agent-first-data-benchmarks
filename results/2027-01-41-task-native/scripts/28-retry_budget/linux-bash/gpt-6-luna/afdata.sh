#!/bin/bash

# Update ROOT/worker.json without reformatting the surrounding document.
if (( $# < 1 )); then
    exit 1
fi
root=$1
if [[ ! -d $root ]]; then
    exit 1
fi
file=$root/worker.json
if [[ ! -f $file || -L $file ]]; then
    exit 1
fi

active=$(afdata read "$file" /active --raw --require-type boolean) || exit 1
if [[ $active == false ]]; then
    exit 0
fi
if [[ $active != true ]]; then
    exit 1
fi

attempts=$(afdata read "$file" /attempts --raw --require-type integer) || exit 1
if [[ $attempts == 6 ]]; then
    exit 0
fi

workdir=$(mktemp -d -- "$root/.worker.json.XXXXXXXX") || exit 1
cleanup() {
    status=$?
    trap - EXIT
    if [[ -n ${workdir-} && -d $workdir ]]; then
        afdata file remove "$workdir" --under "$root" --output-to stderr >/dev/null 2>&1 || status=1
    fi
    exit "$status"
}
trap cleanup EXIT

stage=$workdir/worker.json
afdata file copy "$file" "$stage" --under "$root" --verify-content >/dev/null || exit 1
afdata set "$stage" /attempts --json 6 --require-existing --require-type integer >/dev/null || exit 1
updated=$(afdata read "$stage" /attempts --raw --require-type integer) || exit 1
if [[ $updated != 6 ]]; then
    exit 1
fi
afdata file rename "$stage" "$file" --replace --under "$root" >/dev/null || exit 1
exit 0

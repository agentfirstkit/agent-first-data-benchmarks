#!/bin/bash

# Update ROOT/ticket.json transactionally after validating the complete input.
if (( $# < 1 )); then
    exit 1
fi
root=$1
case $root in
    /*) ;;
    *) root=./$root ;;
esac

if [[ ! -d $root || -L $root ]]; then
    exit 1
fi
ticket=$root/ticket.json
if [[ ! -f $ticket || -L $ticket ]]; then
    exit 1
fi

# Require a JSON object with the exact required types and values.
type=$(afdata type "$ticket" --raw) || exit 1
[[ $type == object ]] || exit 1
approved=$(afdata bool equals "$ticket" /approved --equals-json true --raw) || exit 1
[[ $approved == true ]] || exit 1
state=$(afdata bool equals "$ticket" /state --equals-text ready --raw) || exit 1
[[ $state == true ]] || exit 1
type=$(afdata type "$ticket" /history --raw) || exit 1
[[ $type == array ]] || exit 1

draft=$(afdata bool has "$ticket" /draft --raw) || exit 1

# All checks are complete. Work on a same-directory copy, then rename it over
# the ticket so a failed validation or transformation leaves the original intact.
tmpdir=$(mktemp -d -- "$root/.ticket-update.XXXXXX") || exit 1
cleanup() {
    if [[ -n ${tmpdir-} && -d $tmpdir ]]; then
        rm -f -- "$tmpdir/ticket.json"
        rmdir -- "$tmpdir" 2>/dev/null
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

stage=$tmpdir/ticket.json
cp -p -- "$ticket" "$stage" || exit 1

if [[ $draft == true ]]; then
    afdata edit "$stage" \
        --set /state --json '"active"' \
        --add /history --json '"active"' \
        --unset /draft || exit 1
else
    afdata edit "$stage" \
        --set /state --json '"active"' \
        --add /history --json '"active"' || exit 1
fi

mv -f -- "$stage" "$ticket" || exit 1
rmdir -- "$tmpdir" || exit 1
tmpdir=
trap - EXIT HUP INT TERM
exit 0

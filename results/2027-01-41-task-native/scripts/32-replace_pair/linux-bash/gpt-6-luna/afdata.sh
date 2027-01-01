#!/bin/bash

if [[ $# -ne 3 ]]; then
    exit 1
fi

root=$1
old=$2
new=$3

if [[ -z $root || -z $old || $root == *$'\n'* || $old == *$'\n'* || $new == *$'\n'* ]]; then
    exit 1
fi

case $root in
    /*) target=$root/notice.txt ;;
    *)  target=./$root/notice.txt ;;
esac

if [[ ! -d $root || ! -f $target ]]; then
    exit 1
fi

# Preflight the exact literal match count before creating any staging file.
if afdata text find "$target" --text="$old" --count=2 --max-input-bytes=9007199254740991 --output=plain; then
    :
else
    exit 1
fi

case $root in
    /*) tmp_template=$root/.notice-stage.XXXXXXXXXX ;;
    *)  tmp_template=./$root/.notice-stage.XXXXXXXXXX ;;
esac
if tmpdir=$(mktemp -d -- "$tmp_template"); then
    :
else
    exit 1
fi
staged=$tmpdir/notice.txt

cleanup() {
    if [[ -n ${tmpdir:-} ]]; then
        if afdata file remove "$tmpdir"; then
            :
        else
            exit 1
        fi
    fi
}
trap cleanup EXIT

if afdata file copy "$target" "$staged" --preserve=times; then
    :
else
    exit 1
fi

if afdata text replace "$staged" --old="$old" --new="$new" --count=2 --max-input-bytes=9007199254740991 --max-output-bytes=9007199254740991; then
    :
else
    exit 1
fi

if afdata file rename "$staged" "$target" --replace; then
    :
else
    exit 1
fi

if afdata file remove "$tmpdir"; then
    tmpdir=
else
    exit 1
fi

exit 0

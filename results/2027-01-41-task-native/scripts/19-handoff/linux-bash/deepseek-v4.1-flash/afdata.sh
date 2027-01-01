#!/bin/bash
set -u

if [ "$#" -lt 1 ]; then
    exit 1
fi

root=$1
if [ -z "$root" ]; then
    exit 1
fi
case "$root" in
    -*) root="./$root" ;;
esac

req="$root/request.json"

# request.json must be a JSON object.
afdata read "$req" --require-type object --raw >/dev/null || exit 1

send=$(afdata read "$req" /send --require-type boolean --raw) || exit 1
case "$send" in
    true) ;;
    false) exit 0 ;;
    *) exit 1 ;;
esac

lane=$(afdata read "$req" /lane --require-type string --raw --to text) || exit 1
case "$lane" in
    fast|slow) ;;
    *) exit 1 ;;
esac

if [ "$lane" = "fast" ]; then
    appr="$root/approval.json"
    afdata read "$appr" --require-type object --raw >/dev/null || exit 1
    approved=$(afdata read "$appr" /approved --require-type boolean --raw) || exit 1
    if [ "$approved" != "true" ]; then
        exit 1
    fi
fi

dir="$root/$lane"
info="$dir/info.json"
afdata read "$info" --require-type object --raw >/dev/null || exit 1
ready=$(afdata read "$info" /ready --require-type boolean --raw) || exit 1
if [ "$ready" != "true" ]; then
    exit 1
fi

out="$root/out"
src_payload="$dir/payload.bin"
src_receipt="$dir/receipt.txt"
dst_payload="$out/payload.bin"
dst_receipt="$out/receipt.txt"

# Preflight all filesystem conditions before writing anything.
[ -d "$out" ] || exit 1
[ -f "$src_payload" ] && [ ! -L "$src_payload" ] || exit 1
[ -f "$src_receipt" ] && [ ! -L "$src_receipt" ] || exit 1
if [ -e "$dst_payload" ] || [ -L "$dst_payload" ] || [ -e "$dst_receipt" ] || [ -L "$dst_receipt" ]; then
    exit 1
fi

printf '%s\n' '["payload.bin","receipt.txt"]' | \
    afdata file stage --destination "$out" --root "$dir" --files - --leaf-only >/dev/null || exit 1

exit 0

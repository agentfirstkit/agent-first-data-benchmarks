#!/bin/bash
set -u
LC_ALL=C

if [ "$#" -ne 2 ]; then
    exit 1
fi

root=$1
version=$2

case "$version" in
    ''|.*|*.|*..*|*[!0-9.]*)
        exit 1
        ;;
esac
case "$version" in
    *.*)
        ;;
    *)
        exit 1
        ;;
esac

if [ ! -d "$root" ] || [ -L "$root" ]; then
    exit 1
fi

cd -- "$root" || exit 1

if [ ! -f app.json ] || [ -L app.json ]; then
    exit 1
fi
if [ ! -f lib.json ] || [ -L lib.json ]; then
    exit 1
fi

if ! afdata plan apply --file app.json --file lib.json --set /version --text "$version" --require-existing --require-type string >/dev/null 2>&1; then
    exit 1
fi

exit 0

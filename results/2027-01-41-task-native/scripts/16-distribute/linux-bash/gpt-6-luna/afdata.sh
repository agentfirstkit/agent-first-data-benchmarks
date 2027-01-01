#!/bin/bash

if [[ $# -lt 1 ]]; then
    exit 1
fi

root=$1
if [[ ! -d "$root" || -L "$root" ]]; then
    exit 1
fi

release=$root/release.json
if [[ ! -f "$release" || -L "$release" ]]; then
    exit 1
fi

if ! afdata read "$release" "" --raw --require-type object --max-input-bytes 9007199254740991 >/dev/null; then
    exit 1
fi
publish=$(afdata read "$release" /publish --raw --require-type boolean --max-input-bytes 9007199254740991) || exit 1
if [[ $publish == false ]]; then
    exit 0
fi
if [[ $publish != true ]]; then
    exit 1
fi

approval=$root/approval.json
if [[ ! -f "$approval" || -L "$approval" ]]; then
    exit 1
fi
if ! afdata read "$approval" "" --raw --require-type object --max-input-bytes 9007199254740991 >/dev/null; then
    exit 1
fi
signed=$(afdata read "$approval" /signed --raw --require-type boolean --max-input-bytes 9007199254740991) || exit 1
if [[ $signed != true ]]; then
    exit 1
fi

bundle=$root/bundle
shelf=$root/shelf
if [[ ! -d "$bundle" || -L "$bundle" || ! -d "$shelf" || -L "$shelf" ]]; then
    exit 1
fi

src1=$bundle/'cover art.bin'
src2=$bundle/index.txt
dst1=$shelf/'cover art.bin'
dst2=$shelf/index.txt
if [[ ! -f "$src1" || -L "$src1" || ! -f "$src2" || -L "$src2" ]]; then
    exit 1
fi
if [[ -e "$dst1" || -L "$dst1" || -e "$dst2" || -L "$dst2" ]]; then
    exit 1
fi

rollback() {
    rm -f -- "$dst1" "$dst2"
}

if ! afdata file copy "$src1" "$dst1" --verify-content >/dev/null; then
    rollback || exit 1
    exit 1
fi
if ! afdata file copy "$src2" "$dst2" --verify-content >/dev/null; then
    rollback || exit 1
    exit 1
fi

same=$(afdata bool same-bytes "$src1" "$dst1" --raw --max-input-bytes 9007199254740991) || { rollback || exit 1; exit 1; }
if [[ $same != true ]]; then
    rollback || exit 1
    exit 1
fi
same=$(afdata bool same-bytes "$src2" "$dst2" --raw --max-input-bytes 9007199254740991) || { rollback || exit 1; exit 1; }
if [[ $same != true ]]; then
    rollback || exit 1
    exit 1
fi

exit 0

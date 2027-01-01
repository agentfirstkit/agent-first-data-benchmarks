#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Publishes bundle/cover art.bin and bundle/index.txt into shelf/ when
# release.json publish is true and approval.json signed is true.

set -u

die() {
    printf '%s\n' "error: $*" >&2
    exit 1
}

# Files created by this run; removed again if the run fails.
created=()
ok=0
rollback() {
    if [ "$ok" -ne 1 ] && [ "${#created[@]}" -gt 0 ]; then
        for f in "${created[@]}"; do
            rm -f -- "$f"
        done
    fi
}
trap rollback EXIT
trap 'exit 1' INT TERM HUP

[ "$#" -ge 1 ] || die "usage: $0 ROOT [ARGS...]"
root=$1
[ -n "$root" ] || die "ROOT is empty"
[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT must be a real directory"

is_reg() { [ -f "$1" ] && [ ! -L "$1" ]; }
is_dir() { [ -d "$1" ] && [ ! -L "$1" ]; }

release="$root/release.json"
approval="$root/approval.json"
bundle="$root/bundle"
shelf="$root/shelf"

is_reg "$release" || die "release.json must be a regular file"

publish=$(afdata read "$release" /publish --raw) || die "cannot read boolean /publish"
case "$publish" in
    true) ;;
    false) ok=1; exit 0 ;;
    *) die "publish must be a JSON boolean" ;;
esac

is_reg "$approval" || die "approval.json must be a regular file"
signed=$(afdata read "$approval" /signed --raw) || die "cannot read boolean /signed"
[ "$signed" = true ] || die "approval is not signed"

is_dir "$bundle" || die "bundle must be a real directory"
is_dir "$shelf" || die "shelf must be a real directory"

names=("cover art.bin" "index.txt")
for n in "${names[@]}"; do
    is_reg "$bundle/$n" || die "missing source file: bundle/$n"
done
for n in "${names[@]}"; do
    d="$shelf/$n"
    if [ -e "$d" ] || [ -L "$d" ]; then
        die "target already exists: shelf/$n"
    fi
done

for n in "${names[@]}"; do
    src="$bundle/$n"
    dst="$shelf/$n"
    if [ -e "$dst" ] || [ -L "$dst" ]; then
        die "target appeared during run: shelf/$n"
    fi
    afdata file copy "$src" "$dst" --under "$root" --verify-content >/dev/null
    rc=$?
    if [ "$rc" -ne 0 ]; then
        die "copy failed: shelf/$n"
    fi
    created+=("$dst")
    same=$(afdata bool same-bytes "$src" "$dst" --raw) || die "verify failed: shelf/$n"
    [ "$same" = true ] || die "byte verification mismatch: shelf/$n"
done

ok=1
exit 0

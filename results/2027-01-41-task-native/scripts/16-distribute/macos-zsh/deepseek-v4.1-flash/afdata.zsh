#!/bin/zsh
emulate -L zsh

if (( $# != 1 )); then
  exit 1
fi

root=$1
release="$root/release.json"
approval="$root/approval.json"
bundle="$root/bundle"
shelf="$root/shelf"
src_cover="$bundle/cover art.bin"
src_index="$bundle/index.txt"
dst_cover="$shelf/cover art.bin"
dst_index="$shelf/index.txt"

if [[ ! -d "$root" || -L "$root" ]]; then
  exit 1
fi

if [[ ! -f "$release" || -L "$release" ]]; then
  exit 1
fi

publish=$(afdata bool equals "$release" /publish --equals-json true --raw) || exit 1
if [[ "$publish" == "false" ]]; then
  exit 0
fi
if [[ "$publish" != "true" ]]; then
  exit 1
fi

if [[ ! -f "$approval" || -L "$approval" ]]; then
  exit 1
fi

signed=$(afdata bool equals "$approval" /signed --equals-json true --raw) || exit 1
if [[ "$signed" != "true" ]]; then
  exit 1
fi

if [[ ! -d "$bundle" || -L "$bundle" || ! -d "$shelf" || -L "$shelf" ]]; then
  exit 1
fi

if [[ ! -f "$src_cover" || -L "$src_cover" || ! -f "$src_index" || -L "$src_index" ]]; then
  exit 1
fi

if [[ -e "$dst_cover" || -L "$dst_cover" || -e "$dst_index" || -L "$dst_index" ]]; then
  exit 1
fi

manifest=$(afdata array --raw -- "cover art.bin" "index.txt") || exit 1
if [[ -z "$manifest" ]]; then
  exit 1
fi

rollback() {
  afdata file remove "$dst_cover" --under "$root" >/dev/null 2>&1
  local first_status=$?
  afdata file remove "$dst_index" --under "$root" >/dev/null 2>&1
  local second_status=$?
  if (( first_status != 0 || second_status != 0 )); then
    return 1
  fi
  return 0
}

if ! printf '%s' "$manifest" | afdata file stage \
    --files - \
    --root "$bundle" \
    --leaf-only \
    --destination "$shelf" \
    --require-count 2 \
    --max-input-bytes 1073741824 \
    --under "$root" >/dev/null; then
  rollback || exit 1
  exit 1
fi

if ! afdata assert same-bytes "$src_cover" "$dst_cover" \
    --max-input-bytes 1073741824 >/dev/null; then
  rollback || exit 1
  exit 1
fi

if ! afdata assert same-bytes "$src_index" "$dst_index" \
    --max-input-bytes 1073741824 >/dev/null; then
  rollback || exit 1
  exit 1
fi

exit 0

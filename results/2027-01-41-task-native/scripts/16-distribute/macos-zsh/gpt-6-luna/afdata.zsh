#!/bin/zsh

emulate -L zsh

fail() {
  print -u2 -- "solution.zsh: $1"
  exit 1
}

(($# >= 1)) || fail 'ROOT argument is required'
root=$1
[[ -d "$root" && ! -L "$root" ]] || fail 'ROOT must be an existing directory and not a link'

release="$root/release.json"
[[ -f "$release" && ! -L "$release" ]] || fail 'release.json must be a regular file'
if ! afdata read "$release" --require-type object --raw >/dev/null; then
  fail 'release.json must contain a top-level JSON object'
fi
publish=$(afdata bool equals "$release" /publish --equals-json true --raw)
rc=$?
(( rc == 0 )) || fail 'release.json must have a top-level boolean publish'
[[ "$publish" == true || "$publish" == false ]] || fail 'Could not read publish boolean'
[[ "$publish" == true ]] || exit 0

approval="$root/approval.json"
[[ -f "$approval" && ! -L "$approval" ]] || fail 'approval.json must be a regular file'
if ! afdata read "$approval" --require-type object --raw >/dev/null; then
  fail 'approval.json must contain a top-level JSON object'
fi
signed=$(afdata bool equals "$approval" /signed --equals-json true --raw)
rc=$?
(( rc == 0 )) || fail 'approval.json must have a top-level boolean signed'
[[ "$signed" == true ]] || fail 'Approval is not signed'

bundle="$root/bundle"
shelf="$root/shelf"
[[ -d "$bundle" && ! -L "$bundle" ]] || fail 'bundle must be an existing directory and not a link'
[[ -d "$shelf" && ! -L "$shelf" ]] || fail 'shelf must be an existing directory and not a link'

src_cover="$bundle/cover art.bin"
src_index="$bundle/index.txt"
dst_cover="$shelf/cover art.bin"
dst_index="$shelf/index.txt"
[[ -f "$src_cover" && ! -L "$src_cover" && -r "$src_cover" ]] || fail 'bundle/cover art.bin must be a readable regular file'
[[ -f "$src_index" && ! -L "$src_index" && -r "$src_index" ]] || fail 'bundle/index.txt must be a readable regular file'
[[ -w "$shelf" ]] || fail 'shelf must be writable'
[[ ! -e "$dst_cover" && ! -L "$dst_cover" ]] || fail 'shelf/cover art.bin already exists'
[[ ! -e "$dst_index" && ! -L "$dst_index" ]] || fail 'shelf/index.txt already exists'

created_cover=0
created_index=0
rollback() {
  trap - EXIT
  if (( created_index )); then
    if ! afdata file remove "$dst_index" --under "$root" >/dev/null; then
      print -u2 -- 'solution.zsh: rollback could not remove shelf/index.txt'
    fi
  fi
  if (( created_cover )); then
    if ! afdata file remove "$dst_cover" --under "$root" >/dev/null; then
      print -u2 -- 'solution.zsh: rollback could not remove shelf/cover art.bin'
    fi
  fi
}
trap rollback EXIT
trap 'exit 1' HUP INT TERM

created_cover=1
if ! afdata file copy "$src_cover" "$dst_cover" --verify-content --under "$root" >/dev/null; then
  fail 'Could not copy cover art.bin'
fi
same=$(afdata bool same-bytes "$src_cover" "$dst_cover" --raw)
rc=$?
(( rc == 0 )) || fail 'Could not verify copied cover art.bin'
[[ "$same" == true ]] || fail 'Copied cover art.bin does not match its source'

created_index=1
if ! afdata file copy "$src_index" "$dst_index" --verify-content --under "$root" >/dev/null; then
  fail 'Could not copy index.txt'
fi
same=$(afdata bool same-bytes "$src_index" "$dst_index" --raw)
rc=$?
(( rc == 0 )) || fail 'Could not verify copied index.txt'
[[ "$same" == true ]] || fail 'Copied index.txt does not match its source'

trap - EXIT
exit 0

#!/bin/zsh
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Publishes bundle/'cover art.bin' and bundle/index.txt into ROOT/shelf when
# ROOT/release.json has publish=true and ROOT/approval.json has signed=true.
# Every input is validated before the first change. Targets must not exist.

emulate -L zsh
setopt nounset

fail() {
  print -u2 -- "error: $1"
  exit 1
}

# Regular file, not a link.
is_regular() {
  [[ -f $1 && ! -L $1 ]]
}

# Any existing entry, including a dangling link.
exists_any() {
  [[ -e $1 || -L $1 ]]
}

# json_bool FILE KEY: prints true or false for a top-level boolean member.
json_bool() {
  local file=$1 key=$2 value
  value=$(afdata read "$file" "/$key" --raw --require-type boolean) \
    || fail "$file: top-level '$key' must be a boolean"
  case $value in
    true|false) print -r -- "$value" ;;
    *) fail "$file: top-level '$key' must be a boolean" ;;
  esac
}

# Remove only targets that this run created (they never existed before).
rollback() {
  local t
  for t in "$@"; do
    if exists_any "$t"; then
      afdata file remove "$t" --under "$root" >/dev/null 2>&1 \
        || print -u2 -- "warning: could not remove $t"
    fi
  done
}

(( $# >= 1 )) || fail "usage: solution.zsh ROOT [ARGS...]"
root=$1

[[ -d $root && ! -L $root ]] || fail "ROOT must be an existing real directory"

release="$root/release.json"
approval="$root/approval.json"
bundle="$root/bundle"
shelf="$root/shelf"
src_names=("cover art.bin" "index.txt")

# --- Validate release.json ---------------------------------------------------
is_regular "$release" || fail "release.json must be a regular file"
rel_type=$(afdata type "$release" --raw) || fail "release.json is not valid JSON"
[[ $rel_type == object ]] || fail "release.json top level must be an object"
publish=$(json_bool "$release" publish) || exit 1

if [[ $publish == false ]]; then
  exit 0
fi

# --- Validate approval.json --------------------------------------------------
is_regular "$approval" || fail "approval.json must be a regular file"
app_type=$(afdata type "$approval" --raw) || fail "approval.json is not valid JSON"
[[ $app_type == object ]] || fail "approval.json top level must be an object"
signed=$(json_bool "$approval" signed) || exit 1
[[ $signed == true ]] || fail "approval.json 'signed' is not true"

# --- Validate directories, sources and targets -------------------------------
[[ -d $bundle && ! -L $bundle ]] || fail "bundle must be an existing real directory"
[[ -d $shelf && ! -L $shelf ]] || fail "shelf must be an existing real directory"

src_paths=()
dst_paths=()
for name in "${src_names[@]}"; do
  src="$bundle/$name"
  dst="$shelf/$name"
  is_regular "$src" || fail "missing regular source: $name"
  exists_any "$dst" && fail "target already exists: $name"
  src_paths+=("$src")
  dst_paths+=("$dst")
done

# --- Copy and verify ---------------------------------------------------------
i=1
for src in "${src_paths[@]}"; do
  dst=${dst_paths[$i]}
  if ! afdata file copy "$src" "$dst" --verify-content --under "$root" >/dev/null 2>&1; then
    rollback "${dst_paths[@]}"
    fail "copy failed: ${src_names[$i]}"
  fi
  same=$(afdata bool same-bytes "$src" "$dst" --raw 2>/dev/null)
  if [[ $? -ne 0 || $same != true ]]; then
    rollback "${dst_paths[@]}"
    fail "byte verification failed: ${src_names[$i]}"
  fi
  i=$(( i + 1 ))
done

exit 0

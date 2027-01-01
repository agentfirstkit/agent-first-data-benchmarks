#!/usr/bin/env bash

# Copy the explicitly listed regular files as one prevalidated batch.
if (( $# != 1 )); then
  printf 'usage: %s ROOT\n' "$0" >&2
  exit 2
fi

root_arg=$1
if [[ ! -d $root_arg || -L $root_arg ]]; then
  printf 'invalid ROOT\n' >&2
  exit 1
fi
if ! cd -- "$root_arg"; then
  printf 'cannot enter ROOT\n' >&2
  exit 1
fi
root=$PWD

list=$root/list.txt
srcdir=$root/src
outdir=$root/out
if [[ ! -f $list || -L $list || ! -d $srcdir || -L $srcdir || ! -d $outdir || -L $outdir ]]; then
  printf 'invalid list.txt, src/, or out/\n' >&2
  exit 1
fi

# Bash variables cannot represent NUL, so reject it before capturing afdata output.
if IFS= read -r -d '' nul_probe < "$list"; then
  printf 'NUL byte in list.txt\n' >&2
  exit 1
fi

# afdata validates UTF-8 and exports logical lines (normalizing CRLF).
lines=$(afdata text lines "$list" --raw --max-input-bytes 9007199254740991)
status=$?
if (( status != 0 )); then
  printf 'cannot read UTF-8 list.txt\n' >&2
  exit 1
fi

names=()
while IFS= read -r name || [[ -n $name ]]; do
  [[ -z $name ]] && continue
  if [[ $name == . || $name == .. || $name == */* || $name == *\\* ]]; then
    printf 'invalid leaf filename in list.txt\n' >&2
    exit 1
  fi
  for (( seen_i=0; seen_i<${#names[@]}; seen_i++ )); do
    if [[ ${names[seen_i]} == "$name" ]]; then
      printf 'repeated filename in list.txt\n' >&2
      exit 1
    fi
  done

  source=$srcdir/$name
  target=$outdir/$name
  if [[ ! -f $source || -L $source ]]; then
    printf 'missing or non-regular source file\n' >&2
    exit 1
  fi
  if [[ -e $target || -L $target ]]; then
    printf 'target already exists\n' >&2
    exit 1
  fi
  names+=("$name")
done <<< "$lines"

# All inputs are now validated. Create private staging only after preflight.
txn=
cleanup() {
  local status=$?
  trap - EXIT
  if [[ -n $txn && -d $txn ]]; then
    rm -rf -- "$txn" || status=1
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

txn=$(mktemp -d "$root/.copytxn.XXXXXXXX") || exit 1
mkdir -- "$txn/stage" || exit 1

# Copy all bytes into private staging first; no output files are published yet.
for (( name_i=0; name_i<${#names[@]}; name_i++ )); do
  name=${names[name_i]}
  afdata file copy "$srcdir/$name" "$txn/stage/$name" --under "$root" --verify-content > /dev/null
  status=$?
  if (( status != 0 )); then
    printf 'failed to stage a source file\n' >&2
    exit 1
  fi
done

# Publish by same-volume renames. If a rename fails, move earlier results back.
published=()
for (( name_i=0; name_i<${#names[@]}; name_i++ )); do
  name=${names[name_i]}
  afdata file rename "$txn/stage/$name" "$outdir/$name" --under "$root" > /dev/null
  status=$?
  if (( status != 0 )); then
    rollback_failed=0
    for (( i=${#published[@]}-1; i>=0; i-- )); do
      prior=${published[i]}
      afdata file rename "$outdir/$prior" "$txn/stage/$prior" --under "$root" > /dev/null
      status=$?
      if (( status != 0 )); then
        rollback_failed=1
      fi
    done
    if (( rollback_failed != 0 )); then
      printf 'publication failed and rollback was incomplete\n' >&2
    else
      printf 'publication failed; changes rolled back\n' >&2
    fi
    exit 1
  fi
  published+=("$name")
done

exit 0

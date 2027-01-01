#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Reads ROOT/in/*.json (regular files, non-recursive, dotfiles included),
# validates every report, and publishes ROOT/result.json: a JSON array of the
# ids whose ok is true, sorted by Unicode scalar value, duplicates kept.
# Any invalid input exits nonzero before ROOT/result.json is touched.

emulate -L zsh
setopt no_unset

if (( $# < 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root_arg=$1

# ROOT must be a real directory (not a link).
if [[ -L $root_arg || ! -d $root_arg ]]; then
  print -u2 -- "error: ROOT is not a directory: $root_arg"
  exit 1
fi

root=$(cd -- "$root_arg" && pwd -P)
if (( $? != 0 )) || [[ -z $root ]]; then
  print -u2 -- "error: cannot resolve ROOT: $root_arg"
  exit 1
fi

in_dir=$root/in
out_file=$root/result.json

# The input directory must exist and be a real directory (not a link).
if [[ -L $in_dir || ! -d $in_dir ]]; then
  print -u2 -- "error: missing input directory: $in_dir"
  exit 1
fi

# Validate every report with afdata before publishing anything:
#  - --directory parses every regular *.json file (dotfiles included, no
#    recursion) and fails on malformed JSON, duplicate keys (after decoding)
#    or unreadable files.
#  - --require checks each root is an object with a nonempty string id and a
#    boolean ok (arrays and scalars fail the path check).
#  - --where/--select/--sort produce the sorted ids of ok == true.
#  - --output-file publishes atomically, confined under ROOT.
afdata query --directory "$in_dir" --suffix .json \
  --require /id --type nonempty-string \
  --require /ok --type boolean \
  --where /ok --equals-json true \
  --select /id --sort \
  --output-file "$out_file" --under "$root" --replace >/dev/null
rc=$?
if (( rc != 0 )); then
  print -u2 -- "error: invalid input; result.json left unchanged"
  exit 1
fi

exit 0

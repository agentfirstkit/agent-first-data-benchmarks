#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Reads every regular file named exactly pyproject.toml under ROOT/src
# (hidden directories included), requires a nonempty string project.name in
# each, and writes ROOT/names.json: a JSON array of those names sorted by
# Unicode scalar value (ordinal), duplicates kept.
# Nothing is written unless every input is valid.

emulate -L zsh
set -o pipefail

die() {
  print -r -- "error: $*" >&2
  exit 1
}

(( $# == 1 )) || die "usage: solution.zsh ROOT"
root=$1
[[ -n $root ]] || die "ROOT is empty"

case $root in
  /*) root_path=$root ;;
  *)  root_path=./$root ;;
esac
[[ -d $root_path && ! -L $root_path ]] || die "ROOT is not a directory"
root_abs=$(builtin cd -P -- "$root_path" && pwd -P) || die "cannot enter ROOT"
[[ -n $root_abs ]] || die "cannot resolve ROOT"

src=$root_abs/src
[[ -d $src && ! -L $src ]] || die "missing src directory under ROOT"

# Surface traversal errors before collecting names.
find -- "$src" -print0 >/dev/null || die "cannot traverse src"

files=()
while IFS= read -r -d '' f; do
  [[ -f $f && ! -L $f ]] || die "pyproject.toml is not a regular file: $f"
  ok=$(afdata bool equals "$f" /project/name --not-equals-text "" --raw) \
    || die "invalid pyproject.toml (UTF-8/TOML/project.name string required): $f"
  [[ $ok == true ]] || die "empty project.name: $f"
  files+=("$f")
done < <(find -- "$src" -name pyproject.toml -print0)

args=()
for f in "${files[@]}"; do
  args+=(--from-document "$f" --at /project/name)
done

out=$root_abs/names.json
afdata array "${args[@]}" --raw \
  | afdata query - --input-format json --sort --output-file "$out" --replace --under "$root_abs" >/dev/null \
  || die "cannot write names.json"

exit 0

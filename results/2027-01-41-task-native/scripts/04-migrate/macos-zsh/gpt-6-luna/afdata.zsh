#!/bin/zsh -f

emulate -L zsh
setopt NO_UNSET

fail() {
  print -u2 -r -- "solution.zsh: $1"
  exit 1
}

(($# == 1)) || fail 'usage: solution.zsh ROOT'
root=$1
[[ -n $root ]] || fail 'ROOT must not be empty'

# Avoid option-like relative paths and normalize trailing separators for link checks.
while [[ $root != / && $root == */ ]]; do
  root=${root%/}
done
[[ $root == /* ]] || root="./$root"

[[ -d $root && ! -L $root ]] || fail 'ROOT must be an existing, non-link directory'
docs="$root/docs"
config="$root/config.json"
document="$docs/quick start.md"
[[ -d $docs && ! -L $docs ]] || fail 'docs must be an existing, non-link directory'
[[ -f $config && ! -L $config ]] || fail 'config.json must be an existing, non-link regular file'
[[ -f $document && ! -L $document ]] || fail 'docs/quick start.md must be an existing, non-link regular file'

# Parsing the complete JSON also rejects malformed data and duplicate object keys.
config_type=$(afdata type "$config" --raw) || fail 'config.json is not valid JSON'
[[ $config_type == object ]] || fail 'config.json must contain a top-level object'
mode_is_local=$(afdata bool equals "$config" /mode --equals-text local --raw) || fail 'could not validate config.json mode'
[[ $mode_is_local == true ]] || fail 'config.json mode must be the string local'

# The literal search validates UTF-8 and requires one, and only one, pre-migration occurrence.
afdata text find "$document" --text=--color=auto --count 1 >/dev/null || fail 'document must be valid UTF-8 and contain exactly one --color=auto'

# Replace only after every input and condition has been validated.
afdata text replace "$document" --old=--color=auto --new=--color=always --count 1 >/dev/null || fail 'could not migrate document'

print -r -- 'Migration complete.'

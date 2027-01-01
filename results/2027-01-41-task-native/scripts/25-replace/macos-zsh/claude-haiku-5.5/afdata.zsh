#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT OLD NEW
# Replaces exactly one non-overlapping literal occurrence of OLD with NEW
# in ROOT/notes.txt (UTF-8). All validation happens before any write.

die() {
  print -u2 -- "error: $*"
  exit 1
}

if (( $# != 3 )); then
  print -u2 -- "usage: solution.zsh ROOT OLD NEW"
  exit 2
fi

root=$1
old=$2
new=$3

if [[ -z $old ]]; then
  die "OLD must be nonempty"
fi

if [[ -L $root || ! -d $root ]]; then
  die "ROOT must be a directory and not a link"
fi

file=$root/notes.txt
if [[ -L $file || ! -f $file ]]; then
  die "notes.txt must be a regular file and not a link inside ROOT"
fi

# Validate the file is UTF-8 and that OLD occurs exactly once.
# afdata rejects invalid UTF-8 input or arguments and reports count mismatches.
afdata text find "$file" --text="$old" --count 1 >/dev/null
rc=$?
if (( rc != 0 )); then
  die "OLD must occur exactly once in notes.txt, and notes.txt must be valid UTF-8 (afdata status $rc)"
fi

# Perform the single replacement; afdata stages and checks the count itself.
afdata text replace "$file" --old="$old" --new="$new" --count 1 >/dev/null
rc=$?
if (( rc != 0 )); then
  die "replacement failed; file left unchanged (afdata status $rc)"
fi

exit 0

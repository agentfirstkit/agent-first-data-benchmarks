#!/bin/bash

# Replace one literal UTF-8 string in ROOT/notes.txt.

[[ $# -eq 3 ]] || exit 2
root=$1
old=$2
new=$3

[[ -n $old ]] || exit 2
[[ -d $root ]] || exit 1
case $root in
  /*) notes=$root/notes.txt ;;
  *)  notes=./$root/notes.txt ;;
esac
[[ -f $notes ]] || exit 1

# afdata validates UTF-8, requires exactly one literal match, and stages the
# replacement so a failed validation/count check leaves the file unchanged.
afdata text replace "$notes" --old="$old" --new="$new" --count 1 || exit $?
exit 0

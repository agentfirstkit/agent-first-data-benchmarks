#!/bin/zsh

# Replace one literal UTF-8 substring in ROOT/notes.txt transactionally.

if (( $# != 3 )); then
  print -u2 -- 'usage: solution.zsh ROOT OLD NEW'
  exit 2
fi

ROOT_ARG=$1
OLD=$2
NEW=$3

if [[ -z $ROOT_ARG || -z $OLD ]]; then
  print -u2 -- 'ROOT and OLD must be nonempty'
  exit 2
fi

if [[ ! -d $ROOT_ARG || -L $ROOT_ARG ]]; then
  print -u2 -- 'ROOT must be a directory'
  exit 1
fi

ROOT_ABS=$(cd -P -- "$ROOT_ARG" 2>/dev/null && pwd -P) || {
  print -u2 -- 'cannot resolve ROOT'
  exit 1
}
NOTES="$ROOT_ABS/notes.txt"

if [[ ! -f $NOTES || -L $NOTES ]]; then
  print -u2 -- 'notes.txt must be a regular file'
  exit 1
fi

# This preflight validates the file as UTF-8 and requires precisely one
# literal match before any filesystem change is made.
if ! afdata text find "$NOTES" --text="$OLD" --count 1 \
  --max-input-bytes 9007199254740991 >/dev/null; then
  print -u2 -- 'notes.txt is invalid UTF-8 or OLD does not occur exactly once'
  exit 1
fi

WORK_DIR=''
cleanup() {
  if [[ -n $WORK_DIR ]]; then
    rm -rf -- "$WORK_DIR" || true
  fi
}
trap cleanup EXIT

WORK_DIR=$(mktemp -d "$ROOT_ABS/.notes-replace.XXXXXXXX") || {
  print -u2 -- 'cannot create staging directory'
  exit 1
}
STAGED="$WORK_DIR/notes.txt"

if ! cp -p "$NOTES" "$STAGED"; then
  print -u2 -- 'cannot stage notes.txt'
  exit 1
fi

# afdata performs the literal UTF-8 replacement and independently enforces
# the singleton match. The staged copy is published only after it succeeds.
if ! afdata text replace "$STAGED" --old="$OLD" --new="$NEW" --count 1 \
  --max-input-bytes 9007199254740991 \
  --max-output-bytes 9007199254740991 >/dev/null; then
  print -u2 -- 'replacement failed; notes.txt was not changed'
  exit 1
fi

if ! mv -f -- "$STAGED" "$NOTES"; then
  print -u2 -- 'cannot publish replacement'
  exit 1
fi

exit 0

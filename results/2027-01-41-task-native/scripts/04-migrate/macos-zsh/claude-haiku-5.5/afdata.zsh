#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
#
# Migrates the single command example "--color=auto" to "--color=always"
# in ROOT/docs/quick start.md, but only when ROOT/config.json has the
# top-level string "mode" equal to "local". All validation happens before
# any write. Any failure exits nonzero and leaves every file unchanged.

emulate -L zsh
setopt err_return no_unset

# ---------- helpers ----------

fail() {
  print -u2 -- "error: $1"
  exit 1
}

# ---------- arguments ----------

if (( $# != 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

ROOT=$1

if [[ -z $ROOT ]]; then
  fail "ROOT must not be empty"
fi

# Make a relative ROOT absolute without changing the working directory.
case $ROOT in
  /*) ;;
  *) ROOT="$PWD/$ROOT" ;;
esac

# ---------- validate ROOT and input paths (no links, correct types) ----------

[[ -d $ROOT && ! -L $ROOT ]] || fail "ROOT is not a real directory"

CONFIG=$ROOT/config.json
DOCS_DIR=$ROOT/docs
EXAMPLE="$ROOT/docs/quick start.md"

[[ -L $DOCS_DIR ]] && fail "docs is a link"
[[ -d $DOCS_DIR ]] || fail "docs is not a directory"

[[ -L $CONFIG ]] && fail "config.json is a link"
[[ -f $CONFIG ]] || fail "config.json is missing or not a regular file"

[[ -L $EXAMPLE ]] && fail "quick start.md is a link"
[[ -f $EXAMPLE ]] || fail "docs/quick start.md is missing or not a regular file"

# ---------- check config.json: well-formed JSON, top-level mode == "local" ----------

# bool equals parses the whole document (rejects malformed JSON, duplicate
# keys, invalid UTF-8) and compares the decoded key "mode" with a string.
config_ok=$(afdata bool equals "$CONFIG" /mode --equals-text local --raw 2>/dev/null) \
  || fail "config.json is malformed, not UTF-8, has duplicate keys, or mode is not a string"

[[ $config_ok == true ]] || fail "config.json mode is not \"local\""

# ---------- check the example: UTF-8 and exactly one occurrence ----------

afdata text find "$EXAMPLE" --text=--color=auto --count 1 >/dev/null 2>&1 \
  || fail "docs/quick start.md is not UTF-8 or does not contain exactly one --color=auto"

# ---------- migrate ----------

afdata text replace "$EXAMPLE" --old=--color=auto --new=--color=always --count 1 >/dev/null 2>&1 \
  || fail "replacement failed; file left unchanged"

# ---------- verify the result ----------

afdata text find "$EXAMPLE" --text=--color=always --count 1 >/dev/null 2>&1 \
  || fail "post-check failed: expected exactly one --color=always"

afdata text find "$EXAMPLE" --text=--color=auto --count 0 >/dev/null 2>&1 \
  || fail "post-check failed: --color=auto still present"

print -- "migrated: docs/quick start.md"
exit 0

#!/bin/bash
# Migrate one command example in ROOT/docs/quick start.md from
# --color=auto to --color=always, only when ROOT/config.json has the
# top-level string "mode" equal to "local".
#
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Exit 0 on success; nonzero on invalid input with all files unchanged.

fail() {
  printf '%s\n' "solution.sh: $*" >&2
  exit 1
}

[ "$#" -ge 1 ] || fail "usage: solution.sh ROOT [ARGS...]"
root=$1
[ -n "$root" ] || fail "ROOT must not be empty"

# ROOT and every input must be real (non-link) directories or regular files.
[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT must be a directory, not a link"

cfg="$root/config.json"
docs_dir="$root/docs"
doc="$root/docs/quick start.md"

[ -d "$docs_dir" ] && [ ! -L "$docs_dir" ] || fail "missing docs directory"
[ -f "$cfg" ] && [ ! -L "$cfg" ] || fail "missing or non-regular config.json"
[ -f "$doc" ] && [ ! -L "$doc" ] || fail "missing or non-regular docs/quick start.md"

# --- Validate config.json before changing anything -------------------------
# afdata checks UTF-8, JSON syntax, duplicate keys (after decoding) and types.
afdata read "$cfg" "" --require-type object --raw >/dev/null \
  || fail "config.json is not a valid UTF-8 JSON object without duplicate keys"

mode_ok=$(afdata bool equals "$cfg" /mode --equals-text local --raw) \
  || fail "config.json: cannot evaluate top-level mode"
[ "$mode_ok" = true ] || fail "config.json: top-level mode is not the string \"local\""

# --- Validate the document before changing anything -------------------------
# Require exactly one literal occurrence of the old option.
afdata text find "$doc" --text=--color=auto --count 1 >/dev/null \
  || fail "docs/quick start.md: expected exactly one --color=auto (already migrated or invalid)"

# --- Migrate ----------------------------------------------------------------
# text replace is atomic and leaves the file intact on any mismatch.
afdata text replace "$doc" --old=--color=auto --new=--color=always --count 1 >/dev/null \
  || fail "docs/quick start.md: replacement failed; file unchanged"

# --- Verify -----------------------------------------------------------------
afdata text find "$doc" --text=--color=always --count 1 >/dev/null \
  || fail "docs/quick start.md: verification failed after replacement"

exit 0

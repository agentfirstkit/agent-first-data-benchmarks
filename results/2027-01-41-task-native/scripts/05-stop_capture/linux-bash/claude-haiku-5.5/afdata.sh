#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Sets audio.capture from true to false in ROOT/recording.yaml.
# Validates everything first; on any failure the file is left unchanged.

LC_ALL=C
export LC_ALL

tmp=""
trap 'if [ -n "$tmp" ]; then rm -f -- "$tmp"; fi' EXIT

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

[ "$#" -ge 1 ] || fail "usage: solution.sh ROOT"
[ -n "$1" ] || fail "ROOT is empty"

ROOT=$1
case $ROOT in
  /*) ;;
  *) ROOT=./$ROOT ;;
esac

[ -d "$ROOT" ] && [ ! -L "$ROOT" ] || fail "ROOT is not a real directory"

F=$ROOT/recording.yaml
[ -f "$F" ] && [ ! -L "$F" ] || fail "recording.yaml is not a regular file"

# Byte-level checks: no NUL bytes, valid UTF-8.
if ! tr -d '\000' < "$F" | cmp -s - "$F"; then
  fail "file contains NUL bytes"
fi
iconv -f UTF-8 -t UTF-8 < "$F" > /dev/null 2>&1 || fail "file is not UTF-8"

# afdata parses the document: duplicate keys, malformed YAML, type and path checks.
val=$(afdata bool equals "$F" /audio/capture --equals-json true --raw) \
  || fail "audio.capture is missing, malformed, or not a boolean"
[ "$val" = true ] || fail "audio.capture is not true"

names=$(afdata keys "$F" /audio --to lines --raw) || fail "cannot list audio keys"
printf '%s\n' "$names" | awk '$0 == "capture" { c++ } END { exit (c == 1) ? 0 : 1 }' \
  || fail "audio.capture key is not unique"

# Structural check for the restricted block-mapping grammar; prints the
# line number of the single target line.
LINE=$(awk -v want=capture -v top=audio '
BEGIN { bad = 0; inblk = 0; cind = -1; nwant = 0; hit = 0; ntop = 0 }
{
  s = $0
  sub(/\r$/, "", s)
  if (s ~ /^[ \t]*$/ || s ~ /^[ \t]*#/) next
  if (s ~ /^[ ]*\t/) { bad = 1; next }
  match(s, /^ */)
  ind = RLENGTH
  body = substr(s, ind + 1)
  if (!match(body, /^[A-Za-z_][A-Za-z0-9_.-]*:/)) { bad = 1; next }
  key = substr(body, 1, RLENGTH - 1)
  rest = substr(body, RLENGTH + 1)
  if (rest != "" && rest !~ /^[ \t]/) { bad = 1; next }
  sub(/^[ \t]+/, "", rest)
  if (rest ~ /^#/) rest = ""
  if (rest ~ /^(&|\*|!|\||>|\[|\{)/) { bad = 1; next }
  if (ind == 0) {
    inblk = 0
    if (key == top) {
      ntop++
      if (rest == "") { inblk = 1; cind = -1 }
    }
    next
  }
  if (!inblk) next
  if (cind < 0) cind = ind
  if (ind != cind) next
  if (key == want) {
    nwant++
    if (rest ~ /^true([ \t]+#.*)?[ \t]*$/) hit = NR
  }
}
END {
  if (bad || ntop != 1 || nwant != 1 || hit == 0) exit 2
  print hit
}
' "$F")
rc=$?
[ "$rc" -eq 0 ] || fail "recording.yaml does not match the supported layout"
case $LINE in
  ''|*[!0-9]*) fail "internal: bad line number" ;;
esac

# Stage the change in a temporary file inside ROOT.
tmp=$(mktemp "$ROOT/.recording.yaml.XXXXXX") || fail "cannot create temporary file"
sed "${LINE}s/true/false/" "$F" > "$tmp" || fail "sed failed"

nval=$(afdata bool equals "$tmp" /audio/capture --equals-json false --raw --input-format yaml) \
  || fail "staged file failed validation"
[ "$nval" = true ] || fail "staged value is not false"

# Publish by overwriting the existing file (keeps its inode and mode).
cat "$tmp" > "$F" || fail "cannot write recording.yaml"
exit 0

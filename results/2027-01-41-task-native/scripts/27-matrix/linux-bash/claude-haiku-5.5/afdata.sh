#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Changes jobs.test.strategy.matrix.retry from integer 2 to 3 in ROOT/build.yaml.
# Only the value token changes; every other byte is preserved.
LC_ALL=C
export LC_ALL
set -u

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

tmp=''
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' INT TERM HUP

[ "$#" -eq 1 ] || die "usage: solution.sh ROOT"
root=$1
[ -n "$root" ] || die "ROOT is empty"
case $root in
  -*) root=./$root ;;
esac

[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a real directory"
[ -w "$root" ] || die "ROOT is not writable"

f=$root/build.yaml
[ -f "$f" ] && [ ! -L "$f" ] || die "build.yaml is missing or not a regular file"
[ -r "$f" ] && [ -w "$f" ] || die "build.yaml is not readable and writable"
[ -s "$f" ] || die "build.yaml is empty"

# UTF-8 and NUL checks (bash read cannot handle NUL bytes).
iconv -f UTF-8 -t UTF-8 < "$f" >/dev/null 2>&1 || die "build.yaml is not valid UTF-8"
tr -d '\000' < "$f" | cmp -s -- - "$f" || die "build.yaml contains NUL bytes"

# Structural validation of the restricted block-mapping subset.
# Prints the one-based line number of the target on success.
read -r -d '' awk_prog <<'AWK' || true
function fail(msg) {
  printf "error: line %d: %s\n", NR, msg > "/dev/stderr"
  failed = 1
  exit 1
}
BEGIN {
  lvl[0] = 0; mp[0] = ""; depth = 0; pend = 0; plvl = 0; pfp = ""
  tcount = 0; target = 0; tval = ""; failed = 0
  tpath = "/jobs/test/strategy/matrix/retry"
}
{
  line = $0
  if (index(line, "\t") > 0) fail("tab character not allowed")
  if (substr(line, length(line), 1) == "\r") line = substr(line, 1, length(line) - 1)
  if (index(line, "\r") > 0) fail("bare carriage return not allowed")
  if (line ~ /^ *$/) next
  if (line ~ /^ *#/) next
  match(line, /^ */)
  ind = RLENGTH
  rest = substr(line, ind + 1)
  if (match(rest, /^[A-Za-z_][A-Za-z0-9_-]*:/) == 0) fail("not a simple block mapping key")
  key = substr(rest, 1, RLENGTH - 1)
  after = substr(rest, RLENGTH + 1)
  if (after != "" && substr(after, 1, 1) != " ") fail("missing space after colon")
  sub(/^ +/, "", after)
  isopen = 0
  val = ""
  if (after == "" || substr(after, 1, 1) == "#") {
    isopen = 1
  } else {
    c = index(after, " #")
    if (c > 0) after = substr(after, 1, c - 1)
    sub(/ +$/, "", after)
    val = after
    v1 = substr(val, 1, 1)
    if (index("&*!|>[]{}%@`#,?:", v1) > 0) fail("unsupported scalar or indicator")
    if (v1 == "-" && (length(val) == 1 || substr(val, 2, 1) == " ")) fail("sequence not supported")
    if (v1 == "'" || v1 == "\"") {
      if (length(val) < 2 || substr(val, length(val), 1) != v1) fail("unterminated quoted scalar")
      inner = substr(val, 2, length(val) - 2)
      if (index(inner, v1) > 0) fail("unsupported quoted scalar")
    }
    if (index(val, ": ") > 0 || substr(val, length(val), 1) == ":") fail("nested mapping not supported")
  }
  # Indentation and nesting.
  if (pend) {
    if (ind > plvl) {
      depth++
      lvl[depth] = ind
      mp[depth] = pfp
    }
    pend = 0
  }
  while (depth > 0 && ind < lvl[depth]) depth--
  if (ind != lvl[depth]) fail("bad indentation")
  fp = mp[depth] "/" key
  if (fp in seen) fail("duplicate key")
  seen[fp] = 1
  if (isopen) {
    pend = 1
    plvl = ind
    pfp = fp
  } else if (fp == tpath) {
    tcount++
    target = NR
    tval = val
  }
}
END {
  if (failed) exit 1
  if (NR == 0) { print "error: empty file" > "/dev/stderr"; exit 1 }
  if (tcount != 1) { print "error: target key not found exactly once" > "/dev/stderr"; exit 1 }
  if (tval != "2") { print "error: target value is not 2" > "/dev/stderr"; exit 1 }
  print target
}
AWK

target=$(awk "$awk_prog" "$f") || die "build.yaml is malformed or unsupported"
case $target in
  ''|*[!0-9]*) die "could not locate target line" ;;
esac

# Typed checks through afdata: value must be integer 2.
ok=$(afdata bool equals "$f" /jobs/test/strategy/matrix/retry --equals-json 2 --raw) || die "afdata equality check failed"
[ "$ok" = true ] || die "retry is not integer 2"
oldv=$(afdata read "$f" /jobs/test/strategy/matrix/retry --raw --require-type integer --to text) || die "retry is not an integer"
[ "$oldv" = 2 ] || die "retry is not 2"

# Stage the replacement in ROOT so the final rename is atomic.
tmp=$(mktemp "$root/.build.yaml.XXXXXX") || die "could not create temporary file"
lineno=0
while :; do
  if IFS= read -r line; then
    nl=$'\n'
  elif [ -n "$line" ]; then
    nl=''
  else
    break
  fi
  lineno=$((lineno + 1))
  if [ "$lineno" -eq "$target" ]; then
    [[ $line =~ ^( *retry: +)2([[:space:]]|$) ]] || die "target line does not match"
    m1=${BASH_REMATCH[1]}
    line="${m1}3${line:${#m1}+1}"
  fi
  printf '%s%s' "$line" "$nl"
done < "$f" > "$tmp" || die "could not write staged file"

chmod --reference="$f" -- "$tmp" || die "could not copy file mode"

# Verify the staged file before publishing.
[ "$(wc -c < "$f")" = "$(wc -c < "$tmp")" ] || die "staged size differs"
ndiff=$(cmp -l -- "$f" "$tmp" | wc -l) || true
[ "$ndiff" = 1 ] || die "staged file differs in more than one byte"
newv=$(afdata read "$tmp" /jobs/test/strategy/matrix/retry --input-format yaml --raw --require-type integer --to text) || die "staged file failed afdata check"
[ "$newv" = 3 ] || die "staged value is not 3"

mv -f -- "$tmp" "$f" || die "could not replace build.yaml"
tmp=''
exit 0

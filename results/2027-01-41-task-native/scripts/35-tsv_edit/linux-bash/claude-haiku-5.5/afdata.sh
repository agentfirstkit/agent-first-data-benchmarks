#!/bin/bash
# Usage: /bin/bash solution.sh ROOT ID
# Sets the state field of the unique jobs.tsv record whose id equals ID to done.
# Byte-preserving: only the state field's raw bytes are replaced.

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

tmp=""
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

if [ "$#" -ne 2 ]; then
  printf 'usage: %s ROOT ID\n' "$0" >&2
  exit 2
fi

root=$1
id=$2
case $root in
  -*) root=./$root ;;
esac

[ -d "$root" ] && [ ! -L "$root" ] || fail "ROOT is not a directory"
file=$root/jobs.tsv
[ -f "$file" ] && [ ! -L "$file" ] || fail "jobs.tsv is missing or not a regular file"

# UTF-8 validity
iconv -f UTF-8 -t UTF-8 <"$file" >/dev/null 2>&1 || fail "jobs.tsv is not valid UTF-8"

# A final lone CR cannot be a valid record terminator.
last=$(tail -c 1 -- "$file" | od -An -tx1 | tr -d ' \n') || fail "cannot read jobs.tsv"
[ "$last" != 0d ] || fail "malformed final line ending"

# Structural validation of the TSV (headers, unique names, widths, quoting).
afdata query "$file" --input-format tsv --max-input-bytes 1073741824 --raw >/dev/null 2>&1 \
  || fail "malformed TSV input"

# Count exact id matches with afdata.
hits=$(afdata query "$file" --input-format tsv --max-input-bytes 1073741824 \
  --where /id --equals-text="$id" --select /state --raw) || fail "query failed"
hitn=$(printf '%s' "$hits" | afdata count - --raw) || fail "count failed"
[ "$hitn" = 1 ] || fail "expected exactly one matching record, found $hitn"

# Locate the byte span of the state field with a quote-aware scanner.
prog=$(cat <<'AWK'
function closeField(e) {
  if (st == 0) fs = e
  fv[nf] = val; fst[nf] = fs; fen[nf] = e; fqt[nf] = quoted
  nf++; val = ""; quoted = 0; st = 0
}
function closeRecord(   i, j) {
  rec++
  if (rec == 1) {
    nh = nf
    if (nh == 0) bad = 1
    for (i = 0; i < nf; i++) {
      if (fv[i] == "") empty = 1
      for (j = 0; j < i; j++) if (fv[j] == fv[i]) dup = 1
      if (fv[i] == "id") idx = i
      if (fv[i] == "state") sidx = i
    }
  } else {
    if (nf != nh) badw = 1
    else if (fv[idx] == id) {
      matches++; mS = fst[sidx]; mE = fen[sidx]; mD = (fv[sidx] == "done"); mQ = fqt[sidx]
    }
  }
  nf = 0
}
BEGIN { RS = "\n"; B = 1; st = 0; nf = 0; rec = 0; idx = -1; sidx = -1; id = ENVIRON["ID"] }
{
  L = $0; n = length(L)
  for (i = 1; i <= n + 1; i++) {
    if (i <= n) c = substr(L, i, 1); else c = "\n"
    off = B + i - 1
    if (i == n && c == "\r" && st != 2) { crpend = 1; crOff = off; continue }
    if (st == 2) {
      if (c == "\"") st = 3; else val = val c
      continue
    }
    if (st == 3) {
      if (c == "\"") { val = val "\""; st = 2; continue }
      st = 4
    }
    if (c == "\t") { closeField(off); continue }
    if (c == "\n") {
      e = crpend ? crOff : off; crpend = 0
      closeField(e); closeRecord(); continue
    }
    if (st == 0) {
      if (c == "\"") { st = 2; quoted = 1; fs = off; continue }
      st = 1; fs = off
    }
    val = val c
  }
  B += n + 1
}
END {
  if (st == 2) bad = 1
  if (rec < 2 || idx < 0 || sidx < 0 || dup || empty || badw || bad) { print "ERR"; exit 1 }
  print "OK", matches + 0, mS + 0, mE + 0, mD + 0, mQ + 0
}
AWK
)

span=$(ID="$id" LC_ALL=C awk "$prog" "$file") || fail "malformed jobs.tsv"
set -- $span
[ "$1" = OK ] || fail "malformed jobs.tsv"
awkn=$2 mS=$3 mE=$4 mD=$5 mQ=$6
[ "$awkn" = 1 ] || fail "record count mismatch between checks"

if [ "$mD" = 1 ]; then
  exit 0
fi

if [ "$mQ" = 1 ]; then
  repl='"done"'
else
  repl='done'
fi

# Stage the new content in ROOT, verify it, then write it back in place.
tmp=$(mktemp "$root/.jobs.tsv.XXXXXX") || fail "cannot create temporary file"
{ head -c "$((mS - 1))" -- "$file" && printf '%s' "$repl" && tail -c "+$mE" -- "$file"; } >"$tmp" \
  || fail "staging failed"

afdata query "$tmp" --input-format tsv --max-input-bytes 1073741824 --raw >/dev/null 2>&1 \
  || fail "staged output is invalid"
chk=$(afdata query "$tmp" --input-format tsv --max-input-bytes 1073741824 \
  --where /id --equals-text="$id" --select /state --raw) || fail "verification failed"
[ "$chk" = '["done"]' ] || fail "verification failed"

cat -- "$tmp" >"$file" || fail "write failed"
rm -f -- "$tmp" || fail "cleanup failed"
tmp=""
exit 0

#!/bin/bash
# Usage: /bin/bash solution.sh ROOT ID
# Sets the state field of the unique jobs.tsv record whose id equals ID to "done".
export LC_ALL=C

tmp=""
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT

die() {
  printf '%s\n' "error: $*" >&2
  exit 1
}

if [ "$#" -ne 2 ]; then
  die "usage: solution.sh ROOT ID"
fi

root=$1
id=$2
file="$root/jobs.tsv"

[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a directory: $root"
[ -f "$file" ] && [ ! -L "$file" ] || die "missing regular file: $file"
[ -r "$file" ] && [ -w "$file" ] || die "jobs.tsv not readable and writable"
[ -s "$file" ] || die "jobs.tsv is empty"

# UTF-8 validity
iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>&1 || die "jobs.tsv is not valid UTF-8"

# No NUL bytes
nul_count=$(tr -cd '\000' < "$file" | wc -c) || die "cannot scan jobs.tsv"
[ "$nul_count" -eq 0 ] || die "jobs.tsv contains NUL bytes"

# Does the file end with LF?
last_byte=$(tail -c 1 < "$file" | od -An -tx1 | tr -d ' \n') || die "cannot read end of jobs.tsv"
terminated=0
if [ "$last_byte" = 0a ]; then
  terminated=1
fi

tmp=$(mktemp) || die "cannot create temporary file"

# The awk program parses the whole file as RFC 4180-style TSV, validates it,
# and writes the updated bytes to stdout. Exit 3 means already done (no change).
JOBS_ID="$id" awk -v terminated="$terminated" '
BEGIN { target = ENVIRON["JOBS_ID"] }

function fail(msg) {
  print "error: " msg > "/dev/stderr"
  exit 1
}

# Parse one record starting at index i; returns index after its terminator.
# Fills W[r] (width), and per field: V (decoded value), FS0 (raw start),
# FL (raw length), FQ (quoted flag), stored under key r SUBSEP k.
function parse_record(r, i,   k, c, v, st, q) {
  k = 0
  while (1) {
    st = i; q = 0; v = ""
    c = substr(S, i, 1)
    if (c == "\"") {
      q = 1
      i++
      while (1) {
        if (i > n) fail("unterminated quoted field")
        c = substr(S, i, 1)
        if (c == "\"") {
          if (substr(S, i + 1, 1) == "\"") { v = v "\""; i += 2 }
          else { i++; break }
        } else {
          v = v c; i++
        }
      }
      c = substr(S, i, 1)
      if (!(c == "\t" || c == "\n" || c == "" || (c == "\r" && substr(S, i + 1, 1) == "\n")))
        fail("characters after closing quote")
    } else {
      while (i <= n) {
        c = substr(S, i, 1)
        if (c == "\t" || c == "\n") break
        if (c == "\r") {
          if (substr(S, i + 1, 1) == "\n") break
          fail("bare carriage return")
        }
        if (c == "\"") fail("quote inside unquoted field")
        v = v c; i++
      }
      c = substr(S, i, 1)
    }
    k++
    V[r, k] = v; FST[r, k] = st; FLN[r, k] = i - st; FQ[r, k] = q
    if (c == "\t") { i++; continue }
    W[r] = k
    if (c == "\n") return i + 1
    if (c == "\r") return i + 2
    return i
  }
}

{ S = S $0 "\n" }

END {
  if (terminated == 0) S = substr(S, 1, length(S) - 1)
  n = length(S)
  if (n == 0) fail("no header")

  nrec = 0
  i = 1
  while (i <= n) {
    nrec++
    i = parse_record(nrec, i)
  }

  # Header checks
  hw = W[1]
  idx_id = 0; idx_state = 0
  for (k = 1; k <= hw; k++) {
    if (V[1, k] == "") fail("empty header name")
    if (V[1, k] in seen) fail("duplicate header name: " V[1, k])
    seen[V[1, k]] = 1
    if (V[1, k] == "id") idx_id = k
    if (V[1, k] == "state") idx_state = k
  }
  if (idx_id == 0) fail("header has no id column")
  if (idx_state == 0) fail("header has no state column")

  # Row width checks and match search
  matches = 0; mr = 0
  for (r = 2; r <= nrec; r++) {
    if (W[r] != hw) fail("row " r " has wrong width")
    if (V[r, idx_id] == target) { matches++; mr = r }
  }
  if (matches != 1) fail("expected exactly one matching record, found " matches)

  if (V[mr, idx_state] == "done") exit 3

  if (FQ[mr, idx_state]) repl = "\"done\""
  else repl = "done"

  st = FST[mr, idx_state]; ln = FLN[mr, idx_state]
  out = substr(S, 1, st - 1) repl substr(S, st + ln)
  printf "%s", out
  exit 0
}
' < "$file" > "$tmp"
rc=$?

case $rc in
  0)
    cat -- "$tmp" > "$file" || die "failed to write jobs.tsv"
    ;;
  3)
    exit 0
    ;;
  *)
    die "invalid input; jobs.tsv unchanged"
    ;;
esac

exit 0

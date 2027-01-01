#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads ROOT/jobs.csv and writes ROOT/ready.json with {id,title} objects
# for rows whose state is exactly "ready". Invalid input leaves files unchanged.

export LC_ALL=C

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

[[ $# -ge 1 ]] || die "usage: solution.sh ROOT"

root=$1
case $root in
  -*) root=./$root ;;
esac

[[ -d $root && ! -L $root ]] || die "ROOT is not a directory: $1"

csv=$root/jobs.csv
out=$root/ready.json

[[ -f $csv && ! -L $csv && -r $csv ]] || die "missing or unreadable jobs.csv"

if [[ -e $out || -L $out ]]; then
  [[ -f $out && ! -L $out ]] || die "ready.json exists and is not a regular file"
fi

# No NUL bytes allowed.
tr -d '\000' < "$csv" | cmp -s - "$csv" || die "jobs.csv contains NUL bytes"

# Must be valid UTF-8.
iconv -f UTF-8 -t UTF-8 < "$csv" > /dev/null 2>&1 || die "jobs.csv is not valid UTF-8"

# Does the file end with LF? (1 = yes, 0 = no or empty)
last=$(tail -c 1 < "$csv" && printf x) || die "cannot read jobs.csv"
last=${last%x}
endnl=0
[[ $last == $'\n' ]] && endnl=1

IFS= read -r -d '' prog <<'AWK' || :
BEGIN {
  RS = "\n"
  bom = sprintf("%c%c%c", 239, 187, 191)
  for (i = 1; i < 32; i++) {
    c = sprintf("%c", i)
    if (i == 8) e[c] = "\\b"
    else if (i == 9) e[c] = "\\t"
    else if (i == 10) e[c] = "\\n"
    else if (i == 12) e[c] = "\\f"
    else if (i == 13) e[c] = "\\r"
    else e[c] = sprintf("\\u%04x", i)
  }
  e["\""] = "\\\""
  e["\\"] = "\\\\"
  st = 0; fld = ""; nf = 0; hdr = 0; nout = 0; have = 0; failed = 0
}

function bad(msg) {
  failed = 1
  print "error: " msg > "/dev/stderr"
  exit 1
}

function endfield() {
  nf++
  fl[nf] = fld
  fld = ""
}

function esc(s,   out, i, n, c) {
  out = ""
  n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    out = out ((c in e) ? e[c] : c)
  }
  return out
}

function emit(a, b) {
  printf "%s", (nout ? ",\n" : "[\n")
  printf "  {\"id\": \"%s\", \"title\": \"%s\"}", esc(a), esc(b)
  nout++
}

function endrecord(   k, name) {
  if (!hdr) {
    for (k = 1; k <= nf; k++) {
      name = fl[k]
      if (name == "") bad("empty header name")
      if (name in seen) bad("duplicate header name: " name)
      seen[name] = 1
      if (name == "id") ic = k
      else if (name == "state") sc = k
      else if (name == "title") tc = k
    }
    if (!ic || !sc || !tc) bad("header must include id, state and title")
    hn = nf
    hdr = 1
  } else {
    if (nf != hn) bad("row width mismatch")
    if (fl[sc] == "ready") emit(fl[ic], fl[tc])
  }
  nf = 0; fld = ""; st = 0
}

# s = line content without LF; t = 1 if terminated by LF.
function line(s, t,   i, n, c) {
  n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == "\r" && i == n && t && st != 2) continue
    if (st == 0) {
      if (c == "\"") st = 2
      else if (c == ",") { endfield(); st = 0 }
      else { fld = c; st = 1 }
    } else if (st == 1) {
      if (c == ",") { endfield(); st = 0 }
      else if (c == "\"") bad("quote inside unquoted field")
      else fld = fld c
    } else if (st == 2) {
      if (c == "\"") {
        if (i < n && substr(s, i + 1, 1) == "\"") { fld = fld "\""; i++ }
        else st = 3
      } else fld = fld c
    } else {
      if (c == ",") { endfield(); st = 0 }
      else bad("characters after closing quote")
    }
  }
  if (st == 2) {
    if (!t) bad("unterminated quoted field")
    fld = fld "\n"
  } else {
    endfield()
    endrecord()
  }
}

{
  s = $0
  if (NR == 1 && substr(s, 1, 3) == bom) s = substr(s, 4)
  if (have) line(pend, 1)
  pend = s
  have = 1
}

END {
  if (failed) exit 1
  if (have) line(pend, endnl == "1")
  if (failed) exit 1
  if (st == 2) bad("unterminated quoted field")
  if (!hdr) bad("no header row")
  if (nout == 0) print "[]"
  else print "\n]"
}
AWK

tmp=$(mktemp "$root/.ready.json.XXXXXX") || die "cannot create temporary file"
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

LC_ALL=C awk -v endnl="$endnl" "$prog" < "$csv" > "$tmp" || die "invalid jobs.csv"

chmod 0644 -- "$tmp" || die "cannot set permissions"
mv -f -- "$tmp" "$out" || die "cannot write ready.json"
exit 0

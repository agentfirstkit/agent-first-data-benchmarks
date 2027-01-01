#!/bin/bash
# Recurring failed-job report.
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Reads ROOT/settings.json; when enabled is true, scans ROOT/jobs/*.json and
# atomically replaces ROOT/failed.json with a sorted JSON array of failed names.
LC_ALL=C
export LC_ALL

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

[ $# -ge 1 ] || die "usage: $0 ROOT [ARGS...]"
root=$1
case $root in
  /*) ;;
  *) root=./$root ;;
esac

[ ! -L "$root" ] && [ -d "$root" ] || die "ROOT must be a real directory"

# --- settings -------------------------------------------------------------
settings=$root/settings.json
[ ! -L "$settings" ] && [ -f "$settings" ] || die "settings.json must be a regular file"

et=$(afdata type "$settings" /enabled --input-format json --raw) \
  || die "settings.json: enabled missing or unreadable"
[ "$et" = boolean ] || die "settings.json: enabled must be boolean"
enabled=$(afdata bool equals "$settings" /enabled --equals-json true --input-format json --raw) \
  || die "settings.json: cannot evaluate enabled"
case $enabled in
  false) exit 0 ;;
  true) ;;
  *) die "settings.json: unexpected enabled value" ;;
esac

# --- jobs -----------------------------------------------------------------
jobs=$root/jobs
[ ! -L "$jobs" ] && [ -d "$jobs" ] || die "jobs must be a real directory"

out=$root/failed.json
if [ -e "$out" ] || [ -L "$out" ]; then
  [ ! -L "$out" ] && [ -f "$out" ] || die "failed.json must be a regular file if present"
fi

wd=$(mktemp -d "$root/.failed-report.XXXXXX") || die "cannot create work directory"
trap 'rm -rf -- "$wd"' EXIT
trap 'exit 1' HUP INT TERM

find "$jobs" -mindepth 1 -maxdepth 1 -type l -print -quit > "$wd/links" \
  || die "cannot scan jobs for links"
[ ! -s "$wd/links" ] || die "jobs contains a link"

find "$jobs" -mindepth 1 -maxdepth 1 -type f -name '*.json' -print0 > "$wd/list" \
  || die "cannot scan jobs"

: > "$wd/manifest" || die "cannot create manifest"
n=0
while IFS= read -r -d '' f; do
  n=$((n + 1))

  ft=$(afdata type "$f" /failed --input-format json --raw) \
    || die "$f: failed missing or invalid"
  [ "$ft" = boolean ] || die "$f: failed must be boolean"

  nt=$(afdata type "$f" /name --input-format json --raw) \
    || die "$f: name missing or invalid"
  [ "$nt" = string ] || die "$f: name must be a string"

  name_file=$wd/name.$n
  afdata read "$f" /name --input-format json --raw --to text > "$name_file" \
    || die "$f: cannot read name"
  [ -s "$name_file" ] || die "$f: name must be nonempty"

  # Hex of the decoded UTF-8 bytes sorts exactly like the scalar values.
  hex=$(od -An -v -tx1 < "$name_file" | tr -d ' \n') || die "$f: cannot encode name"
  [ -n "$hex" ] || die "$f: cannot encode name"

  # JSON string literal of the name (decoded by afdata, no raw newlines).
  lit=$(afdata read "$f" /name --input-format json --raw --to json) \
    || die "$f: cannot encode name as JSON"

  fv=$(afdata bool equals "$f" /failed --input-format json --equals-json true --raw) \
    || die "$f: cannot evaluate failed"
  case $fv in
    true) printf '%s\t%s\n' "$hex" "$lit" >> "$wd/manifest" || die "cannot write manifest" ;;
    false) ;;
    *) die "$f: unexpected failed value" ;;
  esac
done < "$wd/list"

sort "$wd/manifest" > "$wd/sorted" || die "cannot sort names"

body=$(cut -f2- "$wd/sorted" | paste -sd, -) || die "cannot join names"
printf '[%s]\n' "$body" > "$wd/out" || die "cannot write output"

ot=$(afdata type "$wd/out" --input-format json --raw) || die "generated output is invalid JSON"
[ "$ot" = array ] || die "generated output is not an array"

mv -f -- "$wd/out" "$out" || die "cannot replace failed.json"
exit 0

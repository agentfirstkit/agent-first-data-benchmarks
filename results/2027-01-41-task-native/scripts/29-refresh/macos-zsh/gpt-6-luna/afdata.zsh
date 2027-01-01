#!/bin/zsh

# Rebuild ROOT/failed.json from the enabled jobs in ROOT/jobs.

if (( $# < 1 )); then
  print -u2 -r -- 'usage: solution.zsh ROOT [ARGS...]'
  exit 2
fi

root_arg=$1
if [[ ! -d "$root_arg" ]]; then
  print -u2 -r -- 'ROOT must be a directory'
  exit 1
fi
builtin cd -- "$root_arg" || exit 1
root=$PWD

# This read is deliberately before any jobs/ or output access.
enabled=$(afdata read "$root/settings.json" /enabled --raw --require-type boolean) || exit 1
if [[ "$enabled" == false ]]; then
  exit 0
fi

if [[ ! -d "$root/jobs" ]]; then
  print -u2 -r -- 'jobs/ must exist when enabled'
  exit 1
fi

tmpdir=$(mktemp -d "$root/.failed-report.XXXXXX") || exit 1
cleanup() {
  if [[ -n ${tmpdir-} && -d "$tmpdir" ]]; then
    rm -rf -- "$tmpdir"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# afdata supplies the direct-file, hidden-name-inclusive .json listing.
afdata file list "$root/jobs" --relative --suffix .json --raw --to nul > "$tmpdir/files" || exit 1

printf '[' > "$tmpdir/names.json" || exit 1
separator=''
while IFS= read -r -d '' relpath; do
  jobfile="$root/jobs/$relpath"

  # Validate both required properties on every file, including non-failed jobs.
  failed=$(afdata read "$jobfile" /failed --raw --require-type boolean) || exit 1
  afdata read "$jobfile" /name --raw --to text --require-type string > "$tmpdir/name.txt" || exit 1
  name_bytes=$(wc -c < "$tmpdir/name.txt") || exit 1
  if (( name_bytes == 0 )); then
    print -u2 -r -- "job name must be nonempty: $relpath"
    exit 1
  fi

  if [[ "$failed" == true ]]; then
    afdata read "$jobfile" /name --raw --require-type string > "$tmpdir/name.json" || exit 1
    printf '%s' "$separator" >> "$tmpdir/names.json" || exit 1
    cat "$tmpdir/name.json" >> "$tmpdir/names.json" || exit 1
    separator=,
  fi
done < "$tmpdir/files"

printf ']' >> "$tmpdir/names.json" || exit 1

# Sort decoded string values by Unicode scalar value; duplicates are retained.
# The final query writes atomically, after all job inputs have validated.
afdata query "$tmpdir/names.json" --sort --output-file "$root/failed.json" --replace || exit 1
exit 0

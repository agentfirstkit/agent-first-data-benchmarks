#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Writes ROOT/catalog.json: a sorted JSON array of paths (relative to
# ROOT/drawings, "/"-separated) of every regular file ending in ".svg".
emulate -L zsh

fail() {
  print -u2 -r -- "solution.zsh: $*"
  exit 1
}

# Escape one path as a JSON string; result in REPLY.
json_string() {
  local s=$1 c h out=""
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  s=${s//$'\b'/\\b}
  s=${s//$'\f'/\\f}
  if [[ $s == *[$'\x01'-$'\x1f']* ]]; then
    for c in ${(s::)s}; do
      if [[ $c == [$'\x01'-$'\x1f'] ]]; then
        printf -v h '%04x' "'$c"
        out+="\\u$h"
      else
        out+=$c
      fi
    done
    s=$out
  fi
  REPLY="\"$s\""
}

if (( $# != 1 )); then
  print -u2 -r -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1
[[ -n $root ]] || fail "empty ROOT"
[[ -L $root ]] && fail "ROOT is a link"
[[ -d $root ]] || fail "ROOT is not a directory"

drawings=$root/drawings
[[ -L $drawings ]] && fail "drawings is a link"
[[ -d $drawings ]] || fail "missing drawings directory"

out=$root/catalog.json
if [[ -L $out ]] || [[ -e $out && ! -f $out ]]; then
  fail "catalog.json exists and is not a regular file"
fi

# Collect relative paths, sorted by byte order (== code point order for UTF-8).
# Verify the listing succeeds (no concurrent writers are expected).
(builtin cd -- "$drawings" && find . -type f -name '*.svg' -print0 >/dev/null) \
  || fail "cannot list drawings"
rels=()
while IFS= read -r -d '' p; do
  rels+=("${p#./}")
done < <(builtin cd -- "$drawings" && find . -type f -name '*.svg' -print0 | LC_ALL=C sort -z)

# Build the JSON body.
body=""
if (( ${#rels[@]} == 0 )); then
  body="[]"$'\n'
else
  sep=""
  for p in "${rels[@]}"; do
    printf '%s' "$p" | LC_ALL=C iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 \
      || fail "path is not valid UTF-8"
    json_string "$p"
    body+="$sep  $REPLY"
    sep=$',\n'
  done
  body="["$'\n'"$body"$'\n'"]"$'\n'
fi

tmp=""
trap 'if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

tmp=$(mktemp "$root/.catalog.json.XXXXXX") || fail "cannot create temporary file"
print -rn -- "$body" >| "$tmp" || fail "cannot write temporary file"
chmod 644 "$tmp" || fail "cannot set permissions"
mv -f -- "$tmp" "$out" || fail "cannot publish catalog.json"
tmp=""
exit 0

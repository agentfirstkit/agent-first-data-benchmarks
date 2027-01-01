#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT
# Writes ROOT/inventory.json: JSON array of paths (relative to ROOT/data/)
# of every regular file whose name ends in ".txt" (case-sensitive), hidden
# entries included, sorted by bytes (ordinal). Symbolic links are not followed.

emulate -L zsh
export LC_ALL=C

fail() {
  print -r -- "solution.zsh: error: $*" >&2
  exit 1
}

# ---- validate arguments (nothing is modified yet) ----
(( $# == 1 )) || fail "expected exactly one argument: ROOT"
[[ -n $1 ]] || fail "ROOT is empty"
[[ -d $1 ]] || fail "ROOT is not a directory: $1"

root=${1:a}
data=$root/data
out=$root/inventory.json

[[ -e $data || -L $data ]] || fail "missing data/ under ROOT"
[[ -d $data && ! -L $data ]] || fail "data/ is not a real directory"
if [[ -e $out || -L $out ]]; then
  [[ -f $out && ! -L $out ]] || fail "inventory.json exists and is not a regular file"
fi

# ---- temporary state (removed on exit) ----
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/inventory.XXXXXX") || fail "cannot create temp directory"
tmpjson=""
cleanup() {
  [[ -n $tmpjson ]] && rm -f -- "$tmpjson"
  [[ -n $tmpdir ]] && rm -rf -- "$tmpdir"
}
trap cleanup EXIT

# ---- collect ----
find -P "$data" -type f -print0 > "$tmpdir/list" || fail "find failed"

: > "$tmpdir/rels"
while IFS= read -rd '' f; do
  base=${f##*/}
  case $base in
    *.txt) ;;
    *) continue ;;
  esac
  rel=${f#"$data/"}
  printf '%s\0' "$rel" >> "$tmpdir/rels" || fail "write failed"
done < "$tmpdir/list"

LC_ALL=C sort -z -o "$tmpdir/sorted" "$tmpdir/rels" || fail "sort failed"

rels=()
while IFS= read -rd '' r; do
  rels+=("$r")
done < "$tmpdir/sorted"

# ---- JSON string escaping (result in REPLY) ----
json_str() {
  local s=$1 c o="" n h
  for c in ${(s::)s}; do
    printf -v n '%d' "'$c"
    if (( n == 92 )); then
      o+='\\'
    elif (( n == 34 )); then
      o+='\"'
    elif (( n >= 0 && n < 32 )); then
      case $n in
        8) o+='\b' ;;
        9) o+='\t' ;;
        10) o+='\n' ;;
        12) o+='\f' ;;
        13) o+='\r' ;;
        *) printf -v h '%04x' "$n"; o+="\\u$h" ;;
      esac
    else
      o+=$c
    fi
  done
  REPLY=$o
}

body='['
sep=''
for r in "${rels[@]}"; do
  json_str "$r"
  body+="${sep}"$'\n  "'"$REPLY"'"'
  sep=','
done
if (( ${#rels} > 0 )); then
  body+=$'\n'
fi
body+=$']\n'

# ---- write atomically ----
tmpjson=$(mktemp "$root/.inventory.json.XXXXXX") || fail "cannot create temp file in ROOT"
printf '%s' "$body" > "$tmpjson" || fail "cannot write temp file"
chmod 644 "$tmpjson" || fail "chmod failed"
mv -f -- "$tmpjson" "$out" || fail "cannot replace inventory.json"
tmpjson=""

exit 0

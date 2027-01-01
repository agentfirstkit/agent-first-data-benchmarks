#!/bin/bash
# Usage: /bin/bash solution.sh ROOT
# Sets the boolean at /sync/enabled in settings.json under ROOT to true.
# Only the bytes of the literal "false" are replaced; everything else is kept.
LC_ALL=C
export LC_ALL

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

tmp=
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[ "$#" -eq 1 ] || die "usage: solution.sh ROOT"
root=$1
[ -n "$root" ] || die "ROOT is empty"
case $root in
  -*) root=./$root ;;
esac
if [ -L "$root" ] || [ ! -d "$root" ]; then
  die "ROOT must be a directory, not a link"
fi

# Locate settings.json: ROOT/settings.json first, otherwise exactly one nested file.
target=
if [ -e "$root/settings.json" ] || [ -L "$root/settings.json" ]; then
  target=$root/settings.json
else
  found=()
  while IFS= read -r -d '' f; do
    found+=("$f")
  done < <(find "$root" -name settings.json -print0)
  [ "${#found[@]}" -eq 1 ] || die "expected exactly one settings.json under ROOT"
  target=${found[0]}
fi

if [ -L "$target" ] || [ ! -f "$target" ] || [ ! -r "$target" ] || [ ! -w "$target" ]; then
  die "settings.json must be a readable and writable regular file"
fi
dir=${target%/*}
[ -d "$dir" ] && [ -w "$dir" ] || die "settings directory is not writable"

# Validate the document: JSON object root, /sync object, /sync/enabled boolean.
afdata read "$target" --input-format json --require-type object --raw >/dev/null 2>&1 \
  || die "settings.json is not a valid JSON object"
afdata read "$target" --input-format json /sync --require-type object --raw >/dev/null 2>&1 \
  || die "/sync must be an object"
val=$(afdata read "$target" --input-format json /sync/enabled --require-type boolean --raw 2>/dev/null) \
  || die "/sync/enabled must be a boolean"
case $val in
  true) exit 0 ;;
  false) ;;
  *) die "/sync/enabled has an unexpected value" ;;
esac

# Locate the byte offset of the literal value by scanning the JSON text.
scan='
BEGIN {
  WS = " \t\r\n"; DELIM = " \t\r\n,:}]"; HEX = "0123456789abcdef"
  depth = 0; want[0] = 1; ctype[0] = "a"; ckey[0] = ""; keys[0] = "\034"; expk[0] = 0
  pos = 0; inStr = 0; esc = 0; matches = 0; litActive = 0; lit = ""; mpos = -1; bad = 0
}
function hexval(h,   i, v, ch, k) {
  v = 0
  if (length(h) != 4) return -1
  for (i = 1; i <= 4; i++) {
    ch = tolower(substr(h, i, 1))
    k = index(HEX, ch)
    if (k == 0) return -1
    v = v * 16 + k - 1
  }
  return v
}
function decode(s,   out, i, n, c, code, h) {
  out = ""; n = length(s); i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    if (c != "\\") { out = out c; i++; continue }
    c = substr(s, i + 1, 1)
    if (c == "u") {
      h = substr(s, i + 2, 4); code = hexval(h)
      if (code >= 0 && code < 128) out = out sprintf("%c", code)
      else out = out "\\u" h
      i += 6
    } else {
      if (c == "n") out = out "\n"
      else if (c == "t") out = out "\t"
      else if (c == "r") out = out "\r"
      else if (c == "b") out = out "\b"
      else if (c == "f") out = out "\f"
      else out = out c
      i += 2
    }
  }
  return out
}
function valueStart(p, c) {
  if (depth == 2 && ctype[2] == "o" && ctype[1] == "o" && ckey[2] == "enabled" && ckey[1] == "sync") {
    matches++; mpos = p; lit = c; litActive = 1
  }
}
{
  n = length($0)
  for (i = 1; i <= n; i++) {
    c = substr($0, i, 1)
    p = pos + i - 1
    if (inStr) {
      if (esc) { esc = 0; buf = buf c; continue }
      if (c == "\\") { esc = 1; buf = buf c; continue }
      if (c != "\"") { buf = buf c; continue }
      inStr = 0
      if (isKey) {
        d = depth
        ckey[d] = decode(buf)
        s = keys[d]
        if (index(s, "\034" ckey[d] "\034") > 0) bad = 1
        keys[d] = s ckey[d] "\034"
        expk[d] = 0
      }
      continue
    }
    if (litActive) {
      if (index(DELIM, c) == 0) { lit = lit c; continue }
      litActive = 0
    }
    if (index(WS, c) > 0) continue
    if (c == "\"") {
      isKey = (ctype[depth] == "o" && expk[depth] == 1)
      if (!isKey && want[depth]) { valueStart(p, c); want[depth] = 0 }
      inStr = 1; buf = ""; esc = 0
      continue
    }
    if (c == "{" || c == "[") {
      if (want[depth]) { valueStart(p, c); want[depth] = 0 }
      depth++
      ctype[depth] = (c == "{") ? "o" : "a"
      expk[depth] = (c == "{") ? 1 : 0
      want[depth] = (c == "[") ? 1 : 0
      ckey[depth] = ""; keys[depth] = "\034"
      continue
    }
    if (c == "}" || c == "]") { depth--; if (depth < 0) bad = 1; continue }
    if (c == ":") { if (ctype[depth] == "o") { want[depth] = 1; expk[depth] = 0 } continue }
    if (c == ",") { if (ctype[depth] == "o") expk[depth] = 1; else want[depth] = 1; continue }
    if (want[depth]) { valueStart(p, c); want[depth] = 0 }
  }
  pos += n + 1
}
END {
  if (inStr || depth != 0 || bad || matches != 1) exit 1
  print mpos, lit
}
'

loc=$(awk "$scan" "$target") || die "could not locate /sync/enabled in settings.json"
pos=${loc%% *}
lit=${loc#* }
case $pos in
  ''|*[!0-9]*) die "could not locate /sync/enabled in settings.json" ;;
esac
[ "$lit" = false ] || die "/sync/enabled literal does not match"
seg=$(tail -c +"$((pos + 1))" -- "$target" | head -c 5) || die "read failed"
[ "$seg" = false ] || die "byte offset does not match the false literal"

# Stage the new document beside the target, verify it, then write it in place.
tmp=$(mktemp "$dir/.settings.XXXXXX.json") || die "could not create temporary file"
{
  head -c "$pos" -- "$target" \
    && printf 'true' \
    && tail -c +"$((pos + 6))" -- "$target"
} > "$tmp" || die "could not stage settings.json"

afdata read "$tmp" --input-format json --require-type object --raw >/dev/null 2>&1 \
  || die "staged document is invalid"
nval=$(afdata read "$tmp" --input-format json /sync/enabled --require-type boolean --raw 2>/dev/null) \
  || die "staged document is invalid"
[ "$nval" = true ] || die "staged document does not contain true"

cat -- "$tmp" > "$target" || die "could not write settings.json"
rm -f -- "$tmp"
tmp=

final=$(afdata read "$target" --input-format json /sync/enabled --require-type boolean --raw 2>/dev/null) \
  || die "written document is invalid"
[ "$final" = true ] || die "written document does not contain true"
exit 0

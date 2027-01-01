#!/bin/bash
# Usage: /bin/bash solution.sh ROOT [ARGS...]
# Sets delivery.alerts.enabled = true in ROOT/monitor.toml, changing only the
# bytes of the `false` token. Invalid input exits nonzero with no changes.

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

tmp=""
cleanup() {
  if [ -n "$tmp" ]; then
    rm -f -- "$tmp"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[ $# -ge 1 ] || die "usage: solution.sh ROOT [ARGS...]"
root=$1

[ -d "$root" ] && [ ! -L "$root" ] || die "ROOT is not a directory: $root"

file=$root/monitor.toml
case $file in
  -*) file=./$file ;;
esac

[ -f "$file" ] && [ ! -L "$file" ] || die "missing regular file: monitor.toml"
[ -r "$file" ] || die "unreadable file: monitor.toml"

# Validate: parses as TOML, path exists, value is a boolean.
state=$(afdata bool equals "$file" /delivery/alerts/enabled \
  --input-format toml --equals-json true --raw)
rc=$?
[ "$rc" -eq 0 ] || die "invalid monitor.toml or missing/non-boolean delivery.alerts.enabled"

case $state in
  true)
    exit 0
    ;;
  false)
    ;;
  *)
    die "unexpected afdata result"
    ;;
esac

# Locate the single line that defines delivery.alerts.enabled.
target="delivery.alerts.enabled"
table=""
inml=0
mld=""
found=0
found_line=0
found_prefix=""
found_suffix=""
lineno=0

strip_quotes() {
  local s=$1
  if [ "${#s}" -ge 2 ]; then
    case $s in
      \"*\") s=${s:1:${#s}-2} ;;
      \'*\') s=${s:1:${#s}-2} ;;
    esac
  fi
  printf '%s' "$s"
}

# normalize DOTTED -> segments trimmed, quotes removed, joined with '.'
normalize() {
  local IFS=. seg out="" first=1 part
  # shellcheck disable=SC2206
  local -a parts=($1)
  for seg in "${parts[@]}"; do
    part=$(strip_quotes "$(trim "$seg")")
    if [ "$first" -eq 1 ]; then out=$part; first=0; else out="$out.$part"; fi
  done
  printf '%s' "$out"
}

trim() {
  local s=$1
  s=${s#"${s%%[![:space:]]*}"}
  s=${s%"${s##*[![:space:]]}"}
  printf '%s' "$s"
}

while IFS= read -r line || [ -n "$line" ]; do
  lineno=$((lineno + 1))

  if [ "$inml" -eq 1 ]; then
    stripped=${line//"$mld"/}
    n=$(( (${#line} - ${#stripped}) / 3 ))
    if [ $((n % 2)) -eq 1 ]; then inml=0; fi
    continue
  fi

  if [[ $line =~ ^[[:space:]]*\[\[ ]]; then
    table="#array"
    continue
  fi

  if [[ $line =~ ^[[:space:]]*\[([^]]*)\][[:space:]]*(#.*)?$ ]]; then
    table=$(normalize "${BASH_REMATCH[1]}")
    continue
  fi

  if [[ $line =~ ^([^=]*[^[:space:]=])[[:space:]]*=(.*)$ ]]; then
    lhs=$(normalize "${BASH_REMATCH[1]}")
    if [ -z "$table" ]; then
      full=$lhs
    else
      full="$table.$lhs"
    fi
    if [ "$full" = "$target" ]; then
      rhs=${BASH_REMATCH[2]}
      rest=$(trim "$rhs")
      rest_raw=${rhs#"${rhs%%[![:space:]]*}"}
      if [[ $rest_raw == false ]] || [[ $rest_raw == false[[:space:]#]* ]]; then
        ws_len=$(( ${#rhs} - ${#rest_raw} ))
        prefix_len=$(( ${#line} - ${#rhs} + ws_len ))
        found=$((found + 1))
        found_line=$lineno
        found_prefix=${line:0:prefix_len}
        found_suffix=${rest_raw:5}
      else
        die "delivery.alerts.enabled is not a literal false"
      fi
    fi
  fi

  # Track multi-line string delimiters (rough but sufficient for odd counts).
  for d in '"""' "'''"; do
    stripped=${line//"$d"/}
    n=$(( (${#line} - ${#stripped}) / 3 ))
    if [ $((n % 2)) -eq 1 ]; then
      inml=1
      mld=$d
      break
    fi
  done
done < "$file" || die "failed to read monitor.toml"

[ "$found" -eq 1 ] || die "could not locate a unique delivery.alerts.enabled line"

# Count LF bytes to decide whether the target line was newline-terminated.
nl_count=$(tr -cd '\n' < "$file" | wc -c) || die "failed to count lines"
old_size=$(wc -c < "$file") || die "failed to size file"

tmp=$(mktemp "$root/.monitor.toml.XXXXXX") || die "failed to create temporary file"

{
  head -n $((found_line - 1)) -- "$file" || exit 1
  printf '%s' "$found_prefix"
  printf '%s' "true"
  printf '%s' "$found_suffix"
  if [ "$found_line" -le "$nl_count" ]; then
    printf '\n'
  fi
  tail -n +$((found_line + 1)) -- "$file" || exit 1
} > "$tmp" || die "failed to stage monitor.toml"

new_size=$(wc -c < "$tmp") || die "failed to size staged file"
[ "$new_size" -eq $((old_size - 1)) ] || die "staged size mismatch"

check=$(afdata bool equals "$tmp" /delivery/alerts/enabled \
  --input-format toml --equals-json true --raw)
[ $? -eq 0 ] && [ "$check" = true ] || die "staged file failed validation"

chmod --reference="$file" -- "$tmp" || die "failed to copy permissions"
mv -f -- "$tmp" "$file" || die "failed to replace monitor.toml"
tmp=""
exit 0

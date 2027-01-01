#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Sets delivery.alerts.enabled from false to true in ROOT/monitor.toml.
# Only the single value line changes; all other bytes are preserved.

emulate -L zsh
setopt no_unset extended_glob

typeset -g backup=""
typeset -g file=""

fail() {
  print -u2 -- "error: $1"
  exit 1
}

cleanup() {
  if [[ -n $backup && -e $backup ]]; then
    rm -f -- "$backup"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

if (( $# < 1 )); then
  print -u2 -- "usage: solution.zsh ROOT"
  exit 2
fi

root=$1

# --- Validate ROOT ---------------------------------------------------------
[[ -n $root ]] || fail "ROOT is empty"
[[ -L $root ]] && fail "ROOT is a link"
[[ -d $root ]] || fail "ROOT is not a directory"

file=$root/monitor.toml
[[ -L $file ]] && fail "monitor.toml is a link"
[[ -e $file ]] || fail "monitor.toml is missing"
[[ -f $file ]] || fail "monitor.toml is not a regular file"
[[ -r $file ]] || fail "monitor.toml is not readable"
[[ -w $file ]] || fail "monitor.toml is not writable"

# --- Validate the TOML document and the field type --------------------------
val=$(afdata read "$file" /delivery/alerts/enabled --input-format toml --raw)
rc=$?
(( rc == 0 )) || fail "monitor.toml is malformed or delivery.alerts.enabled is missing"

case $val in
  true)
    fail "delivery.alerts.enabled is already true"
    ;;
  false)
    ;;
  *)
    fail "delivery.alerts.enabled is not a boolean"
    ;;
esac

# --- Locate the single line holding the key ---------------------------------
# Supported forms: [delivery.alerts] enabled = ...
#                  [delivery] alerts.enabled = ...
#                  top-level delivery.alerts.enabled = ...
cands=$(awk '
{
  s = $0
  sub(/\r$/, "", s)
  if (s ~ /^[ \t]*\[\[/) { sec = "#aot"; next }
  if (s ~ /^[ \t]*\[/) {
    t = s
    sub(/^[ \t]*\[/, "", t)
    sub(/\].*$/, "", t)
    gsub(/[ \t"\047]/, "", t)
    sec = t
    next
  }
  if (sec == "delivery.alerts" && s ~ /^[ \t]*enabled[ \t]*=/) { print NR; next }
  if (sec == "delivery" && s ~ /^[ \t]*alerts[ \t]*\.[ \t]*enabled[ \t]*=/) { print NR; next }
  if (sec == "" && s ~ /^[ \t]*delivery[ \t]*\.[ \t]*alerts[ \t]*\.[ \t]*enabled[ \t]*=/) { print NR; next }
}
' "$file")
rc=$?
(( rc == 0 )) || fail "could not scan monitor.toml"

lines=("${(@f)cands}")
if [[ -z $cands ]]; then
  fail "could not locate the enabled line"
fi
(( ${#lines} == 1 )) || fail "enabled line is ambiguous"
n=${lines[1]}
[[ $n == <-> ]] || fail "bad line number"

old=$(sed -n "${n}p" "$file")
rc=$?
(( rc == 0 )) || fail "could not read line $n"

# Build the replacement: change only the value token false -> true.
prefix=${old%%=*}
rest=${old#*=}
[[ $rest == *false* ]] || fail "value line does not contain false"
ws=${rest%%false*}
[[ $ws == [[:blank:]]# ]] || fail "unexpected value layout"
tail=${rest#"$ws"false}
new="${prefix}=${ws}true${tail}"

[[ $new != "$old" ]] || fail "replacement equals original"

# --- Backup, then replace -----------------------------------------------------
backup=$(mktemp "$root/.monitor.toml.bak.XXXXXX")
rc=$?
(( rc == 0 )) || fail "could not create backup"
cp -p -- "$file" "$backup"
rc=$?
(( rc == 0 )) || fail "could not copy backup"

oldsize=$(wc -c < "$file")
rc=$?
(( rc == 0 )) || fail "could not measure monitor.toml"
oldsize=${oldsize//[^0-9]/}

afdata text replace "$file" --old="$old" --new="$new" --count 1 \
  --from-line "$n" --through-line "$n" >/dev/null
rc=$?
if (( rc != 0 )); then
  cp -p -- "$backup" "$file"
  fail "replacement failed; file restored"
fi

# --- Verify the result --------------------------------------------------------
val2=$(afdata read "$file" /delivery/alerts/enabled --input-format toml --raw)
rc=$?
newsize=$(wc -c < "$file")
rc2=$?
newsize=${newsize//[^0-9]/}
if (( rc != 0 || rc2 != 0 )) || [[ $val2 != true ]] || (( newsize != oldsize - 1 )); then
  cp -p -- "$backup" "$file"
  fail "verification failed; file restored"
fi

exit 0

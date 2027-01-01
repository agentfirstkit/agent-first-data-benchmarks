#!/bin/bash
# Stage a handoff pair (payload.bin, receipt.txt) from fast/ or slow/ into ROOT/out/.
# Usage: /bin/bash solution.sh ROOT
# Exit 0 on success; nonzero on invalid input with the tree left unchanged.

if [ "$#" -lt 1 ]; then
  printf '%s\n' 'usage: solution.sh ROOT' >&2
  exit 2
fi
root=$1

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

# json_object FILE: FILE is valid JSON whose top level is an object.
json_object() {
  local kind
  kind=$(afdata type "$1" --raw) || return 1
  [ "$kind" = object ]
}

# json_bool FILE FIELD VALUE: FILE has boolean FIELD equal to VALUE (true|false).
json_bool() {
  local kind ok
  kind=$(afdata type "$1" "/$2" --raw) || return 1
  [ "$kind" = boolean ] || return 1
  ok=$(afdata bool equals "$1" "/$2" --equals-json "$3" --raw) || return 1
  [ "$ok" = true ]
}

# json_text_is FILE FIELD VALUE: FILE has string FIELD exactly equal to VALUE.
json_text_is() {
  local kind ok
  kind=$(afdata type "$1" "/$2" --raw) || return 1
  [ "$kind" = string ] || return 1
  ok=$(afdata bool equals "$1" "/$2" --equals-text "$3" --raw) || return 1
  [ "$ok" = true ]
}

[ -d "$root" ] || fail "ROOT is not a directory"

# ---- request.json -------------------------------------------------------
req="$root/request.json"
[ -f "$req" ] && [ ! -L "$req" ] || fail "request.json missing"
json_object "$req" || fail "request.json is not a valid object"
json_bool "$req" send true || json_bool "$req" send false || fail "send is not a boolean"

if json_bool "$req" send false; then
  exit 0
fi

# send is true: lane must be exactly fast or slow.
lane=
if json_text_is "$req" lane fast; then
  lane=fast
elif json_text_is "$req" lane slow; then
  lane=slow
else
  fail "lane must be exactly fast or slow"
fi

# ---- approval.json (fast only) -------------------------------------------
if [ "$lane" = fast ]; then
  appr="$root/approval.json"
  [ -f "$appr" ] && [ ! -L "$appr" ] || fail "approval.json missing"
  json_object "$appr" || fail "approval.json is not a valid object"
  json_bool "$appr" approved true || fail "fast request is not approved"
fi

# ---- selected directory --------------------------------------------------
src_dir="$root/$lane"
[ -d "$src_dir" ] && [ ! -L "$src_dir" ] || fail "$lane/ directory missing"

info="$src_dir/info.json"
[ -f "$info" ] && [ ! -L "$info" ] || fail "$lane/info.json missing"
json_object "$info" || fail "$lane/info.json is not a valid object"
json_bool "$info" ready true || fail "$lane is not ready"

# ---- preflight the copies ------------------------------------------------
out="$root/out"
[ -d "$out" ] && [ ! -L "$out" ] || fail "out/ directory missing"

names="payload.bin receipt.txt"
for n in $names; do
  s="$src_dir/$n"
  d="$out/$n"
  [ -f "$s" ] && [ ! -L "$s" ] || fail "$lane/$n is not a regular file"
  [ ! -e "$d" ] && [ ! -L "$d" ] || fail "out/$n already exists"
done

# ---- copy ----------------------------------------------------------------
copied=
rollback() {
  local n
  for n in $copied; do
    rm -f -- "$out/$n"
  done
}

for n in $names; do
  s="$src_dir/$n"
  d="$out/$n"
  if ! afdata file copy "$s" "$d" --under "$root" --verify-content >/dev/null; then
    rollback
    fail "copy of $n failed"
  fi
  copied="$copied $n"
  same=$(afdata bool same-bytes "$s" "$d" --raw) || { rollback; fail "verify of $n failed"; }
  if [ "$same" != true ]; then
    rollback
    fail "verify of $n mismatched"
  fi
done

exit 0

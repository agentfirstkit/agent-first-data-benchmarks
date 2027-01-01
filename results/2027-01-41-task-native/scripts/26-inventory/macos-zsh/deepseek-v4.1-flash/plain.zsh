#!/bin/zsh

fail() {
  printf '%s\n' "solution.zsh: $*" >&2
  exit 1
}

escape_json_string() {
  local s=$1 out="" ch code hex i
  for (( i = 1; i <= ${#s}; i++ )); do
    ch=${s[i]}
    code=$(( #ch ))
    if (( code < 32 )); then
      case $code in
        8)  out+='\b' ;;
        9)  out+='\t' ;;
        10) out+='\n' ;;
        12) out+='\f' ;;
        13) out+='\r' ;;
        *)
          printf -v hex '%02x' "$code"
          out+="\\u00$hex"
          ;;
      esac
    elif (( code == 34 )); then
      out+='\"'
    elif (( code == 92 )); then
      out+='\\'
    else
      out+="$ch"
    fi
  done
  REPLY=$out
}

if (( $# < 1 )); then
  fail "missing ROOT argument"
fi

root=$1
[[ -n $root ]] || fail "empty ROOT argument"

# Remove trailing slashes, except for the filesystem root itself.
while [[ $root == */ && $root != / ]]; do
  root=${root%/}
done

if [[ -L $root ]]; then
  fail "ROOT must not be a symbolic link"
fi
if [[ ! -d $root ]]; then
  fail "ROOT is not a directory"
fi

if [[ $root == / ]]; then
  base=""
  root_dir="/"
else
  base=$root
  root_dir=$root
fi

data_path="$base/data"
inventory_path="$base/inventory.json"

if [[ -L $data_path ]]; then
  fail "data must not be a symbolic link"
fi
if [[ ! -d $data_path ]]; then
  fail "data is missing or is not a directory"
fi

# Do not follow or replace links, and do not write over directories or special files.
if [[ -L $inventory_path ]]; then
  fail "inventory.json must not be a symbolic link"
fi
if [[ -e $inventory_path && ! -f $inventory_path ]]; then
  fail "inventory.json exists and is not a regular file"
fi

if [[ -e $inventory_path ]]; then
  [[ -w $inventory_path ]] || fail "inventory.json is not writable"
else
  [[ -w $root_dir ]] || fail "ROOT is not writable"
fi

# Validate the complete tree before making any changes.  With find's default
# -P behavior, links are reported as links and their targets are not visited.
bad=$(find -P -- "$data_path" -mindepth 1 \( ! -type d ! -type f \) -print -quit)
find_status=$?
if (( find_status != 0 )); then
  fail "could not read data tree"
fi
if [[ -n $bad ]]; then
  fail "data tree contains a symbolic link or non-regular entry"
fi

prefix="$data_path/"
json='['
sep=''

find -P -- "$data_path" -mindepth 1 -type f -name '*.txt' -print0 |
  LC_ALL=C sort -z |
  while IFS= read -r -d '' entry; do
    rel=${entry#"$prefix"}
    escape_json_string "$rel"
    json+="${sep}\"${REPLY}\""
    sep=','
  done
pipeline_status=("${pipestatus[@]}")
if (( ${#pipeline_status} < 2 || pipeline_status[1] != 0 || pipeline_status[2] != 0 )); then
  fail "could not enumerate data tree"
fi
json+=']'

if ! printf '%s\n' "$json" > "$inventory_path"; then
  fail "could not write inventory.json"
fi

exit 0

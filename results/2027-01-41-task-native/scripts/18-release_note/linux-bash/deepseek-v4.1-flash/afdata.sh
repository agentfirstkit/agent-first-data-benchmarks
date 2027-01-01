fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

if [ "$#" -ne 2 ]; then
  fail "usage: solution.sh ROOT VERSION"
fi

root=$1
version=$2

version_re='^[0123456789]+(\.[0123456789]+)+$'
if [[ ! "$version" =~ $version_re ]]; then
  fail "VERSION must be a dotted numeric version"
fi

[ -n "$root" ] || fail "ROOT must not be empty"
[ -d "$root" ] || fail "ROOT must be a directory"
[ ! -L "${root%/}" ] || fail "ROOT must not be a symbolic link"

file="$root/package.json"
[ -f "$file" ] || fail "package.json must be a regular file"
[ ! -L "$file" ] || fail "package.json must not be a symbolic link"

arg_file=$file
case "$arg_file" in
  -*) arg_file="./$arg_file" ;;
esac

if ! afdata assert equals "$arg_file" /private --equals-json true >/dev/null 2>&1; then
  fail "package.json is invalid or private is not boolean true"
fi

if ! afdata read "$arg_file" /version --require-type string --raw --to text >/dev/null 2>&1; then
  fail "package.json must contain a string version"
fi

if afdata assert equals "$arg_file" /version --equals-text "$version" >/dev/null 2>&1; then
  exit 0
fi

if ! afdata set "$arg_file" /version --text "$version" --require-type string --require-existing --expect /private --equals-json true >/dev/null 2>&1; then
  fail "failed to update version"
fi

exit 0

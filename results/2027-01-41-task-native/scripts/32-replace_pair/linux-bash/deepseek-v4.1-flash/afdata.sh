if [ "$#" -ne 3 ]; then
  exit 1
fi

ROOT=$1
OLD=$2
NEW=$3

[ -n "$ROOT" ] || exit 1
[ -n "$OLD" ] || exit 1

case "$OLD" in
  *$'\n'*|*$'\r'*) exit 1 ;;
esac

case "$NEW" in
  *$'\n'*|*$'\r'*) exit 1 ;;
esac

[ -d "$ROOT" ] || exit 1

case "$ROOT" in
  /*) file="$ROOT/notice.txt" ;;
  *) file="./$ROOT/notice.txt" ;;
esac

[ -L "$file" ] && exit 1
[ -f "$file" ] || exit 1

afdata text find "$file" --text="$OLD" --count 2 --output plain >/dev/null
status=$?
if [ "$status" -ne 0 ]; then
  exit 1
fi

afdata text replace "$file" --old="$OLD" --new="$NEW" --count 2 --output plain >/dev/null
status=$?
if [ "$status" -ne 0 ]; then
  exit 1
fi

exit 0

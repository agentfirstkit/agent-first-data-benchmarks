if [ "$#" -lt 1 ]; then
  exit 1
fi
root=$1
if [ -z "$root" ]; then
  exit 1
fi
if [ ! -d "$root" ] || [ -L "$root" ]; then
  exit 1
fi

release="$root/release.json"
if [ ! -f "$release" ] || [ -L "$release" ]; then
  exit 1
fi
publish=$(afdata read "$release" /publish --require-type boolean --raw) || exit 1
case "$publish" in
  false)
    exit 0
    ;;
  true)
    ;;
  *)
    exit 1
    ;;
esac

approval="$root/approval.json"
if [ ! -f "$approval" ] || [ -L "$approval" ]; then
  exit 1
fi
signed=$(afdata read "$approval" /signed --require-type boolean --raw) || exit 1
if [ "$signed" != true ]; then
  exit 1
fi

bundle="$root/bundle"
shelf="$root/shelf"
if [ ! -d "$bundle" ] || [ -L "$bundle" ]; then
  exit 1
fi
if [ ! -d "$shelf" ] || [ -L "$shelf" ]; then
  exit 1
fi

src1="$bundle/cover art.bin"
src2="$bundle/index.txt"
dst1="$shelf/cover art.bin"
dst2="$shelf/index.txt"

if [ ! -f "$src1" ] || [ -L "$src1" ]; then
  exit 1
fi
if [ ! -f "$src2" ] || [ -L "$src2" ]; then
  exit 1
fi
if [ -e "$dst1" ] || [ -L "$dst1" ]; then
  exit 1
fi
if [ -e "$dst2" ] || [ -L "$dst2" ]; then
  exit 1
fi

cleanup_targets() {
  afdata file remove "$dst1" --under "$shelf" >/dev/null 2>&1 || true
  afdata file remove "$dst2" --under "$shelf" >/dev/null 2>&1 || true
}

if ! printf '%s' '["cover art.bin","index.txt"]' |
  afdata file stage --destination "$shelf" --files - --root "$bundle" --leaf-only --require-count 2 >/dev/null; then
  cleanup_targets
  exit 1
fi

ok=$(afdata bool same-bytes "$src1" "$dst1" --raw) || { cleanup_targets; exit 1; }
if [ "$ok" != true ]; then
  cleanup_targets
  exit 1
fi
ok=$(afdata bool same-bytes "$src2" "$dst2" --raw) || { cleanup_targets; exit 1; }
if [ "$ok" != true ]; then
  cleanup_targets
  exit 1
fi
exit 0

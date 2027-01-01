#!/bin/zsh -f
# Usage: /bin/zsh -f solution.zsh ROOT [ARGS...]
# Enables delivery.alerts.enabled in ROOT/monitor.toml, preserving all other bytes.
# Validation happens before any write. The only write is a final in-place copy
# of a fully verified replacement. Temporary files live in a private directory
# inside ROOT that is removed on exit.

die() {
  print -u2 -- "error: $*"
  exit 1
}

(( $# >= 1 )) || die "usage: solution.zsh ROOT [ARGS...]"
root=$1
[[ -n $root ]] || die "ROOT is empty"
case $root in
  /*) ;;
  *) root=./$root ;;
esac

[[ -d $root && ! -L $root ]] || die "ROOT must be a real directory"
file=$root/monitor.toml
[[ -f $file && ! -L $file ]] || die "monitor.toml must be a regular file"
[[ -r $file && -w $file ]] || die "monitor.toml must be readable and writable"

# Typed validation: must parse as TOML, path must exist, value must be boolean.
ty=$(afdata read "$file" /delivery/alerts/enabled --input-format toml --require-type boolean --raw)
rc=$?
(( rc == 0 )) || die "delivery.alerts.enabled is missing, malformed or not a boolean"

case $ty in
  true) exit 0 ;;
  false) ;;
  *) die "unexpected boolean value" ;;
esac

work=""
cleanup() {
  if [[ -n $work && -d $work ]]; then
    rm -rf -- "$work"
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

work=$(mktemp -d "$root/.monitor-enable-XXXXXX") || die "cannot create work directory"
[[ -d $work ]] || die "cannot create work directory"

# Normalized original (CR bytes removed) is the scratch copy given to afdata,
# so afdata output has one line-ending style.
tr -d '\r' < "$file" > "$work/n" || die "cannot normalize original"
cp -- "$work/n" "$work/monitor.toml" || die "cannot copy monitor.toml"

# Typed edit on the scratch copy.
res=$(afdata set "$work/monitor.toml" /delivery/alerts/enabled --input-format toml \
  --json true --require-type boolean \
  --expect /delivery/alerts/enabled --equals-json false)
rc=$?
(( rc == 0 )) || die "afdata set failed"
[[ $res == *'"changed":true'* ]] || die "afdata reported no change"

# The normalized original and the afdata result must differ at one spot.
diffout=$(cmp -- "$work/n" "$work/monitor.toml")
rc=$?
(( rc == 1 )) || die "normalized copy and afdata result do not differ as expected"
X=${diffout##*char }
X=${X%%,*}
[[ $X == <-> ]] || die "cannot locate change"

[[ $(tail -c +$X "$work/n" | head -c 5) == false ]] || die "original token is not false"
[[ $(tail -c +$X "$work/monitor.toml" | head -c 4) == true ]] || die "replacement token is not true"
tail -c +$((X + 5)) "$work/n" > "$work/nrest" || die "cannot slice original"
tail -c +$((X + 4)) "$work/monitor.toml" > "$work/drest" || die "cannot slice result"
cmp -s -- "$work/nrest" "$work/drest" || die "afdata changed bytes other than the boolean"

# Map the position from the normalized text back to the original bytes.
L=$(head -c $((X - 1)) "$work/n" | tr -cd '\n' | wc -c | tr -d ' ')
if (( L > 0 )); then
  S=$(head -n $L -- "$file" | wc -c | tr -d ' ')
  NS=$(head -n $L "$work/n" | wc -c | tr -d ' ')
else
  S=0
  NS=0
fi
q=$(( S + (X - 1) - NS ))
[[ $(tail -c +$((q + 1)) "$file" | head -c 5) == false ]] || die "mapped position is not false"

if (( q > 0 )); then
  { head -c $q -- "$file" && printf true && tail -c +$((q + 6)) -- "$file"; } > "$work/out" || die "cannot build output"
else
  { printf true && tail -c +$((q + 6)) -- "$file"; } > "$work/out" || die "cannot build output"
fi

tr -d '\r' < "$work/out" | cmp -s -- - "$work/monitor.toml" || die "verification of output failed"

cat -- "$work/out" > "$file" || die "cannot write monitor.toml"
exit 0

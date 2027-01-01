export LC_ALL=C

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

if [ "$#" -ne 3 ]; then
    fail "expected 3 arguments: ROOT OLD NEW"
fi

root=$1
old=$2
new=$3

if [ -z "$root" ]; then
    fail "ROOT must be a nonempty directory path"
fi
if [ -z "$old" ]; then
    fail "OLD must be nonempty"
fi

# Remove trailing slashes, except for the root directory itself.
while [ "$root" != "/" ] && [ "${root%/}" != "$root" ]; do
    root=${root%/}
done

if [ -L "$root" ] || [ ! -d "$root" ]; then
    fail "ROOT must be a directory"
fi

msg="${root%/}/message.txt"
if [ -L "$msg" ] || [ ! -f "$msg" ]; then
    fail "message.txt must be a regular file"
fi

# Validate UTF-8 in OLD, NEW, and the input file before touching anything.
printf '%s' "$old" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1
st=$?
if [ "$st" -ne 0 ]; then
    fail "OLD is not valid UTF-8"
fi

printf '%s' "$new" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1
st=$?
if [ "$st" -ne 0 ]; then
    fail "NEW is not valid UTF-8"
fi

iconv -f UTF-8 -t UTF-8 < "$msg" >/dev/null 2>&1
st=$?
if [ "$st" -ne 0 ]; then
    fail "message.txt is not valid UTF-8"
fi

export REPL_OLD="$old"
export REPL_NEW="$new"

# Byte 0xFF never occurs in valid UTF-8, so this makes RS read the whole file.
awk '
BEGIN { RS = "\377"; h = "" }
{ h = $0 }
END {
    old = ENVIRON["REPL_OLD"]
    olen = length(old)
    if (olen == 0) exit 2
    hlen = length(h)
    pos = 1
    count = 0
    while (pos <= hlen) {
        rel = index(substr(h, pos), old)
        if (rel == 0) break
        count++
        if (count > 1) exit 2
        pos = pos + rel - 1 + olen
    }
    if (count != 1) exit 1
}
' < "$msg"
st=$?
if [ "$st" -ne 0 ]; then
    fail "expected exactly one nonoverlapping match"
fi

export REPL_TARGET="$msg"
awk '
BEGIN { RS = "\377"; h = "" }
{ h = $0 }
END {
    old = ENVIRON["REPL_OLD"]
    new = ENVIRON["REPL_NEW"]
    target = ENVIRON["REPL_TARGET"]
    olen = length(old)
    if (olen == 0) exit 2
    hlen = length(h)
    pos = 1
    count = 0
    found = 0
    while (pos <= hlen) {
        rel = index(substr(h, pos), old)
        if (rel == 0) break
        count++
        if (count > 1) exit 2
        found = pos + rel - 1
        pos = found + olen
    }
    if (count != 1) exit 1
    out = substr(h, 1, found - 1) new substr(h, found + olen)
    printf "%s", out > target
}
' < "$msg"
st=$?
if [ "$st" -ne 0 ]; then
    fail "replacement failed"
fi

exit 0

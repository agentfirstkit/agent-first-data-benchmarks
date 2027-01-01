"""Portable Bash controls for tasks with plain files as input."""

UNIX_COPY = r"""set -e
root=$1
[[ -d $root/src && -d $root/out && -f $root/list.txt ]] || exit 1
iconv -f UTF-8 -t UTF-8 "$root/list.txt" >/dev/null || exit 1
pending=()
while IFS= read -r name || [[ -n $name ]]; do
    name=${name%$'\r'}
    case $name in
        '') continue ;;
        .|..|*/*|*\\*) exit 1 ;;
    esac
    [[ -f $root/src/$name && ! -e $root/out/$name ]] || exit 1
    for seen in ${pending[@]+"${pending[@]}"}; do
        [[ $name != "$seen" ]] || exit 1
    done
    pending+=("$name")
done < "$root/list.txt"
for name in ${pending[@]+"${pending[@]}"}; do
    cp "$root/src/$name" "$root/out/$name" || exit 1
done
"""

ARTIFACTS = r"""set -e
cd "$1" || exit 1
[[ -d build && -d stage ]] || exit 1
list=$(mktemp "$TMPDIR/names.XXXXXXXX") || exit 1
trap 'rm -f "$list"' EXIT
find build -type f -name '*.zip' -print0 > "$list" || exit 1
files=()
while IFS= read -r -d '' path; do
    [[ ! -e stage/${path##*/} ]] || exit 1
    files+=("$path")
done < "$list"
[[ ${#files[@]} == 2 && ${files[0]##*/} != "${files[1]##*/}" ]] || exit 1
cp "${files[0]}" "${files[1]}" stage/
"""

# A nonempty argv string cannot contain NUL. Keep NUL boundaries in the
# input, including a possible final terminator. Never trim trailing LFs.
REPLACE = r"""set -eo pipefail
export LC_ALL=C
file=$1/FILE
old=$2
new=$3
[[ -f $file && -n $old ]] || exit 1
iconv -f UTF-8 -t UTF-8 < "$file" | cmp -s "$file" - || exit 1
tmp=$(mktemp "$TMPDIR/replace.XXXXXXXX") || exit 1
trap 'rm -f "$tmp"' EXIT
matched=0
while :; do
    last=0
    IFS= read -r -d '' part || last=1
    if [[ $part == *"$old"* ]]; then
        rest=${part#*"$old"}
        [[ $matched == 0 && $rest != *"$old"* ]] || exit 1
        printf '%s%s%s' "${part%%"$old"*}" "$new" "$rest"
        matched=1
    else
        printf '%s' "$part"
    fi
    if [[ $last == 1 ]]; then break; fi
    printf '\0'
done < "$file" > "$tmp"
[[ $matched == 1 ]] || exit 1
cat "$tmp" > "$file"
"""

# Both find implementations support -print0. Portable sort cannot safely
# delimit these names with LF. Compare the UTF-8 bytes under LC_ALL=C.
LIST = r"""set -eo pipefail
export LC_ALL=C
cd "$1" || exit 1
[[ -d INPUT ]] || exit 1
list=$(mktemp "$TMPDIR/paths.XXXXXXXX") || exit 1
trap 'rm -f "$list"' EXIT
find INPUT -type f -name '*SUFFIX' -print0 > "$list" || exit 1
iconv -f UTF-8 -t UTF-8 < "$list" | cmp -s "$list" - || exit 1
names=()
while IFS= read -r -d '' path; do
    name=${path#*/}
    i=${#names[@]}
    while ((i > 0)) && [[ $name < ${names[i-1]} ]]; do
        names[i]=${names[i-1]}
        i=$((i-1))
    done
    names[i]=$name
done < "$list"
{
    printf '['
    sep=
    for name in ${names[@]+"${names[@]}"}; do
        printf '%s"' "$sep"
        for ((i=0; i<${#name}; i++)); do
            c=${name:i:1}
            case $c in
                '"'|'\') printf '\\%s' "$c" ;;
                [[:cntrl:]]) printf '\\u%04x' "'$c" ;;
                *) printf '%s' "$c" ;;
            esac
        done
        printf '"'
        sep=,
    done
    printf ']\n'
} > OUTPUT
"""


def inventory(directory, suffix, target):
    return LIST.replace("INPUT", directory).replace("SUFFIX", suffix).replace("OUTPUT", target)


SCRIPTS = {
    "artifacts": ARTIFACTS,
    "catalog": inventory("drawings", ".svg", "catalog.json"),
    "copy": UNIX_COPY,
    "inventory": inventory("data", ".txt", "inventory.json"),
    "replace": REPLACE.replace("FILE", "notes.txt"),
    "revise": REPLACE.replace("FILE", "message.txt"),
}

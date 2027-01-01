"""Human controls for both PATHs. These programs never enter an agent workspace."""

PREVIEW = r'''cd -- "$1" || exit 1
[[ -f input.bin && ! -e preview.bin ]] || exit 1
head -c 17 input.bin > preview.bin
'''

UNIX = {
    "retry_budget": r'''export LC_ALL=C
cd -- "$1" || exit 1
file=worker.json
[[ -f $file ]] || exit 1
# Preserve all trailing newlines in the guaranteed flat, valid JSON input.
data=$(cat "$file" && printf '.') || exit 1
data=${data%.}
flag='"active"[[:space:]]*:[[:space:]]*(true|false)'
[[ $data =~ $flag ]] || exit 1
[[ ${BASH_REMATCH[1]} == true ]] || exit 0
count='("attempts"[[:space:]]*:[[:space:]]*)(-?[0-9]+)[[:space:]]*[,}]'
[[ $data =~ $count ]] || exit 1
label=${BASH_REMATCH[1]}
old=$label${BASH_REMATCH[2]}
printf '%s' "${data%%"$old"*}${label}6${data#*"$old"}" > "$file"
''',
    "replace_pair": r'''export LC_ALL=C
cd -- "$1" || exit 1
[[ -f notice.txt && -n $2 ]] || exit 1
content=$(cat notice.txt && printf '.') || exit 1
rest=${content%.}
result=
for n in 1 2; do
    [[ $rest == *"$2"* ]] || exit 1
    result=$result${rest%%"$2"*}$3
    rest=${rest#*"$2"}
done
[[ $rest != *"$2"* ]] || exit 1
printf '%s' "$result$rest" > notice.txt
''',
    "list_notes": r'''export LC_ALL=C
cd -- "$1" || exit 1
[[ -d notes ]] || exit 1
shopt -s nullglob dotglob
index='['
sep=
for file in notes/*.md; do
    [[ -f $file ]] || continue
    name=${file#notes/}
    name=${name//\\/\\\\}
    name=${name//\"/\\\"}
    name=${name//$'\t'/\\t}
    name=${name//$'\n'/\\n}
    index=$index$sep\"$name\"
    sep=,
done
printf '%s]\n' "$index" > index.json
''',
    "preview_bytes": PREVIEW,
}

WITH_AFDATA = {
    "retry_budget": r'''cd -- "$1" || exit 1
active=$(afdata read --raw --to text worker.json /active --require-type boolean) || exit 1
[[ $active == true ]] || exit 0
afdata set worker.json /attempts --require-type integer --json 6
''',
    "replace_pair": 'afdata text replace "$1/notice.txt" --old="$2" --new="$3" --count 2\n',
    "list_notes": 'afdata file list "$1/notes" --relative --suffix .md --replace --output-file "$1/index.json"\n',
    "preview_bytes": PREVIEW,
}

REFERENCES = {"portable_unix": UNIX, "portable_afdata": WITH_AFDATA}
